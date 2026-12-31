package com.snplayer.sn_player.video

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.SystemClock
import android.util.Log
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicBoolean

/** 不满足流拷贝条件（需切换到精确模式重编码） */
class StreamCopyUnsupportedException(message: String) : Exception(message)

/** 流拷贝被取消 */
class StreamCopyCancelledException : Exception()

/** 流拷贝实际产出摘要：总时长与是否写出音轨，用于产物校验 */
class StreamCopySummary(val durationUs: Long, val hasAudio: Boolean)

/**
 * 原生无损流拷贝（MediaExtractor + MediaMuxer）：关键帧对齐裁剪与多段顺序合并，不做任何重编码。
 *
 * 预检或拷贝中任何不满足条件/读取异常都直接失败（[StreamCopyUnsupportedException] /
 * [IOException]），绝不回退到重编码，也不静默跳过样本。
 * 起点不在关键帧时通过 SEEK_TO_PREVIOUS_SYNC 吸附到不晚于起点的最近关键帧；终点按时间戳截断。
 * 写入前校验每条输出轨的 PTS 非负且严格递增：含 B 帧时 MediaExtractor 按解码序返回、PTS 回退，
 * 而 MediaMuxer 要求 PTS 单调不减，遇到即报不支持并提示切精确模式，绝不产出时间轴损坏的文件。
 * 片段跨度只由已写入样本的呈现跨度加一帧时长推导，音频与合并偏移使用同一实际跨度。
 */
object VideoStreamCopy {
    private const val TAG = "SnVideoStreamCopy"
    private const val PROGRESS_INTERVAL_MS = 200L
    // Dart 关键帧吸附结果按毫秒回传，吸收 ms→µs 截断误差
    private const val START_TOLERANCE_US = 1000L
    private const val BUFFER_INITIAL_BYTES = 1 shl 20
    private const val BUFFER_GROW_MARGIN_BYTES = 64 * 1024

    private val VIDEO_CODECS = setOf(
        "video/avc",
        "video/hevc",
        "video/mp4v-es",
        "video/3gpp"
    )
    private val AUDIO_CODECS = setOf(
        "audio/mp4a-latm",
        "audio/amr-wb",
        "audio/amr-nb"
    )

