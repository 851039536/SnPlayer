package com.snplayer.sn_player.video

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Presentation
import androidx.media3.transformer.AudioEncoderSettings
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Media3 Transformer 单任务控制器：处理裁剪/合并/压缩，向 Dart 回传进度与结果。
 * 同一时间只允许一个任务，取消/释放时清理输出文件。
 */
@UnstableApi
class VideoTransformController(
    private val context: Context,
    private val channel: MethodChannel
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var activeTaskId: String? = null
    private var activeOutputPath: String? = null
    private var activeTransformer: Transformer? = null
    private var cancelRequested = false
    private val progressHolder = ProgressHolder()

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
                channel.invokeMethod(
                    "videoTransformProgress",
                    mapOf("taskId" to taskId, "progress" to fraction)
                )
            }
            mainHandler.postDelayed(this, PROGRESS_POLL_MS)
        }
    }

    fun start(args: Map<String, Any?>, result: MethodChannel.Result) {
        if (activeTaskId != null) {
            result.error("BUSY", "已有视频处理任务正在进行中", null)
            return
        }
        val request = VideoTransformRequest.parse(args)
        if (request == null) {
            result.error("INVALID_ARGS", "视频处理参数无效或源文件缺失", null)
            return
        }
        val outputFile = File(request.outputPath)
        if (outputFile.exists()) {
            result.error("OUTPUT_EXISTS", "输出文件已存在", null)
            return
        }
        try {
            outputFile.parentFile?.mkdirs()
            val transformer = buildTransformer(request)
            activeTaskId = request.taskId
            activeOutputPath = request.outputPath
            activeTransformer = transformer
            cancelRequested = false
            val sequence = buildSequence(request)
            val composition = Composition.Builder(listOf(sequence)).build()
            transformer.start(composition, request.outputPath)
            mainHandler.postDelayed(progressRunnable, PROGRESS_POLL_MS)
            result.success(true)
        } catch (e: Exception) {
            cleanupActive()
            result.error("START_FAILED", e.message ?: "无法启动视频处理", null)
        }
    }

    fun cancel(taskId: String, result: MethodChannel.Result) {
        if (activeTaskId != taskId) {
            result.success(false)
            return
        }
        cancelRequested = true
        mainHandler.removeCallbacks(progressRunnable)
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
        channel.invokeMethod("videoTransformCancelled", mapOf("taskId" to taskId))
        result.success(true)
    }

    fun release() {
        val transformer = activeTransformer
        cleanupActive()
        try {
            transformer?.cancel()
        } catch (_: Exception) {
            // 忽略释放异常
        }
    }

    private fun cleanupActive() {
        mainHandler.removeCallbacks(progressRunnable)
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

    private fun buildTransformer(request: VideoTransformRequest): Transformer {
        val encoderBuilder = DefaultEncoderFactory.Builder(context)
        val videoBitrate = request.videoBitrateBps
        val audioBitrate = request.audioBitrateBps
        if (videoBitrate != null) {
            encoderBuilder.setRequestedVideoEncoderSettings(
                VideoEncoderSettings.Builder().setBitrate(videoBitrate).build()
            )
        }
        if (audioBitrate != null) {
            encoderBuilder.setRequestedAudioEncoderSettings(
                AudioEncoderSettings.Builder().setBitrate(audioBitrate).build()
            )
        }
        val builder = Transformer.Builder(context)
            .setLooper(Looper.getMainLooper())
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .setEncoderFactory(encoderBuilder.build())
            .addListener(object : Transformer.Listener {
                override fun onCompleted(
                    composition: Composition,
                    exportResult: ExportResult
                ) {
                    val taskId = activeTaskId ?: return
                    val outputPath = activeOutputPath ?: return
                    finishTask()
                    channel.invokeMethod(
                        "videoTransformCompleted",
                        mapOf("taskId" to taskId, "outputPath" to outputPath)
                    )
                }

                override fun onError(
                    composition: Composition,
                    exportResult: ExportResult,
                    exportException: ExportException
                ) {
                    val taskId = activeTaskId ?: return
                    cleanupActive()
                    channel.invokeMethod(
                        "videoTransformFailed",
                        mapOf(
                            "taskId" to taskId,
                            "errorCode" to mapExportError(exportException.errorCode),
                            "message" to exportException.errorCodeName
                        )
                    )
                }
            })
        return builder.build()
    }

    private fun buildSequence(request: VideoTransformRequest): EditedMediaItemSequence {
        val items = request.clips.map { clip ->
            val mediaBuilder = MediaItem.Builder()
                .setUri(Uri.fromFile(File(clip.path)))
            val startMs = clip.startMs
            val endMs = clip.endMs
            if (startMs != null || endMs != null) {
                val clipping = MediaItem.ClippingConfiguration.Builder()
                    .setStartsAtKeyFrame(false)
                if (startMs != null) {
                    clipping.setStartPositionMs(startMs)
                }
                if (endMs != null) {
                    clipping.setEndPositionMs(endMs)
                }
                mediaBuilder.setClippingConfiguration(clipping.build())
            }
            val itemBuilder = EditedMediaItem.Builder(mediaBuilder.build())
            val targetWidth = request.targetWidth
            val targetHeight = request.targetHeight
            if (targetWidth != null && targetHeight != null) {
                val presentation = Presentation.createForWidthAndHeight(
                    targetWidth,
                    targetHeight,
                    Presentation.LAYOUT_SCALE_TO_FIT
                )
                itemBuilder.setEffects(
                    Effects(
                        emptyList<AudioProcessor>(),
                        listOf<Effect>(presentation)
                    )
                )
            }
            itemBuilder.build()
        }
        val trackTypes = if (request.hasAudio) {
            setOf(C.TRACK_TYPE_AUDIO, C.TRACK_TYPE_VIDEO)
        } else {
            setOf(C.TRACK_TYPE_VIDEO)
        }
        return EditedMediaItemSequence.Builder(trackTypes)
            .addItems(items)
            .build()
    }

    private fun finishTask() {
        val taskId = activeTaskId ?: return
        mainHandler.removeCallbacks(progressRunnable)
        activeTaskId = null
        activeOutputPath = null
        activeTransformer = null
        cancelRequested = false
        channel.invokeMethod(
            "videoTransformProgress",
            mapOf("taskId" to taskId, "progress" to 1.0)
        )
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
    }
}
