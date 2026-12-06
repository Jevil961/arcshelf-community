package com.arcshelf.community

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.SocketTimeoutException
import java.net.URL
import java.util.concurrent.TimeUnit

/** Bounds apply to the whole redirect chain and to decompressed bytes. */
internal class NativeHttpPolicy(
    timeoutMs: Int,
    private val maxBytes: Int = MAX_RESPONSE_BYTES,
    private val nanoTime: () -> Long = System::nanoTime,
) {
    companion object {
        const val MAX_RESPONSE_BYTES = 40 * 1024 * 1024
        private val credentialHeaders = setOf("authorization", "cookie", "x-api-key", "proxy-authorization")

        fun redirectHeaders(
            headers: Map<String, String>,
            previous: URL,
            next: URL,
        ): Map<String, String> {
            val sameOrigin = previous.protocol.equals(next.protocol, ignoreCase = true) &&
                previous.host.equals(next.host, ignoreCase = true) &&
                previous.effectivePort() == next.effectivePort()
            return if (sameOrigin) headers else headers.filterKeys {
                it.lowercase() !in credentialHeaders
            }
        }

        private fun URL.effectivePort() = if (port < 0) defaultPort else port
    }

    private val deadline = nanoTime() +
        TimeUnit.MILLISECONDS.toNanos(timeoutMs.coerceIn(3000, 90000).toLong())

    init {
        require(maxBytes in 1..MAX_RESPONSE_BYTES)
    }

    fun remainingTimeoutMs(): Int {
        val nanos = deadline - nanoTime()
        if (nanos <= 0) throw SocketTimeoutException("Source request timed out")
        return ((nanos + 999999L) / 1000000L).coerceIn(1, 90000).toInt()
    }

    fun checkLength(announcedBytes: Long) {
        if (announcedBytes > maxBytes) throw IOException("Source response exceeds 40 MiB")
    }

    fun readBounded(input: InputStream, beforeRead: (Int) -> Unit = {}): ByteArray {
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(16 * 1024)
        while (true) {
            beforeRead(remainingTimeoutMs())
            val count = input.read(buffer)
            remainingTimeoutMs()
            if (count < 0) break
            if (count == 0) continue
            if (count > maxBytes - output.size()) {
                throw IOException("Source response exceeds 40 MiB")
            }
            output.write(buffer, 0, count)
        }
        return output.toByteArray()
    }
}
