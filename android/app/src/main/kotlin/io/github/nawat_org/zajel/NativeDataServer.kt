package io.github.nawat_org.zajel

import android.content.Context
import android.net.Uri
import android.util.Base64
import java.io.BufferedInputStream
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.io.RandomAccessFile
import java.net.URLDecoder
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.security.KeyFactory
import java.security.KeyStore
import java.security.MessageDigest
import java.security.cert.CertificateFactory
import java.security.spec.PKCS8EncodedKeySpec
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ExecutorService
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.SynchronousQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import javax.net.ssl.KeyManager
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLServerSocket
import javax.net.ssl.SSLSocket
import kotlin.math.min

/**
 * The Android data path of Zajel's chunked upload.
 *
 * A small HTTPS server that does one job: take `POST /api/localsend/v2/upload`
 * requests carrying a chunk of a file and write the body to disk at the given
 * offset with [FileChannel]. The bytes go from the socket to the file without
 * ever entering Dart.
 *
 * Dart stays in charge of who may upload: it calls [register] for each
 * accepted file and is told after every chunk through [onChunk], whose answer
 * becomes the HTTP status. Requests for anything that was not registered, or
 * with a wrong token or from another address, are refused.
 */
class NativeDataServer(
    private val context: Context,
    /** (sessionId, fileId, offset, length, reply). Must call [reply] with an HTTP status. */
    private val onChunk: (String, String, Long, Long, (Int) -> Unit) -> Unit,
    /** (sessionId, fileId, bytes of this file in chunks still arriving). Called a few times a second. */
    private val onProgress: (String, String, Long) -> Unit = { _, _, _ -> },
) {
    private class Upload(
        val sessionId: String,
        val fileId: String,
        val token: String,
        val path: String,
        val size: Long,
        val senderAddress: String,
    ) {
        /** Bytes received in chunks that have not been reported to Dart as finished yet. */
        val live = AtomicLong(0)
        val lastReportMs = AtomicLong(0)
    }

    private val uploads = ConcurrentHashMap<String, Upload>()
    @Volatile private var server: SSLServerSocket? = null
    private var pool: ExecutorService? = null

    /** Starts listening on a free port and returns it. */
    @Synchronized
    fun start(certificatePem: String, privateKeyPem: String): Int {
        stop()
        val context = SSLContext.getInstance("TLS")
        context.init(keyManagers(certificatePem, privateKeyPem), null, null)
        val socket = context.serverSocketFactory.createServerSocket(0) as SSLServerSocket
        socket.reuseAddress = true
        val modern = arrayOf("TLSv1.3", "TLSv1.2").filter { it in socket.supportedProtocols }.toTypedArray()
        if (modern.isNotEmpty()) socket.enabledProtocols = modern
        // Bounded pool: one thread for the accept loop plus up to MAX_CONNECTIONS
        // connections, each served at once on its own thread, so a LAN peer
        // cannot exhaust memory. No queue: a queued connection would wait
        // behind a keep-alive one (the sender's parallel pieces would then
        // run one at a time), so one past the limit is refused instead.
        val executor = ThreadPoolExecutor(
            0,
            MAX_CONNECTIONS + 1,
            30L,
            TimeUnit.SECONDS,
            SynchronousQueue(),
        )
        pool = executor
        server = socket
        executor.execute { acceptLoop(socket, executor) }
        return socket.localPort
    }

    fun register(
        sessionId: String,
        fileId: String,
        token: String,
        path: String,
        size: Long,
        senderAddress: String,
    ) {
        uploads[key(sessionId, fileId)] = Upload(sessionId, fileId, token, path, size, senderAddress)
    }

    fun unregisterSession(sessionId: String) {
        uploads.keys.removeAll { it.startsWith("$sessionId|") }
    }

    @Synchronized
    fun stop() {
        try {
            server?.close()
        } catch (_: IOException) {
        }
        server = null
        pool?.shutdownNow()
        pool = null
        uploads.clear()
    }

    private fun key(sessionId: String, fileId: String) = "$sessionId|$fileId"

    private fun acceptLoop(socket: SSLServerSocket, executor: ExecutorService) {
        while (!socket.isClosed) {
            val client = try {
                socket.accept() as SSLSocket
            } catch (_: IOException) {
                return
            }
            try {
                executor.execute { handle(client) }
            } catch (_: RejectedExecutionException) {
                // Too many connections at once: refuse this one, keep serving.
                try {
                    client.close()
                } catch (_: IOException) {
                }
            }
        }
    }

    private fun handle(socket: SSLSocket) {
        try {
            socket.use {
                it.soTimeout = IDLE_TIMEOUT_MS
                it.tcpNoDelay = true
                // The receive buffer is left to the system: setting it by hand
                // switches off TCP's automatic tuning, which costs speed on
                // slower or longer paths (two phones behind one router).
                val input = BufferedInputStream(it.inputStream, 64 * 1024)
                val remote = (it.inetAddress.hostAddress ?: "").substringBefore('%')
                while (serveOne(input, it.outputStream, remote)) {
                    // Keep-alive: the sender reuses one connection for many chunks.
                }
            }
        } catch (_: IOException) {
            // Connection dropped or timed out. The sender retries the chunk.
        }
    }

    /** Handles one request. Returns true if the connection can serve another. */
    private fun serveOne(input: InputStream, output: OutputStream, remote: String): Boolean {
        val requestLine = readLine(input) ?: return false
        val parts = requestLine.split(' ')
        if (parts.size < 3) return reply(output, 400, keepAlive = false)

        val headers = HashMap<String, String>()
        while (true) {
            val line = readLine(input) ?: return false
            if (line.isEmpty()) break
            val colon = line.indexOf(':')
            if (colon > 0) headers[line.substring(0, colon).trim().lowercase()] = line.substring(colon + 1).trim()
            if (headers.size > MAX_HEADERS) return false
        }

        if (parts[0] != "POST") return reply(output, 405, keepAlive = false)
        val target = parts[1]
        val path = target.substringBefore('?')
        if (path != UPLOAD_PATH) return reply(output, 404, keepAlive = false)

        val query = parseQuery(target.substringAfter('?', ""))
            ?: return reply(output, 400, keepAlive = false)
        val length = headers["content-length"]?.toLongOrNull() ?: return reply(output, 411, keepAlive = false)
        val sessionId = query["sessionId"]
        val fileId = query["fileId"]
        val token = query["token"]
        val offset = query["offset"]?.toLongOrNull()
        if (sessionId == null || fileId == null || token == null || offset == null) {
            return reply(output, 400, keepAlive = false)
        }

        val upload = uploads[key(sessionId, fileId)]
        if (upload == null ||
            !MessageDigest.isEqual(token.toByteArray(), upload.token.toByteArray()) ||
            upload.senderAddress != remote
        ) {
            return reply(output, 403, keepAlive = false)
        }
        if (offset < 0 || length <= 0 || offset + length > upload.size) {
            return reply(output, 400, keepAlive = false)
        }

        // The body goes socket -> file (or directly into a pending MediaStore
        // content:// URI on Android 10+, avoiding double disk I/O — AUDIT.md B3).
        writeChunkBody(upload, input, offset, length)

        // If the session was cancelled and unregistered while this chunk was
        // writing, delete the recreated part file so no orphan stays on disk.
        if (uploads[key(sessionId, fileId)] !== upload) {
            if (!upload.path.startsWith("content://")) {
                try {
                    File(upload.path).delete()
                } catch (_: Exception) {
                }
            }
            return reply(output, 403, keepAlive = false)
        }

        val status = askDart(upload, offset, length)
        return reply(output, status, keepAlive = status == 200)
    }

    private fun writeChunkBody(upload: Upload, input: InputStream, offset: Long, length: Long) {
        if (upload.path.startsWith("content://")) {
            val pfd = context.contentResolver.openFileDescriptor(Uri.parse(upload.path), "rw")
                ?: throw IOException("cannot open pending MediaStore URI")
            pfd.use { descriptor ->
                FileOutputStream(descriptor.fileDescriptor).use { fos ->
                    copyToChannel(upload, input, fos.channel, offset, length)
                }
            }
        } else {
            RandomAccessFile(upload.path, "rw").use { file ->
                copyToChannel(upload, input, file.channel, offset, length)
            }
        }
    }

    private fun copyToChannel(
        upload: Upload,
        input: InputStream,
        channel: FileChannel,
        offset: Long,
        length: Long,
    ) {
        val buffer = ByteArray(COPY_BUFFER)
        var written = 0L
        try {
            while (written < length) {
                val want = min(buffer.size.toLong(), length - written).toInt()
                // Fill the block before writing: a read returns one TLS
                // record (16 KB at most), and one disk write per record is
                // many small writes.
                var filled = 0
                while (filled < want) {
                    val n = input.read(buffer, filled, want - filled)
                    if (n < 0) throw IOException("sender closed mid-chunk")
                    filled += n
                }
                writeFully(channel, ByteBuffer.wrap(buffer, 0, filled), offset + written)
                written += filled
                upload.live.addAndGet(filled.toLong())
                reportProgress(upload)
            }
        } finally {
            // From here the chunk counts as finished (or is thrown away): Dart
            // adds it to what it already holds when it hears about the chunk.
            upload.live.addAndGet(-written)
        }
    }

    /** Tells Dart how much is in flight, at most every [PROGRESS_INTERVAL_MS]. */
    private fun reportProgress(upload: Upload) {
        val now = System.nanoTime() / 1_000_000
        val last = upload.lastReportMs.get()
        if (now - last < PROGRESS_INTERVAL_MS || !upload.lastReportMs.compareAndSet(last, now)) return
        onProgress(upload.sessionId, upload.fileId, upload.live.get())
    }

    private fun askDart(upload: Upload, offset: Long, length: Long): Int {
        val answer = AtomicInteger(500)
        val latch = CountDownLatch(1)
        onChunk(upload.sessionId, upload.fileId, offset, length) { status ->
            answer.set(status)
            latch.countDown()
        }
        if (!latch.await(DART_REPLY_TIMEOUT_S, TimeUnit.SECONDS)) return 500
        return answer.get()
    }

    private fun writeFully(channel: FileChannel, buffer: ByteBuffer, position: Long) {
        var at = position
        while (buffer.hasRemaining()) at += channel.write(buffer, at)
    }

    private fun reply(output: OutputStream, status: Int, keepAlive: Boolean): Boolean {
        val reason = when (status) {
            200 -> "OK"
            400 -> "Bad Request"
            403 -> "Forbidden"
            404 -> "Not Found"
            405 -> "Method Not Allowed"
            411 -> "Length Required"
            422 -> "Unprocessable Entity"
            else -> "Error"
        }
        val connection = if (keepAlive) "keep-alive" else "close"
        output.write("HTTP/1.1 $status $reason\r\nContent-Length: 0\r\nConnection: $connection\r\n\r\n".toByteArray())
        output.flush()
        return keepAlive
    }

    private fun readLine(input: InputStream): String? {
        val line = StringBuilder()
        while (true) {
            val b = input.read()
            if (b == -1) return if (line.isEmpty()) null else throw IOException("unexpected end of stream")
            if (b == '\n'.code) return line.toString()
            if (b != '\r'.code) line.append(b.toChar())
            if (line.length > MAX_LINE) throw IOException("header line too long")
        }
    }

    private fun parseQuery(raw: String): Map<String, String>? {
        if (raw.isEmpty()) return emptyMap()
        val result = HashMap<String, String>()
        for (pair in raw.split('&')) {
            val eq = pair.indexOf('=')
            if (eq <= 0) continue
            try {
                result[URLDecoder.decode(pair.substring(0, eq), "UTF-8")] =
                    URLDecoder.decode(pair.substring(eq + 1), "UTF-8")
            } catch (_: IllegalArgumentException) {
                return null
            }
        }
        return result
    }

    private fun keyManagers(certificatePem: String, privateKeyPem: String): Array<KeyManager> {
        val certificate = CertificateFactory.getInstance("X.509")
            .generateCertificate(ByteArrayInputStream(certificatePem.toByteArray()))
        val keyBytes = Base64.decode(pemBody(privateKeyPem), Base64.DEFAULT)
        val privateKey = KeyFactory.getInstance("RSA").generatePrivate(PKCS8EncodedKeySpec(keyBytes))

        val store = KeyStore.getInstance("PKCS12")
        store.load(null, null)
        store.setKeyEntry("zajel", privateKey, CharArray(0), arrayOf(certificate))
        val factory = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm())
        factory.init(store, CharArray(0))
        return factory.keyManagers
    }

    private fun pemBody(pem: String): String =
        pem.lines().map { it.trim() }.filter { it.isNotEmpty() && !it.startsWith("-----") }.joinToString("")

    companion object {
        private const val UPLOAD_PATH = "/api/localsend/v2/upload"
        private const val IDLE_TIMEOUT_MS = 30_000
        private const val COPY_BUFFER = 256 * 1024
        private const val PROGRESS_INTERVAL_MS = 200L
        private const val MAX_LINE = 8192
        private const val MAX_HEADERS = 64
        private const val MAX_CONNECTIONS = 16
        private const val DART_REPLY_TIMEOUT_S = 60L
    }
}
