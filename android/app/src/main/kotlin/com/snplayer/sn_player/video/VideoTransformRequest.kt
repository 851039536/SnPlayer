package com.snplayer.sn_player.video

import androidx.media3.common.MimeTypes
import java.io.File

enum class VideoCodec(val mime: String) {
    H264(MimeTypes.VIDEO_H264),
    HEVC(MimeTypes.VIDEO_H265)
}

data class TransformClip(
    val path: String,
    val startMs: Long?,
    val endMs: Long?
)

data class VideoTransformRequest(
    val taskId: String,
    val clips: List<TransformClip>,
    val outputPath: String,
    val hasAudio: Boolean,
    val videoBitrateBps: Int?,
    val audioBitrateBps: Int?,
    val targetWidth: Int?,
    val targetHeight: Int?,
    val fastMode: Boolean,
    val frameRateCap: Int?,
    val videoCodec: VideoCodec,
    val copyAudio: Boolean
) {
    private class OptionalInt(val value: Int?, val valid: Boolean)

    companion object {
        /** 解析原生转换请求；必填字段缺失或任何字段取值非法都返回 null，不静默改写参数。 */
        fun parse(args: Map<String, Any?>): VideoTransformRequest? {
            val taskId = args["taskId"] as? String ?: return null
            val outputPath = args["outputPath"] as? String ?: return null
            if (taskId.isBlank() || outputPath.isBlank()) {
                return null
            }
            val rawClips = args["clips"] as? List<*> ?: return null
            if (rawClips.isEmpty() || rawClips.size > 64) {
                return null
            }
            val clips = ArrayList<TransformClip>(rawClips.size)
            for (raw in rawClips) {
                val map = raw as? Map<*, *> ?: return null
                val path = map["path"] as? String ?: return null
                if (path.isBlank() || !File(path).isFile) {
                    return null
                }
                val startBox = parseOptionalNonNegativeLong(map, "startMs") ?: return null
                val endBox = parseOptionalNonNegativeLong(map, "endMs") ?: return null
                val startMs = startBox.value
                val endMs = endBox.value
                if (startMs != null && endMs != null && startMs >= endMs) {
                    return null
                }
                clips.add(TransformClip(path, startMs, endMs))
            }
            val hasAudio = args["hasAudio"] as? Boolean ?: return null

            val videoKbps = parseOptionalPositiveInt(args, "videoBitrateKbps")
            if (!videoKbps.valid) {
                return null
            }
            val audioKbps = parseOptionalPositiveInt(args, "audioBitrateKbps")
            if (!audioKbps.valid) {
                return null
            }
            val width = parseOptionalPositiveInt(args, "targetWidth")
            if (!width.valid) {
                return null
            }
            val height = parseOptionalPositiveInt(args, "targetHeight")
            if (!height.valid) {
                return null
            }
            if ((width.value == null) != (height.value == null)) {
                return null
            }
            val frameRateCap = parseOptionalPositiveInt(args, "frameRateCap")
            if (!frameRateCap.valid) {
                return null
            }
            val fastMode = if (args.containsKey("fastMode")) {
                args["fastMode"] as? Boolean ?: return null
            } else {
                false
            }
            val rawCodec = args["videoCodec"] as? String ?: return null
            val videoCodec = when (rawCodec.lowercase()) {
                "h264" -> VideoCodec.H264
                "hevc" -> VideoCodec.HEVC
                else -> return null
            }
            val copyAudio = if (args.containsKey("copyAudio")) {
                args["copyAudio"] as? Boolean ?: return null
            } else {
                false
            }
            if ((videoKbps.value ?: 0) > Int.MAX_VALUE / 1000 ||
                (audioKbps.value ?: 0) > Int.MAX_VALUE / 1000
            ) {
                return null
            }
            val videoBitrateBps = videoKbps.value?.let { it * 1000 }
            val audioBitrateBps = audioKbps.value?.let { it * 1000 }            // 快速模式只做关键帧对齐 + 流拷贝，不接受压缩参数（会阻断 transmux）
            if (fastMode && (
                    videoBitrateBps != null || audioBitrateBps != null ||
                    width.value != null || height.value != null ||
                    frameRateCap.value != null || copyAudio ||
                    videoCodec != VideoCodec.H264
                )
            ) {
                return null
            }
            // 音频直通必须与码率设置互斥，避免同一轨道既要求复制又要求重编码
            if (copyAudio && audioBitrateBps != null) {
                return null
            }
            return VideoTransformRequest(
                taskId = taskId,
                clips = clips,
                outputPath = outputPath,
                hasAudio = hasAudio,
                videoBitrateBps = videoBitrateBps,
                audioBitrateBps = audioBitrateBps,
                targetWidth = width.value,
                targetHeight = height.value,
                fastMode = fastMode,
                frameRateCap = frameRateCap.value,
                videoCodec = videoCodec,
                copyAudio = copyAudio
            )
        }

        /** 字段缺失返回 valid=true/value=null；存在则必须是 >0 的整型数值，否则 valid=false */
        private fun parseOptionalPositiveInt(args: Map<*, *>, key: String): OptionalInt {
            if (!args.containsKey(key)) {
                return OptionalInt(null, true)
            }
            val value = when (val raw = args[key]) {
                is Int -> raw
                is Long -> {
                    if (raw > Int.MAX_VALUE) {
                        return OptionalInt(null, false)
                    }
                    raw.toInt()
                }
                else -> return OptionalInt(null, false)
            }
            if (value <= 0) {
                return OptionalInt(null, false)
            }
            return OptionalInt(value, true)
        }

        /** 字段缺失返回非 null 的包装（value=null）；存在则必须是 >=0 的整型数值，否则返回 null 表示非法 */
        private fun parseOptionalNonNegativeLong(map: Map<*, *>, key: String): ValueBox<Long?>? {
            if (!map.containsKey(key)) {
                return ValueBox(null)
            }
            val value = when (val raw = map[key]) {
                is Int -> raw.toLong()
                is Long -> raw
                else -> return null
            }
            if (value < 0) {
                return null
            }
            return ValueBox(value)
        }

        private class ValueBox<T>(val value: T)
    }
}
