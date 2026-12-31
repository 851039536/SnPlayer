package com.snplayer.sn_player

import android.Manifest
import android.app.Activity
import android.app.PictureInPictureParams
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.util.Rational
import com.snplayer.sn_player.crypto.NativeCryptoController
import com.snplayer.sn_player.picker.PickedDocumentResolver
import com.snplayer.sn_player.video.VideoMetadataException
import com.snplayer.sn_player.video.VideoMetadataExtractor
import com.snplayer.sn_player.video.VideoEncoderCapabilityProbe
import com.snplayer.sn_player.video.VideoToolProbe
import com.snplayer.sn_player.video.VideoTrackFormatExtractor
import com.snplayer.sn_player.video.VideoToolForegroundService
import com.snplayer.sn_player.video.VideoTransformController
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.Result
import java.io.File
import java.io.RandomAccessFile
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.snplayer.sn_player/file"
    private val REQUEST_OPEN_FOLDER = 1001
    private val REQUEST_NOTIFICATION_PERMISSION = 1002
    private val mainHandler = Handler(Looper.getMainLooper())
    private val metadataExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private var pendingFolderResult: Result? = null
    private var methodChannel: MethodChannel? = null
    private var videoTransformController: VideoTransformController? = null
    private var cryptoController: NativeCryptoController? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel = channel
        val transformController = VideoTransformController(this, channel)
        videoTransformController = transformController
        val nativeCryptoController = NativeCryptoController(channel)
        cryptoController = nativeCryptoController
        channel.setMethodCallHandler { call, result ->
            if (call.method == "cryptoProbe") {
                result.success(nativeCryptoController.isSupported())
            } else if (call.method == "cryptoProcessFile") {
                val args = call.arguments as? Map<String, Any?>
                if (args == null) {
                    result.error("INVALID_ARGS", "arguments required", null)
                } else {
                    nativeCryptoController.processFile(args, result)
                }
            } else if (call.method == "cryptoCancelFile") {
                val args = call.arguments as? Map<String, Any?>
                if (args == null) {
                    result.error("INVALID_ARGS", "arguments required", null)
                } else {
                    nativeCryptoController.cancelFile(args, result)
                }
            } else if (call.method == "cryptoReadRange") {
                val args = call.arguments as? Map<String, Any?>
                if (args == null) {
                    result.error("INVALID_ARGS", "arguments required", null)
                } else {
                    nativeCryptoController.readRange(args, result)
                }
            } else if (call.method == "openFolder") {
                val path = call.argument<String>("path")
                if (path == null) {
                    result.error("NO_PATH", "path is null", null)
                    return@setMethodCallHandler
                }
                openFolder(path, result)
            } else if (call.method == "getVideoMetadata") {
                val path = call.argument<String>("path")
                if (path == null) {
                    result.error("NO_PATH", "path is null", null)
                    return@setMethodCallHandler
                }
                handleVideoMetadata(path, result)
            } else if (call.method == "writeFileRange") {
                val path = call.argument<String>("path")
                val offset = call.argument<Number>("offset")?.toLong()
                val bytes = call.argument<ByteArray>("bytes")
                if (path == null || offset == null || bytes == null) {
                    result.error("INVALID_ARGS", "path/offset/bytes required", null)
                    return@setMethodCallHandler
                }
                try {
                    RandomAccessFile(path, "rw").use { raf ->
                        if (offset < 0 || offset + bytes.size > raf.length()) {
                            throw IllegalArgumentException("write range outside file")
                        }
                        raf.seek(offset)
                        raf.write(bytes)
                        raf.fd.sync()
                    }
                    result.success(null)
                } catch (e: Exception) {
                    result.error("WRITE_FAILED", e.message, null)
                }
            } else if (call.method == "enterPip") {
                val width = call.argument<Number>("width")?.toInt() ?: 16
                val height = call.argument<Number>("height")?.toInt() ?: 9
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                try {
                    val params = PictureInPictureParams.Builder()
                        .setAspectRatio(Rational(maxOf(width, 1), maxOf(height, 1)))
                        .build()
                    result.success(enterPictureInPictureMode(params))
                } catch (e: Exception) {
                    result.error("PIP_FAILED", e.message, null)
                }
            } else if (call.method == "startVideoTransform") {
                val args = call.arguments as? Map<String, Any?>
                if (args == null) {
                    result.error("INVALID_ARGS", "arguments required", null)
                    return@setMethodCallHandler
                }
                transformController.start(args, result)
            } else if (call.method == "cancelVideoTransform") {
                val taskId = call.argument<String>("taskId")
                if (taskId == null) {
                    result.error("INVALID_ARGS", "taskId required", null)
                    return@setMethodCallHandler
                }
                transformController.cancel(taskId, result)
            } else if (call.method == "getVideoToolProbe") {
                val path = call.argument<String>("path")
                if (path == null) {
                    result.error("NO_PATH", "path is null", null)
                    return@setMethodCallHandler
                }
                handleVideoToolProbe(path, result)
            } else if (call.method == "getVideoCompressionCapabilities") {
                handleVideoCompressionCapabilities(result)
            } else if (call.method == "setVideoToolTaskActive") {
                val active = call.argument<Boolean>("active") == true
                setVideoToolTaskActive(active)
                result.success(null)
            } else if (call.method == "updateVideoToolTaskNotification") {
                val text = call.argument<String>("text")
                val progressPercent = call.argument<Number>("progressPercent")?.toInt()
                VideoToolForegroundService.updateTaskNotification(text, progressPercent)
                result.success(null)
            } else if (call.method == "snapVideoKeyFrames") {
                val path = call.argument<String>("path")
                val timesMs = call.argument<List<Number>>("timesMs")
                if (path == null || timesMs == null) {
                    result.error("INVALID_ARGS", "path/timesMs required", null)
                    return@setMethodCallHandler
                }
                handleSnapVideoKeyFrames(path, timesMs, result)
            } else if (call.method == "resolvePickedDocumentPath") {
                val uri = call.argument<String>("uri")
                if (uri == null) {
                    result.error("INVALID_ARGS", "uri required", null)
                    return@setMethodCallHandler
                }
                result.success(
                    PickedDocumentResolver.resolveToFilePath(applicationContext, uri)
                )
            } else if (call.method == "deletePickedSource") {
                val uri = call.argument<String>("uri")
                val path = call.argument<String>("path")
                if (uri == null) {
                    result.error("INVALID_ARGS", "uri required", null)
                    return@setMethodCallHandler
                }
                result.success(
                    PickedDocumentResolver.deletePickedSource(
                        applicationContext,
                        uri,
                        path,
                    )
                )
            } else {
                result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        mainHandler.removeCallbacksAndMessages(null)
        metadataExecutor.shutdownNow()
        videoTransformController?.release()
        videoTransformController = null
        cryptoController?.release()
        cryptoController = null
        stopVideoToolKeepAlive()
        super.onDestroy()
    }

    /** 视频工具任务保活：任务执行期间启动前台服务并持有 CPU 唤醒锁，结束时停止 */
    private fun setVideoToolTaskActive(active: Boolean) {
        try {
            val intent = Intent(this, VideoToolForegroundService::class.java)
            if (active) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    startForegroundService(intent)
                } else {
                    startService(intent)
                }
                ensureNotificationPermission()
            } else {
                stopService(intent)
            }
        } catch (_: Exception) {
            // 保活服务启动/停止失败不影响任务本身
        }
    }

    /** Android 13+ 前台服务通知需要 POST_NOTIFICATIONS 权限，任务开始时前台请求一次 */
    private fun ensureNotificationPermission() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            return
        }
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        try {
            requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQUEST_NOTIFICATION_PERMISSION
            )
        } catch (_: Exception) {
            // 请求失败时任务仍继续，仅通知不可见
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_NOTIFICATION_PERMISSION &&
            grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        ) {
            VideoToolForegroundService.refreshNotification(this)
        }
    }

    private fun stopVideoToolKeepAlive() {
        try {
            stopService(Intent(this, VideoToolForegroundService::class.java))
        } catch (_: Exception) {
            // 忽略清理异常
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        methodChannel?.invokeMethod("pipModeChanged", isInPictureInPictureMode)
    }

    // ----------------------------------------------------------------
    // 打开文件夹
    // ----------------------------------------------------------------

    /**
     * 尝试打开文件夹的三种策略：
     * 1. file:// URI (Android 6 兼容)
     * 2. SAF content URI (Android 7-9)
     * 3. ACTION_OPEN_DOCUMENT_TREE + EXTRA_INITIAL_URI (Android 10+)
     */
    private fun openFolder(path: String, result: Result) {
        val folder = File(path)
        if (!folder.exists() || !folder.isDirectory) {
            result.error("FOLDER_NOT_FOUND", "folder not found: $path", null)
            return
        }

        // 策略 1: 先尝试 file:// URI (Android 6 及部分 ROM 仍兼容)
        try {
            val fileUri = Uri.fromFile(folder)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(fileUri, "resource/folder")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            if (packageManager.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY) != null) {
                startActivity(Intent.createChooser(intent, "打开文件夹"))
                result.success(true)
                return
            }
        } catch (_: Exception) {
            // file:// 不可用，继续下一个策略
        }

        // 策略 2: 尝试 SAF content URI
        try {
            val safUri = buildFolderContentUri(path)
            if (safUri != null) {
                val intent = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(safUri, DocumentsContract.Document.MIME_TYPE_DIR)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    addFlags(Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
                }
                if (packageManager.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY) != null) {
                    startActivity(Intent.createChooser(intent, "打开文件夹"))
                    result.success(true)
                    return
                }
            }
        } catch (_: SecurityException) {
            // SAF URI 无权限，进入策略 3
        } catch (_: Exception) {
            // 其他错误，进入策略 3
        }

        // 策略 3: ACTION_OPEN_DOCUMENT_TREE + EXTRA_INITIAL_URI (最终兜底)
        // 弹出系统文件选择器，预选目标文件夹，用户点"允许"即可
        val initialUri = buildFolderContentUri(path)
        if (initialUri != null) {
            pendingFolderResult = result
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                addFlags(Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    putExtra(DocumentsContract.EXTRA_INITIAL_URI, initialUri)
                }
            }
            startActivityForResult(intent, REQUEST_OPEN_FOLDER)
        } else {
            result.error("OPEN_FOLDER_FAILED", "cannot build SAF URI for: $path", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_OPEN_FOLDER) { return }

        val result = pendingFolderResult ?: return
        pendingFolderResult = null

        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            result.error("OPEN_FOLDER_FAILED", "user cancelled or permission denied", null)
            return
        }

        // 拿到了 tree URI 权限，通过其打开文件管理器
        try {
            val treeUri = data.data!!
            // 持久化权限，下次打开无需再授权
            contentResolver.takePersistableUriPermission(
                treeUri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            )

            val viewIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(treeUri, DocumentsContract.Document.MIME_TYPE_DIR)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            if (packageManager.resolveActivity(viewIntent, PackageManager.MATCH_DEFAULT_ONLY) != null) {
                startActivity(Intent.createChooser(viewIntent, "打开文件夹"))
                result.success(true)
            } else {
                // 无文件管理器能响应，但仍然成功了（权限已获得）
                result.success(true)
            }
        } catch (e: Exception) {
            result.error("OPEN_FOLDER_FAILED", e.message, null)
        }
    }

    /**
     * 将文件系统绝对路径转换为 SAF 内容 URI。
     *
     * /storage/emulated/0/Download/MewTool  →  content://...tree/primary:Download/MewTool
     */
    private fun buildFolderContentUri(absPath: String): Uri? {
        val externalStorage = Environment.getExternalStorageDirectory().absolutePath
        if (!absPath.startsWith(externalStorage)) { return null }

        val relativePath = absPath
            .removePrefix(externalStorage)
            .trimStart('/')

        return DocumentsContract.buildTreeDocumentUri(
            "com.android.externalstorage.documents",
            "primary:$relativePath"
        )
    }

    // ----------------------------------------------------------------
    // 视频元信息（时长 / 分辨率 / 轨道）—— 后台线程提取，主线程回传
    // ----------------------------------------------------------------

    /**
     * getVideoMetadata：在单线程 executor 读取时长与归一宽高，主线程回调。
     * 失败码保持原契约：FILE_NOT_FOUND / METADATA_FAILED。
     */
    private fun handleVideoMetadata(path: String, result: Result) {
        dispatchMetadataTask("METADATA_FAILED", result) {
            VideoMetadataExtractor.extract(path).toMetadataMap()
        }
    }

    /**
     * getVideoToolProbe：在单线程 executor 读取轨道/尺寸/时长，主线程回调。
     * 失败码保持原契约：FILE_NOT_FOUND / PROBE_FAILED。
     */
    private fun handleVideoToolProbe(path: String, result: Result) {
        dispatchMetadataTask("PROBE_FAILED", result) {
            VideoToolProbe.probe(path)
        }
    }

    /**
     * getVideoCompressionCapabilities：在元信息 executor 探测 HEVC 硬件编解码能力，
     * 避免编解码器枚举阻塞主线程；查询异常时以不支持处理，H.264 路径不受影响。
     */
    private fun handleVideoCompressionCapabilities(result: Result) {
        dispatchMetadataTask("CAPABILITY_FAILED", result) {
            mapOf(
                "hevcHardwareSupported" to
                    VideoEncoderCapabilityProbe.supportsHardwareHevc()
            )
        }
    }

    /**
     * snapVideoKeyFrames：返回每个时间点不晚于它的最近关键帧时间（毫秒，-1 表示未探测到）。
     */
    private fun handleSnapVideoKeyFrames(
        path: String,
        timesMs: List<Number>,
        result: Result
    ) {
        dispatchMetadataTask("SNAP_FAILED", result) {
            val snapped = VideoTrackFormatExtractor.snapToPreviousSync(
                path,
                timesMs.map { it.toLong() }
            )
            mapOf("snappedMs" to snapped)
        }
    }

    /**
     * 两个元信息方法共用同一单线程 executor，避免主线程做阻塞式
     * MediaMetadataRetriever 解析；结果统一 post 回主线程再回调 Flutter Result。
     * 文件缺失沿用 FILE_NOT_FOUND，其余失败映射回调用方原错误码。
     */
    private fun dispatchMetadataTask(
        failureCode: String,
        result: Result,
        task: () -> Map<String, Any?>
    ) {
        try {
            metadataExecutor.execute {
                var payload: Map<String, Any?>? = null
                var errorCode: String? = null
                var errorMessage: String? = null
                try {
                    payload = task()
                } catch (e: VideoMetadataException) {
                    errorCode = if (e.code == VideoMetadataExtractor.FILE_NOT_FOUND) {
                        e.code
                    } else {
                        failureCode
                    }
                    errorMessage = e.message
                } catch (e: Exception) {
                    errorCode = failureCode
                    errorMessage = e.message
                }
                val replyPayload = payload
                val replyErrorCode = errorCode
                val replyErrorMessage = errorMessage
                mainHandler.post {
                    if (isDestroyed) {
                        return@post
                    }
                    if (replyErrorCode != null) {
                        result.error(replyErrorCode, replyErrorMessage, null)
                    } else {
                        result.success(replyPayload)
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            result.error(failureCode, "metadata executor is shut down", null)
        }
    }
}
