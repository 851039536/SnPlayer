package com.snplayer.sn_player.video

import android.content.Context
import android.net.Uri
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
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import java.io.File

/**
 * 构建 Media3 Transformer 与 Composition：
 * - 精确模式：强制 H264/AAC 重编码、帧级精确裁剪、显式关闭 transmux
 * - 快速模式：不限制编码格式、关键帧对齐裁剪、不加 effects/帧率，满足条件时自动流拷贝（transmux），
 *   无法流拷贝时由 Media3 自动整体回退重编码
 */
@UnstableApi
object VideoTransformComposer {
    fun buildTransformer(
        context: Context,
        looper: Looper,
        request: VideoTransformRequest,
        listener: Transformer.Listener
    ): Transformer {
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
            .setLooper(looper)
            .setEncoderFactory(encoderBuilder.build())
            .addListener(listener)
        if (!request.fastMode) {
            // 强制 H264/AAC 会阻断流拷贝，仅精确模式使用
            builder
                .setVideoMimeType(MimeTypes.VIDEO_H264)
                .setAudioMimeType(MimeTypes.AUDIO_AAC)
        }
        return builder.build()
    }

    fun buildComposition(request: VideoTransformRequest): Composition {
        val items = request.clips.map { buildItem(request, it) }
        val trackTypes = if (request.hasAudio) {
            setOf(C.TRACK_TYPE_AUDIO, C.TRACK_TYPE_VIDEO)
        } else {
            setOf(C.TRACK_TYPE_VIDEO)
        }
        val sequence = EditedMediaItemSequence.Builder(trackTypes)
            .addItems(items)
            .build()
        val builder = Composition.Builder(listOf(sequence))
        if (!request.fastMode) {
            // Media3 1.9 默认 transmux=true；精确模式必须显式关闭以保证全量重编码语义
            builder.setTransmuxAudio(false).setTransmuxVideo(false)
        }
        return builder.build()
    }

    private fun buildItem(
        request: VideoTransformRequest,
        clip: TransformClip
    ): EditedMediaItem {
        val mediaBuilder = MediaItem.Builder()
            .setUri(Uri.fromFile(File(clip.path)))
        val startMs = clip.startMs
        val endMs = clip.endMs
        if (startMs != null || endMs != null) {
            val clipping = MediaItem.ClippingConfiguration.Builder()
                .setStartsAtKeyFrame(request.fastMode)
            if (startMs != null) {
                clipping.setStartPositionMs(startMs)
            }
            if (endMs != null) {
                clipping.setEndPositionMs(endMs)
            }
            mediaBuilder.setClippingConfiguration(clipping.build())
        }
        val itemBuilder = EditedMediaItem.Builder(mediaBuilder.build())
        if (!request.fastMode) {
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
            val targetFrameRate = request.targetFrameRate
            if (targetFrameRate != null) {
                itemBuilder.setFrameRate(targetFrameRate)
            }
        }
        return itemBuilder.build()
    }
}