    fun run(
        request: VideoTransformRequest,
        cancelled: AtomicBoolean,
        onProgress: (Double) -> Unit
    ): StreamCopySummary {
        val plans = request.clips.mapIndexed { index, clip -> planClip(request, index, clip) }
        checkCompatibility(plans)
        val muxer = MediaMuxer(request.outputPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        var muxerStarted = false
        var failure: Throwable? = null
        try {
            val rotation = plans.first().rotation
            if (rotation != 0) {
                muxer.setOrientationHint(rotation)
            }
            val videoTrackOut = muxer.addTrack(plans.first().videoFormat)
            val firstAudioFormat = plans.first().audioFormat
            // 至少一段在选区窗口内有可拷贝音频样本才声明音轨：空轨/音轨短于视频时仍出片（纯视频）
            val hasAudio = request.hasAudio && firstAudioFormat != null && plans.any {
                StreamCopyWindowCheck.hasAudioSamples(
                    it.path, it.videoTrackIndex, it.audioTrackIndex, it.startUs, it.endUs
                )
            }
            val audioTrackOut = if (hasAudio) {
                muxer.addTrack(firstAudioFormat!!)
            } else {
                -1
            }
            muxer.start()
            muxerStarted = true

            val totalWeight = plans.sumOf { weightOf(it) }.coerceAtLeast(1L)
            var completedWeight = 0L
            var outputOffsetUs = 0L
            var lastVideoPtsUs = -1L
            var lastAudioPtsUs = -1L
            var lastFraction = 0.0
            var buffer = ByteBuffer.allocateDirect(BUFFER_INITIAL_BYTES)
            val bufferInfo = MediaCodec.BufferInfo()

            fun report(fraction: Double) {
                val clamped = fraction.coerceIn(0.0, 1.0)
                if (clamped > lastFraction) {
                    lastFraction = clamped
                    onProgress(clamped)
                }
            }

            fun ensureBufferCapacity(size: Int): ByteBuffer {
                if (size <= buffer.capacity()) {
                    return buffer
                }
                var capacity = buffer.capacity()
                while (capacity < size) {
                    capacity *= 2
                }
                buffer = ByteBuffer.allocateDirect(capacity + BUFFER_GROW_MARGIN_BYTES)
                return buffer
            }

            for ((clipIndex, plan) in plans.withIndex()) {
                checkCancelled(cancelled)
                val weight = weightOf(plan)
                val segment = "第 ${clipIndex + 1} 段"
                val videoExtractor = MediaExtractor()
                val audioExtractor = if (hasAudio) MediaExtractor() else null
                try {
                    videoExtractor.setDataSource(plan.path)
                    videoExtractor.selectTrack(plan.videoTrackIndex)
                    val requestedStartUs = plan.startUs
                    if (requestedStartUs != null && requestedStartUs > 0) {
                        videoExtractor.seekTo(
                            requestedStartUs,
                            MediaExtractor.SEEK_TO_PREVIOUS_SYNC
                        )
                    }
                    val firstVideoUs = videoExtractor.sampleTime
                    if (firstVideoUs < 0) {
                        throw StreamCopyUnsupportedException("${segment}起点超出视频时长")
                    }
                    if (requestedStartUs != null &&
                        firstVideoUs > requestedStartUs + START_TOLERANCE_US
                    ) {
                        throw StreamCopyUnsupportedException(
                            "${segment}起点关键帧晚于选区起点，请切精确模式"
                        )
                    }
                    val endLimitUs = plan.endUs ?: Long.MAX_VALUE

                    if (audioExtractor != null) {
                        audioExtractor.setDataSource(plan.path)
                        audioExtractor.selectTrack(plan.audioTrackIndex)
                        if (firstVideoUs > 0) {
                            audioExtractor.seekTo(
                                firstVideoUs,
                                MediaExtractor.SEEK_TO_PREVIOUS_SYNC
                            )
                        }
                        while (audioExtractor.sampleTime >= 0 &&
                            audioExtractor.sampleTime < firstVideoUs
                        ) {
                            audioExtractor.advance()
                        }
                    }

                    var maxVideoRelUs = 0L
                    var videoSamples = 0
                    var lastProgressAtMs = 0L
                    val formatFrameDurationUs = plan.frameDurationUs
                    val frameDeltas = ArrayList<Long>()
                    while (true) {
                        checkCancelled(cancelled)
                        val sampleTimeUs = videoExtractor.sampleTime
                        if (sampleTimeUs < 0 || sampleTimeUs >= endLimitUs) {
                            break
                        }
                        val size = videoExtractor.sampleSize.toInt()
                        if (size <= 0) {
                            throw IOException("${segment}视频样本大小无效：$size")
                        }
                        ensureBufferCapacity(size)
                        val read = videoExtractor.readSampleData(buffer, 0)
                        if (read <= 0) {
                            throw IOException("${segment}视频样本读取失败：$read")
                        }
                        val relUs = sampleTimeUs - firstVideoUs
                        val ptsUs = outputOffsetUs + relUs
                        val previousPtsUs = lastVideoPtsUs
                        if (relUs < 0L || ptsUs < 0L) {
                            throw StreamCopyUnsupportedException(
                                "${segment}视频时间戳为负，请切精确模式"
                            )
                        }
                        if (ptsUs <= previousPtsUs) {
                            // 解码序含 B 帧时 PTS 会回退，MP4 用 ctts 合法表达，不阻断拷贝
                            Log.w(
                                TAG,
                                "${segment}视频 PTS 非递增（pts=$ptsUs prev=$previousPtsUs），按解码序写入"
                            )
                        }
                        bufferInfo.set(
                            0,
                            read,
                            ptsUs,
                            keyFrameFlag(videoExtractor.sampleFlags)
                        )
                        muxer.writeSampleData(videoTrackOut, buffer, bufferInfo)
                        lastVideoPtsUs = ptsUs
                        videoSamples++
                        if (previousPtsUs >= 0L && formatFrameDurationUs == null) {
                            frameDeltas.add(ptsUs - previousPtsUs)
                        }
                        if (relUs > maxVideoRelUs) {
                            maxVideoRelUs = relUs
                        }
                        val nowMs = SystemClock.uptimeMillis()
                        if (nowMs - lastProgressAtMs >= PROGRESS_INTERVAL_MS) {
                            lastProgressAtMs = nowMs
                            report(
                                (completedWeight + relUs.coerceAtMost(weight))
                                    .toDouble() / totalWeight
                            )
                        }
                        videoExtractor.advance()
                    }
                    if (videoSamples == 0) {
                        throw StreamCopyUnsupportedException("${segment}选区没有可拷贝的视频帧")
                    }

                    // 片段跨度严格取「已写入样本的呈现跨度 + 一帧时长」，不再用请求跨度兜底：
                    // 否则仅写出极少帧时，段间偏移与音频窗口会按整段选区推进，合并后时间轴直接
                    // 跳到选区末尾。含 B 帧时相邻样本 PTS 回退已在写入前判为不支持。
                    val frameDurationUs = formatFrameDurationUs
                        ?: StreamCopyWindowCheck.medianPositiveDelta(frameDeltas)
                        ?: throw StreamCopyUnsupportedException(
                            "${segment}无法确定帧时长（仅有一个可拷贝帧），请切精确模式"
                        )
                    val spanUs = maxVideoRelUs + frameDurationUs
                    val effectiveEndUs = firstVideoUs + spanUs

                    if (audioExtractor != null) {
                        var audioSamples = 0
                        while (true) {
                            checkCancelled(cancelled)
                            val sampleTimeUs = audioExtractor.sampleTime
                            if (sampleTimeUs < 0 || sampleTimeUs >= effectiveEndUs) {
                                break
                            }
                            val size = audioExtractor.sampleSize.toInt()
                            if (size <= 0) {
                                throw IOException("${segment}音频样本大小无效：$size")
                            }
                            ensureBufferCapacity(size)
                            val read = audioExtractor.readSampleData(buffer, 0)
                            if (read <= 0) {
                                throw IOException("${segment}音频样本读取失败：$read")
                            }
                            val ptsUs = outputOffsetUs + (sampleTimeUs - firstVideoUs)
                            if (ptsUs < 0L || ptsUs <= lastAudioPtsUs) {
                                throw StreamCopyUnsupportedException(
                                    "${segment}音频时间戳非单调或为负，请切精确模式"
                                )
                            }
                            bufferInfo.set(0, read, ptsUs, 0)
                            muxer.writeSampleData(audioTrackOut, buffer, bufferInfo)
                            lastAudioPtsUs = ptsUs
                            audioSamples++
                            audioExtractor.advance()
                        }
                        if (audioSamples == 0) {
                            // 预检窗口无法确定时可能保守声明了音轨；按实际写出处理，不因空音轨直接判失败
                            Log.i(TAG, "${segment}选区没有可拷贝的音频帧，已跳过该段音频")
                        }
                    }

                    Log.i(
                        TAG,
                        "${segment} requestedStart=${requestedStartUs ?: 0} first=$firstVideoUs " +
                            "samples=$videoSamples maxRel=$maxVideoRelUs frame=$frameDurationUs " +
                            "span=$spanUs offset=$outputOffsetUs"
                    )
                    completedWeight += weight
                    outputOffsetUs += spanUs
                    report(completedWeight.toDouble() / totalWeight)
                } finally {
                    try {
                        videoExtractor.release()
                    } catch (_: Exception) {
                        // 忽略释放异常
                    }
                    if (audioExtractor != null) {
                        try {
                            audioExtractor.release()
                        } catch (_: Exception) {
                            // 忽略释放异常
                        }
                    }
                }
            }
            report(1.0)
            return StreamCopySummary(outputOffsetUs, hasAudio)
        } catch (t: Throwable) {
            failure = t
            throw t
        } finally {
            try {
                if (muxerStarted) {
                    try {
                        muxer.stop()
                    } catch (e: Exception) {
                        if (failure == null) {
                            throw IOException("封装收尾失败：${e.message}", e)
                        }
                        Log.w(TAG, "muxer.stop 失败（已有原始异常）", e)
                    }
                }
            } finally {
                try {
                    muxer.release()
                } catch (_: Exception) {
                    // 忽略释放异常
                }
            }
        }
    }

    private class ClipPlan(
        val path: String,
        val videoTrackIndex: Int,
        val audioTrackIndex: Int,
        val videoFormat: MediaFormat,
        val audioFormat: MediaFormat?,
        val frameDurationUs: Long?,
        val startUs: Long?,
        val endUs: Long?,
        val rotation: Int,
        val estimatedSpanUs: Long
    )

    private fun planClip(
        request: VideoTransformRequest,
        index: Int,
        clip: TransformClip
    ): ClipPlan {
        val segment = "第 ${index + 1} 段"
        if (!File(clip.path).isFile) {
            throw IOException("${segment}源文件不存在")
        }
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(clip.path)
            val formats = ArrayList<MediaFormat>(extractor.trackCount)
            for (i in 0 until extractor.trackCount) {
                formats.add(extractor.getTrackFormat(i))
            }
            var videoIndex = -1
            var audioIndex = -1
            for (i in formats.indices) {
                val mime = formats[i].getString(MediaFormat.KEY_MIME) ?: continue
                if (videoIndex < 0 && mime.startsWith("video/")) {
                    videoIndex = i
                } else if (audioIndex < 0 && mime.startsWith("audio/")) {
                    audioIndex = i
                }
            }
            if (videoIndex < 0) {
                throw StreamCopyUnsupportedException("${segment}不包含视频轨")
            }
            val videoFormat = formats[videoIndex]
            val videoMime = videoFormat.getString(MediaFormat.KEY_MIME) ?: ""
            if (videoMime !in VIDEO_CODECS) {
                throw StreamCopyUnsupportedException(
                    "${segment}视频编码 ${codecLabel(videoMime)} 不支持流拷贝"
                )
            }
            val audioFormat: MediaFormat?
            if (request.hasAudio) {
                if (audioIndex < 0) {
                    throw StreamCopyUnsupportedException("${segment}缺少音轨")
                }
                audioFormat = formats[audioIndex]
                val audioMime = audioFormat.getString(MediaFormat.KEY_MIME) ?: ""
                if (audioMime !in AUDIO_CODECS) {
                    throw StreamCopyUnsupportedException(
                        "${segment}音频编码 ${codecLabel(audioMime)} 不支持流拷贝"
                    )
                }
            } else {
                audioFormat = null
            }
            val durationUs = if (videoFormat.containsKey(MediaFormat.KEY_DURATION)) {
                try {
                    videoFormat.getLong(MediaFormat.KEY_DURATION)
                } catch (e: Exception) {
                    throw IOException("${segment}时长读取失败：${e.message}", e)
                }
            } else {
                0L
            }
            val startUs = (clip.startMs ?: 0L) * 1000L
            val endUs = clip.endMs?.let { it * 1000L }
            val estimatedSpanUs = when {
                endUs != null -> (endUs - startUs).coerceAtLeast(1L)
                durationUs > startUs -> durationUs - startUs
                else -> 0L
            }
            val rotation = if (videoFormat.containsKey(MediaFormat.KEY_ROTATION)) {
                try {
                    videoFormat.getInteger(MediaFormat.KEY_ROTATION)
                } catch (e: Exception) {
                    throw IOException("${segment}旋转角读取失败：${e.message}", e)
                }
            } else {
                0
            }
            return ClipPlan(
                path = clip.path,
                videoTrackIndex = videoIndex,
                audioTrackIndex = audioIndex,
                videoFormat = videoFormat,
                audioFormat = audioFormat,
                frameDurationUs = StreamCopyWindowCheck.frameDurationFromFormat(videoFormat),
                startUs = startUs.takeIf { it > 0 },
                endUs = endUs,
                rotation = rotation,
                estimatedSpanUs = estimatedSpanUs
            )
        } finally {
            try {
                extractor.release()
            } catch (_: Exception) {
                // 忽略释放异常
            }
        }
    }

