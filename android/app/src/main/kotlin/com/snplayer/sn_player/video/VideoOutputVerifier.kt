package com.snplayer.sn_player.video

import android.media.MediaExtractor
import android.media.MediaFormat
import android.util.Log
import java.io.File

/** 处理产物校验失败（调用方映射为 OUTPUT_INVALID / MUX_FAILED，不报成功） */
class OutputValidationException(message: String) : Exception(message)

/**
 * 视频工具产物回读校验：阻断时长/轨数/时间轴异常的产物被当作成功结果入库。
 *
 * 只读容器与各轨首个样本时间戳，不做全量样本扫描；时长只比较视频轨，避免音轨尾部差异干扰。
 */
internal object VideoOutputVerifier {
    private const val TAG = "SnVideoOutputVerifier"
    private const val MIN_TOLERANCE_US = 2_000_000L

    /**
     * 校验产出文件；不满足条件抛 [OutputValidationException]。
     *
     * [strictDuration] 为 true 时（快速流拷贝，期望值来自实际写出摘要）时长不符判失败；
     * 为 false 时（重编码，期望值来自源轨估算）时长不符只记告警，避免误杀正常产物。
     */
    fun verify(
        path: String,
        expectAudio: Boolean,
        expectedDurationUs: Long?,
        strictDuration: Boolean = false
    ) {
        val file = File(path)
        if (!file.isFile || file.length() <= 0L) {
            throw OutputValidationException("输出文件不存在或为空")
        }
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(path)
            var videoIndex = -1
            var audioIndex = -1
            var videoDurationUs = 0L
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("video/") && videoIndex < 0) {
                    videoIndex = i
                    videoDurationUs = formatDurationUs(format)
                } else if (mime.startsWith("audio/") && audioIndex < 0) {
                    audioIndex = i
                }
            }
            if (videoIndex < 0) {
                throw OutputValidationException("输出缺少视频轨")
            }
            if (expectAudio && audioIndex < 0) {
                throw OutputValidationException("输出缺少音轨")
            }
            if (!expectAudio && audioIndex >= 0) {
                throw OutputValidationException("输出多出未预期的音轨")
            }
            checkFirstSampleUs(path, videoIndex, "视频")
            if (expectAudio) {
                checkFirstSampleUs(path, audioIndex, "音频")
            }
            if (videoDurationUs > 0L && expectedDurationUs != null && expectedDurationUs > 0L) {
                val toleranceUs = maxOf(MIN_TOLERANCE_US, expectedDurationUs / 20)
                val diffUs = videoDurationUs - expectedDurationUs
                if (diffUs > toleranceUs || diffUs < -toleranceUs) {
                    val message =
                        "输出时长 ${videoDurationUs / 1000}ms 与期望 ${expectedDurationUs / 1000}ms 不符"
                    if (strictDuration) {
                        throw OutputValidationException(message)
                    }
                    Log.w(TAG, "输出时长校验告警（不判失败）：$message")
                }
            }
        } finally {
            try {
                extractor.release()
            } catch (_: Exception) {
                // 忽略释放异常
            }
        }
    }

    /** 按请求片段估算期望输出时长（微秒）；任一源拿不到时长返回 null（跳过时长比对） */
    fun expectedDurationUs(request: VideoTransformRequest): Long? {
        var totalUs = 0L
        for (clip in request.clips) {
            val startMs = clip.startMs ?: 0L
            val endMs = clip.endMs ?: sourceVideoDurationMs(clip.path) ?: return null
            if (endMs <= startMs) {
                return null
            }
            totalUs += (endMs - startMs) * 1000L
        }
        return totalUs.takeIf { it > 0L }
    }

    /** 每条轨道独立 extractor 并先定位到起点，避免同实例切换轨道后 sampleTime 状态不可靠 */
    private fun checkFirstSampleUs(path: String, trackIndex: Int, label: String) {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(path)
            extractor.selectTrack(trackIndex)
            extractor.seekTo(0L, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
            val firstUs = extractor.sampleTime
            if (firstUs == -1L) {
                throw OutputValidationException("输出${label}轨为空")
            }
            if (firstUs < 0L) {
                throw OutputValidationException("输出${label}轨首样本时间戳为负（${firstUs}us）")
            }
        } finally {
            try {
                extractor.release()
            } catch (_: Exception) {
                // 忽略释放异常
            }
        }
    }

    private fun formatDurationUs(format: MediaFormat): Long {
        if (!format.containsKey(MediaFormat.KEY_DURATION)) {
            return 0L
        }
        return try {
            format.getLong(MediaFormat.KEY_DURATION).coerceAtLeast(0L)
        } catch (_: Exception) {
            0L
        }
    }

    private fun sourceVideoDurationMs(path: String): Long? {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(path)
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (!mime.startsWith("video/")) {
                    continue
                }
                val durationUs = formatDurationUs(format)
                if (durationUs > 0L) {
                    return durationUs / 1000L
                }
            }
            return null
        } catch (_: Exception) {
            return null
        } finally {
            try {
                extractor.release()
            } catch (_: Exception) {
                // 忽略释放异常
            }
        }
    }
}
