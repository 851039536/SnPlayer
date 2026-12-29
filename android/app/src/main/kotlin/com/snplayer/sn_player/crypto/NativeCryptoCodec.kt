package com.snplayer.sn_player.crypto

import java.io.EOFException
import java.io.RandomAccessFile
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * 纯 JVM AES-256-CTR 原语：只按调用方给出的计数器与偏移搬运/解密字节。
 * 不解析 v3 文件头、不派生密钥、不自行递增计数器，格式语义全部留在 Dart。
 */
object NativeCryptoCodec {
    private const val TRANSFORMATION = "AES/CTR/NoPadding"
    private const val PROVIDER = "AndroidOpenSSL"

    const val DEFAULT_BUFFER_SIZE = 4 * 1024 * 1024

    class CipherUnavailableException(message: String) : Exception(message)

    class CancelledException : Exception("crypto task cancelled")

    fun isAvailable(): Boolean {
        return try {
            createCipher(ByteArray(32), ByteArray(16))
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun createCipher(key: ByteArray, counterIv: ByteArray): Cipher {
        require(key.size == 32) { "AES-256-CTR key must be 32 bytes" }
        require(counterIv.size == 16) { "AES-CTR counter block must be 16 bytes" }
        val cipher = try {
            Cipher.getInstance(TRANSFORMATION, PROVIDER)
        } catch (_: Exception) {
            try {
                Cipher.getInstance(TRANSFORMATION)
            } catch (e: Exception) {
                throw CipherUnavailableException(e.message ?: "AES/CTR/NoPadding unavailable")
            }
        }
        cipher.init(
            Cipher.ENCRYPT_MODE,
            SecretKeySpec(key, "AES"),
            IvParameterSpec(counterIv)
        )
        return cipher
    }

    /** 解密一段连续字节；输入长度不必按 16 字节对齐。 */
    fun transform(input: ByteArray, offset: Int, length: Int, key: ByteArray, counterIv: ByteArray): ByteArray {
        if (length == 0) {
            return ByteArray(0)
        }
        val cipher = createCipher(key, counterIv)
        val out = cipher.update(input, offset, length) ?: ByteArray(0)
        val tail = cipher.doFinal() ?: ByteArray(0)
        if (tail.isEmpty()) {
            return out
        }
        return out + tail
    }

    /**
     * 把输入文件的 [inputOffset, inputOffset + length) 经 AES-CTR 处理写入输出文件 [writeOffset, ...)。
     * [header] 非空时先写到输出文件偏移 0；输出文件只会被打开一次，不会截断已写入内容。
     */
    fun copyRange(
        inputPath: String,
        inputOffset: Long,
        outputPath: String,
        writeOffset: Long,
        header: ByteArray?,
        key: ByteArray,
        counterIv: ByteArray,
        length: Long,
        isCancelled: () -> Boolean = { false },
        onProgress: (Long) -> Unit = {},
        bufferSize: Int = DEFAULT_BUFFER_SIZE
    ) {
        require(inputOffset >= 0) { "inputOffset must be non-negative" }
        require(writeOffset >= 0) { "writeOffset must be non-negative" }
        require(length >= 0) { "length must be non-negative" }
        require(bufferSize > 0) { "bufferSize must be positive" }

        if (isCancelled()) {
            throw CancelledException()
        }
        val cipher = createCipher(key, counterIv)
        val buffer = ByteArray(bufferSize)

        RandomAccessFile(inputPath, "r").use { input ->
            RandomAccessFile(outputPath, "rw").use { output ->
                output.setLength(0)
                if (header != null && header.isNotEmpty()) {
                    output.seek(0)
                    output.write(header)
                }
                output.seek(writeOffset)
                input.seek(inputOffset)

                var remaining = length
                var processed = 0L
                while (remaining > 0) {
                    if (isCancelled()) {
                        throw CancelledException()
                    }
                    val want = minOf(remaining, bufferSize.toLong()).toInt()
                    val read = input.read(buffer, 0, want)
                    if (read <= 0) {
                        throw EOFException("input ended before requested crypto range")
                    }
                    val out = cipher.update(buffer, 0, read)
                    if (out != null && out.isNotEmpty()) {
                        output.write(out)
                    }
                    remaining -= read
                    processed += read
                    onProgress(processed)
                }
                val tail = cipher.doFinal()
                if (tail != null && tail.isNotEmpty()) {
                    output.write(tail)
                }
                output.setLength(writeOffset + length)
            }
        }
    }

    /**
     * 从 [cipherOffset] 读取 [skipBytes] + [length] 字节并解密，丢弃前 [skipBytes] 个对齐前缀。
     * [skipBytes] 限定 0..15；调用方需传入已按对齐位置递增的计数器。
     */
    fun readRange(
        inputPath: String,
        cipherOffset: Long,
        skipBytes: Int,
        length: Int,
        key: ByteArray,
        counterIv: ByteArray
    ): ByteArray {
        require(cipherOffset >= 0) { "cipherOffset must be non-negative" }
        require(skipBytes in 0..15) { "skipBytes must be 0..15" }
        require(length >= 0) { "length must be non-negative" }
        if (length == 0) {
            return ByteArray(0)
        }
        if (length > MAX_RANGE_BYTES) {
            throw IllegalArgumentException("range too large")
        }
        val total = skipBytes + length
        val raw = ByteArray(total)
        RandomAccessFile(inputPath, "r").use { input ->
            input.seek(cipherOffset)
            input.readFully(raw)
        }
        val plain = transform(raw, 0, total, key, counterIv)
        if (skipBytes == 0) {
            return plain
        }
        return plain.copyOfRange(skipBytes, total)
    }

    const val MAX_RANGE_BYTES = 8 * 1024 * 1024
}