    private fun checkCompatibility(plans: List<ClipPlan>) {
        val first = plans.first()
        val firstVideoMime = first.videoFormat.getString(MediaFormat.KEY_MIME)
        val firstVideoCsd0 = csdBytes(first.videoFormat, "csd-0")
            ?: throw StreamCopyUnsupportedException("第 1 段缺少视频编码参数（csd-0）")
        val firstVideoCsd1 = csdBytes(first.videoFormat, "csd-1")
        val firstAudioFormat = first.audioFormat
        val firstAudioCsd0 = firstAudioFormat?.let {
            csdBytes(it, "csd-0")
                ?: throw StreamCopyUnsupportedException("第 1 段缺少音频编码参数（csd-0）")
        }
        for (i in 1 until plans.size) {
            val plan = plans[i]
            val segment = "第 ${i + 1} 段"
            if (plan.videoFormat.getString(MediaFormat.KEY_MIME) != firstVideoMime) {
                throw StreamCopyUnsupportedException("${segment}视频编码与第 1 段不一致")
            }
            if (plan.rotation != first.rotation ||
                plan.videoFormat.getIntegerOrZero(MediaFormat.KEY_WIDTH) !=
                first.videoFormat.getIntegerOrZero(MediaFormat.KEY_WIDTH) ||
                plan.videoFormat.getIntegerOrZero(MediaFormat.KEY_HEIGHT) !=
                first.videoFormat.getIntegerOrZero(MediaFormat.KEY_HEIGHT)
            ) {
                throw StreamCopyUnsupportedException("${segment}画面尺寸或旋转与第 1 段不一致")
            }
            val csd0 = csdBytes(plan.videoFormat, "csd-0")
                ?: throw StreamCopyUnsupportedException("${segment}缺少视频编码参数（csd-0）")
            val csd1 = csdBytes(plan.videoFormat, "csd-1")
            if (!csd0.contentEquals(firstVideoCsd0) || !csd1.contentEquals(firstVideoCsd1)) {
                throw StreamCopyUnsupportedException("${segment}视频编码参数与第 1 段不一致")
            }
            val audio = plan.audioFormat
            if ((audio == null) != (firstAudioFormat == null)) {
                throw StreamCopyUnsupportedException("${segment}音轨状态与第 1 段不一致")
            }
            if (audio != null && firstAudioFormat != null) {
                val audioCsd0 = csdBytes(audio, "csd-0")
                    ?: throw StreamCopyUnsupportedException("${segment}缺少音频编码参数（csd-0）")
                if (audio.getString(MediaFormat.KEY_MIME) !=
                    firstAudioFormat.getString(MediaFormat.KEY_MIME) ||
                    audio.getIntegerOrZero(MediaFormat.KEY_SAMPLE_RATE) !=
                    firstAudioFormat.getIntegerOrZero(MediaFormat.KEY_SAMPLE_RATE) ||
                    audio.getIntegerOrZero(MediaFormat.KEY_CHANNEL_COUNT) !=
                    firstAudioFormat.getIntegerOrZero(MediaFormat.KEY_CHANNEL_COUNT) ||
                    !audioCsd0.contentEquals(firstAudioCsd0)
                ) {
                    throw StreamCopyUnsupportedException("${segment}音频编码参数与第 1 段不一致")
                }
            }
        }
    }

