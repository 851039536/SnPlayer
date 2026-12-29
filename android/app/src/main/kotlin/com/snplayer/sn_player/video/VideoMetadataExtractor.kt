package com.snplayer.sn_player.video

import android.media.MediaMetadataRetriever
import java.io.File

/**
 * 单次 MediaMetadataRetriever 提取结果。
 * width/height 已按旋转角归一为显示方向；rotation 保留原始旋转角。
 */
data class VideoMediaMetadata(
    val durationMs: Long,
    val width: Int,
    val height: Int,
    val rotation: Int,
    val hasVideo: Boolean,
    val hasAudio: Boolean,
    val bitrate: Long,
    val mime: String
) {
    /** getVideoMetadata 返回字段（保持原契约：仅时长与归一宽高）。 */
    fun toMetadataMap(): Map<String, Any?> = mapOf(
        "durationMs" to durationMs,
        "width" to width,
        "height" to height
    )

    /** getVideoToolProbe 返回字段（保持原契约）。 */
    fun toProbeMap(): Map<String, Any?> = mapOf(
        "durationMs" to durationMs,
        "width" to width,
        "height" to height,
        "rotation" to rotation,
        "hasVideo" to hasVideo,
        "hasAudio" to hasAudio,
        "bitrate" to bitrate,
        "mime" to mime
    )
}

/** 元信息提取失败；[code] 用于区分文件缺失与读取异常。 */
class VideoMetadataException(val code: String, message: String) : Exception(message)

/**
 * 明文视频元信息唯一提取器：getVideoMetadata 与 getVideoToolProbe 共用。
 *
 * 负责时长、宽高（按旋转角归一）、音视频轨有无、码率与 MIME 等字段；每次调用
 * 独立创建并释放 MediaMetadataRetriever。读取为阻塞式，调用方须在后台线程执行。
 */
object VideoMetadataExtractor {
    const val FILE_NOT_FOUND = "FILE_NOT_FOUND"

    /**
     * 读取明文视频元信息。
     *
     * @throws VideoMetadataException 文件不存在（code = [FILE_NOT_FOUND]）
     * @throws Exception MediaMetadataRetriever 读取失败，由调用方映射为原错误码
     */
    fun extract(path: String): VideoMediaMetadata {
        if (!File(path).exists()) {
            throw VideoMetadataException(FILE_NOT_FOUND, "file not found: $path")
        }
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(path)
            val durationMs = retriever
                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull() ?: 0L
            val hasVideo = retriever
                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) == "yes"
            val hasAudio = retriever
                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes"
            var width = retriever
                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
                ?.toIntOrNull() ?: 0
            var height = retriever
                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
                ?.toIntOrNull() ?: 0
            val rotation = retriever
                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
                ?.toIntOrNull() ?: 0
            // 竖屏视频的宽高按旋转角归一，避免 1080x1920 显示为 1920x1080。
            if (rotation == 90 || rotation == 270) {
                val swap = width
                width = height
                height = swap
            }
            val bitrate = retriever
                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITRATE)
                ?.toLongOrNull() ?: 0L
            val mime = retriever
                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_MIMETYPE) ?: ""
            return VideoMediaMetadata(
                durationMs = durationMs,
                width = width,
                height = height,
                rotation = rotation,
                hasVideo = hasVideo,
                hasAudio = hasAudio,
                bitrate = bitrate,
                mime = mime
            )
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {
                // 忽略释放异常
            }
        }
    }
}
