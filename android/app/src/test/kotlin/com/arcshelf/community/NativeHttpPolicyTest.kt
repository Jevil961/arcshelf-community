package com.arcshelf.community

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.CookieManager
import java.net.CookiePolicy
import java.net.SocketTimeoutException
import java.net.URI
import java.net.URL
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream
import org.junit.Assert.*
import org.junit.Test

class NativeHttpPolicyTest {
    @Test fun acceptsCompleteBodyAndUpdatesRemainingTimeoutBeforeReads() {
        var now = 0L
        val policy = NativeHttpPolicy(5000, 8) { now }
        val timeouts = mutableListOf<Int>()
        val data = policy.readBounded(ByteArrayInputStream(byteArrayOf(1, 2, 3))) {
            timeouts.add(it)
            now += 1000000L
        }
        assertArrayEquals(byteArrayOf(1, 2, 3), data)
        assertEquals(listOf(5000, 4999), timeouts)
    }

    @Test fun rejectsUnknownLengthEndlessBodyAtTheBound() {
        var reads = 0
        val endless = object : InputStream() {
            override fun read(): Int = 1
            override fun read(bytes: ByteArray): Int {
                reads++
                bytes.fill(1, 0, 4)
                return 4
            }
        }
        assertThrows(IOException::class.java) { NativeHttpPolicy(5000, 6).readBounded(endless) }
        assertEquals(2, reads)
    }

    @Test fun gzipExpansionIsBoundedAfterDecompression() {
        val compressed = ByteArrayOutputStream()
        GZIPOutputStream(compressed).use { it.write(ByteArray(2048)) }
        assertTrue(compressed.size() < 1024)
        GZIPInputStream(ByteArrayInputStream(compressed.toByteArray())).use { gzip ->
            assertThrows(IOException::class.java) { NativeHttpPolicy(5000, 1024).readBounded(gzip) }
        }
    }

    @Test fun slowTrickleCannotResetTotalDeadline() {
        var now = 0L
        val policy = NativeHttpPolicy(3000, 8) { now }
        val slow = object : InputStream() {
            override fun read(): Int = 1
            override fun read(bytes: ByteArray): Int {
                now += 1600000000L
                bytes[0] = 1
                return 1
            }
        }
        assertThrows(SocketTimeoutException::class.java) { policy.readBounded(slow) }
    }

    @Test fun redirectsShareTheSameDeadlineAndHeaderCheckRejectsLargeLength() {
        var now = 0L
        val policy = NativeHttpPolicy(3000) { now }
        now += 2500000000L
        assertEquals(500, policy.remainingTimeoutMs())
        now += 500000000L
        assertThrows(SocketTimeoutException::class.java) { policy.remainingTimeoutMs() }
        assertThrows(IOException::class.java) {
            NativeHttpPolicy(5000).checkLength(NativeHttpPolicy.MAX_RESPONSE_BYTES.toLong() + 1)
        }
    }

    @Test fun sameOriginKeepsManualSourceCredentials() {
        val headers = mapOf("Cookie" to "challenge=ok", "Referer" to "https://a.example/")
        assertEquals(headers, NativeHttpPolicy.redirectHeaders(
            headers, URL("https://a.example/one"), URL("https://A.example:443/two"),
        ))
    }

    @Test fun crossOriginStripsOnlyCredentialsAndKeepsSourceHeaders() {
        val headers = mapOf("Cookie" to "private=one", "Authorization" to "Bearer private",
            "X-API-Key" to "private", "Proxy-Authorization" to "private",
            "Referer" to "https://a.example/", "User-Agent" to "ArcShelf")
        for (next in listOf("https://cdn.example/two", "https://a.example:444/two", "http://a.example/two")) {
            assertEquals(mapOf("Referer" to "https://a.example/", "User-Agent" to "ArcShelf"),
                NativeHttpPolicy.redirectHeaders(headers, URL("https://a.example/one"), URL(next)))
        }
    }

    @Test fun cookiePolicyKeepsLegitimateParentDomainAndRejectsForeignInjection() {
        val cookies = CookieManager(null, CookiePolicy.ACCEPT_ORIGINAL_SERVER)
        cookies.put(URI("https://www.kanman.com/"), mapOf("Set-Cookie" to listOf(
            "challenge=ok; Domain=.kanman.com; Path=/; Secure",
            "account=evil; Domain=account.example.com; Path=/; Secure",
        )))
        assertTrue(cookies.get(URI("https://api.kanman.com/"), emptyMap())
            .values.flatten().any { it.contains("challenge=ok") })
        assertTrue(cookies.get(URI("https://account.example.com/"), emptyMap())
            .values.flatten().none { it.contains("account=evil") })
    }
}