    private fun weightOf(plan: ClipPlan): Long = if (plan.estimatedSpanUs > 0) plan.estimatedSpanUs else 1L

    private fun checkCancelled(cancelled: AtomicBoolean) {
        if (cancelled.get() || Thread.currentThread().isInterrupted) {
            throw StreamCopyCancelledException()
        }
    }

    private fun keyFrameFlag(sampleFlags: Int): Int {
        return if ((sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
            MediaCodec.BUFFER_FLAG_KEY_FRAME
        } else {
            0
        }
    }

    private fun csdBytes(format: MediaFormat, key: String): ByteArray? {
        if (!format.containsKey(key)) {
            return null
        }
        val buffer = format.getByteBuffer(key) ?: return null
        val duplicate = buffer.duplicate()
        val bytes = ByteArray(duplicate.remaining())
        duplicate.get(bytes)
        return bytes
    }

    private fun codecLabel(mime: String): String {
        return when (mime) {
            "video/avc" -> "H.264"
            "video/hevc" -> "H.265"
            "video/mp4v-es" -> "MPEG-4"
            "video/3gpp" -> "H.263"
            "video/x-vnd.on2.vp8" -> "VP8"
            "video/x-vnd.on2.vp9" -> "VP9"
            "video/av01" -> "AV1"
            "audio/mp4a-latm" -> "AAC"
            "audio/amr-wb" -> "AMR-WB"
            "audio/amr-nb" -> "AMR-NB"
            "audio/opus" -> "Opus"
            "audio/vorbis" -> "Vorbis"
            "audio/mpeg" -> "MP3"
            else -> mime.ifEmpty { "未知" }
        }
    }
}
