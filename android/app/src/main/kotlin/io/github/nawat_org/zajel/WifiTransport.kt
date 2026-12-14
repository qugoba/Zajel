package io.github.nawat_org.zajel

import android.Manifest
import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiConfiguration
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.net.wifi.p2p.WifiP2pConfig
import android.net.wifi.p2p.WifiP2pDevice
import android.net.wifi.p2p.WifiP2pManager
import android.net.wifi.p2p.nsd.WifiP2pDnsSdServiceInfo
import android.net.wifi.p2p.nsd.WifiP2pDnsSdServiceRequest
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.RequiresApi
import androidx.core.content.ContextCompat
import java.security.SecureRandom

/**
 * The router-free transports: a LocalOnlyHotspot another phone can join, joining
 * such a hotspot, and Wi-Fi Direct with the receiver as group owner.
 *
 * Nothing here moves file bytes. It only creates a network; the normal TLS
 * transfer engine then runs over it. Every failure is reported with one of the
 * codes listed on [TransportApi] so the UI can say what to do.
 */
class WifiTransport(
    private val context: Context,
    /** Asks the activity for permissions; calls back with whether all were granted. */
    private val askPermissions: (Array<String>, (Boolean) -> Unit) -> Unit,
    /**
     * The hotspot or group ended without [stopHotspot] (AUDIT.md, E6). Called
     * on the main thread.
     */
    private val onHotspotStopped: () -> Unit = {},
) : TransportApi {
    private val main = Handler(Looper.getMainLooper())
    private val random = SecureRandom()

    /**
     * What the Wi-Fi code did, step by step, for the exported log of the app (so
     * a problem can be diagnosed without a computer). Never holds a password.
     */
    private val trace = ArrayDeque<String>()

    private fun note(message: String) {
        Log.d(TAG, message)
        synchronized(trace) {
            if (trace.size >= MAX_TRACE) trace.removeFirst()
            trace.addLast(message)
        }
    }

    override fun takeTransportLog(): List<String> = synchronized(trace) {
        val lines = trace.toList()
        trace.clear()
        lines
    }

    private val wifi get() = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private val connectivity get() = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager

    // ---- Permissions and state ------------------------------------------------

    private fun neededPermissions(): Array<String> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            arrayOf(Manifest.permission.NEARBY_WIFI_DEVICES)
        } else {
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
        }

    private fun hasPermissions(): Boolean = neededPermissions().all {
        ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED
    }

    override fun requestWifiPermissions(callback: (Result<Boolean>) -> Unit) {
        askPermissions(neededPermissions()) { granted -> callback(Result.success(granted)) }
    }

    override fun isLocationEnabled(): Boolean {
        // Android 13+ no longer needs location for these features.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) return true
        val manager = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        return manager.isLocationEnabled
    }

    override fun isWifiEnabled(): Boolean = wifi.isWifiEnabled

    override fun supports5GHz(): Boolean = wifi.is5GHzBandSupported

    private fun fail(code: String, message: String): Result<Nothing> =
        Result.failure(FlutterError(code, message, null))

    /** Common checks. Returns an error to report, or null when all is well. */
    private fun precondition(needsWifiOn: Boolean = true): FlutterError? {
        if (!hasPermissions()) return FlutterError("permission_denied", "Wi-Fi permission not granted", null)
        if (!isLocationEnabled()) return FlutterError("location_off", "Location is turned off", null)
        if (needsWifiOn && !isWifiEnabled()) return FlutterError("wifi_off", "Wi-Fi is turned off", null)
        return null
    }

    // ---- LocalOnlyHotspot -----------------------------------------------------

    private var hotspot: WifiManager.LocalOnlyHotspotReservation? = null

    /** True while this device owns a Wi-Fi Direct group made for a QR pairing. */
    private var hotspotGroup = false

    /** Changes on every stop, so an answer for a stopped start is not used. */
    private var hotspotGeneration = 0

    override fun startHotspot(callback: (Result<NativeNetworkInfo>) -> Unit) {
        precondition(needsWifiOn = false)?.let { return callback(Result.failure(it)) }
        stopHotspot()
        val generation = hotspotGeneration
        // The system hotspot's band is Android's choice, and measured transfers
        // ran at about 30 MB/s when it was on 5 GHz but 1 to 7 MB/s on 2.4 GHz.
        // A Wi-Fi Direct group can ask for 5 GHz, and a phone joins it like any
        // network (with the same name and password a QR code carries). So it is
        // tried first; the system hotspot stays the fallback, and the only way
        // when Wi-Fi is off (a group needs it on).
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && isWifiEnabled() && supports5GHz()) {
            startGroupHotspot(generation) { info ->
                when {
                    generation != hotspotGeneration -> callback(fail("failed", "Stopped while starting"))
                    info != null -> callback(Result.success(info))
                    else -> startLocalHotspot(callback)
                }
            }
        } else {
            startLocalHotspot(callback)
        }
    }

    /**
     * Creates a Wi-Fi Direct group on 5 GHz with this app's own name and
     * password, and answers with them once the group exists; null when it
     * could not be made (the caller then uses the system hotspot).
     */
    @SuppressLint("MissingPermission")
    @RequiresApi(Build.VERSION_CODES.Q)
    private fun startGroupHotspot(generation: Int, done: (NativeNetworkInfo?) -> Unit) {
        val manager = p2pManager() ?: return done(null)
        val ch = channel ?: return done(null)
        // A group made for Wi-Fi Direct discovery is replaced by this one, and
        // its advertised service goes with it.
        stopDirectReceiver()

        var finished = false
        fun finish(info: NativeNetworkInfo?) {
            if (finished) return
            finished = true
            done(info)
        }

        val name = "DIRECT-zj-${randomText(6)}"
        val pass = randomText(16)
        val config = WifiP2pConfig.Builder()
            .setNetworkName(name)
            .setPassphrase(pass)
            .enablePersistentMode(false)
            .setGroupOperatingBand(WifiP2pConfig.GROUP_OWNER_BAND_5GHZ)
            .build()

        fun giveUp(why: String) {
            note("hotspot: Wi-Fi Direct group $why, using the system hotspot")
            if (hotspotGroup) {
                hotspotGroup = false
                manager.removeGroup(ch, null)
            }
            finish(null)
        }

        // createGroup's success only means the request was taken: the group
        // exists once the group information names it.
        fun waitForGroup(round: Int) {
            if (generation != hotspotGeneration) return finish(null)
            manager.requestGroupInfo(ch) { group ->
                when {
                    generation != hotspotGeneration -> finish(null)
                    group != null && group.isGroupOwner && group.networkName == name -> {
                        note("hotspot: Wi-Fi Direct group $name on ${group.frequency} MHz")
                        watchGroup(generation, name)
                        finish(NativeNetworkInfo(ssid = name, passphrase = pass))
                    }
                    round >= GROUP_WAIT_ROUNDS -> giveUp("did not form")
                    else -> main.postDelayed({ waitForGroup(round + 1) }, GROUP_POLL_MS)
                }
            }
        }

        fun create() {
            if (generation != hotspotGeneration) return finish(null)
            try {
                manager.createGroup(ch, config, object : WifiP2pManager.ActionListener {
                    override fun onSuccess() {
                        hotspotGroup = true
                        if (generation != hotspotGeneration) {
                            hotspotGroup = false
                            manager.removeGroup(ch, null)
                            return finish(null)
                        }
                        waitForGroup(0)
                    }

                    override fun onFailure(reason: Int) = giveUp("failed ($reason)")
                })
            } catch (e: SecurityException) {
                giveUp("not allowed (${e.message})")
            }
        }

        // Clear any old group first, and wait for that to finish.
        manager.removeGroup(ch, object : WifiP2pManager.ActionListener {
            override fun onSuccess() = create()
            override fun onFailure(reason: Int) = create() // there was none
        })
    }

    @SuppressLint("MissingPermission")
    private fun startLocalHotspot(callback: (Result<NativeNetworkInfo>) -> Unit) {
        // A hotspot is its own radio mode: on most phones it starts with Wi-Fi
        // switched off. So it is tried first, and "turn Wi-Fi on" is only said
        // when it did not start and Wi-Fi is off.
        try {
            wifi.startLocalOnlyHotspot(
                object : WifiManager.LocalOnlyHotspotCallback() {
                    private var mine: WifiManager.LocalOnlyHotspotReservation? = null

                    override fun onStarted(reservation: WifiManager.LocalOnlyHotspotReservation) {
                        mine = reservation
                        hotspot = reservation
                        val info = readCredentials(reservation)
                        if (info == null) {
                            reservation.close()
                            hotspot = null
                            note("hotspot: started without credentials")
                            callback(fail("failed", "Hotspot started without credentials"))
                        } else {
                            note("hotspot: started, network ${info.ssid}")
                            callback(Result.success(info))
                        }
                    }

                    override fun onStopped() {
                        // Only called when the system ended it: a close() of
                        // our own does not call back.
                        if (hotspot == null || hotspot !== mine) return
                        hotspot = null
                        note("hotspot: the system stopped it")
                        onHotspotStopped()
                    }

                    override fun onFailed(reason: Int) {
                        val code = when {
                            reason == ERROR_INCOMPATIBLE_MODE -> "busy" // e.g. the phone's own hotspot is on
                            reason == ERROR_TETHERING_DISALLOWED -> "unsupported"
                            !isWifiEnabled() -> "wifi_off"
                            else -> "failed"
                        }
                        note("hotspot: failed, reason $reason ($code)")
                        callback(fail(code, "Hotspot failed ($reason)"))
                    }
                },
                main,
            )
        } catch (e: SecurityException) {
            callback(fail("permission_denied", e.message ?: "Permission denied"))
        } catch (e: IllegalStateException) {
            callback(fail("failed", e.message ?: "Hotspot unavailable"))
        }
    }

    @Suppress("DEPRECATION")
    private fun readCredentials(reservation: WifiManager.LocalOnlyHotspotReservation): NativeNetworkInfo? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val config = reservation.softApConfiguration
            val ssid = config.ssid ?: return null
            val pass = config.passphrase ?: return null
            NativeNetworkInfo(ssid = ssid, passphrase = pass)
        } else {
            val config = reservation.wifiConfiguration ?: return null
            val ssid = config.SSID?.trim('"') ?: return null
            val pass = config.preSharedKey?.trim('"') ?: return null
            NativeNetworkInfo(ssid = ssid, passphrase = pass)
        }
    }

    override fun stopHotspot() {
        hotspotGeneration++
        unwatchGroup()
        hotspot?.close()
        hotspot = null
        if (hotspotGroup) {
            hotspotGroup = false
            val manager = p2p
            val ch = channel
            if (manager != null && ch != null) manager.removeGroup(ch, null)
        }
    }

    private var groupWatch: BroadcastReceiver? = null

    /**
     * Tells Dart when the group made for the QR code goes away: Wi-Fi switched
     * off, or the system removed it. Every Wi-Fi Direct change is checked
     * against the group information, twice a moment apart, so a brief change
     * while a phone joins is not taken for an end.
     */
    @SuppressLint("MissingPermission")
    private fun watchGroup(generation: Int, name: String) {
        unwatchGroup()
        val manager = p2p ?: return
        val ch = channel ?: return
        var reported = false
        fun check(again: Boolean) {
            if (generation != hotspotGeneration || reported) return
            manager.requestGroupInfo(ch) { group ->
                if (generation != hotspotGeneration || reported) return@requestGroupInfo
                if (group != null && group.isGroupOwner && group.networkName == name) return@requestGroupInfo
                if (again) {
                    main.postDelayed({ check(false) }, GROUP_LOST_CONFIRM_MS)
                    return@requestGroupInfo
                }
                reported = true
                hotspotGroup = false
                unwatchGroup()
                note("hotspot: Wi-Fi Direct group $name ended")
                onHotspotStopped()
            }
        }
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) = check(true)
        }
        groupWatch = receiver
        val filter = IntentFilter().apply {
            addAction(WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION)
            addAction(WifiP2pManager.WIFI_P2P_STATE_CHANGED_ACTION)
        }
        ContextCompat.registerReceiver(context, receiver, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
    }

    private fun unwatchGroup() {
        groupWatch?.let {
            try {
                context.unregisterReceiver(it)
            } catch (_: IllegalArgumentException) {
                // Already unregistered.
            }
        }
        groupWatch = null
    }

    // ---- Joining a hotspot ----------------------------------------------------

    private var joinCallback: ConnectivityManager.NetworkCallback? = null

    /** The network added by hand on Android 8 and 9, removed again on leave. */
    private var legacyNetworkId = -1

    override fun joinNetwork(ssid: String, passphrase: String, callback: (Result<Unit>) -> Unit) {
        precondition()?.let { return callback(Result.failure(it)) }
        leaveNetwork()

        var answered = false
        fun answer(result: Result<Unit>) {
            if (answered) return
            answered = true
            callback(result)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val specifier = WifiNetworkSpecifier.Builder()
                .setSsid(ssid)
                .setWpa2Passphrase(passphrase)
                .build()
            // No internet capability: this network only reaches the other phone.
            val request = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .setNetworkSpecifier(specifier)
                .build()
            val networkCallback = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    // Send this app's traffic over the new network.
                    connectivity.bindProcessToNetwork(network)
                    note("join: connected to $ssid")
                    answer(Result.success(Unit))
                }

                override fun onUnavailable() {
                    note("join: $ssid was not found or not approved")
                    answer(fail("timeout", "The network was not found or not approved"))
                }

                override fun onLost(network: Network) {
                    connectivity.bindProcessToNetwork(null)
                }
            }
            joinCallback = networkCallback
            connectivity.requestNetwork(request, networkCallback, main, JOIN_TIMEOUT_MS)
        } else {
            joinLegacy(ssid, passphrase, ::answer)
        }
    }

    /** Android 8 and 9: add the network by hand and wait for the connection. */
    @Suppress("DEPRECATION")
    private fun joinLegacy(ssid: String, passphrase: String, answer: (Result<Unit>) -> Unit) {
        val config = WifiConfiguration().apply {
            SSID = "\"$ssid\""
            preSharedKey = "\"$passphrase\""
        }
        val id = wifi.addNetwork(config)
        if (id == -1) return answer(fail("failed", "Could not add the network"))
        legacyNetworkId = id
        var joined = false

        val request = NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI).build()
        val networkCallback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                if (wifi.connectionInfo?.ssid?.trim('"') == ssid) {
                    joined = true
                    connectivity.bindProcessToNetwork(network)
                    note("join: connected to $ssid")
                    answer(Result.success(Unit))
                }
            }
        }
        joinCallback = networkCallback
        connectivity.registerNetworkCallback(request, networkCallback)
        wifi.disconnect()
        wifi.enableNetwork(id, true)
        wifi.reconnect()
        main.postDelayed({
            // Not joined in time: undo it, unless a newer join took over.
            if (!joined && legacyNetworkId == id) {
                note("join: $ssid was not reached")
                leaveNetwork()
            }
            answer(fail("timeout", "Could not join the network"))
        }, JOIN_TIMEOUT_MS.toLong())
    }

    /**
     * Android 8 and 9 (AUDIT.md, E5): forgets the network added for the QR
     * code, and lets the phone go back to its usual Wi-Fi. Joining had to
     * enable that network alone, which leaves the saved ones switched off.
     */
    @Suppress("DEPRECATION")
    @SuppressLint("MissingPermission")
    private fun forgetLegacyNetwork() {
        val id = legacyNetworkId
        if (id == -1) return
        legacyNetworkId = -1
        try {
            wifi.removeNetwork(id)
            wifi.configuredNetworks?.forEach { wifi.enableNetwork(it.networkId, false) }
            wifi.reconnect()
            note("join: removed the added network, back to the saved ones")
        } catch (e: SecurityException) {
            note("join: could not restore Wi-Fi (${e.message})")
        }
    }

    override fun leaveNetwork() {
        joinCallback?.let {
            try {
                connectivity.unregisterNetworkCallback(it)
            } catch (_: IllegalArgumentException) {
                // Already unregistered.
            }
        }
        joinCallback = null
        connectivity.bindProcessToNetwork(null)
        forgetLegacyNetwork()
    }

    // ---- Wi-Fi Direct ---------------------------------------------------------

    private var p2p: WifiP2pManager? = null
    private var channel: WifiP2pManager.Channel? = null
    private var directReceiverActive = false

    private fun p2pManager(): WifiP2pManager? {
        if (p2p == null) {
            p2p = context.getSystemService(Context.WIFI_P2P_SERVICE) as? WifiP2pManager
            channel = p2p?.initialize(context, Looper.getMainLooper(), null)
        }
        return if (channel == null) null else p2p
    }

    private fun p2pFailure(reason: Int): FlutterError = when (reason) {
        WifiP2pManager.P2P_UNSUPPORTED -> FlutterError("unsupported", "Wi-Fi Direct is not supported", null)
        WifiP2pManager.BUSY -> FlutterError("busy", "Wi-Fi Direct is busy", null)
        else -> FlutterError("failed", "Wi-Fi Direct failed ($reason)", null)
    }

    private fun randomText(length: Int): String {
        val alphabet = "abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789"
        return (1..length).map { alphabet[random.nextInt(alphabet.length)] }.joinToString("")
    }

    @SuppressLint("MissingPermission")
    override fun startDirectReceiver(alias: String, fingerprint: String, port: Long, callback: (Result<Unit>) -> Unit) {
        precondition()?.let { return callback(Result.failure(it)) }
        val manager = p2pManager() ?: return callback(fail("unsupported", "Wi-Fi Direct is not available"))
        val ch = channel!!
        stopDirectReceiver()
        // This replaces a group made for a QR pairing, if there was one.
        hotspotGroup = false

        val txt = mutableMapOf(
            "alias" to alias.take(40),
            "fp" to fingerprint,
            "port" to port.toString(),
        )

        // Every step here is asynchronous. Each one starts only when the one
        // before it has answered: starting them together made the later ones
        // fail as "busy" on some phones.
        fun addService() {
            val info = WifiP2pDnsSdServiceInfo.newInstance("zajel-${fingerprint.take(8)}", SERVICE_TYPE, txt)
            manager.addLocalService(ch, info, object : WifiP2pManager.ActionListener {
                override fun onSuccess() {
                    directReceiverActive = true
                    note("direct receiver: service advertised")
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        manager.requestGroupInfo(ch) { group ->
                            note("direct receiver: group ${group?.networkName}, ${group?.frequency} MHz")
                        }
                    }
                    callback(Result.success(Unit))
                }

                override fun onFailure(reason: Int) {
                    note("direct receiver: addLocalService failed ($reason)")
                    callback(Result.failure(p2pFailure(reason)))
                }
            })
        }

        fun advertise() {
            manager.clearLocalServices(ch, object : WifiP2pManager.ActionListener {
                override fun onSuccess() = addService()
                override fun onFailure(reason: Int) = addService()
            })
        }

        val listener = object : WifiP2pManager.ActionListener {
            override fun onSuccess() {
                note("direct receiver: group created")
                advertise()
            }

            override fun onFailure(reason: Int) {
                note("direct receiver: createGroup failed ($reason)")
                callback(Result.failure(p2pFailure(reason)))
            }
        }

        fun createGroup() {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                // Our own credentials: senders get them through service discovery
                // and join without a prompt. On 5 GHz when the radio supports it.
                val name = "DIRECT-zj-${randomText(6)}"
                val pass = randomText(16)
                txt["ssid"] = name
                txt["pass"] = pass
                val builder = WifiP2pConfig.Builder()
                    .setNetworkName(name)
                    .setPassphrase(pass)
                    .enablePersistentMode(false)
                if (supports5GHz()) builder.setGroupOperatingBand(WifiP2pConfig.GROUP_OWNER_BAND_5GHZ)
                manager.createGroup(ch, builder.build(), listener)
            } else {
                manager.createGroup(ch, listener)
            }
        }

        // Clear any old group first, and wait for that to finish.
        manager.removeGroup(ch, object : WifiP2pManager.ActionListener {
            override fun onSuccess() = createGroup()
            override fun onFailure(reason: Int) = createGroup() // there was none
        })
    }

    override fun stopDirectReceiver() {
        val manager = p2p ?: return
        val ch = channel ?: return
        if (directReceiverActive) {
            manager.clearLocalServices(ch, null)
            manager.removeGroup(ch, null)
            directReceiverActive = false
        }
    }

    @SuppressLint("MissingPermission")
    override fun discoverDirectPeers(timeoutMs: Long, callback: (Result<List<NativeDirectPeer>>) -> Unit) {
        precondition()?.let { return callback(Result.failure(it)) }
        val manager = p2pManager() ?: return callback(fail("unsupported", "Wi-Fi Direct is not available"))
        val ch = channel!!

        val found = LinkedHashMap<String, NativeDirectPeer>()
        manager.setDnsSdResponseListeners(
            ch,
            { _: String, _: String, _: WifiP2pDevice -> },
            { fullDomain: String, record: Map<String, String>, device: WifiP2pDevice ->
                val fingerprint = record["fp"]
                val port = record["port"]?.toLongOrNull()
                note("search: service seen: $fullDomain")
                if (fullDomain.contains("_zajel") && fingerprint != null && port != null) {
                    found[device.deviceAddress] = NativeDirectPeer(
                        deviceAddress = device.deviceAddress,
                        alias = record["alias"] ?: device.deviceName,
                        fingerprint = fingerprint,
                        port = port,
                        networkName = record["ssid"],
                        passphrase = record["pass"],
                    )
                }
            },
        )

        var finished = false
        fun finish(result: Result<List<NativeDirectPeer>>) {
            if (finished) return
            finished = true
            manager.clearServiceRequests(ch, null)
            callback(result)
        }

        // Service discovery alone often finds nothing: the radio must also be
        // scanning for peers, and the service query is repeated, because a single
        // query is easily missed. (Behaviour differs a lot between phone makers.)
        fun query() {
            if (finished) return
            manager.discoverServices(ch, object : WifiP2pManager.ActionListener {
                override fun onSuccess() {
                    note("search: discoverServices started")
                }

                override fun onFailure(reason: Int) {
                    // BUSY is normal while a previous query is still running.
                    note("search: discoverServices failed ($reason)")
                    if (reason == WifiP2pManager.P2P_UNSUPPORTED) finish(Result.failure(p2pFailure(reason)))
                }
            })
        }

        fun repeatQuery(round: Int) {
            if (finished || round > MAX_QUERY_ROUNDS) return
            query()
            main.postDelayed({ repeatQuery(round + 1) }, QUERY_INTERVAL_MS)
        }

        val request = WifiP2pDnsSdServiceRequest.newInstance()
        manager.clearServiceRequests(ch, object : WifiP2pManager.ActionListener {
            override fun onSuccess() = addRequest()
            override fun onFailure(reason: Int) = addRequest()

            fun addRequest() {
                manager.addServiceRequest(ch, request, object : WifiP2pManager.ActionListener {
                    override fun onSuccess() {
                        manager.discoverPeers(ch, object : WifiP2pManager.ActionListener {
                            override fun onSuccess() {
                                note("search: discoverPeers started")
                            }

                            override fun onFailure(reason: Int) {
                                note("search: discoverPeers failed ($reason)")
                            }
                        })
                        repeatQuery(0)
                    }

                    override fun onFailure(reason: Int) = finish(Result.failure(p2pFailure(reason)))
                })
            }
        })

        main.postDelayed({
            // How many Wi-Fi Direct devices the radio saw at all tells a search
            // that sees nothing from one that sees devices but not our service.
            manager.requestPeers(ch) { peers ->
                val inRange = peers?.deviceList?.size ?: 0
                note("search: finished, ${found.size} Zajel receiver(s), $inRange Wi-Fi Direct device(s) in range")
                manager.stopPeerDiscovery(ch, null)
                finish(Result.success(found.values.toList()))
            }
        }, timeoutMs)
    }

    private var directReceiver: BroadcastReceiver? = null

    @SuppressLint("MissingPermission")
    override fun connectDirect(peer: NativeDirectPeer, callback: (Result<String>) -> Unit) {
        precondition()?.let { return callback(Result.failure(it)) }
        val manager = p2pManager() ?: return callback(fail("unsupported", "Wi-Fi Direct is not available"))
        val ch = channel!!
        disconnectDirect()

        var answered = false
        fun answer(result: Result<String>) {
            if (answered) return
            answered = true
            directReceiver?.let {
                try {
                    context.unregisterReceiver(it)
                } catch (_: IllegalArgumentException) {
                }
            }
            directReceiver = null
            callback(result)
        }

        // The connection finishes asynchronously: wait until the group is formed.
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(c: Context, intent: Intent) {
                manager.requestConnectionInfo(ch) { info ->
                    val owner = info?.groupOwnerAddress?.hostAddress
                    if (info != null && info.groupFormed && owner != null) answer(Result.success(owner))
                }
            }
        }
        directReceiver = receiver
        ContextCompat.registerReceiver(
            context,
            receiver,
            IntentFilter(WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )

        val config = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            peer.networkName != null && peer.passphrase != null
        ) {
            WifiP2pConfig.Builder()
                .setNetworkName(peer.networkName!!)
                .setPassphrase(peer.passphrase!!)
                .enablePersistentMode(false)
                .build()
        } else {
            // Android 8 and 9: a normal invitation. The receiver's phone shows
            // the system's accept dialog.
            WifiP2pConfig().apply { deviceAddress = peer.deviceAddress }
        }

        manager.connect(ch, config, object : WifiP2pManager.ActionListener {
            override fun onSuccess() {
                // Not connected yet; the broadcast above reports when it is.
            }

            override fun onFailure(reason: Int) = answer(Result.failure(p2pFailure(reason)))
        })
        main.postDelayed({ answer(fail("timeout", "Wi-Fi Direct connection timed out")) }, JOIN_TIMEOUT_MS.toLong())
    }

    override fun disconnectDirect() {
        directReceiver?.let {
            try {
                context.unregisterReceiver(it)
            } catch (_: IllegalArgumentException) {
            }
        }
        directReceiver = null
        val manager = p2p ?: return
        val ch = channel ?: return
        manager.cancelConnect(ch, null)
        manager.removeGroup(ch, null)
    }

    companion object {
        private const val JOIN_TIMEOUT_MS = 45_000
        private const val SERVICE_TYPE = "_zajel._tcp"
        private const val TAG = "ZajelWifi"
        private const val MAX_TRACE = 200
        private const val QUERY_INTERVAL_MS = 4_000L
        private const val MAX_QUERY_ROUNDS = 6
        private const val GROUP_POLL_MS = 300L
        private const val GROUP_LOST_CONFIRM_MS = 1500L
        private const val GROUP_WAIT_ROUNDS = 20 // about 6 s
    }
}
