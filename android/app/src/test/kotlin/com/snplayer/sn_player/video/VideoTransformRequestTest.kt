package com.snplayer.sn_player.video

import java.io.File
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class VideoTransformRequestTest {
    private val tempFiles = mutableListOf<File>()

    @After
    fun tearDown() {
        tempFiles.forEach { it.delete() }
    }

    private fun tempClip(): File {
        return File.createTempFile("video_transform_request_", ".mp4").also {
            it.writeBytes(byteArrayOf(1))
            tempFiles.add(it)
        }
    }

    private fun baseArgs(clip: File): MutableMap<String, Any?> {
        return mutableMapOf(
            "taskId" to "t1",
            "clips" to listOf(mapOf("path" to clip.absolutePath)),
            "outputPath" to "out.mp4",
            "hasAudio" to true,
            "videoBitrateKbps" to 500,
            "audioBitrateKbps" to 64
        )
    }

    @Test
    fun parsesCompressionParametersAndCodec() {
        val args = baseArgs(tempClip()).apply {
            put("targetWidth", 1280)
            put("targetHeight", 720)
            put("frameRateCap", 30)
            put("videoCodec", "hevc")
            put("copyAudio", false)
        }
        val request = requireNotNull(VideoTransformRequest.parse(args))
        assertEquals(500_000, request.videoBitrateBps)
        assertEquals(64_000, request.audioBitrateBps)
        assertEquals(1280, request.targetWidth)
        assertEquals(720, request.targetHeight)
        assertEquals(30, request.frameRateCap)
        assertEquals(VideoCodec.HEVC, request.videoCodec)
        assertFalse(request.copyAudio)
    }

    @Test
    fun audioCopyRequiresNoAudioBitrate() {
        val args = baseArgs(tempClip()).apply {
            remove("audioBitrateKbps")
            put("copyAudio", true)
        }
        val request = requireNotNull(VideoTransformRequest.parse(args))
        assertTrue(request.copyAudio)
        assertNull(request.audioBitrateBps)

        val conflicting = baseArgs(tempClip()).apply { put("copyAudio", true) }
        assertNull(VideoTransformRequest.parse(conflicting))
    }

    @Test
    fun fastModeRejectsCompressionAndNonH264() {
        val args = baseArgs(tempClip()).apply {
            put("fastMode", true)
            put("frameRateCap", 24)
        }
        assertNull(VideoTransformRequest.parse(args))

        val hevc = baseArgs(tempClip()).apply {
            put("fastMode", true)
            remove("videoBitrateKbps")
            remove("audioBitrateKbps")
            put("videoCodec", "hevc")
        }
        assertNull(VideoTransformRequest.parse(hevc))
    }

    @Test
    fun oldFrameRateFieldIsIgnoredAndDefaultsToH264() {
        val args = baseArgs(tempClip()).apply { put("targetFrameRate", 30) }
        val request = VideoTransformRequest.parse(args)
        assertNotNull(request)
        assertNull(request!!.frameRateCap)
        assertEquals(VideoCodec.H264, request.videoCodec)
        assertFalse(request.copyAudio)
    }
}
