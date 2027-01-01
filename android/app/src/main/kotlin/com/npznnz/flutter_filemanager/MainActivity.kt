package com.npznnz.flutter_filemanager

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.pdf.PdfRenderer
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.net.Uri
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 媒体无损转换：MediaExtractor 解封装 + MediaMuxer 重封装（视频→MP4 / 提取音轨→M4A）
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "flutter_filemanager/media")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "convertMedia" -> {
                        val path = call.argument<String>("path") ?: ""
                        val dest = call.argument<String>("dest") ?: ""
                        val target = call.argument<String>("target") ?: "mp4"
                        Thread {
                            try {
                                if (isFlvFile(path)) {
                                    when (target) {
                                        "mp4" -> remuxFlv(path, dest)
                                        "m4a" -> remuxFlv(path, dest, audioOnly = true)
                                        "wav" -> MediaTranscoder.extractWav(path, dest)
                                        else -> throw IllegalArgumentException(
                                            "该目标格式在此设备不支持")
                                    }
                                } else {
                                    when (target) {
                                        "mp4" -> try {
                                            remuxWithExtractor(path, dest, "mp4")
                                        } catch (e: Exception) {
                                            // 编码不兼容时转码 H.264+AAC；纯音频源封装为 MP4
                                            try {
                                                MediaTranscoder.transcodeVideoToMp4(path, dest)
                                            } catch (_: Exception) {
                                                MediaTranscoder.transcodeAudioToM4a(path, dest)
                                            }
                                        }
                                        "m4a" -> try {
                                            remuxWithExtractor(path, dest, "m4a")
                                        } catch (e: Exception) {
                                            MediaTranscoder.transcodeAudioToM4a(path, dest)
                                        }
                                        "wav" -> MediaTranscoder.extractWav(path, dest)
                                        else -> throw IllegalArgumentException(
                                            "该目标格式在此设备不支持")
                                    }
                                }
                                runOnUiThread { result.success(dest) }
                            } catch (e: Exception) {
                                val f = File(dest)
                                if (f.exists()) f.delete()
                                runOnUiThread {
                                    result.error("convert", e.message ?: "转换失败", null)
                                }
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
        // 存储权限：查询并跳转"所有文件访问"系统设置页
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "flutter_filemanager/storage")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasAllFilesAccess" ->
                        result.success(Environment.isExternalStorageManager())
                    "requestAllFilesAccess" -> {
                        try {
                            val intent = Intent(
                                Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                                Uri.parse("package:$packageName"))
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            try {
                                startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
                                result.success(true)
                            } catch (_: Exception) {
                                result.success(false)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        // 视频封面抽帧：MediaMetadataRetriever 取首帧，PNG 字节回传 Dart
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "flutter_filemanager/thumbs")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "videoThumb" -> {
                        val path = call.argument<String>("path") ?: ""
                        val maxWidth = call.argument<Int>("maxWidth") ?: 512
                        Thread {
                            var retriever: MediaMetadataRetriever? = null
                            try {
                                retriever = MediaMetadataRetriever()
                                retriever.setDataSource(path)
                                var bitmap = retriever.getFrameAtTime(
                                    0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                                if (bitmap == null) {
                                    runOnUiThread { result.success(null) }
                                    return@Thread
                                }
                                // 缩略图只需小尺寸：缩到 maxWidth 再编码，避免全帧 PNG 传输与解码
                                if (bitmap.width > maxWidth) {
                                    val h = (bitmap.height.toLong() * maxWidth / bitmap.width).toInt()
                                        .coerceAtLeast(1)
                                    bitmap = Bitmap.createScaledBitmap(bitmap, maxWidth, h, true)
                                }
                                val stream = ByteArrayOutputStream()
                                bitmap.compress(Bitmap.CompressFormat.PNG, 85, stream)
                                val bytes = stream.toByteArray()
                                runOnUiThread { result.success(bytes) }
                            } catch (_: Exception) {
                                runOnUiThread { result.success(null) }
                            } finally {
                                retriever?.release()
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
        // PDF 页面渲染：PdfRenderer 渲染单页为 PNG 字节回传 Dart
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "flutter_filemanager/pdf")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pageCount" -> {
                        val path = call.argument<String>("path") ?: ""
                        Thread {
                            try {
                                val pfd = ParcelFileDescriptor.open(
                                    File(path), ParcelFileDescriptor.MODE_READ_ONLY)
                                val renderer = PdfRenderer(pfd)
                                val count = renderer.pageCount
                                renderer.close()
                                pfd.close()
                                runOnUiThread { result.success(count) }
                            } catch (_: Exception) {
                                runOnUiThread { result.success(null) }
                            }
                        }.start()
                    }
                    "renderPage" -> {
                        val path = call.argument<String>("path") ?: ""
                        val pageIndex = call.argument<Int>("page") ?: 0
                        val maxWidth = call.argument<Int>("width") ?: 1200
                        Thread {
                            var pfd: ParcelFileDescriptor? = null
                            var renderer: PdfRenderer? = null
                            try {
                                pfd = ParcelFileDescriptor.open(
                                    File(path), ParcelFileDescriptor.MODE_READ_ONLY)
                                renderer = PdfRenderer(pfd)
                                if (pageIndex < 0 || pageIndex >= renderer.pageCount) {
                                    runOnUiThread { result.success(null) }
                                    return@Thread
                                }
                                val page = renderer.openPage(pageIndex)
                                try {
                                    val width = if (maxWidth > 0) maxWidth else page.width * 2
                                    val height = (page.height.toDouble() * width / page.width)
                                        .toInt().coerceAtLeast(1)
                                    val bitmap = Bitmap.createBitmap(
                                        width, height, Bitmap.Config.ARGB_8888)
                                    bitmap.eraseColor(android.graphics.Color.WHITE)
                                    page.render(bitmap, null, null,
                                        PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                    val stream = ByteArrayOutputStream()
                                    bitmap.compress(Bitmap.CompressFormat.PNG, 90, stream)
                                    val bytes = stream.toByteArray()
                                    runOnUiThread { result.success(bytes) }
                                } finally {
                                    page.close()
                                }
                            } catch (_: Exception) {
                                runOnUiThread { result.success(null) }
                            } finally {
                                try { renderer?.close() } catch (_: Exception) {}
                                try { pfd?.close() } catch (_: Exception) {}
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
        // 图片解码：BitmapFactory 解码 HEIC / HEIF / AVIF 等系统支持格式，PNG 字节回传 Dart
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "flutter_filemanager/images")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "decodeImage" -> {
                        val path = call.argument<String>("path") ?: ""
                        val maxWidth = call.argument<Int>("maxWidth") ?: 0
                        Thread {
                            try {
                                val bounds = BitmapFactory.Options()
                                bounds.inJustDecodeBounds = true
                                BitmapFactory.decodeFile(path, bounds)
                                val opts = BitmapFactory.Options()
                                if (maxWidth > 0 && bounds.outWidth > maxWidth) {
                                    var sample = 1
                                    while (bounds.outWidth / sample > maxWidth * 2) {
                                        sample *= 2
                                    }
                                    opts.inSampleSize = sample
                                }
                                var bitmap = BitmapFactory.decodeFile(path, opts)
                                if (bitmap == null) {
                                    runOnUiThread { result.success(null) }
                                    return@Thread
                                }
                                if (maxWidth > 0 && bitmap.width > maxWidth) {
                                    val h = (bitmap.height * maxWidth / bitmap.width)
                                        .coerceAtLeast(1)
                                    bitmap = Bitmap.createScaledBitmap(bitmap, maxWidth, h, true)
                                }
                                val stream = ByteArrayOutputStream()
                                bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream)
                                val bytes = stream.toByteArray()
                                runOnUiThread { result.success(bytes) }
                            } catch (_: Exception) {
                                runOnUiThread { result.success(null) }
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun isFlvFile(path: String): Boolean {
        return try {
            val f = RandomAccessFile(path, "r")
            val header = ByteArray(3)
            f.readFully(header)
            f.close()
            header[0] == 'F'.code.toByte() &&
                header[1] == 'L'.code.toByte() &&
                header[2] == 'V'.code.toByte()
        } catch (_: Exception) {
            false
        }
    }

    /** 通用容器重封装：MediaExtractor 解封装 + MediaMuxer 重封装（MP4/MKV/WebM/TS 等） */
    private fun remuxWithExtractor(path: String, dest: String, target: String) {
        var extractor: MediaExtractor? = null
        var muxer: MediaMuxer? = null
        var pfd: ParcelFileDescriptor? = null
        try {
            pfd = ParcelFileDescriptor.open(
                File(path), ParcelFileDescriptor.MODE_READ_ONLY)
            extractor = MediaExtractor()
            extractor.setDataSource(pfd.fileDescriptor)
            muxer = MediaMuxer(
                dest, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            val trackMap = ArrayList<Pair<Int, Int>>()
            var rotation = 0
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME)
                    ?: continue
                val isVideo = mime.startsWith("video/")
                val isAudio = mime.startsWith("audio/")
                if (!isVideo && !isAudio) continue
                if (target == "m4a" && !isAudio) continue
                if (isAudio && target == "m4a" &&
                    mime != MediaFormat.MIMETYPE_AUDIO_AAC) {
                    throw IllegalArgumentException(
                        "音轨编码不是 AAC，无法无损封装为 M4A")
                }
                if (isVideo && format.containsKey("rotation-degrees")) {
                    rotation = format.getInteger("rotation-degrees")
                }
                extractor.selectTrack(i)
                trackMap.add(Pair(i, muxer.addTrack(format)))
            }
            if (trackMap.isEmpty()) {
                throw IllegalArgumentException("文件中没有可封装的媒体轨道")
            }
            if (rotation != 0) muxer.setOrientationHint(rotation)
            val buf = ByteBuffer.allocateDirect(1 shl 21)
            val info = MediaCodec.BufferInfo()
            muxer.start()
            for ((src, dst) in trackMap) {
                extractor.selectTrack(src)
                extractor.seekTo(0, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
                while (true) {
                    info.offset = 0
                    info.size = extractor.readSampleData(buf, 0)
                    if (info.size < 0) break
                    info.presentationTimeUs = extractor.sampleTime
                    info.flags =
                        if (extractor.sampleFlags and
                            MediaExtractor.SAMPLE_FLAG_SYNC != 0) {
                            MediaCodec.BUFFER_FLAG_KEY_FRAME
                        } else {
                            0
                        }
                    muxer.writeSampleData(dst, buf, info)
                    extractor.advance()
                }
            }
            muxer.stop()
        } finally {
            try { extractor?.release() } catch (_: Exception) {}
            try { muxer?.release() } catch (_: Exception) {}
            try { pfd?.close() } catch (_: Exception) {}
        }
    }

    private fun u24(b: ByteArray, off: Int): Int =
        ((b[off].toInt() and 0xFF) shl 16) or
            ((b[off + 1].toInt() and 0xFF) shl 8) or
            (b[off + 2].toInt() and 0xFF)

    private fun readFully(input: java.io.InputStream, buf: ByteArray): Boolean {
        var off = 0
        while (off < buf.size) {
            val n = input.read(buf, off, buf.size - off)
            if (n < 0) return false
            off += n
        }
        return true
    }

    /**
     * FLV → MP4 无损重封装：Android 系统 MediaExtractor 不支持 FLV 容器，
     * 这里自行解析 FLV tag。H.264 的 AVCC 裸流与 AAC 的 ASC 配置
     * 与 MP4 封装所需格式一致，可直接写入 MediaMuxer。
     */
    private fun remuxFlv(path: String, dest: String, audioOnly: Boolean = false) {
        val input = java.io.BufferedInputStream(
            java.io.FileInputStream(path), 1 shl 16)
        var muxer: MediaMuxer? = null
        try {
            val header = ByteArray(9)
            if (!readFully(input, header) || !isFlvFile(path)) {
                throw IllegalArgumentException("不是有效的 FLV 文件")
            }
            val dataOffset = ((header[5].toInt() and 0xFF) shl 24) or
                ((header[6].toInt() and 0xFF) shl 16) or
                ((header[7].toInt() and 0xFF) shl 8) or
                (header[8].toInt() and 0xFF)
            var toSkip = dataOffset - 9L
            while (toSkip > 0) {
                val skipped = input.skip(toSkip)
                if (skipped <= 0) break
                toSkip -= skipped
            }

            val tagHeader = ByteArray(11)
            var videoTrack = -1
            var audioTrack = -1
            var videoCsd: ByteArray? = null
            var audioCsd: ByteArray? = null
            var videoWidth = 1920
            var videoHeight = 1080
            var started = false

            // 第一遍：收集编码配置（H.264 SPS/PPS、AAC ASC），创建轨道
            val pass1 = java.io.BufferedInputStream(
                java.io.FileInputStream(path), 1 shl 16)
            try {
                val h1 = ByteArray(9)
                if (readFully(pass1, h1)) {
                    var skip = dataOffset - 9L
                    while (skip > 0) {
                        val s = pass1.skip(skip)
                        if (s <= 0) break
                        skip -= s
                    }
                    while (readFully(pass1, ByteArray(4))) {
                        if (!readFully(pass1, tagHeader)) break
                        val type = tagHeader[0].toInt() and 0xFF
                        val size = u24(tagHeader, 1)
                        if (size <= 0) break
                        val payload = ByteArray(size)
                        if (!readFully(pass1, payload)) break
                        if (type == 9 && payload.isNotEmpty()) {
                            val codec = payload[0].toInt() and 0x0F
                            val packetType = if (payload.size > 1)
                                payload[1].toInt() and 0xFF else -1
                            if (codec == 7 && packetType == 0 && payload.size > 5) {
                                videoCsd = payload.copyOfRange(5, payload.size)
                            }
                        } else if (type == 8 && payload.size > 1) {
                            val soundFormat = (payload[0].toInt() shr 4) and 0x0F
                            val aacPacketType = payload[1].toInt() and 0xFF
                            if (soundFormat == 10 && aacPacketType == 0 &&
                                payload.size > 2) {
                                audioCsd = payload.copyOfRange(2, payload.size)
                            }
                        }
                    }
                }
            } finally {
                try { pass1.close() } catch (_: Exception) {}
            }
            if (videoCsd == null && audioCsd == null) {
                throw IllegalArgumentException(
                    "FLV 中未找到 H.264 / AAC 编码配置，仅支持 H.264+AAC 的 FLV")
            }
            if (audioOnly && audioCsd == null) {
                throw IllegalArgumentException("FLV 中没有 AAC 音轨")
            }
            muxer = MediaMuxer(
                dest, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            if (videoCsd != null && !audioOnly) {
                val format = MediaFormat.createVideoFormat(
                    MediaFormat.MIMETYPE_VIDEO_AVC, videoWidth, videoHeight)
                format.setByteBuffer(
                    "csd-0", ByteBuffer.wrap(videoCsd))
                videoTrack = muxer.addTrack(format)
            }
            if (audioCsd != null) {
                val format = MediaFormat.createAudioFormat(
                    MediaFormat.MIMETYPE_AUDIO_AAC, 44100, 2)
                format.setByteBuffer(
                    "csd-0", ByteBuffer.wrap(audioCsd))
                audioTrack = muxer.addTrack(format)
            }
            muxer.start()
            started = true

            // 第二遍：逐 tag 写入样本
            val info = MediaCodec.BufferInfo()
            while (readFully(input, ByteArray(4))) {
                if (!readFully(input, tagHeader)) break
                val type = tagHeader[0].toInt() and 0xFF
                val size = u24(tagHeader, 1)
                if (size <= 0) break
                val tsMs = ((tagHeader[7].toInt() and 0xFF) shl 24) or
                    ((tagHeader[4].toInt() and 0xFF) shl 16) or
                    ((tagHeader[5].toInt() and 0xFF) shl 8) or
                    (tagHeader[6].toInt() and 0xFF)
                val payload = ByteArray(size)
                if (!readFully(input, payload)) break
                when (type) {
                    9 -> {
                        if (audioOnly) continue
                        if (payload.isEmpty() || videoTrack < 0) continue
                        val frameType = (payload[0].toInt() shr 4) and 0x0F
                        val codec = payload[0].toInt() and 0x0F
                        if (codec != 7 || payload.size <= 5) continue
                        val packetType = payload[1].toInt() and 0xFF
                        if (packetType != 1) continue
                        val data = payload.copyOfRange(5, payload.size)
                        info.offset = 0
                        info.size = data.size
                        info.presentationTimeUs = tsMs * 1000L
                        info.flags =
                            if (frameType == 1) {
                                MediaCodec.BUFFER_FLAG_KEY_FRAME
                            } else {
                                0
                            }
                        muxer.writeSampleData(
                            videoTrack, ByteBuffer.wrap(data), info)
                    }
                    8 -> {
                        if (payload.size <= 2 || audioTrack < 0) continue
                        val soundFormat = (payload[0].toInt() shr 4) and 0x0F
                        val aacPacketType = payload[1].toInt() and 0xFF
                        if (soundFormat != 10 || aacPacketType != 1) continue
                        val data = payload.copyOfRange(2, payload.size)
                        info.offset = 0
                        info.size = data.size
                        info.presentationTimeUs = tsMs * 1000L
                        info.flags = 0
                        muxer.writeSampleData(
                            audioTrack, ByteBuffer.wrap(data), info)
                    }
                }
            }
            muxer.stop()
        } catch (e: Exception) {
            if (muxer != null) {
                try { muxer.release() } catch (_: Exception) {}
                muxer = null
            }
            throw e
        } finally {
            try { input.close() } catch (_: Exception) {}
            if (muxer != null) {
                try { muxer.release() } catch (_: Exception) {}
            }
        }
    }
}
