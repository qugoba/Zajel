package io.github.nawat_org.zajel

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.StatFs
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

private const val INCOMING_CHANNEL = "zajel_incoming"
private const val INCOMING_NOTIFICATION = 5320
private const val ACTION_ACCEPT_INCOMING = "io.github.nawat_org.zajel.ACTION_ACCEPT_INCOMING"
private const val ACTION_DECLINE_INCOMING = "io.github.nawat_org.zajel.ACTION_DECLINE_INCOMING"

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val main = Handler(Looper.getMainLooper())
        val platform = PlatformApiImpl(
            applicationContext,
            this,
            launchDocumentPicker = { done -> openDocumentPicker(done) },
        )
        platformApi = platform
        PlatformApi.setUp(messenger, platform)

        // Incoming notification Accept/Decline action receiver (non-exported).
        val incomingCallbacks = IncomingActionCallbacks(messenger)
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(ctx: Context?, intent: Intent?) {
                val action = intent?.action ?: return
                val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                manager.cancel(INCOMING_NOTIFICATION)
                when (action) {
                    ACTION_ACCEPT_INCOMING -> main.post { incomingCallbacks.onIncomingAction(true) { } }
                    ACTION_DECLINE_INCOMING -> main.post { incomingCallbacks.onIncomingAction(false) { } }
                }
            }
        }
        incomingActionReceiver = receiver
        val filter = IntentFilter().apply {
            addAction(ACTION_ACCEPT_INCOMING)
            addAction(ACTION_DECLINE_INCOMING)
        }
        ContextCompat.registerReceiver(this, receiver, filter, ContextCompat.RECEIVER_NOT_EXPORTED)

        // Flutter's channels must be used from the main thread, while the data
        // server works on its own threads, so callbacks hop over.
        val callbacks = NativeDataCallbacks(messenger)
        dataServer = NativeDataServer(
            context = applicationContext,
            onChunk = { sessionId, fileId, offset, length, reply ->
                main.post {
                    callbacks.onNativeChunk(sessionId, fileId, offset, length) { result ->
                        reply(result.fold({ it.toInt() }, { 500 }))
                    }
                }
            },
            onProgress = { sessionId, fileId, liveBytes ->
                main.post { callbacks.onNativeProgress(sessionId, fileId, liveBytes) { } }
            },
        )
        sendClient = NativeSendClient(
            context = applicationContext,
            onProgress = { transferId, fileId, bytesDelta ->
                main.post { callbacks.onNativeSendProgress(transferId, fileId, bytesDelta) { } }
            },
        )
        NativeDataApi.setUp(messenger, NativeDataApiImpl(dataServer!!, sendClient!!, main))

        val transportEvents = TransportEvents(messenger)
        val transport = WifiTransport(
            applicationContext,
            askPermissions = { permissions, done -> requestWifiPermissions(permissions, done) },
            onHotspotStopped = { transportEvents.onHotspotStopped { } },
        )
        wifiTransport = transport
        TransportApi.setUp(messenger, transport)
    }

    @Suppress("DEPRECATION")
    private fun openDocumentPicker(done: (List<Uri>) -> Unit) {
        pendingDocumentPick?.invoke(emptyList())
        pendingDocumentPick = done
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
            )
        }
        try {
            startActivityForResult(intent, PICK_DOCUMENTS_REQUEST)
        } catch (_: Exception) {
            pendingDocumentPick = null
            done(emptyList())
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == PICK_DOCUMENTS_REQUEST) {
            val callback = pendingDocumentPick
            pendingDocumentPick = null
            if (callback == null) return
            if (resultCode != Activity.RESULT_OK || data == null) {
                callback(emptyList())
                return
            }
            val uris = ArrayList<Uri>()
            val clip = data.clipData
            if (clip != null) {
                for (i in 0 until clip.itemCount) {
                    clip.getItemAt(i)?.uri?.let { uris.add(it) }
                }
            } else {
                data.data?.let { uris.add(it) }
            }
            for (uri in uris) {
                try {
                    contentResolver.takePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION,
                    )
                } catch (_: Exception) {
                    // Temporary read grant still covers the active session.
                }
            }
            callback(uris)
        }
    }

    /** Asks for runtime permissions and reports the outcome to [done]. */
    private fun requestWifiPermissions(permissions: Array<String>, done: (Boolean) -> Unit) {
        val missing = permissions.filter {
            ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isEmpty()) {
            done(true)
            return
        }
        pendingPermission?.invoke(false) // a newer request replaces an unanswered one
        pendingPermission = done
        ActivityCompat.requestPermissions(this, missing.toTypedArray(), WIFI_PERMISSION_REQUEST)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == WIFI_PERMISSION_REQUEST) {
            val granted = grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            pendingPermission?.invoke(granted)
            pendingPermission = null
        }
    }

    override fun onDestroy() {
        incomingActionReceiver?.let {
            try {
                unregisterReceiver(it)
            } catch (_: Exception) {
            }
        }
        incomingActionReceiver = null
        wifiTransport?.let {
            it.stopHotspot()
            it.leaveNetwork()
            it.stopDirectReceiver()
            it.disconnectDirect()
        }
        dataServer?.stop()
        sendClient?.shutdown()
        sendClient = null
        platformApi?.dispose()
        platformApi = null
        // The transfer lives in this activity's Flutter engine: once it is gone
        // nothing is being transferred, so the service must not keep its
        // notification, Wi-Fi lock and wake lock.
        stopService(Intent(this, TransferService::class.java))
        super.onDestroy()
    }

    private var platformApi: PlatformApiImpl? = null
    private var dataServer: NativeDataServer? = null
    private var sendClient: NativeSendClient? = null
    private var wifiTransport: WifiTransport? = null
    private var incomingActionReceiver: BroadcastReceiver? = null
    private var pendingPermission: ((Boolean) -> Unit)? = null
    private var pendingDocumentPick: ((List<Uri>) -> Unit)? = null

    private companion object {
        const val WIFI_PERMISSION_REQUEST = 5318
        const val PICK_DOCUMENTS_REQUEST = 5319
    }
}

