package com.snplayer.sn_player.video

import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.File

/** 处理产物校验失败（调用方映射为 MUX_FAILED，不报成功） */
class OutputValidationException(message: String) : Exception(message)

/**
 * 视频工具产物回读校验：阻断时长/轨数/时间轴异常的产物被当作成功结果入库。
 *
 * 只读容器与各轨首个样本时间戳，不做全量样本扫描；末帧跨度用容器时长等价校验。
 */
internal object VideoOutputVerifier {
    private const val MIN_TOLERANCE_US = 2_000_000L

    /** 校验产出文件；不满足条件抛 [OutputValidationException] */
    fun verify(path: String, expectAudio: Boolean, expectedDurationUs: Long?) {
        val file = File(path)
        if (!file.isFile || file.length() <= 0L) {
            throw OutputValidationException("输出文件不存在或为空")
        }
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(path)
            var videoIndex = -1
            var audioIndex = -1
            var durationUs = 0L
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("video/") && videoIndex < 0) {
                    videoIndex = i
                } else if (mime.startsWith("audio/") && audioIndex < 0) {
                    audioIndex = i
                }
                val trackDurationUs = formatDurationUs(format)
                if (trackDurationUs > durationUs) {
                    durationUs = trackDurationUs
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
            checkFirstSampleUs(extractor, videoIndex, "视频")
            if (expectAudio) {
                checkFirstSampleUs(extractor, audioIndex, "音频")
            }
            if (durationUs > 0L && expectedDurationUs != null && expectedDurationUs > 0L) {
                val toleranceUs = maxOf(MIN_TOLERANCE_US, expectedDurationUs / 20)
                val diffUs = durationUs - expectedDurationUs
                if (diffUs > toleranceUs || diffUs < -toleranceUs) {
                    throw OutputValidationException(
                        "输出时长 ${durationUs / 1000}ms 与期望 ${expectedDurationUs / 1000}ms 不符"
                    )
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

    private fun checkFirstSampleUs(extractor: MediaExtractor, trackIndex: Int, label: String) {
        extractor.selectTrack(trackIndex)
        try {
            val firstUs = extractor.sampleTime
            if (firstUs == -1L) {
                throw OutputValidationException("输出${label}轨为空")
            }
            if (firstUs < 0L) {
                throw OutputValidationException("输出${label}轨首样本时间戳为负（${firstUs}us）")
            }
        } finally {
            try {
                extractor.unselectTrack(trackIndex)
            } catch (_: Exception) {
                // 忽略取消选择异常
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
