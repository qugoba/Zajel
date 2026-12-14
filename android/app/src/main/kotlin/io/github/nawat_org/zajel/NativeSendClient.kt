package io.github.nawat_org.zajel

import android.content.Context
import android.net.Uri
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.FileInputStream
import java.io.IOException
import java.io.InputStream
import java.io.RandomAccessFile
import java.net.InetSocketAddress
import java.net.URLEncoder
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.ArrayDeque
import java.util.Collections
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLException
import javax.net.ssl.SSLSocket
import javax.net.ssl.X509TrustManager
import kotlin.math.min

/**
 * Native Kotlin HTTPS sender for Zajel (AUDIT.md, B2 & C2).
 *
 * Streams file slices directly from disk or Android `content://` URIs via
 * [FileChannel] into fingerprint-pinned keep-alive TLS sockets on a background
 * thread pool, so file bytes never copy into `cacheDir` and never cross into
 * Dart. Socket closes on cancellation always run off the main thread to avoid
 * `NetworkOnMainThreadException` on Android Conscrypt.
 */
class NativeSendClient(
    private val context: Context,
    private val onProgress: (transferId: String, fileId: String, bytesDelta: Long) -> Unit,
) {
    private data class PooledConn(
        val socket: SSLSocket,
        val input: BufferedInputStream,
        val output: BufferedOutputStream,
        val pooledAtMs: Long,
    )

    private val pool = Executors.newFixedThreadPool(MAX_WORKERS)
    private val closeExecutor = Executors.newCachedThreadPool()
    private val cancelled = ConcurrentHashMap.newKeySet<String>()
    private val activeSockets = ConcurrentHashMap<String, MutableSet<SSLSocket>>()
    private val idleConns = ConcurrentHashMap<String, ArrayDeque<PooledConn>>()

    fun uploadSlice(
        transferId: String,
        host: String,
        port: Int,
        expectedFingerprint: String,
        sessionId: String,
        fileId: String,
        token: String,
        source: String,
        offset: Long,
        length: Long,
        sendOffsetParam: Boolean,
        callback: (Int) -> Unit,
    ) {
        if (cancelled.contains(transferId)) {
            callback(STATUS_CANCELLED)
            return
        }
        pool.execute {
            val status = try {
                doUpload(
                    transferId = transferId,
                    host = host,
                    port = port,
                    expectedFingerprint = expectedFingerprint,
                    sessionId = sessionId,
                    fileId = fileId,
                    token = token,
                    source = source,
                    offset = offset,
                    length = length,
                    sendOffsetParam = sendOffsetParam,
                )
            } catch (_: CancelledException) {
                STATUS_CANCELLED
            } catch (_: SSLException) {
                if (cancelled.contains(transferId)) STATUS_CANCELLED else STATUS_TLS_ERROR
            } catch (_: IOException) {
                if (cancelled.contains(transferId)) STATUS_CANCELLED else STATUS_IO_ERROR
            } catch (_: Exception) {
                if (cancelled.contains(transferId)) STATUS_CANCELLED else STATUS_IO_ERROR
            }
            callback(status)
        }
    }

    /**
     * Marks [transferId] cancelled and closes any active sockets on a
     * background thread. Conscrypt's `SSLSocket.close()` writes a TLS
     * `close_notify` record, which throws `NetworkOnMainThreadException` if
     * called directly on Pigeon's main thread.
     */
    fun cancel(transferId: String) {
        if (cancelled.size > 256) cancelled.clear()
        cancelled.add(transferId)
        val sockets = activeSockets.remove(transferId) ?: return
        val snapshot = sockets.toList()
        if (snapshot.isEmpty()) return
        closeExecutor.execute {
            for (socket in snapshot) {
                closeQuietly(socket)
            }
        }
    }

    fun shutdown() {
        val toClose = ArrayList<SSLSocket>()
        for (id in activeSockets.keys.toList()) {
            cancelled.add(id)
            activeSockets.remove(id)?.let { toClose.addAll(it) }
        }
        for (deque in idleConns.values) {
            synchronized(deque) {
                while (deque.isNotEmpty()) {
                    toClose.add(deque.removeFirst().socket)
                }
            }
        }
        idleConns.clear()
        if (toClose.isNotEmpty()) {
            closeExecutor.execute {
                for (s in toClose) closeQuietly(s)
            }
        }
        pool.shutdownNow()
        closeExecutor.shutdown()
    }

    private fun doUpload(
        transferId: String,
        host: String,
        port: Int,
        expectedFingerprint: String,
        sessionId: String,
        fileId: String,
        token: String,
        source: String,
        offset: Long,
        length: Long,
        sendOffsetParam: Boolean,
        onReported: () -> Unit = {},
    ): Int {
        val expected = expectedFingerprint.trim().lowercase()
        if (expected.length != 64) {
            throw SSLException("Missing expected peer fingerprint")
        }

        val poolKey = "$host:$port|$expected"
        val reused = borrowConn(poolKey)
        if (reused != null) {
            val reportedAny = booleanArrayOf(false)
            try {
                return sendOnConn(
                    conn = reused,
                    poolKey = poolKey,
                    transferId = transferId,
                    host = host,
                    port = port,
                    sessionId = sessionId,
                    fileId = fileId,
                    token = token,
                    source = source,
                    offset = offset,
                    length = length,
                    sendOffsetParam = sendOffsetParam,
                    onReported = { reportedAny[0] = true },
                )
            } catch (e: IOException) {
                closeQuietly(reused.socket)
                if (cancelled.contains(transferId)) throw CancelledException()
                // Only fall through transparently if no progress was reported
                // yet; otherwise let Dart roll back inFlight and retry cleanly.
                if (reportedAny[0]) throw e
            }
        }

        val fresh = openConn(host, port, expected, transferId)
        return try {
            sendOnConn(
                conn = fresh,
                poolKey = poolKey,
                transferId = transferId,
                host = host,
                port = port,
                sessionId = sessionId,
                fileId = fileId,
                token = token,
                source = source,
                offset = offset,
                length = length,
                sendOffsetParam = sendOffsetParam,
            )
        } catch (e: Exception) {
            closeQuietly(fresh.socket)
            throw e
        }
    }

    private fun openConn(
        host: String,
        port: Int,
        expectedFingerprint: String,
        transferId: String,
    ): PooledConn {
        if (cancelled.contains(transferId)) throw CancelledException()
        val sslContext = SSLContext.getInstance("TLS")
        sslContext.init(null, arrayOf(PinnedTrustManager(expectedFingerprint)), null)

        val socket = sslContext.socketFactory.createSocket() as SSLSocket
        val modern = arrayOf("TLSv1.3", "TLSv1.2").filter { it in socket.supportedProtocols }.toTypedArray()
        if (modern.isNotEmpty()) socket.enabledProtocols = modern

        val bucket = trackSocket(transferId, socket)
        try {
            socket.tcpNoDelay = true
            socket.soTimeout = IO_TIMEOUT_MS
            socket.connect(InetSocketAddress(host, port), CONNECT_TIMEOUT_MS)
            socket.startHandshake()
            return PooledConn(
                socket = socket,
                input = BufferedInputStream(socket.inputStream, 8 * 1024),
                output = BufferedOutputStream(socket.outputStream, 64 * 1024),
                pooledAtMs = System.nanoTime() / 1_000_000,
            )
        } catch (e: Exception) {
            untrackSocket(transferId, bucket, socket)
            closeQuietly(socket)
            throw e
        }
    }

    private fun sendOnConn(
        conn: PooledConn,
        poolKey: String,
        transferId: String,
        host: String,
        port: Int,
        sessionId: String,
        fileId: String,
        token: String,
        source: String,
        offset: Long,
        length: Long,
        sendOffsetParam: Boolean,
        onReported: () -> Unit = {},
    ): Int {
        val socket = conn.socket
        val bucket = trackSocket(transferId, socket)
        var keepAlive = false
        try {
            val query = StringBuilder()
                .append("sessionId=").append(enc(sessionId))
                .append("&fileId=").append(enc(fileId))
                .append("&token=").append(enc(token))
            if (sendOffsetParam) {
                query.append("&offset=").append(offset)
            }

            val header = "POST $UPLOAD_PATH?$query HTTP/1.1\r\n" +
                "Host: $host:$port\r\n" +
                "Content-Type: application/octet-stream\r\n" +
                "Content-Length: $length\r\n" +
                "Connection: keep-alive\r\n\r\n"
            conn.output.write(header.toByteArray(Charsets.US_ASCII))

            streamSource(
                transferId = transferId,
                fileId = fileId,
                source = source,
                offset = if (offset < 0) 0L else offset,
                length = length,
                out = conn.output,
                onReported = onReported,
            )
            conn.output.flush()

            val statusLine = readLine(conn.input) ?: throw IOException("Empty HTTP response")
            val parts = statusLine.split(' ')
            if (parts.size < 2) throw IOException("Malformed HTTP status line")
            val status = parts[1].toIntOrNull() ?: throw IOException("Invalid HTTP status")

            var responseLength = -1L
            var connectionHeader = ""
            while (true) {
                val line = readLine(conn.input) ?: throw IOException("Truncated HTTP headers")
                if (line.isEmpty()) break
                val colon = line.indexOf(':')
                if (colon > 0) {
                    val key = line.substring(0, colon).trim().lowercase()
                    val value = line.substring(colon + 1).trim()
                    if (key == "content-length") responseLength = value.toLongOrNull() ?: -1L
                    if (key == "connection") connectionHeader = value.lowercase()
                }
            }
            if (responseLength > 0 && responseLength <= 64 * 1024) {
                var remaining = responseLength
                val drainBuf = ByteArray(1024)
                while (remaining > 0) {
                    val n = conn.input.read(drainBuf, 0, min(drainBuf.size.toLong(), remaining).toInt())
                    if (n < 0) break
                    remaining -= n
                }
            }

            keepAlive = status == 200 &&
                responseLength == 0L &&
                connectionHeader != "close" &&
                !socket.isClosed &&
                !cancelled.contains(transferId)
            return status
        } finally {
            untrackSocket(transferId, bucket, socket)
            if (keepAlive) {
                returnConn(poolKey, conn)
            } else {
                closeQuietly(socket)
            }
        }
    }

    private fun trackSocket(transferId: String, socket: SSLSocket): MutableSet<SSLSocket> {
        val bucket = activeSockets.computeIfAbsent(transferId) {
            Collections.newSetFromMap(ConcurrentHashMap())
        }
        bucket.add(socket)
        if (cancelled.contains(transferId)) {
            bucket.remove(socket)
            closeQuietly(socket)
            throw CancelledException()
        }
        return bucket
    }

    private fun untrackSocket(
        transferId: String,
        bucket: MutableSet<SSLSocket>,
        socket: SSLSocket,
    ) {
        bucket.remove(socket)
        if (bucket.isEmpty()) activeSockets.remove(transferId, bucket)
    }

    private fun borrowConn(poolKey: String): PooledConn? {
        val deque = idleConns[poolKey] ?: return null
        val now = System.nanoTime() / 1_000_000
        synchronized(deque) {
            while (deque.isNotEmpty()) {
                val conn = deque.removeLast()
                if (!conn.socket.isClosed && now - conn.pooledAtMs < POOL_IDLE_MS) {
                    return conn
                }
                closeQuietly(conn.socket)
            }
        }
        return null
    }

    private fun returnConn(poolKey: String, conn: PooledConn) {
        val deque = idleConns.computeIfAbsent(poolKey) { ArrayDeque() }
        val updated = conn.copy(pooledAtMs = System.nanoTime() / 1_000_000)
        synchronized(deque) {
            while (deque.size >= MAX_WORKERS) {
                closeQuietly(deque.removeFirst().socket)
            }
            deque.addLast(updated)
        }
    }

    private fun closeQuietly(socket: SSLSocket) {
        try {
            socket.close()
        } catch (_: Exception) {
        }
    }

    private fun streamSource(
        transferId: String,
        fileId: String,
        source: String,
        offset: Long,
        length: Long,
        out: BufferedOutputStream,
        onReported: () -> Unit,
    ) {
        if (length == 0L) return
        if (source.startsWith("content://")) {
            val pfd = context.contentResolver.openFileDescriptor(Uri.parse(source), "r")
                ?: throw IOException("Cannot open content URI")
            pfd.use { descriptor ->
                FileInputStream(descriptor.fileDescriptor).use { fis ->
                    streamChannel(transferId, fileId, fis.channel, offset, length, out, onReported)
                }
            }
        } else {
            RandomAccessFile(source, "r").use { raf ->
                streamChannel(transferId, fileId, raf.channel, offset, length, out, onReported)
            }
        }
    }

    private fun streamChannel(
        transferId: String,
        fileId: String,
        channel: FileChannel,
        offset: Long,
        length: Long,
        out: BufferedOutputStream,
        onReported: () -> Unit,
    ) {
        val bytes = ByteArray(COPY_BUFFER)
        var sent = 0L
        var unreported = 0L
        var lastReportMs = System.nanoTime() / 1_000_000

        while (sent < length) {
            if (cancelled.contains(transferId)) throw CancelledException()
            val want = min(bytes.size.toLong(), length - sent).toInt()
            val buf = ByteBuffer.wrap(bytes, 0, want)
            val n = channel.read(buf, offset + sent)
            if (n <= 0) throw IOException("Unexpected EOF while reading source")
            out.write(bytes, 0, n)
            sent += n
            unreported += n

            val now = System.nanoTime() / 1_000_000
            if (now - lastReportMs >= PROGRESS_INTERVAL_MS) {
                onReported()
                onProgress(transferId, fileId, unreported)
                unreported = 0L
                lastReportMs = now
            }
        }
        if (unreported > 0L) {
            onReported()
            onProgress(transferId, fileId, unreported)
        }
    }

    private fun enc(value: String): String = URLEncoder.encode(value, "UTF-8")

    private fun readLine(input: InputStream): String? {
        val sb = StringBuilder()
        while (true) {
            val b = input.read()
            if (b == -1) return if (sb.isEmpty()) null else sb.toString()
            if (b == '\n'.code) return sb.toString()
            if (b != '\r'.code) sb.append(b.toChar())
            if (sb.length > 4096) throw IOException("Response line too long")
        }
    }

    private class CancelledException : Exception()

    private class PinnedTrustManager(private val expectedSha256Hex: String) : X509TrustManager {
        override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {
            throw CertificateException("Client auth unsupported")
        }

        override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
            val cert = chain?.firstOrNull() ?: throw CertificateException("Empty server certificate chain")
            val digest = MessageDigest.getInstance("SHA-256").digest(cert.encoded)
            val actual = digest.joinToString("") { "%02x".format(it) }
            if (!MessageDigest.isEqual(actual.toByteArray(), expectedSha256Hex.toByteArray())) {
                throw CertificateException("Certificate fingerprint mismatch")
            }
        }

        override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
    }

    companion object {
        const val STATUS_CANCELLED = -1
        const val STATUS_IO_ERROR = -2
        const val STATUS_TLS_ERROR = -3

        private const val UPLOAD_PATH = "/api/localsend/v2/upload"
        private const val MAX_WORKERS = 6
        private const val COPY_BUFFER = 256 * 1024
        private const val CONNECT_TIMEOUT_MS = 15_000
        private const val IO_TIMEOUT_MS = 30_000
        private const val PROGRESS_INTERVAL_MS = 150L
        private const val POOL_IDLE_MS = 25_000L
    }
}