private class NativeDataApiImpl(
    private val server: NativeDataServer,
    private val sender: NativeSendClient,
    private val mainHandler: Handler,
) : NativeDataApi {
    override fun startDataServer(certificatePem: String, privateKeyPem: String): Long =
        server.start(certificatePem, privateKeyPem).toLong()

    override fun registerUpload(
        sessionId: String,
        fileId: String,
        token: String,
        path: String,
        size: Long,
        senderAddress: String,
    ) = server.register(sessionId, fileId, token, path, size, senderAddress)

    override fun unregisterSession(sessionId: String) = server.unregisterSession(sessionId)

    override fun stopDataServer() = server.stop()

    override fun uploadNativeSlice(
        transferId: String,
        host: String,
        port: Long,
        expectedFingerprint: String,
        sessionId: String,
        fileId: String,
        token: String,
        source: String,
        offset: Long,
        length: Long,
        sendOffsetParam: Boolean,
        callback: (Result<Long>) -> Unit,
    ) {
        sender.uploadSlice(
            transferId = transferId,
            host = host,
            port = port.toInt(),
            expectedFingerprint = expectedFingerprint,
            sessionId = sessionId,
            fileId = fileId,
            token = token,
            source = source,
            offset = offset,
            length = length,
            sendOffsetParam = sendOffsetParam,
        ) { status ->
            mainHandler.post { callback(Result.success(status.toLong())) }
        }
    }

    override fun cancelNativeSend(transferId: String) = sender.cancel(transferId)
}

private const val COPY_BUFFER = 1 shl 20

