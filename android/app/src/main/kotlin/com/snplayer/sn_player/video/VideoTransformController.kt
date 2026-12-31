package com.snplayer.sn_player.video

import android.content.Context
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.util.Log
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
 * 流拷贝在独立工作线程执行（支持即时取消），完成/失败/取消经 handler 归位；
 * 取消流拷贝要等拷贝线程真正退出后才回报 Cancelled（期间保持 BUSY，新任务不能覆盖取消标志）。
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
    private var activeGlExecutor: ExecutorService? = null
    private var activeIsStreamCopy = false
    private var cancelRequested = false
    private val progressHolder = ProgressHolder()
    private var copyCancel: AtomicBoolean? = null
    private var copyExecutor: ExecutorService? = null
    private var lastProgressFraction = 0.0
    private var lastProgressSentAtMs = 0L

    private val progressRunnable = object : Runnable {
        override fun run() {
            val taskId = activeTaskId ?: return
            val transformer = activeTransformer ?: return
            if (cancelRequested) {
                return
            }
            val holder = progressHolder
            val state = transformer.getProgress(holder)
            val now = SystemClock.uptimeMillis()
            var toSend: Double? = null
            if (state == Transformer.PROGRESS_STATE_AVAILABLE) {
                val fraction = (holder.progress / 100.0).coerceIn(0.0, 1.0)
                if (fraction != lastProgressFraction) {
                    lastProgressFraction = fraction
                    toSend = fraction
                }
            }
            // 进度不可得或数值未变时按心跳回发当前值，避免 Dart 停滞看门狗误判
            if (toSend == null && now - lastProgressSentAtMs >= PROGRESS_HEARTBEAT_MS) {
                toSend = lastProgressFraction
            }
            if (toSend != null) {
                lastProgressSentAtMs = now
                invokeOnMain(
                    "videoTransformProgress",
                    mapOf("taskId" to taskId, "progress" to toSend)
                )
            }
            transformHandler?.postDelayed(this, PROGRESS_POLL_MS)
        }
    }

    fun start(args: Map<String, Any?>, result: MethodChannel.Result) {
        val handler = ensureHandler()
        handler.post {
            handleStart(
                handler,
                args,
                result,
                SystemClock.uptimeMillis() + START_WAIT_CANCEL_MS
            )
        }
    }

    private fun handleStart(
        handler: Handler,
        args: Map<String, Any?>,
        result: MethodChannel.Result,
        deadlineMs: Long
    ) {
        if (activeTaskId != null) {
            // 取消中的旧任务清理完成后即可接新任务（超时重试等场景），超时才报 BUSY
            if (isActiveCancelling() && SystemClock.uptimeMillis() < deadlineMs) {
                handler.postDelayed(
                    { handleStart(handler, args, result, deadlineMs) },
                    START_CANCEL_RETRY_MS
                )
                return
            }
            replyErrorOnMain(result, "BUSY", "已有视频处理任务正在进行中")
            return
        }
        val request = VideoTransformRequest.parse(args)
        if (request == null) {
            replyErrorOnMain(result, "INVALID_ARGS", "视频处理参数无效或源文件缺失")
            return
        }
        val outputFile = File(request.outputPath)
        if (outputFile.exists()) {
            replyErrorOnMain(result, "OUTPUT_EXISTS", "输出文件已存在")
            return
        }
        try {
            outputFile.parentFile?.mkdirs()
            if (request.fastMode) {
                startStreamCopy(handler, request, result)
                return
            }
            val glExecutor = newGlExecutor()
            activeGlExecutor = glExecutor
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
                        val validationError = validateOutput(
                            outputPath,
                            request.hasAudio,
                            VideoOutputVerifier.expectedDurationUs(request),
                            false
                        )
                        if (validationError != null) {
                            cleanupActive()
                            invokeOnMain(
                                "videoTransformFailed",
                                mapOf(
                                    "taskId" to taskId,
                                    "errorCode" to "OUTPUT_INVALID",
                                    "message" to "输出校验失败：$validationError"
                                )
                            )
                            return
                        }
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
                },
                glExecutor
            )
            activeTaskId = request.taskId
            activeOutputPath = request.outputPath
            activeTransformer = transformer
            activeIsStreamCopy = false
            cancelRequested = false
            lastProgressFraction = 0.0
            lastProgressSentAtMs = 0L
            val composition = VideoTransformComposer.buildComposition(request)
            transformer.start(composition, request.outputPath)
            handler.postDelayed(progressRunnable, PROGRESS_POLL_MS)
            replySuccessOnMain(result, true)
        } catch (e: Exception) {
            Log.w(TAG, "start 失败", e)
            cleanupActive()
            replyErrorOnMain(result, "START_FAILED", e.message ?: "无法启动视频处理")
        }
    }

    private fun isActiveCancelling(): Boolean =
        if (activeIsStreamCopy) {
            copyCancel?.get() == true
        } else {
            cancelRequested
        }

    private fun validateOutput(
        path: String,
        expectAudio: Boolean,
        expectedDurationUs: Long?,
        strictDuration: Boolean
    ): String? {
        return try {
            VideoOutputVerifier.verify(path, expectAudio, expectedDurationUs, strictDuration)
            null
        } catch (e: OutputValidationException) {
            val message = e.message ?: "输出不满足校验条件"
            Log.w(TAG, "输出校验失败：$message")
            message
        } catch (e: Exception) {
            val message = "输出读取失败：${e.message ?: e.javaClass.simpleName}"
            Log.w(TAG, "输出校验失败：$message", e)
            message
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
            handler.removeCallbacks(progressRunnable)
            if (activeIsStreamCopy) {
                // 只置取消标志，等拷贝线程退出后由 cleanupStreamCopy 回报 Cancelled 并清理输出
                copyCancel?.set(true)
                replySuccessOnMain(result, true)
                return@post
            }
            val transformer = activeTransformer
            if (transformer == null) {
                cleanupActive()
                invokeOnMain("videoTransformCancelled", mapOf("taskId" to taskId))
                replySuccessOnMain(result, true)
                return@post
            }
            // Transformer.cancel() 阻塞到内部资源释放完成后再返回；期间保持 activeTaskId/BUSY，
            // 释放完成后才清状态、删输出并回报 Cancelled（取消路径不会再回调 onError/onCompleted）
            try {
                transformer.cancel()
            } catch (e: Exception) {
                Log.w(TAG, "transformer 取消失败", e)
                cleanupActive()
                invokeOnMain(
                    "videoTransformFailed",
                    mapOf(
                        "taskId" to taskId,
                        "errorCode" to "UNKNOWN",
                        "message" to "取消任务失败：${e.message}"
                    )
                )
                replySuccessOnMain(result, true)
                return@post
            }
            cleanupActive()
            invokeOnMain("videoTransformCancelled", mapOf("taskId" to taskId))
            replySuccessOnMain(result, true)
        }
    }

    fun release() {
        val thread = transformThread ?: return
        val handler = transformHandler
        copyCancel?.set(true)
        copyExecutor?.shutdownNow()
        copyExecutor = null
        transformThread = null
        transformHandler = null
        handler?.post {
            val transformer = activeTransformer
            val glExecutor = activeGlExecutor
            handler.removeCallbacks(progressRunnable)
            val outputPath = activeOutputPath
            try {
                transformer?.cancel()
            } catch (e: Exception) {
                Log.w(TAG, "release 时取消失败", e)
            }
            activeTaskId = null
            activeOutputPath = null
            activeTransformer = null
            activeGlExecutor = null
            activeIsStreamCopy = false
            cancelRequested = false
            if (!outputPath.isNullOrEmpty()) {
                deleteOutput(outputPath)
            }
            shutdownGlExecutor(glExecutor)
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
        activeGlExecutor = null
        activeIsStreamCopy = true
        cancelRequested = false
        val cancelFlag = AtomicBoolean(false)
        copyCancel = cancelFlag
        replySuccessOnMain(result, true)
        try {
            copyExecutor().execute {
                try {
                    val summary = VideoStreamCopy.run(request, cancelFlag) { fraction ->
                        if (activeTaskId == taskId) {
                            invokeOnMain(
                                "videoTransformProgress",
                                mapOf("taskId" to taskId, "progress" to fraction)
                            )
                        }
                    }
                    handler.post { completeStreamCopy(taskId, request, summary) }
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
                    Log.w(TAG, "流拷贝异常", e)
                    handler.post {
                        failStreamCopy(
                            taskId,
                            "UNKNOWN",
                            "流拷贝失败（${e.javaClass.simpleName}）：${e.message}"
                        )
                    }
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "流拷贝启动失败", e)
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

    private fun completeStreamCopy(
        taskId: String,
        request: VideoTransformRequest,
        summary: StreamCopySummary
    ) {
        if (activeTaskId != taskId) {
            return
        }
        val validationError = validateOutput(
            request.outputPath,
            summary.hasAudio,
            summary.durationUs,
            true
        )
        if (validationError != null) {
            cleanupActive()
            invokeOnMain(
                "videoTransformFailed",
                mapOf(
                    "taskId" to taskId,
                    "errorCode" to "OUTPUT_INVALID",
                    "message" to "输出校验失败：$validationError"
                )
            )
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
                    (if (summary.hasAudio) CONVERSION_PROCESS_TRANSMUXED else CONVERSION_PROCESS_NA),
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
        shutdownGlExecutor(activeGlExecutor)
        activeTaskId = null
        activeOutputPath = null
        activeTransformer = null
        activeGlExecutor = null
        activeIsStreamCopy = false
        copyCancel = null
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
        } catch (e: Exception) {
            Log.w(TAG, "删除输出失败：$path", e)
        }
    }

    private fun finishTask() {
        val taskId = activeTaskId ?: return
        transformHandler?.removeCallbacks(progressRunnable)
        shutdownGlExecutor(activeGlExecutor)
        activeTaskId = null
        activeOutputPath = null
        activeTransformer = null
        activeGlExecutor = null
        activeIsStreamCopy = false
        copyCancel = null
        cancelRequested = false
        invokeOnMain(
            "videoTransformProgress",
            mapOf("taskId" to taskId, "progress" to 1.0)
        )
    }

    private fun newGlExecutor(): ExecutorService =
        Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "SnVideoGl").apply { isDaemon = true }
        }

    private fun shutdownGlExecutor(executor: ExecutorService?) {
        if (executor == null) {
            return
        }
        try {
            executor.shutdown()
        } catch (e: Exception) {
            Log.w(TAG, "关闭 GL 执行器失败", e)
        }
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
            } catch (e: Exception) {
                Log.w(TAG, "事件回发失败：$method", e)
            }
        }
    }

    private fun replySuccessOnMain(result: MethodChannel.Result, value: Any?) {
        mainHandler.post {
            try {
                result.success(value)
            } catch (e: Exception) {
                Log.w(TAG, "结果回发失败", e)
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
            } catch (e: Exception) {
                Log.w(TAG, "错误回发失败", e)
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
        private const val TAG = "VideoTransformController"
        private const val PROGRESS_POLL_MS = 400L
        private const val PROGRESS_HEARTBEAT_MS = 1000L
        private const val START_WAIT_CANCEL_MS = 3000L
        private const val START_CANCEL_RETRY_MS = 50L
        // Media3 ExportResult 转换过程/优化结果常量（与 Dart 侧 VideoTransformEvent 保持一致）
        private const val CONVERSION_PROCESS_NA = 0
        private const val CONVERSION_PROCESS_TRANSMUXED = 2
        private const val OPTIMIZATION_NONE = 0
    }
}
