package com.snplayer.sn_player.video

import java.io.File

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
    val targetFrameRate: Int?
) {
    companion object {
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
                if (!File(path).isFile) {
                    return null
                }
                val startMs = (map["startMs"] as? Number)?.toLong()
                val endMs = (map["endMs"] as? Number)?.toLong()
                if (startMs != null && startMs < 0) {
                    return null
                }
                if (endMs != null && endMs < 0) {
                    return null
                }
                if (startMs != null && endMs != null && startMs >= endMs) {
                    return null
                }
                clips.add(TransformClip(path, startMs, endMs))
            }
            val videoBitrateBps = (args["videoBitrateKbps"] as? Number)?.toInt()?.let {
                if (it > 0) it * 1000 else null
            }
            val audioBitrateBps = (args["audioBitrateKbps"] as? Number)?.toInt()?.let {
                if (it > 0) it * 1000 else null
            }
            val targetWidth = (args["targetWidth"] as? Number)?.toInt()?.takeIf { it > 0 }
            val targetHeight = (args["targetHeight"] as? Number)?.toInt()?.takeIf { it > 0 }
            val fastMode = args["fastMode"] as? Boolean ?: false
            val targetFrameRate =
                (args["targetFrameRate"] as? Number)?.toInt()?.takeIf { it > 0 }
            // 快速模式只做关键帧对齐 + 流拷贝，不接受压缩参数（会阻断 transmux）
            if (fastMode && (
                    videoBitrateBps != null || audioBitrateBps != null ||
                    targetWidth != null || targetHeight != null ||
                    targetFrameRate != null
                )
            ) {
                return null
            }
            return VideoTransformRequest(
                taskId = taskId,
                clips = clips,
                outputPath = outputPath,
                hasAudio = args["hasAudio"] as? Boolean ?: true,
                videoBitrateBps = videoBitrateBps,
                audioBitrateBps = audioBitrateBps,
                targetWidth = targetWidth,
                targetHeight = targetHeight,
                fastMode = fastMode,
                targetFrameRate = targetFrameRate
            )
        }
    }
}
