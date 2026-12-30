package com.snplayer.sn_player.video

import android.content.Context
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import androidx.media3.common.util.UnstableApi
import androidx.media3.transformer.Composition
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 视频转换单任务控制器：
 * - 拖拽/合并快速模式（request.fastMode）走 [VideoStreamCopy] 原生流拷贝（MediaExtractor+MediaMuxer），
 *   不兼容直接失败（FAST_UNSUPPORTED），绝不回退重编码
 * - 精确模式与压缩走 Media3 Transformer（[VideoTransformComposer]）
 * 全部任务状态运行在专用 HandlerThread（application Looper），主线程只接收 Flutter 调用与回发事件；
 * 流拷贝在独立工作线程执行（支持即时取消），完成/失败经 handler 归位。
 */
@UnstableApi
class VideoTransformController(
    private val context: Context,
    private val channel: MethodChannel
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var transformThread: HandlerThread? = null
    private var transformHandler: Handler? = null

    // 以下状态只在 transformHandler 线程读写（activeTaskId 额外供流拷贝线程读取进度守卫）
    @Volatile
    private var activeTaskId: String? = null
    private var activeOutputPath: String? = null
    private var activeTransformer: Transformer? = null
    private var cancelRequested = false
    private val progressHolder = ProgressHolder()
    private val copyCancel = AtomicBoolean(false)
    private var copyExecutor: ExecutorService? = null

    private val progressRunnable = object : Runnable {
        override fun run() {
            val taskId = activeTaskId ?: return
            val transformer = activeTransformer ?: return
            if (cancelRequested) {
                return
            }
            val holder = progressHolder
            val state = transformer.getProgress(holder)
            if (state == Transformer.PROGRESS_STATE_AVAILABLE) {
                val fraction = (holder.progress / 100.0).coerceIn(0.0, 1.0)
                invokeOnMain(
                    "videoTransformProgress",
                    mapOf("taskId" to taskId, "progress" to fraction)
                )
            }
            transformHandler?.postDelayed(this, PROGRESS_POLL_MS)
        }
    }

    fun start(args: Map<String, Any?>, result: MethodChannel.Result) {
        val handler = ensureHandler()
        handler.post {
            if (activeTaskId != null) {
                replyErrorOnMain(result, "BUSY", "已有视频处理任务正在进行中")
                return@post
            }
            val request = VideoTransformRequest.parse(args)
            if (request == null) {
                replyErrorOnMain(result, "INVALID_ARGS", "视频处理参数无效或源文件缺失")
                return@post
            }
            val outputFile = File(request.outputPath)
            if (outputFile.exists()) {
                replyErrorOnMain(result, "OUTPUT_EXISTS", "输出文件已存在")
                return@post
            }
            try {
                outputFile.parentFile?.mkdirs()
                if (request.fastMode) {
                    startStreamCopy(handler, request, result)
                    return@post
                }
                val transformer = VideoTransformComposer.buildTransformer(
                    context,
                    handler.looper,
                    request,
                    object : Transformer.Listener {
                        override fun onCompleted(
                            composition: Composition,
                            exportResult: ExportResult
                        ) {
                            val taskId = activeTaskId ?: return
                            val outputPath = activeOutputPath ?: return
                            finishTask()
                            invokeOnMain(
                                "videoTransformCompleted",
                                diagnosticsPayload(
                                    mapOf("taskId" to taskId, "outputPath" to outputPath),
                                    exportResult
                                )
                            )
                        }

                        override fun onError(
                            composition: Composition,
                            exportResult: ExportResult,
                            exportException: ExportException
                        ) {
                            val taskId = activeTaskId ?: return
                            cleanupActive()
                            invokeOnMain(
                                "videoTransformFailed",
                                diagnosticsPayload(
                                    mapOf(
                                        "taskId" to taskId,
                                        "errorCode" to mapExportError(exportException.errorCode),
                                        "message" to exportException.errorCodeName
                                    ),
                                    exportResult
                                )
                            )
                        }
                    }
                )
                activeTaskId = request.taskId
                activeOutputPath = request.outputPath
                activeTransformer = transformer
                cancelRequested = false
                val composition = VideoTransformComposer.buildComposition(request)
                transformer.start(composition, request.outputPath)
                handler.postDelayed(progressRunnable, PROGRESS_POLL_MS)
                replySuccessOnMain(result, true)
            } catch (e: Exception) {
                cleanupActive()
                replyErrorOnMain(result, "START_FAILED", e.message ?: "无法启动视频处理")
            }
        }
    }

    fun cancel(taskId: String, result: MethodChannel.Result) {
        val handler = ensureHandler()
        handler.post {
            if (activeTaskId != taskId) {
                replySuccessOnMain(result, false)
                return@post
            }
            cancelRequested = true
            copyCancel.set(true)
            handler.removeCallbacks(progressRunnable)
            val transformer = activeTransformer
            val outputPath = activeOutputPath
            activeTaskId = null
            activeOutputPath = null
            activeTransformer = null
            try {
                transformer?.cancel()
            } catch (_: Exception) {
                // 忽略取消失败，继续清理输出
            }
            if (outputPath != null) {
                deleteOutput(outputPath)
            }
            invokeOnMain("videoTransformCancelled", mapOf("taskId" to taskId))
            replySuccessOnMain(result, true)
        }
    }

    fun release() {
        val thread = transformThread ?: return
        val handler = transformHandler
        copyCancel.set(true)
        copyExecutor?.shutdownNow()
        copyExecutor = null
        transformThread = null
        transformHandler = null
        handler?.post {
            val transformer = activeTransformer
            handler.removeCallbacks(progressRunnable)
            val outputPath = activeOutputPath
            activeTaskId = null
            activeOutputPath = null
            activeTransformer = null
            cancelRequested = false
            if (!outputPath.isNullOrEmpty()) {
                deleteOutput(outputPath)
            }
            try {
                transformer?.cancel()
            } catch (_: Exception) {
                // 忽略释放异常
            }
        }
        thread.quitSafely()
    }

    private fun startStreamCopy(
        handler: Handler,
        request: VideoTransformRequest,
        result: MethodChannel.Result
    ) {
        val taskId = request.taskId
        activeTaskId = taskId
        activeOutputPath = request.outputPath
        activeTransformer = null
        cancelRequested = false
        copyCancel.set(false)
        replySuccessOnMain(result, true)
        try {
            copyExecutor().execute {
                try {
                    VideoStreamCopy.run(request, copyCancel) { fraction ->
                        if (activeTaskId == taskId) {
                            invokeOnMain(
                                "videoTransformProgress",
                                mapOf("taskId" to taskId, "progress" to fraction)
                            )
                        }
                    }
                    handler.post { completeStreamCopy(taskId, request) }
                } catch (_: StreamCopyCancelledException) {
                    handler.post { cleanupStreamCopy(taskId) }
                } catch (e: StreamCopyUnsupportedException) {
                    handler.post {
                        failStreamCopy(taskId, "FAST_UNSUPPORTED", e.message ?: "不满足流拷贝条件")
                    }
                } catch (e: IOException) {
                    handler.post {
                        failStreamCopy(taskId, "IO_ERROR", e.message ?: "读写文件失败")
                    }
                } catch (e: Exception) {
                    handler.post {
                        failStreamCopy(taskId, "MUX_FAILED", e.message ?: "流拷贝失败")
                    }
                }
            }
        } catch (e: Exception) {
            handler.post {
                failStreamCopy(taskId, "START_FAILED", e.message ?: "无法启动流拷贝")
            }
        }
    }

    private fun copyExecutor(): ExecutorService {
        val existing = copyExecutor
        if (existing != null && !existing.isShutdown) {
            return existing
        }
        val created = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "SnVideoStreamCopy").apply { isDaemon = true }
        }
        copyExecutor = created
        return created
    }

    private fun completeStreamCopy(taskId: String, request: VideoTransformRequest) {
        if (activeTaskId != taskId) {
            return
        }
        finishTask()
        invokeOnMain(
            "videoTransformCompleted",
            mapOf(
                "taskId" to taskId,
                "outputPath" to request.outputPath,
                "videoEncoderName" to null,
                "audioEncoderName" to null,
                "videoConversionProcess" to CONVERSION_PROCESS_TRANSMUXED,
                "audioConversionProcess" to
                    (if (request.hasAudio) CONVERSION_PROCESS_TRANSMUXED else CONVERSION_PROCESS_NA),
                "optimizationResult" to OPTIMIZATION_NONE
            )
        )
    }

    private fun failStreamCopy(taskId: String, errorCode: String, message: String) {
        if (activeTaskId != taskId) {
            return
        }
        cleanupActive()
        invokeOnMain(
            "videoTransformFailed",
            mapOf(
                "taskId" to taskId,
                "errorCode" to errorCode,
                "message" to message
            )
        )
    }

    private fun cleanupStreamCopy(taskId: String) {
        if (activeTaskId != taskId) {
            return
        }
        cancelRequested = true
        cleanupActive()
        invokeOnMain("videoTransformCancelled", mapOf("taskId" to taskId))
    }

    private fun ensureHandler(): Handler {
        val existing = transformHandler
        if (existing != null && transformThread?.isAlive == true) {
            return existing
        }
        val thread = HandlerThread("SnVideoTransform")
        thread.start()
        transformThread = thread
        val handler = Handler(thread.looper)
        transformHandler = handler
        return handler
    }

    private fun cleanupActive() {
        transformHandler?.removeCallbacks(progressRunnable)
        val outputPath = activeOutputPath
        activeTaskId = null
        activeOutputPath = null
        activeTransformer = null
        cancelRequested = false
        if (!outputPath.isNullOrEmpty()) {
            deleteOutput(outputPath)
        }
    }

    private fun deleteOutput(path: String) {
        if (path.isEmpty()) {
            return
        }
        try {
            File(path).delete()
        } catch (_: Exception) {
            // 忽略清理异常
        }
    }

    private fun finishTask() {
        val taskId = activeTaskId ?: return
        transformHandler?.removeCallbacks(progressRunnable)
        activeTaskId = null
        activeOutputPath = null
        activeTransformer = null
        cancelRequested = false
        invokeOnMain(
            "videoTransformProgress",
            mapOf("taskId" to taskId, "progress" to 1.0)
        )
    }

    private fun diagnosticsPayload(
        base: Map<String, Any?>,
        exportResult: ExportResult
    ): Map<String, Any?> {
        val payload = HashMap<String, Any?>(base)
        payload["videoEncoderName"] = exportResult.videoEncoderName
        payload["audioEncoderName"] = exportResult.audioEncoderName
        payload["videoConversionProcess"] = exportResult.videoConversionProcess
        payload["audioConversionProcess"] = exportResult.audioConversionProcess
        payload["optimizationResult"] = exportResult.optimizationResult
        return payload
    }

    private fun invokeOnMain(method: String, args: Map<String, Any?>) {
        mainHandler.post {
            try {
                channel.invokeMethod(method, args)
            } catch (_: Exception) {
                // Activity 已销毁时忽略事件回发失败
            }
        }
    }

    private fun replySuccessOnMain(result: MethodChannel.Result, value: Any?) {
        mainHandler.post {
            try {
                result.success(value)
            } catch (_: Exception) {
                // 忽略回发失败
            }
        }
    }

    private fun replyErrorOnMain(
        result: MethodChannel.Result,
        code: String,
        message: String
    ) {
        mainHandler.post {
            try {
                result.error(code, message, null)
            } catch (_: Exception) {
                // 忽略回发失败
            }
        }
    }

    private fun mapExportError(errorCode: Int): String {
        return when (errorCode) {
            ExportException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED -> "UNSUPPORTED_INPUT"
            ExportException.ERROR_CODE_DECODER_INIT_FAILED,
            ExportException.ERROR_CODE_DECODING_FAILED,
            ExportException.ERROR_CODE_VIDEO_FRAME_PROCESSING_FAILED,
            ExportException.ERROR_CODE_AUDIO_PROCESSING_FAILED -> "DECODE_FAILED"
            ExportException.ERROR_CODE_ENCODING_FORMAT_UNSUPPORTED,
            ExportException.ERROR_CODE_ENCODER_INIT_FAILED,
            ExportException.ERROR_CODE_ENCODING_FAILED -> "ENCODE_FAILED"
            ExportException.ERROR_CODE_MUXING_FAILED,
            ExportException.ERROR_CODE_MUXING_TIMEOUT,
            ExportException.ERROR_CODE_MUXING_APPEND -> "MUX_FAILED"
            ExportException.ERROR_CODE_IO_UNSPECIFIED,
            ExportException.ERROR_CODE_IO_FILE_NOT_FOUND,
            ExportException.ERROR_CODE_IO_NO_PERMISSION,
            ExportException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE -> "IO_ERROR"
            else -> "UNKNOWN"
        }
    }

    companion object {
        private const val PROGRESS_POLL_MS = 400L
        // Media3 ExportResult 转换过程/优化结果常量（与 Dart 侧 VideoTransformEvent 保持一致）
        private const val CONVERSION_PROCESS_NA = 0
        private const val CONVERSION_PROCESS_TRANSMUXED = 2
        private const val OPTIMIZATION_NONE = 0
    }
}
