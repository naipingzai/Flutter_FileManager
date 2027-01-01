package com.npznnz.flutter_filemanager

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer

/**
 * 原生转码引擎：系统无 ffmpeg，使用 MediaCodec 硬件解码 / 编码 + MediaMuxer 封装。
 * - 视频转 MP4：优先无损重封装；编码不兼容时降级为 H.264 + AAC 转码
 * - 音轨提取 M4A：AAC 直通；非 AAC 音轨解码后转 AAC
 * - 音轨提取 WAV：解码为 PCM 16bit 写入 WAV 容器
 */
object MediaTranscoder {

    private const val TIMEOUT_US = 10000L

    private fun openExtractor(path: String): Pair<MediaExtractor, Int> {
        val extractor = MediaExtractor()
        extractor.setDataSource(path)
        var audioTrack = -1
        var videoTrack = -1
        for (i in 0 until extractor.trackCount) {
            val mime = extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME)
                ?: continue
            if (videoTrack < 0 && mime.startsWith("video/")) {
                videoTrack = i
            } else if (audioTrack < 0 && mime.startsWith("audio/")) {
                audioTrack = i
            }
        }
        if (videoTrack < 0 && audioTrack < 0) {
            extractor.release()
            throw IllegalArgumentException("文件中没有可识别的媒体轨道")
        }
        return Pair(extractor, if (videoTrack >= 0) videoTrack else audioTrack)
    }

    // ============================== WAV 音轨提取 ==============================

    /** 任意视频 / 音频文件 → 16bit PCM WAV */
    fun extractWav(path: String, dest: String) {
        val (extractor, track) = openExtractor(path)
        var codec: MediaCodec? = null
        var out: FileOutputStream? = null
        try {
            val format = extractor.getTrackFormat(track)
            val mime = format.getString(MediaFormat.KEY_MIME)!!
            extractor.selectTrack(track)
            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(format, null, null, 0)
            codec.start()

            out = FileOutputStream(dest)
            // WAV 头 44 字节，长度回填
            val header = ByteArray(44)
            out.write(header)

            var sampleRate = 44100
            var channels = 2
            var pcmBytes = 0L
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            while (!outputDone) {
                if (!inputDone) {
                    val inIndex = codec.dequeueInputBuffer(TIMEOUT_US)
                    if (inIndex >= 0) {
                        val buf = codec.getInputBuffer(inIndex)!!
                        val size = extractor.readSampleData(buf, 0)
                        if (size < 0) {
                            codec.queueInputBuffer(
                                inIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(
                                inIndex, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val outIndex = codec.dequeueOutputBuffer(info, TIMEOUT_US)
                when {
                    outIndex >= 0 -> {
                        val chunk = codec.getOutputBuffer(outIndex)!!
                        if (info.size > 0) {
                            val bytes = ByteArray(info.size)
                            chunk.position(info.offset)
                            chunk.get(bytes)
                            out.write(bytes)
                            pcmBytes += info.size
                        }
                        codec.releaseOutputBuffer(outIndex, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                            outputDone = true
                        }
                    }
                    outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val f = codec.outputFormat
                        sampleRate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    }
                }
            }
            out.flush()
            out.close()
            out = null
            patchWavHeader(dest, pcmBytes, sampleRate, channels)
        } finally {
            try { codec?.stop() } catch (_: Exception) {}
            try { codec?.release() } catch (_: Exception) {}
            try { extractor.release() } catch (_: Exception) {}
            try { out?.close() } catch (_: Exception) {}
        }
    }

    private fun patchWavHeader(dest: String, pcmBytes: Long, sampleRate: Int, channels: Int) {
        val raf = RandomAccessFile(dest, "rw")
        try {
            val blockAlign = channels * 2
            val byteRate = sampleRate * blockAlign
            raf.seek(0)
            raf.write("RIFF".toByteArray(Charsets.US_ASCII))
            raf.writeLeInt(36 + pcmBytes)
            raf.write("WAVE".toByteArray(Charsets.US_ASCII))
            raf.write("fmt ".toByteArray(Charsets.US_ASCII))
            raf.writeLeInt(16)
            raf.writeLeShort(1) // PCM
            raf.writeLeShort(channels.toShort())
            raf.writeLeInt(sampleRate)
            raf.writeLeInt(byteRate)
            raf.writeLeShort(blockAlign.toShort())
            raf.writeLeShort(16) // bits per sample
            raf.write("data".toByteArray(Charsets.US_ASCII))
            raf.writeLeInt(pcmBytes)
        } finally {
            raf.close()
        }
    }

    private fun RandomAccessFile.writeLeInt(v: Long) {
        write(v.toInt() and 0xFF)
        write((v shr 8).toInt() and 0xFF)
        write((v shr 16).toInt() and 0xFF)
        write((v shr 24).toInt() and 0xFF)
    }

    private fun RandomAccessFile.writeLeShort(v: Int) {
        write(v and 0xFF)
        write((v shr 8) and 0xFF)
    }

    // ============================== AAC 音频编码 → M4A ==============================

    /** 解码源音轨为 PCM，再 AAC 编码封装为 M4A（源音轨不是 AAC 时使用） */
    fun transcodeAudioToM4a(path: String, dest: String) {
        val (extractor, track) = openExtractor(path)
        val format = extractor.getTrackFormat(track)
        val mime = format.getString(MediaFormat.KEY_MIME)!!
        if (!mime.startsWith("audio/")) {
            extractor.release()
            throw IllegalArgumentException("没有可用的音轨")
        }
        var decoder: MediaCodec? = null
        var encoder: MediaCodec? = null
        var muxer: MediaMuxer? = null
        try {
            extractor.selectTrack(track)
            decoder = MediaCodec.createDecoderByType(mime)
            decoder.configure(format, null, null, 0)
            decoder.start()

            val encFormat = MediaFormat.createAudioFormat(
                MediaFormat.MIMETYPE_AUDIO_AAC, format.getInteger(
                    MediaFormat.KEY_SAMPLE_RATE), format.getInteger(
                    MediaFormat.KEY_CHANNEL_COUNT))
            encFormat.setInteger(
                MediaFormat.KEY_BIT_RATE, 128 * 1024)
            encFormat.setInteger(
                MediaFormat.KEY_AAC_PROFILE,
                android.media.MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            encoder.configure(encFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            encoder.start()

            muxer = MediaMuxer(dest, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            val info = MediaCodec.BufferInfo()
            var muxerTrack = -1
            var inputDone = false
            var decDone = false
            var outputDone = false
            var pcmPtsBase = -1L

            while (!outputDone) {
                // 喂解码器
                if (!inputDone) {
                    val inIndex = decoder.dequeueInputBuffer(TIMEOUT_US)
                    if (inIndex >= 0) {
                        val buf = decoder.getInputBuffer(inIndex)!!
                        val size = extractor.readSampleData(buf, 0)
                        if (size < 0) {
                            decoder.queueInputBuffer(
                                inIndex, 0, 0, 0,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            decoder.queueInputBuffer(
                                inIndex, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                // 解码输出 → 编码器输入（PCM）
                if (!decDone) {
                    val decIndex = decoder.dequeueOutputBuffer(info, TIMEOUT_US)
                    if (decIndex >= 0) {
                        val pcm = decoder.getOutputBuffer(decIndex)!!
                        if (info.size > 0) {
                            val encIndex = encoder.dequeueInputBuffer(-1)
                            val encBuf = encoder.getInputBuffer(encIndex)!!
                            encBuf.clear()
                            chunkCopy(pcm, info, encBuf)
                            if (pcmPtsBase < 0) pcmPtsBase = info.presentationTimeUs
                            encoder.queueInputBuffer(
                                encIndex, 0, info.size,
                                info.presentationTimeUs - pcmPtsBase, 0)
                        }
                        decoder.releaseOutputBuffer(decIndex, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                            decDone = true
                        }
                    }
                }
                // 编码输出 → Muxer
                val encIndex = encoder.dequeueOutputBuffer(info, TIMEOUT_US)
                when {
                    encIndex >= 0 -> {
                        val chunk = encoder.getOutputBuffer(encIndex)!!
                        if (muxerTrack >= 0 && info.size > 0) {
                            chunk.position(info.offset)
                            chunk.limit(info.offset + info.size)
                            muxer.writeSampleData(muxerTrack, chunk, info)
                        }
                        encoder.releaseOutputBuffer(encIndex, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                            outputDone = true
                        }
                    }
                    encIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        muxerTrack = muxer.addTrack(encoder.outputFormat)
                        muxer.start()
                    }
                }
            }
            muxer.stop()
        } finally {
            try { decoder?.stop() } catch (_: Exception) {}
            try { decoder?.release() } catch (_: Exception) {}
            try { encoder?.stop() } catch (_: Exception) {}
            try { encoder?.release() } catch (_: Exception) {}
            try { muxer?.release() } catch (_: Exception) {}
            try { extractor.release() } catch (_: Exception) {}
        }
    }

    private fun chunkCopy(
        src: ByteBuffer,
        info: MediaCodec.BufferInfo,
        dst: ByteBuffer,
    ) {
        src.position(info.offset)
        src.limit(info.offset + info.size)
        dst.put(src)
    }

    // ============================== 视频转码 → MP4 ==============================

    /** 硬件转码：视频解码到 Surface → H.264 编码，音轨解码 → AAC 编码，封装 MP4 */
    fun transcodeVideoToMp4(path: String, dest: String) {
        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        var encoder: MediaCodec? = null
        var muxer: MediaMuxer? = null
        var inputSurface: android.view.Surface? = null
        try {
            extractor.setDataSource(path)
            var videoTrack = -1
            var videoFormat: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val mime = extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME)
                if (mime != null && mime.startsWith("video/")) {
                    videoTrack = i
                    videoFormat = extractor.getTrackFormat(i)
                    break
                }
            }
            if (videoTrack < 0 || videoFormat == null) {
                throw IllegalArgumentException("文件中没有视频轨")
            }
            val srcMime = videoFormat.getString(MediaFormat.KEY_MIME)!!
            val width = videoFormat.getInteger(MediaFormat.KEY_WIDTH)
            val height = videoFormat.getInteger(MediaFormat.KEY_HEIGHT)
            var rotation = 0
            if (videoFormat.containsKey("rotation-degrees")) {
                rotation = videoFormat.getInteger("rotation-degrees")
            }
            extractor.selectTrack(videoTrack)

            muxer = MediaMuxer(dest, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            if (rotation != 0) muxer.setOrientationHint(rotation)

            // ---- 视频：解码 → Surface → H.264 编码 ----
            val encFormat = MediaFormat.createVideoFormat(
                MediaFormat.MIMETYPE_VIDEO_AVC, width, height)
            val bitrate = (width * height * 4).coerceIn(2 * 1024 * 1024, 16 * 1024 * 1024)
            encFormat.setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
            encFormat.setInteger(MediaFormat.KEY_FRAME_RATE, 30)
            encFormat.setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 5)
            encFormat.setInteger(
                MediaFormat.KEY_COLOR_FORMAT,
                MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
            encoder.configure(encFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            inputSurface = encoder.createInputSurface()
            encoder.start()

            decoder = MediaCodec.createDecoderByType(srcMime)
            decoder.configure(videoFormat, inputSurface, null, 0)
            decoder.start()

            val info = MediaCodec.BufferInfo()
            var videoMuxTrack = -1
            var inputDone = false
            var decDone = false
            var outputDone = false
            while (!outputDone) {
                if (!inputDone) {
                    val inIndex = decoder.dequeueInputBuffer(TIMEOUT_US)
                    if (inIndex >= 0) {
                        val buf = decoder.getInputBuffer(inIndex)!!
                        val size = extractor.readSampleData(buf, 0)
                        if (size < 0) {
                            decoder.queueInputBuffer(
                                inIndex, 0, 0, 0,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            decoder.queueInputBuffer(
                                inIndex, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                if (!decDone) {
                    val decIndex = decoder.dequeueOutputBuffer(info, TIMEOUT_US)
                    if (decIndex >= 0) {
                        // 渲染到编码器输入 Surface
                        decoder.releaseOutputBuffer(decIndex, true)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                            decDone = true
                            encoder.signalEndOfInputStream()
                        }
                    }
                }
                val encIndex = encoder.dequeueOutputBuffer(info, TIMEOUT_US)
                when {
                    encIndex >= 0 -> {
                        val chunk = encoder.getOutputBuffer(encIndex)!!
                        if (videoMuxTrack >= 0 && info.size > 0) {
                            chunk.position(info.offset)
                            chunk.limit(info.offset + info.size)
                            muxer.writeSampleData(videoMuxTrack, chunk, info)
                        }
                        encoder.releaseOutputBuffer(encIndex, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                            outputDone = true
                        }
                    }
                    encIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        videoMuxTrack = muxer.addTrack(encoder.outputFormat)
                    }
                }
            }

            // ---- 音频：解码 → AAC 编码（逐轨依次写入，MP4 允许逐轨写入样本）----
            var audioTrack = -1
            for (i in 0 until extractor.trackCount) {
                val mime = extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME)
                if (mime != null && mime.startsWith("audio/")) {
                    audioTrack = i
                    break
                }
            }
            if (audioTrack >= 0) {
                writeTranscodedAudio(muxer, path, audioTrack)
            }
            muxer.stop()
        } finally {
            try { decoder?.stop() } catch (_: Exception) {}
            try { decoder?.release() } catch (_: Exception) {}
            try { encoder?.stop() } catch (_: Exception) {}
            try { encoder?.release() } catch (_: Exception) {}
            try { inputSurface?.release() } catch (_: Exception) {}
            try { muxer?.release() } catch (_: Exception) {}
            try { extractor.release() } catch (_: Exception) {}
        }
    }

    /** 从源文件解码音轨并 AAC 编码，写入已启动的 muxer */
    private fun writeTranscodedAudio(muxer: MediaMuxer, path: String, trackIndex: Int) {
        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        var encoder: MediaCodec? = null
        try {
            extractor.setDataSource(path)
            val format = extractor.getTrackFormat(trackIndex)
            val mime = format.getString(MediaFormat.KEY_MIME)!!
            extractor.selectTrack(trackIndex)
            decoder = MediaCodec.createDecoderByType(mime)
            decoder.configure(format, null, null, 0)
            decoder.start()

            val encFormat = MediaFormat.createAudioFormat(
                MediaFormat.MIMETYPE_AUDIO_AAC, format.getInteger(
                    MediaFormat.KEY_SAMPLE_RATE), format.getInteger(
                    MediaFormat.KEY_CHANNEL_COUNT))
            encFormat.setInteger(MediaFormat.KEY_BIT_RATE, 128 * 1024)
            encFormat.setInteger(
                MediaFormat.KEY_AAC_PROFILE,
                MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            encoder.configure(encFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            encoder.start()

            val info = MediaCodec.BufferInfo()
            var muxerTrack = -1
            var inputDone = false
            var decDone = false
            var outputDone = false
            var ptsBase = -1L
            while (!outputDone) {
                if (!inputDone) {
                    val inIndex = decoder.dequeueInputBuffer(TIMEOUT_US)
                    if (inIndex >= 0) {
                        val buf = decoder.getInputBuffer(inIndex)!!
                        val size = extractor.readSampleData(buf, 0)
                        if (size < 0) {
                            decoder.queueInputBuffer(
                                inIndex, 0, 0, 0,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            decoder.queueInputBuffer(
                                inIndex, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                if (!decDone) {
                    val decIndex = decoder.dequeueOutputBuffer(info, TIMEOUT_US)
                    if (decIndex >= 0) {
                        val pcm = decoder.getOutputBuffer(decIndex)!!
                        if (info.size > 0) {
                            val encIndex = encoder.dequeueInputBuffer(-1)
                            val encBuf = encoder.getInputBuffer(encIndex)!!
                            encBuf.clear()
                            chunkCopy(pcm, info, encBuf)
                            if (ptsBase < 0) ptsBase = info.presentationTimeUs
                            encoder.queueInputBuffer(
                                encIndex, 0, info.size,
                                info.presentationTimeUs - ptsBase, 0)
                        }
                        decoder.releaseOutputBuffer(decIndex, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                            decDone = true
                        }
                    }
                }
                val encIndex = encoder.dequeueOutputBuffer(info, TIMEOUT_US)
                when {
                    encIndex >= 0 -> {
                        val chunk = encoder.getOutputBuffer(encIndex)!!
                        if (muxerTrack >= 0 && info.size > 0) {
                            chunk.position(info.offset)
                            chunk.limit(info.offset + info.size)
                            muxer.writeSampleData(muxerTrack, chunk, info)
                        }
                        encoder.releaseOutputBuffer(encIndex, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                            outputDone = true
                        }
                    }
                    encIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        muxerTrack = muxer.addTrack(encoder.outputFormat)
                    }
                }
            }
        } finally {
            try { decoder?.stop() } catch (_: Exception) {}
            try { decoder?.release() } catch (_: Exception) {}
            try { encoder?.stop() } catch (_: Exception) {}
            try { encoder?.release() } catch (_: Exception) {}
            try { extractor.release() } catch (_: Exception) {}
        }
    }
}
