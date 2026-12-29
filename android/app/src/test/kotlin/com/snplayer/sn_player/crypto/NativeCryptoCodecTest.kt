package com.snplayer.sn_player.crypto

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class NativeCryptoCodecTest {
    private val key = hex("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f")
    private val iv = hex("000102030405060708090a0b0c0d0e0f")
    private val plaintext = hex(
        "54686520717569636b2062726f776e20666f78206a756d7073206f76657220746865206c617a7920646f6721"
    )
    private val ciphertext = hex(
        "0e066177798e18f59b0e374f6db4c8b2069c68f5a9f0352d26369427179700bb740057375bbfb584df8e6c84"
    )

    @Test
    fun transformMatchesNodeAesCtrVector() {
        assertArrayEquals(ciphertext, NativeCryptoCodec.transform(plaintext, 0, plaintext.size, key, iv))
        assertArrayEquals(plaintext, NativeCryptoCodec.transform(ciphertext, 0, ciphertext.size, key, iv))
    }

    @Test
    fun copyRangeStreamsEncryptAndDecryptWithHeaderAndOffsets() {
        val dir = Files.createTempDirectory("native-crypto-test").toFile()
        try {
            val header = ByteArray(12) { (0xA0 + it).toByte() }
            val plainFile = File(dir, "plain.bin").apply { writeBytes(plaintext) }
            val encFile = File(dir, "out.enc")
            val progress = mutableListOf<Long>()
            NativeCryptoCodec.copyRange(
                inputPath = plainFile.absolutePath,
                inputOffset = 0,
                outputPath = encFile.absolutePath,
                writeOffset = header.size.toLong(),
                header = header,
                key = key,
                counterIv = iv,
                length = plaintext.size.toLong(),
                onProgress = { progress.add(it) },
                bufferSize = 7
            )
            val encBytes = encFile.readBytes()
            assertEquals(header.size + plaintext.size, encBytes.size)
            assertArrayEquals(header, encBytes.copyOfRange(0, header.size))
            assertArrayEquals(ciphertext, encBytes.copyOfRange(header.size, encBytes.size))
            assertEquals(plaintext.size.toLong(), progress.last())
            assertTrue(progress.size > 1)

            val decFile = File(dir, "dec.bin")
            NativeCryptoCodec.copyRange(
                inputPath = encFile.absolutePath,
                inputOffset = header.size.toLong(),
                outputPath = decFile.absolutePath,
                writeOffset = 0,
                header = null,
                key = key,
                counterIv = iv,
                length = plaintext.size.toLong(),
                bufferSize = 5
            )
            assertEquals(plaintext.size, decFile.length().toInt())
            assertArrayEquals(plaintext, decFile.readBytes())
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun readRangeDropsAlignmentPrefixAndUsesIncrementedCounter() {
        val dir = Files.createTempDirectory("native-crypto-range").toFile()
        try {
            val container = ByteArray(4096) + ciphertext
            val file = File(dir, "clip.enc").apply { writeBytes(container) }
            val plainOffset = 19
            val length = 23
            val aligned = 16
            val skip = plainOffset - aligned
            val counter = incrementCounter(iv, 1)
            val actual = NativeCryptoCodec.readRange(
                inputPath = file.absolutePath,
                cipherOffset = 4096L + aligned,
                skipBytes = skip,
                length = length,
                key = key,
                counterIv = counter
            )
            assertArrayEquals(plaintext.copyOfRange(plainOffset, plainOffset + length), actual)

            val first = NativeCryptoCodec.readRange(
                inputPath = file.absolutePath,
                cipherOffset = 4096L,
                skipBytes = 5,
                length = 6,
                key = key,
                counterIv = iv
            )
            assertArrayEquals(plaintext.copyOfRange(5, 11), first)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test(expected = NativeCryptoCodec.CancelledException::class)
    fun copyRangeHonoursCancellation() {
        val dir = Files.createTempDirectory("native-crypto-cancel").toFile()
        try {
            val plainFile = File(dir, "plain.bin").apply { writeBytes(plaintext) }
            NativeCryptoCodec.copyRange(
                inputPath = plainFile.absolutePath,
                inputOffset = 0,
                outputPath = File(dir, "out.bin").absolutePath,
                writeOffset = 0,
                header = null,
                key = key,
                counterIv = iv,
                length = plaintext.size.toLong(),
                isCancelled = { true }
            )
        } finally {
            dir.deleteRecursively()
        }
    }

    private fun incrementCounter(iv: ByteArray, increment: Int): ByteArray {
        val result = iv.copyOf()
        var carry = increment
        var i = result.size - 1
        while (i >= 0 && carry > 0) {
            val sum = (result[i].toInt() and 0xFF) + carry
            result[i] = (sum and 0xFF).toByte()
            carry = sum shr 8
            i--
        }
        return result
    }

    private fun hex(value: String): ByteArray {
        require(value.length % 2 == 0)
        return ByteArray(value.length / 2) { i ->
            value.substring(i * 2, i * 2 + 2).toInt(16).toByte()
        }
    }
}
