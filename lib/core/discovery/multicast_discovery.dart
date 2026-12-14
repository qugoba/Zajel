import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../security/device_identity.dart';
import '../transfer/protocol_models.dart';

class DiscoveredDevice {
  const DiscoveredDevice(this.info, this.address);

  final DeviceInfo info;
  final InternetAddress address;

  @override
  bool operator ==(Object other) =>
      other is DiscoveredDevice && other.info.fingerprint == info.fingerprint;

  @override
  int get hashCode => info.fingerprint.hashCode;
}

/// LocalSend multicast discovery on 224.0.0.167:53317.
///
/// On start (and shortly after, to survive packet loss) we announce ourselves.
/// When we hear an announcement we answer with `POST /register` to the sender
/// over HTTPS, and fall back to a UDP reply with `announce: false`.
class MulticastDiscovery {
  MulticastDiscovery({
    required this.self,
    this.port = localSendDefaultPort,
    this.groupAddress = localSendMulticastAddress,
  });

  final DeviceInfo self;
  final int port;
  final String groupAddress;

  final _devices = StreamController<DiscoveredDevice>.broadcast();
  RawDatagramSocket? _socket;
  final _timers = <Timer>[];

  /// This device's IPv4 addresses, one per network, refreshed on every
  /// announcement. Multicast goes out on each of them (AUDIT.md, E2).
  List<InternetAddress> _sendFrom = const [];

  Stream<DiscoveredDevice> get devices => _devices.stream;

