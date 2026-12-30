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
 * 构建 Media3 Transformer 与 Composition（仅精确模式与压缩使用，始终为帧级精确重编码）：
 * - 强制 H264/AAC 输出、帧级精确裁剪（startsAtKeyFrame=false）、显式关闭 transmux
 * - 压缩可带目标分辨率 effects 与目标帧率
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
        return Transformer.Builder(context)
            .setLooper(looper)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .setEncoderFactory(encoderBuilder.build())
            .addListener(listener)
            .build()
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
        // Media3 1.9 默认 transmux=true；精确/压缩必须显式关闭以保证全量重编码语义
        return Composition.Builder(listOf(sequence))
            .setTransmuxAudio(false)
            .setTransmuxVideo(false)
            .build()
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
        val targetFrameRate = request.targetFrameRate
        if (targetFrameRate != null) {
            itemBuilder.setFrameRate(targetFrameRate)
        }
        return itemBuilder.build()
    }
}
