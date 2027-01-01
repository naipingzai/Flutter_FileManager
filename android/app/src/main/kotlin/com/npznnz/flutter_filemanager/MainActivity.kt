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
}