  Future<void> start() async {
    final socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      port,
      reuseAddress: true,
      reusePort: !Platform.isWindows,
    );
    socket.multicastHops = 1;
    _socket = socket;
    await _joinGroup(socket);
    socket.listen(
      (event) {
        if (event == RawSocketEvent.read) {
          final datagram = socket.receive();
          if (datagram != null) _onDatagram(datagram);
        }
      },
      // A failed send ("network is unreachable" while this app is bound to a
      // hotspot, or with Wi-Fi off) is also reported here. It is not a fault.
      onError: (Object _) {},
    );
    for (final delay in const [100, 500, 2000]) {
      _timers.add(Timer(Duration(milliseconds: delay), announce));
    }
  }

  /// Tells the network this device is here. Also joins the multicast group on
  /// any network that has appeared since (Wi-Fi connected later, a hotspot
  /// started), so discovery works without restarting the app.
  void announce() {
    final socket = _socket;
    if (socket != null) unawaited(_joinGroup(socket));
    _send(MulticastMessage(device: self, announce: true));
  }

  Future<void> stop() async {
    for (final timer in _timers) {
      timer.cancel();
    }
    _timers.clear();
    _socket?.close();
    _socket = null;
  }

  /// Joins the group on every network there is. Never throws: with no network
  /// at all (Wi-Fi off, not connected) there is nothing to join, and the app
  /// must still start, because a QR hotspot needs no network to begin with.
  Future<void> _joinGroup(RawDatagramSocket socket) async {
    final group = InternetAddress(groupAddress);
    var joined = false;
    try {
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      // Listing the interfaces takes a moment, and discovery may have stopped
      // meanwhile: a closed socket must not be touched again (on Windows that
      // reaches freed native memory and takes the whole process down).
      if (!identical(_socket, socket)) return;
      _sendFrom = sendAddresses(interfaces);
      for (final interface in interfaces) {
        try {
          socket.joinMulticast(group, interface);
          joined = true;
        } catch (_) {
          // Already joined, or the interface has no multicast (loopback, VPN).
        }
      }
      if (!joined) socket.joinMulticast(group);
    } catch (_) {
      // No usable network right now; announce() tries again later.
    }
  }

  /// Where to send multicast from: every private IPv4 address (10/8,
  /// 172.16/12, 192.168/16), each network once. Phones also carry internal
  /// interfaces with other addresses (two Xiaomi phones were seen at 2.2.0.1);
  /// a packet sent from one of those reached the other phone with that address
  /// as its sender, and every connection to it then failed.
  static List<InternetAddress> sendAddresses(List<NetworkInterface> interfaces) {
    final out = <InternetAddress>[];
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        if (address.type != InternetAddressType.IPv4 || !isPrivate(address)) continue;
        if (out.any((a) => a.address == address.address)) continue;
        out.add(address);
      }
    }
    return out;
  }

  /// Whether [address] is in a private IPv4 range, the kind a home router,
  /// a hotspot or a Wi-Fi Direct group hands out.
  static bool isPrivate(InternetAddress address) {
    final b = address.rawAddress;
    if (b.length != 4) return false;
    return b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] < 32) || (b[0] == 192 && b[1] == 168);
  }

  /// Sends on every network, not only the one the system picks for
  /// multicast: with mobile data on and a Wi-Fi without internet, that pick
  /// can be the wrong one and nobody on the Wi-Fi hears us.
  void _send(MulticastMessage message) {
    final socket = _socket;
    if (socket == null) return;
    final data = utf8.encode(jsonEncode(message.toJson()));
    final group = InternetAddress(groupAddress);
    var sent = false;
    for (final from in _sendFrom) {
      try {
        socket.setRawOption(
          RawSocketOption(
            RawSocketOption.levelIPv4,
            RawSocketOption.IPv4MulticastInterface,
            Uint8List.fromList(from.rawAddress),
          ),
        );
        if (socket.send(data, group, port) > 0) sent = true;
      } catch (_) {
        // This network cannot send multicast (a VPN, mobile data): skip it.
      }
    }
    if (sent) return;
    try {
      // No network could be picked: let the system choose, as before.
      if (_sendFrom.isNotEmpty) {
        socket.setRawOption(
          RawSocketOption(
            RawSocketOption.levelIPv4,
            RawSocketOption.IPv4MulticastInterface,
            Uint8List(4), // INADDR_ANY: the system's own choice
          ),
        );
      }
      socket.send(data, group, port);
    } catch (_) {
      // "Network is unreachable": no Wi-Fi at the moment, or this app's
      // traffic is bound to a hotspot. Nothing to announce to.
    }
  }

  void _onDatagram(Datagram datagram) {
    final MulticastMessage message;
    try {
      final json = jsonDecode(utf8.decode(datagram.data));
      if (json is! Map<String, dynamic>) return;
      message = MulticastMessage.fromJson(json);
    } catch (_) {
      return; // Not a LocalSend packet.
    }
    final peer = message.device;
    if (peer.fingerprint == self.fingerprint) return; // Our own packet.
    // Zajel enforces TLS on every device-to-device transfer: do not list
    // cleartext-only peers on the radar where tapping them would always fail.
    if (peer.protocol != ProtocolScheme.https) return;

    _devices.add(DiscoveredDevice(peer, datagram.address));
    if (message.announce) unawaited(_reply(peer, datagram.address));
  }

  Future<void> _reply(DeviceInfo peer, InternetAddress address) async {
    if (peer.protocol != ProtocolScheme.https) {
      _send(MulticastMessage(device: self, announce: false));
      return;
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 3)
      ..badCertificateCallback = (cert, host, port) =>
          DeviceIdentity.fingerprintOfDer(cert.der) ==
          peer.fingerprint.toLowerCase();
    try {
      final request = await client.postUrl(
        Uri(
          scheme: 'https',
          host: address.address,
          port: peer.port,
          path: '$localSendApiPrefix/register',
        ),
      );
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(self.toJson()));
      final response = await request.close();
      await response.drain<void>();
      if (response.statusCode != 200) {
        _send(MulticastMessage(device: self, announce: false));
      }
    } catch (_) {
      _send(MulticastMessage(device: self, announce: false));
    } finally {
      client.close(force: true);
    }
  }
}
