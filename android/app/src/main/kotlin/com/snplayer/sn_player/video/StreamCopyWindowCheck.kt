package com.snplayer.sn_player.video

import android.media.MediaExtractor
import android.media.MediaFormat
import android.util.Log

/**
 * 快速流拷贝的视频窗口与音频可用性预检。
 *
 * 只读媒体定位与样本时间戳，不读取样本数据，避免拷贝阶段在无音频样本时才发现问题。
 * 窗口算法（PTS 非负且严格递增、帧时长与片段跨度估算）与拷贝阶段共用同一套实现，
 * 凡拷贝阶段会拒绝的样本序列此处直接返回 null，交由拷贝阶段报不支持。
 */
internal object StreamCopyWindowCheck {
    private const val TAG = "SnVideoStreamCopyWindow"

    /** 预检用的视频窗口（首样本时间与拷贝结束时间，算法与拷贝阶段一致） */
    private class PlannedVideoWindow(val firstVideoUs: Long, val effectiveEndUs: Long)

    /** 从 MediaFormat 声明帧率推算帧时长；缺失/非法返回 null */
    fun frameDurationFromFormat(format: MediaFormat): Long? {
        val fps = try {
            if (format.containsKey(MediaFormat.KEY_FRAME_RATE)) {
                format.getInteger(MediaFormat.KEY_FRAME_RATE)
            } else {
                0
            }
        } catch (_: Exception) {
            0
        }
        if (fps <= 0) {
            return null
        }
        return (1_000_000L / fps).takeIf { it > 0L }
    }

    /** 相邻呈现时间差的中位数（剔除 0 与负值）；无有效差值返回 null */
    fun medianPositiveDelta(deltas: List<Long>): Long? {
        val valid = ArrayList<Long>(deltas.size)
        for (delta in deltas) {
            if (delta > 0L) {
                valid.add(delta)
            }
        }
        if (valid.isEmpty()) {
            return null
        }
        valid.sort()
        return valid[valid.size / 2]
    }

    /**
     * 某段在拷贝窗口内是否至少存在一个可拷贝的音频样本。
     *
     * 音频定位到视频关键帧后跳过早于它的样本，首样本落在视频拷贝窗口内即视为有音频；
     * 预检异常/无法确定窗口时保守返回 true，由拷贝阶段按实际情况判定。
     */
    fun hasAudioSamples(
        path: String,
        videoTrackIndex: Int,
        audioTrackIndex: Int,
        startUs: Long?,
        endUs: Long?
    ): Boolean {
        if (audioTrackIndex < 0) {
            return false
        }
        val window = computeVideoWindow(path, videoTrackIndex, startUs, endUs)
            ?: return true
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(path)
            extractor.selectTrack(audioTrackIndex)
            if (window.firstVideoUs > 0) {
                extractor.seekTo(window.firstVideoUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            }
            while (extractor.sampleTime >= 0 && extractor.sampleTime < window.firstVideoUs) {
                if (!extractor.advance()) {
                    break
                }
            }
            val firstAudioUs = extractor.sampleTime
            return firstAudioUs >= 0 && firstAudioUs < window.effectiveEndUs
        } catch (e: Exception) {
            Log.w(TAG, "音频窗口预检失败，保留音轨交由拷贝阶段判断", e)
            return true
        } finally {
            releaseQuietly(extractor)
        }
    }

    /** 只按时间戳推算该段视频窗口；无法确定/出错/拷贝阶段会拒绝的样本序列返回 null */
    private fun computeVideoWindow(
        path: String,
        videoTrackIndex: Int,
        startUs: Long?,
        endUs: Long?
    ): PlannedVideoWindow? {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(path)
            extractor.selectTrack(videoTrackIndex)
            val format = extractor.getTrackFormat(videoTrackIndex)
            if (startUs != null && startUs > 0) {
                extractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            }
            val firstVideoUs = extractor.sampleTime
            if (firstVideoUs < 0) {
                return null
            }
            if (startUs != null && firstVideoUs > startUs) {
                return null
            }
            val endLimitUs = endUs ?: Long.MAX_VALUE
            val formatFrameDurationUs = frameDurationFromFormat(format)
            val frameDeltas = ArrayList<Long>()
            var maxRelUs = 0L
            var lastRelUs = -1L
            var samples = 0
            while (true) {
                val sampleTimeUs = extractor.sampleTime
                if (sampleTimeUs < 0 || sampleTimeUs >= endLimitUs) {
                    break
                }
                val relUs = sampleTimeUs - firstVideoUs
                if (relUs < 0L || relUs <= lastRelUs) {
                    return null
                }
                if (formatFrameDurationUs == null && lastRelUs >= 0L) {
                    frameDeltas.add(relUs - lastRelUs)
                }
                lastRelUs = relUs
                if (relUs > maxRelUs) {
                    maxRelUs = relUs
                }
                samples++
                if (!extractor.advance()) {
                    break
                }
            }
            if (samples == 0) {
                return null
            }
            val frameDurationUs = formatFrameDurationUs
                ?: medianPositiveDelta(frameDeltas)
                ?: return null
            return PlannedVideoWindow(
                firstVideoUs,
                firstVideoUs + maxRelUs + frameDurationUs
            )
        } catch (e: Exception) {
            Log.w(TAG, "视频窗口预检失败", e)
            return null
        } finally {
            releaseQuietly(extractor)
        }
    }

    private fun releaseQuietly(extractor: MediaExtractor) {
        try {
            extractor.release()
        } catch (_: Exception) {
            // 忽略释放异常
        }
    }
}
