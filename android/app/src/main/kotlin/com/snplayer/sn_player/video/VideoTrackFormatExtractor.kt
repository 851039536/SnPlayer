package com.snplayer.sn_player.video

import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Build

/** 轨道级编码格式信息（容器 MIME 之外的编码 MIME/音频参数/帧率）。 */
data class VideoTrackFormat(
    val videoCodecMime: String,
    val audioCodecMime: String,
    val audioSampleRate: Int,
    val audioChannelCount: Int,
    val audioBitrateBps: Int,
    val frameRate: Double
) {
    fun toProbeMap(): Map<String, Any?> = mapOf(
        "videoCodecMime" to videoCodecMime,
        "audioCodecMime" to audioCodecMime,
        "audioSampleRate" to audioSampleRate,
        "audioChannelCount" to audioChannelCount,
        "audioBitrateBps" to audioBitrateBps,
        "frameRate" to frameRate
    )

    companion object {
        val EMPTY = VideoTrackFormat("", "", 0, 0, 0, 0.0)
    }
}

/**
 * MediaExtractor 轨道格式与关键帧探测（仅读元数据，不逐帧解码）：
 * - [extract]：读取视频/音频编码 MIME、音频采样率与声道数、视频帧率（尽力而为，缺失字段为空/0）
 * - [snapToPreviousSync]：对每个时间点返回不晚于它的最近关键帧时间（毫秒），失败返回 -1；
 *   MP4 基于 sync sample 表定位，单次吸附毫秒级
 */
object VideoTrackFormatExtractor {
    fun extract(path: String): VideoTrackFormat {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(path)
            var videoMime = ""
            var audioMime = ""
            var sampleRate = 0
            var channelCount = 0
            var audioBitrate = 0
            var frameRate = 0.0
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("video/") && videoMime.isEmpty()) {
                    videoMime = mime
                    frameRate = readFrameRate(format)
                } else if (mime.startsWith("audio/") && audioMime.isEmpty()) {
                    audioMime = mime
                    sampleRate = format.getIntegerOrZero(MediaFormat.KEY_SAMPLE_RATE)
                    channelCount = format.getIntegerOrZero(MediaFormat.KEY_CHANNEL_COUNT)
                    audioBitrate = format.getIntegerOrZero(MediaFormat.KEY_BIT_RATE)
                }
            }
            return VideoTrackFormat(
                videoCodecMime = videoMime,
                audioCodecMime = audioMime,
                audioSampleRate = sampleRate,
                audioChannelCount = channelCount,
                audioBitrateBps = audioBitrate,
                frameRate = frameRate
            )
        } catch (_: Exception) {
            return VideoTrackFormat.EMPTY
        } finally {
            try {
                extractor.release()
            } catch (_: Exception) {
                // 忽略释放异常
            }
        }
    }

    fun snapToPreviousSync(path: String, timesMs: List<Long>): List<Long> {
        val result = LongArray(timesMs.size) { -1L }
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(path)
            var videoTrack = -1
            for (i in 0 until extractor.trackCount) {
                val mime = extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME)
                if (mime != null && mime.startsWith("video/")) {
                    videoTrack = i
                    break
                }
            }
            if (videoTrack < 0) {
                return result.toList()
            }
            extractor.selectTrack(videoTrack)
            for (i in timesMs.indices) {
                val targetUs = timesMs[i].coerceAtLeast(0L) * 1000L
                extractor.seekTo(targetUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
                val sampleTimeUs = extractor.sampleTime
                if (sampleTimeUs >= 0) {
                    result[i] = sampleTimeUs / 1000L
                }
            }
        } catch (_: Exception) {
            // 保留已探测到的结果，未探测点仍为 -1
        } finally {
            try {
                extractor.release()
            } catch (_: Exception) {
                // 忽略释放异常
            }
        }
        return result.toList()
    }

    private fun readFrameRate(format: MediaFormat): Double {
        // "frame-rate" 即 MediaFormat.KEY_FRAME_RATE（API 23 常量，缺失时返回 0）
        val key = "frame-rate"
        if (!format.containsKey(key)) {
            return 0.0
        }
        try {
            val value = format.getInteger(key)
            if (value > 0) {
                return value.toDouble()
            }
        } catch (_: Exception) {
            // 部分 AVC 轨道以 float 存储，API 29+ 再尝试 float 读取
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                val value = format.getFloat(key)
                if (value > 0f) {
                    return value.toDouble()
                }
            } catch (_: Exception) {
                // 忽略缺失
            }
        }
        return 0.0
    }

    private fun MediaFormat.getIntegerOrZero(key: String): Int {
        if (!containsKey(key)) {
            return 0
        }
        return try {
            getInteger(key)
        } catch (_: Exception) {
            0
        }
    }
}