private class PlatformApiImpl(
    private val context: Context,
    private val activity: Activity,
    private val launchDocumentPicker: ((List<Uri>) -> Unit) -> Unit,
) : PlatformApi {
    private var multicastLock: WifiManager.MulticastLock? = null

    override fun setKeepScreenOn(keepOn: Boolean) {
        activity.runOnUiThread {
            val flag = android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
            if (keepOn) activity.window.addFlags(flag) else activity.window.clearFlags(flag)
        }
    }

    override fun getDeviceInfo(): NativeDeviceInfo =
        NativeDeviceInfo(model = Build.MODEL, sdkInt = Build.VERSION.SDK_INT.toLong())

    override fun startTransferService(title: String, text: String) {
        val intent = Intent(context, TransferService::class.java)
            .putExtra(TransferService.EXTRA_TITLE, title)
            .putExtra(TransferService.EXTRA_TEXT, text)
        ContextCompat.startForegroundService(context, intent)
    }

    override fun stopTransferService() {
        context.stopService(Intent(context, TransferService::class.java))
    }

    override fun requestNotificationPermission() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val granted = ContextCompat.checkSelfPermission(
            activity,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            ActivityCompat.requestPermissions(activity, arrayOf(Manifest.permission.POST_NOTIFICATIONS), 5317)
        }
    }

    @Suppress("DEPRECATION")
    override fun showIncomingNotification(
        title: String,
        text: String,
        acceptLabel: String,
        declineLabel: String,
    ) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (!manager.areNotificationsEnabled()) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(INCOMING_CHANNEL, title, NotificationManager.IMPORTANCE_HIGH),
            )
        }
        // Tapping brings this activity back; the accept dialog is already there.
        val open = Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val pending = PendingIntent.getActivity(
            context,
            0,
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val acceptPending = PendingIntent.getBroadcast(
            context,
            1,
            Intent(ACTION_ACCEPT_INCOMING).setPackage(context.packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val declinePending = PendingIntent.getBroadcast(
            context,
            2,
            Intent(ACTION_DECLINE_INCOMING).setPackage(context.packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, INCOMING_CHANNEL)
        } else {
            Notification.Builder(context).setPriority(Notification.PRIORITY_HIGH)
        }
        manager.notify(
            INCOMING_NOTIFICATION,
            builder
                .setContentTitle(title)
                .setContentText(text)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentIntent(pending)
                .addAction(
                    Notification.Action.Builder(
                        null,
                        acceptLabel,
                        acceptPending,
                    ).build(),
                )
                .addAction(
                    Notification.Action.Builder(
                        null,
                        declineLabel,
                        declinePending,
                    ).build(),
                )
                .setAutoCancel(true)
                .build(),
        )
    }

    override fun cancelIncomingNotification() {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancel(INCOMING_NOTIFICATION)
    }

    override fun freeBytes(path: String): Long? = try {
        StatFs(path).availableBytes
    } catch (_: Exception) {
        null
    }

    override fun getProcessCpuTimeMs(): Long = Process.getElapsedCpuTime()
    private val iconExecutor = Executors.newFixedThreadPool(2)
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun getAppIcon(packageName: String, sizePx: Long, callback: (Result<ByteArray?>) -> Unit) {
        iconExecutor.execute {
            val bytes = try {
                renderIcon(packageName, sizePx.toInt().coerceIn(16, 256))
            } catch (_: Exception) {
                null
            }
            mainHandler.post { callback(Result.success(bytes)) }
        }
    }

    private val ioExecutor = Executors.newSingleThreadExecutor()

    fun dispose() {
        setMulticastLock(false)
        iconExecutor.shutdownNow()
        ioExecutor.shutdownNow()
    }

    override fun publishFile(
        path: String,
        displayName: String,
        mimeType: String,
        callback: (Result<String?>) -> Unit,
    ) {
        ioExecutor.execute {
            val uri = try {
                publish(File(path), displayName, mimeType)
            } catch (_: Exception) {
                null
            }
            mainHandler.post { callback(Result.success(uri)) }
        }
    }

    override fun preparePublicFile(
        displayName: String,
        mimeType: String,
        lastModifiedMs: Long?,
        callback: (Result<String?>) -> Unit,
    ) {
        ioExecutor.execute {
            val uri = try {
                createPendingMediaStoreUri(displayName, mimeType, lastModifiedMs ?: 0L)?.toString()
            } catch (_: Exception) {
                null
            }
            mainHandler.post { callback(Result.success(uri)) }
        }
    }

    override fun finishPublicFile(
        uri: String,
        keep: Boolean,
        callback: (Result<Boolean>) -> Unit,
    ) {
        ioExecutor.execute {
            val ok = try {
                if (!uri.startsWith("content://")) {
                    false
                } else {
                    val parsed = Uri.parse(uri)
                    val resolver = context.contentResolver
                    if (keep) {
                        val values = ContentValues().apply {
                            put(MediaStore.MediaColumns.IS_PENDING, 0)
                        }
                        resolver.update(parsed, values, null, null) >= 0
                    } else {
                        resolver.delete(parsed, null, null) >= 0
                    }
                }
            } catch (_: Exception) {
                false
            }
            mainHandler.post { callback(Result.success(ok)) }
        }
    }

    override fun pickDocumentFiles(callback: (Result<List<NativePickedFile>>) -> Unit) {
        activity.runOnUiThread {
            launchDocumentPicker { uris ->
                if (uris.isEmpty()) {
                    mainHandler.post { callback(Result.success(emptyList())) }
                    return@launchDocumentPicker
                }
                ioExecutor.execute {
                    val picked = uris.mapNotNull { queryPickedFile(it) }
                    mainHandler.post { callback(Result.success(picked)) }
                }
            }
        }
    }

    private fun queryPickedFile(uri: Uri): NativePickedFile? {
        val resolver = context.contentResolver
        var name = uri.lastPathSegment?.substringAfterLast('/') ?: "file"
        var size = -1L
        var modifiedMs: Long? = null
        val projection = arrayOf(
            OpenableColumns.DISPLAY_NAME,
            OpenableColumns.SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )
        try {
            resolver.query(uri, projection, null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (nameIdx >= 0 && !cursor.isNull(nameIdx)) {
                        val candidate = cursor.getString(nameIdx)
                        if (!candidate.isNullOrBlank()) name = candidate
                    }
                    val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                        size = cursor.getLong(sizeIdx)
                    }
                    val modIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
                    if (modIdx >= 0 && !cursor.isNull(modIdx)) {
                        val m = cursor.getLong(modIdx)
                        if (m > 0) modifiedMs = m
                    }
                }
            }
        } catch (_: Exception) {
        }
        if (size < 0) {
            size = try {
                resolver.openAssetFileDescriptor(uri, "r")?.use { it.length } ?: -1L
            } catch (_: Exception) {
                -1L
            }
        }
        if (size < 0) return null
        val mime = resolver.getType(uri) ?: "application/octet-stream"
        return NativePickedFile(
            uri = uri.toString(),
            name = name,
            size = size,
            mimeType = mime,
            lastModifiedMs = modifiedMs,
        )
    }

    private fun createPendingMediaStoreUri(
        displayName: String,
        mimeType: String,
        originalDate: Long,
    ): Uri? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null // stays in the app folder

        val volume = MediaStore.VOLUME_EXTERNAL_PRIMARY
        val (collection, folder) = when {
            mimeType.startsWith("image/") -> MediaStore.Images.Media.getContentUri(volume) to Environment.DIRECTORY_PICTURES
            mimeType.startsWith("video/") -> MediaStore.Video.Media.getContentUri(volume) to Environment.DIRECTORY_MOVIES
            mimeType.startsWith("audio/") -> MediaStore.Audio.Media.getContentUri(volume) to Environment.DIRECTORY_MUSIC
            else -> MediaStore.Downloads.getContentUri(volume) to Environment.DIRECTORY_DOWNLOADS
        }

        // A sender may keep its folder structure ("trip/day1/a.jpg").
        val parts = displayName.split('/').filter { it.isNotEmpty() }
        val fileName = parts.lastOrNull() ?: return null
        val subFolder = parts.dropLast(1).joinToString("/")
        val relative = listOf(folder, "Zajel", subFolder).filter { it.isNotEmpty() }.joinToString("/")

        // The receiver gave the file the date it had on the sender. The copy in
        // the public folder is new, so that date goes along as "date taken",
        // which the gallery sorts by (a photo with its own EXIF date keeps that).
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
            put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
            put(MediaStore.MediaColumns.RELATIVE_PATH, relative)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
            if (originalDate > 0 && (mimeType.startsWith("image/") || mimeType.startsWith("video/"))) {
                put(MediaStore.MediaColumns.DATE_TAKEN, originalDate)
            }
        }
        return context.contentResolver.insert(collection, values)
    }

    /**
     * Copies [source] into a public MediaStore collection and deletes the
     * private copy. Photos go to Pictures, videos to Movies, audio to Music and
     * everything else to Download, always under a "Zajel" folder. The file is
     * hidden ("pending") until the copy is complete, so no half file shows up.
     */
    private fun publish(source: File, displayName: String, mimeType: String): String? {
        val uri = createPendingMediaStoreUri(displayName, mimeType, source.lastModified()) ?: return null
        val resolver = context.contentResolver
        try {
            val out = resolver.openOutputStream(uri) ?: throw IOException("cannot open $uri")
            out.use { stream -> source.inputStream().use { it.copyTo(stream, COPY_BUFFER) } }
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            resolver.update(uri, values, null, null)
            source.delete()
            return uri.toString()
        } catch (e: Exception) {
            resolver.delete(uri, null, null) // never leave a broken file behind
            throw e
        }
    }

    override fun openPublished(uri: String, mimeType: String): Boolean {
        if (!uri.startsWith("content://")) return false
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(Uri.parse(uri), mimeType)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            context.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    override fun getWifiInfo(): NativeWifiInfo? {
        val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        val info = wifi.connectionInfo ?: return null
        if (info.networkId == -1 && info.frequency <= 0) return null
        return NativeWifiInfo(
            frequencyMhz = info.frequency.toLong(),
            linkSpeedMbps = info.linkSpeed.toLong(),
            rssiDbm = info.rssi.toLong(),
        )
    }

    /** Draws the app's icon (adaptive icons included) onto a square bitmap. */
    private fun renderIcon(packageName: String, size: Int): ByteArray {
        val drawable = context.packageManager.getApplicationIcon(packageName)
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        drawable.setBounds(0, 0, size, size)
        drawable.draw(Canvas(bitmap))
        return ByteArrayOutputStream().use {
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)
            bitmap.recycle()
            it.toByteArray()
        }
    }


    @Suppress("DEPRECATION")
    override fun listInstalledApps(callback: (Result<List<NativeAppInfo>>) -> Unit) {
        // Off the main thread: with many apps this takes long enough to freeze
        // the screen for a moment.
        ioExecutor.execute {
            val apps = try {
                queryInstalledApps()
            } catch (_: Exception) {
                emptyList()
            }
            mainHandler.post { callback(Result.success(apps)) }
        }
    }

    private fun queryInstalledApps(): List<NativeAppInfo> {
        val pm = context.packageManager
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        return pm.queryIntentActivities(launcher, 0)
            .mapNotNull { resolved ->
                val app = resolved.activityInfo.applicationInfo
                val apk = File(app.sourceDir)
                if (!apk.canRead()) {
                    null
                } else {
                    // Apps installed as a bundle have more parts than the base APK.
                    val splits = (app.splitSourceDirs ?: emptyArray()).filter { File(it).canRead() }
                    NativeAppInfo(
                        name = pm.getApplicationLabel(app).toString(),
                        packageName = app.packageName,
                        apkPath = app.sourceDir,
                        size = apk.length() + splits.sumOf { File(it).length() },
                        splitPaths = splits,
                    )
                }
            }
            .distinctBy { it.packageName }
            .sortedBy { it.name.lowercase() }
    }

    override fun setMulticastLock(enabled: Boolean) {
        if (enabled) {
            if (multicastLock?.isHeld == true) return
            val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            multicastLock = wifi.createMulticastLock("zajel-discovery").apply {
                setReferenceCounted(false)
                acquire()
            }
        } else {
            multicastLock?.takeIf { it.isHeld }?.release()
            multicastLock = null
        }
    }
}
