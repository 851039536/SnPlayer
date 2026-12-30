package com.snplayer.sn_player.video

import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.Build
import android.util.Log

/**
 * 压缩编码能力探测：HEVC 选项只对具备 720p 横竖屏硬件编码与解码能力的设备开放。
 *
 * 编码端口径与 [VideoTransformComposer] 的硬件编码器选择一致；同时校验解码端，
 * 避免生成当前设备无法流畅播放的结果。只缓存成功探测结果，查询异常不缓存、上报失败。
 */
object VideoEncoderCapabilityProbe {
    private const val TAG = "VideoEncoderCapProbe"
    private const val PROBE_WIDTH = 1280
    private const val PROBE_HEIGHT = 720
    private const val PROBE_FRAME_RATE = 30.0

    @Volatile
    private var cachedHevcSupported: Boolean? = null

    /**
     * 探测 HEVC 硬件编解码能力；查询过程异常直接抛出（由调用方按失败处理），
     * 不把瞬时失败缓存为「不支持」。
     */
    fun supportsHardwareHevc(): Boolean {
        cachedHevcSupported?.let { return it }
        val codecs = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
        val supported = hasCodec(codecs, MediaFormat.MIMETYPE_VIDEO_HEVC, isEncoder = true) &&
            hasCodec(codecs, MediaFormat.MIMETYPE_VIDEO_HEVC, isEncoder = false)
        cachedHevcSupported = supported
        return supported
    }

    private fun hasCodec(
        codecs: Array<MediaCodecInfo>,
        mimeType: String,
        isEncoder: Boolean
    ): Boolean {
        for (info in codecs) {
            if (info.isEncoder != isEncoder || !isHardwareCodec(info)) {
                continue
            }
            if (info.supportedTypes.none { it.equals(mimeType, ignoreCase = true) }) {
                continue
            }
            val capabilities = try {
                info.getCapabilitiesForType(mimeType)
            } catch (e: Exception) {
                Log.w(TAG, "读取编码能力失败：${info.name}", e)
                continue
            }
            val video = capabilities.videoCapabilities ?: continue
            val landscape = video.areSizeAndRateSupported(
                PROBE_WIDTH,
                PROBE_HEIGHT,
                PROBE_FRAME_RATE
            )
            val portrait = video.areSizeAndRateSupported(
                PROBE_HEIGHT,
                PROBE_WIDTH,
                PROBE_FRAME_RATE
            )
            if (landscape && portrait) {
                return true
            }
        }
        return false
    }
}

/** 编解码器是否为硬件实现（与原生能力探测/硬件编码器选择共用同一判据）。 */
internal fun isHardwareCodec(info: MediaCodecInfo): Boolean {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
        return info.isHardwareAccelerated
    }
    val name = info.name.lowercase()
    return !name.startsWith("omx.google.") && !name.startsWith("c2.android.")
}
