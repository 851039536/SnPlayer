package com.snplayer.sn_player.crypto

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 原生 AES-CTR 通道控制器：整文件单遍处理（带进度/取消）与流式播放区间读取。
 * 只做计算与文件搬运，不解释 v3 头部；结果和进度统一切回主线程回传 Dart。
 */
class NativeCryptoController(
    private val channel: MethodChannel,
    private val mainHandler: Handler = Handler(Looper.getMainLooper())
) {
    // 整文件任务与区间读取分开排队，避免大文件导入/导出占满线程拖慢播放起播与 seek
    private val fileExecutor = Executors.newFixedThreadPool(2)
    private val rangeExecutor = Executors.newFixedThreadPool(2)
    private val activeTasks = ConcurrentHashMap<String, AtomicBoolean>()

    fun isSupported(): Boolean = NativeCryptoCodec.isAvailable()

    fun processFile(args: Map<String, Any?>, result: MethodChannel.Result) {
        val taskId = args["taskId"] as? String
        val inputPath = args["inputPath"] as? String
        val outputPath = args["outputPath"] as? String
        val key = args["key"] as? ByteArray
        val counterIv = args["counterIv"] as? ByteArray
        val inputOffset = (args["inputOffset"] as? Number)?.toLong()
        val writeOffset = (args["writeOffset"] as? Number)?.toLong()
        val length = (args["length"] as? Number)?.toLong()
        val header = args["header"] as? ByteArray
        if (
            taskId == null || inputPath == null || outputPath == null ||
            key == null || counterIv == null ||
            inputOffset == null || writeOffset == null || length == null
        ) {
            result.error("INVALID_ARGS", "加密参数不完整", null)
            return
        }
        if (key.size != 32 || counterIv.size != 16) {
            result.error("INVALID_ARGS", "key/counterIv 长度无效", null)
            return
        }
        if (inputOffset < 0 || writeOffset < 0 || length < 0) {
            result.error("INVALID_ARGS", "偏移或长度无效", null)
            return
        }
        val cancelled = AtomicBoolean(false)
        activeTasks[taskId] = cancelled

        submit(fileExecutor, result) {
            var lastPercent = -1
            var lastReportAt = 0L
            try {
                NativeCryptoCodec.copyRange(
                    inputPath = inputPath,
                    inputOffset = inputOffset,
                    outputPath = outputPath,
                    writeOffset = writeOffset,
                    header = header,
                    key = key,
                    counterIv = counterIv,
                    length = length,
                    isCancelled = { cancelled.get() },
                    onProgress = { processed ->
                        val percent = if (length == 0L) 100 else ((processed * 100) / length).toInt()
                        val now = SystemClock.uptimeMillis()
                        if (percent != lastPercent && (percent == 100 || now - lastReportAt >= PROGRESS_INTERVAL_MS)) {
                            lastPercent = percent
                            lastReportAt = now
                            mainHandler.post {
                                channel.invokeMethod(
                                    "cryptoProgress",
                                    mapOf("taskId" to taskId, "progress" to percent / 100.0)
                                )
                            }
                        }
                    }
                )
                if (cancelled.get()) {
                    throw NativeCryptoCodec.CancelledException()
                }
                complete(result) { result.success(true) }
            } catch (_: NativeCryptoCodec.CancelledException) {
                deleteQuietly(outputPath)
                complete(result) { result.error("CANCELLED", "任务已取消", null) }
            } catch (e: NativeCryptoCodec.CipherUnavailableException) {
                complete(result) { result.error("CRYPTO_UNSUPPORTED", e.message, null) }
            } catch (e: Exception) {
                complete(result) { result.error("CRYPTO_FAILED", e.message ?: "加密处理失败", null) }
            } finally {
                if (activeTasks[taskId] === cancelled) {
                    activeTasks.remove(taskId)
                }
            }
        }
    }

    fun cancelFile(args: Map<String, Any?>, result: MethodChannel.Result) {
        val taskId = args["taskId"] as? String
        if (taskId == null) {
            result.error("INVALID_ARGS", "taskId required", null)
            return
        }
        val flag = activeTasks[taskId]
        if (flag != null) {
            flag.set(true)
        }
        result.success(flag != null)
    }

    fun readRange(args: Map<String, Any?>, result: MethodChannel.Result) {
        val inputPath = args["inputPath"] as? String
        val key = args["key"] as? ByteArray
        val counterIv = args["counterIv"] as? ByteArray
        val cipherOffset = (args["cipherOffset"] as? Number)?.toLong()
        val skipBytes = (args["skipBytes"] as? Number)?.toInt()
        val length = (args["length"] as? Number)?.toInt()
        if (
            inputPath == null || key == null || counterIv == null ||
            cipherOffset == null || skipBytes == null || length == null
        ) {
            result.error("INVALID_ARGS", "区间加密参数不完整", null)
            return
        }
        if (length < 0 || length > NativeCryptoCodec.MAX_RANGE_BYTES) {
            result.error("INVALID_ARGS", "区间长度无效", null)
            return
        }
        submit(rangeExecutor, result) {
            try {
                val bytes = NativeCryptoCodec.readRange(
                    inputPath = inputPath,
                    cipherOffset = cipherOffset,
                    skipBytes = skipBytes,
                    length = length,
                    key = key,
                    counterIv = counterIv
                )
                complete(result) { result.success(bytes) }
            } catch (e: NativeCryptoCodec.CipherUnavailableException) {
                complete(result) { result.error("CRYPTO_UNSUPPORTED", e.message, null) }
            } catch (e: Exception) {
                complete(result) { result.error("CRYPTO_FAILED", e.message ?: "区间解密失败", null) }
            }
        }
    }

    fun release() {
        for (flag in activeTasks.values) {
            flag.set(true)
        }
        fileExecutor.shutdownNow()
        rangeExecutor.shutdownNow()
        mainHandler.removeCallbacksAndMessages(null)
    }

    private fun submit(
        executor: java.util.concurrent.ExecutorService,
        result: MethodChannel.Result,
        block: () -> Unit
    ) {
        try {
            executor.execute(block)
        } catch (_: RejectedExecutionException) {
            result.error("SHUT_DOWN", "原生加密线程池已关闭", null)
        }
    }

    private fun deleteQuietly(path: String) {
        try {
            java.io.File(path).delete()
        } catch (_: Exception) {
            // 清理失败由 Dart 侧的失败清理兜底
        }
    }

    private fun complete(result: MethodChannel.Result, block: () -> Unit) {
        mainHandler.post(block)
    }

    private companion object {
        const val PROGRESS_INTERVAL_MS = 100L
    }
}
