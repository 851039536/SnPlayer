package com.snplayer.sn_player.video

import android.content.Context
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.net.Uri
import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.FrameDropEffect
import androidx.media3.effect.Presentation
import androidx.media3.transformer.AudioEncoderSettings
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EncoderSelector
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import com.google.common.collect.ImmutableList
import java.io.File

/**
 * 构建 Media3 Transformer 与 Composition（仅精确模式与压缩使用，始终为帧级精确重编码）：
 * - 默认输出 H264/AAC，压缩可选 H.265；帧级精确裁剪（startsAtKeyFrame=false），视频不 transmux
 * - 视频固定只用硬件编码器（[HardwareVideoEncoderSelector] 仅返回硬件编解码器），
 *   并关闭选型回退（setEnableFallback(false)）：硬件不可用/编码失败直接报 ENCODE_FAILED，
 *   不静默落到软件编码器
 * - 压缩可选 H.265、目标分辨率、Audio 直通与帧率上限（FrameDropEffect 只丢帧不补帧）
 * - 压缩请求 VBR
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
            .setVideoEncoderSelector(HardwareVideoEncoderSelector())
            .setEnableFallback(false)
        val videoBitrate = request.videoBitrateBps
        val audioBitrate = request.audioBitrateBps
        if (videoBitrate != null) {
            encoderBuilder.setRequestedVideoEncoderSettings(
                VideoEncoderSettings.Builder()
                    .setBitrate(videoBitrate)
                    .setBitrateMode(MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_VBR)
                    .build()
            )
        }
        if (audioBitrate != null) {
            encoderBuilder.setRequestedAudioEncoderSettings(
                AudioEncoderSettings.Builder().setBitrate(audioBitrate).build()
            )
        }
        return Transformer.Builder(context)
            .setLooper(looper)
            .setVideoMimeType(request.videoCodec.mime)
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
        // 视频始终重编码；音频直通仅在压缩且源 AAC/容器兼容时由请求显式开启
        return Composition.Builder(listOf(sequence))
            .setTransmuxAudio(request.copyAudio)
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
        val effects = mutableListOf<Effect>()
        val frameRateCap = request.frameRateCap
        if (frameRateCap != null) {
            // 仅压缩在源帧率高于上限时下发；先丢帧再缩放，避免处理将被丢弃的帧
            effects.add(FrameDropEffect.createDefaultFrameDropEffect(frameRateCap.toFloat()))
        }
        val targetWidth = request.targetWidth
        val targetHeight = request.targetHeight
        if (targetWidth != null && targetHeight != null) {
            val presentation = Presentation.createForWidthAndHeight(
                targetWidth,
                targetHeight,
                Presentation.LAYOUT_SCALE_TO_FIT
            )
            effects.add(presentation)
        }
        if (effects.isNotEmpty()) {
            itemBuilder.setEffects(
                Effects(
                    emptyList<AudioProcessor>(),
                    effects
                )
            )
        }
        return itemBuilder.build()
    }

    /** 视频编码器只提供硬件实现；没有硬件编码器时由 Media3 直接报不支持。 */
    private class HardwareVideoEncoderSelector : EncoderSelector {
        override fun selectEncoderInfos(mimeType: String): ImmutableList<MediaCodecInfo> {
            val codecs = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            val hardware = ArrayList<MediaCodecInfo>()
            for (info in codecs) {
                if (!info.isEncoder || !isHardwareCodec(info)) {
                    continue
                }
                if (info.supportedTypes.none { it.equals(mimeType, ignoreCase = true) }) {
                    continue
                }
                hardware.add(info)
            }
            return ImmutableList.copyOf(hardware)
        }
    }
}
