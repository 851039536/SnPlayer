package com.snplayer.sn_player.video

import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.Build

/**
 * 压缩编码能力探测：HEVC 选项只对具备 720p 横竖屏硬件编码与解码能力的设备开放。
 *
 * 编码端口径与 Media3 默认编码器选择一致（有硬件编码器时优先硬件），同时校验解码端，
 * 避免生成当前设备无法流畅播放的结果。结果进程内缓存，查询失败按不支持处理。
 */
object VideoEncoderCapabilityProbe {
    private const val PROBE_WIDTH = 1280
    private const val PROBE_HEIGHT = 720
    private const val PROBE_FRAME_RATE = 30.0

    @Volatile
    private var cachedHevcSupported: Boolean? = null

    fun supportsHardwareHevc(): Boolean {
        cachedHevcSupported?.let { return it }
        val supported = try {
            hasCodec(MediaFormat.MIMETYPE_VIDEO_HEVC, isEncoder = true) &&
                hasCodec(MediaFormat.MIMETYPE_VIDEO_HEVC, isEncoder = false)
        } catch (_: Exception) {
            false
        }
        cachedHevcSupported = supported
        return supported
    }

    private fun hasCodec(mimeType: String, isEncoder: Boolean): Boolean {
        val codecs = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
        for (info in codecs) {
            if (info.isEncoder != isEncoder || !isHardware(info)) {
                continue
            }
            if (info.supportedTypes.none { it.equals(mimeType, ignoreCase = true) }) {
                continue
            }
            val capabilities = try {
                info.getCapabilitiesForType(mimeType)
            } catch (_: Exception) {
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

    private fun isHardware(info: MediaCodecInfo): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            return info.isHardwareAccelerated
        }
        val name = info.name.lowercase()
        return !name.startsWith("omx.google.") && !name.startsWith("c2.android.")
    }
}
