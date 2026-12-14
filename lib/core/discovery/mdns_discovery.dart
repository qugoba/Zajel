import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../security/device_identity.dart';
import '../transfer/protocol_models.dart';
import 'multicast_discovery.dart';

/// Standard mDNS multicast address and port (RFC 6762).
const mdnsMulticastAddress = '224.0.0.251';
const mdnsDefaultPort = 5353;

/// DNS-SD service type advertised by LocalSend and Zajel.
const localSendMdnsService = '_localsend._tcp.local';

/// Parallel mDNS / DNS-SD (`_localsend._tcp.local`) discovery (AUDIT.md, E1).
///
/// Many routers and managed Wi-Fi networks allow standard mDNS (224.0.0.251:5353)
/// even when they drop custom multicast groups like 224.0.0.167. Running mDNS
/// alongside [MulticastDiscovery] improves discovery reliability with zero
/// external packages.
class MdnsDiscovery {
  MdnsDiscovery({
    required this.self,
    this.port = mdnsDefaultPort,
    this.groupAddress = mdnsMulticastAddress,
    this.serviceType = localSendMdnsService,
  });

  final DeviceInfo self;
  final int port;
  final String groupAddress;
  final String serviceType;

  final _devices = StreamController<DiscoveredDevice>.broadcast();
  RawDatagramSocket? _socket;
  final _timers = <Timer>[];
  List<InternetAddress> _sendFrom = const [];
  DateTime _lastQueryReply = DateTime.fromMillisecondsSinceEpoch(0);
  var _stopped = false;

  Stream<DiscoveredDevice> get devices => _devices.stream;

  String get _safeTag {
    final clean = self.fingerprint.replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
    final prefix = clean.length >= 12 ? clean.substring(0, 12) : clean;
    return 'zajel-${prefix.isEmpty ? 'peer' : prefix.toLowerCase()}';
  }

  String get instanceName => '$_safeTag.$serviceType';
  String get hostName => '$_safeTag.local';

  Future<void> start() async {
    _stopped = false;
    final socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      port,
      reuseAddress: true,
      reusePort: !Platform.isWindows,
    );
    socket.multicastHops = 255; // RFC 6762 recommends TTL 255 for mDNS
    _socket = socket;
    await _joinGroup(socket);
    socket.listen(
      (event) {
        if (event == RawSocketEvent.read) {
          final datagram = socket.receive();
          if (datagram != null) _onDatagram(datagram);
        }
      },
      onError: (Object _) {},
    );
    for (final delay in const [150, 700, 2200]) {
      _timers.add(Timer(Duration(milliseconds: delay), announce));
    }
  }

  /// Sends both an mDNS browse query for `_localsend._tcp.local` and our own
  /// service announcement (PTR + SRV + TXT + A).
  void announce() {
    final socket = _socket;
    if (socket == null || _stopped) return;
    unawaited(_joinGroup(socket));
    _sendPacket(buildQueryPacket(serviceType));
    _sendPacket(_buildAnnouncement(ttl: 120));
  }

  Future<void> stop() async {
    _stopped = true;
    for (final timer in _timers) {
      timer.cancel();
    }
    _timers.clear();
    if (_socket != null) {
      // RFC 6762 goodbye packet (TTL = 0) so peers drop us promptly.
      _sendPacket(_buildAnnouncement(ttl: 0));
      _socket?.close();
      _socket = null;
    }
  }

  Future<void> _joinGroup(RawDatagramSocket socket) async {
    final group = InternetAddress(groupAddress);
    var joined = false;
    try {
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      if (!identical(_socket, socket)) return;
      _sendFrom = MulticastDiscovery.sendAddresses(interfaces);
      for (final interface in interfaces) {
        try {
          socket.joinMulticast(group, interface);
          joined = true;
        } catch (_) {
          // Already joined or multicast unsupported on this interface.
        }
      }
      if (!joined) socket.joinMulticast(group);
    } catch (_) {
      // No active network right now; announce() retries later.
    }
  }

  Uint8List _buildAnnouncement({required int ttl}) {
    final txt = <String, String>{
      'alias': _truncateUtf8(self.alias, 180),
      'fp': self.fingerprint,
      'port': '${self.port}',
      'protocol': self.protocol.name,
      'deviceType': self.deviceType.name,
      'version': self.version,
      if (self.deviceModel != null && self.deviceModel!.isNotEmpty)
        'deviceModel': _truncateUtf8(self.deviceModel!, 80),
    };
    return buildAnnouncementPacket(
      serviceType: serviceType,
      instanceName: instanceName,
      hostName: hostName,
      port: self.port,
      txt: txt,
      addresses: _sendFrom,
      ttl: ttl,
    );
  }

  void _sendPacket(Uint8List data) {
    final socket = _socket;
    if (socket == null) return;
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
      } catch (_) {}
    }
    if (sent) return;
    try {
      if (_sendFrom.isNotEmpty) {
        socket.setRawOption(
          RawSocketOption(
            RawSocketOption.levelIPv4,
            RawSocketOption.IPv4MulticastInterface,
            Uint8List(4),
          ),
        );
      }
      socket.send(data, group, port);
    } catch (_) {}
  }

  void _onDatagram(Datagram datagram) {
    final packet = parseMdnsPacket(datagram.data);
    if (packet == null) return;

    final targetService = serviceType.toLowerCase();
    // Answer browse queries for our service type (rate-limited).
    final asksForService = packet.questions.any(
      (q) =>
          q.name.toLowerCase() == targetService &&
          (q.type == dnsTypePtr || q.type == dnsTypeAny),
    );
    if (asksForService) {
      final now = DateTime.now();
      if (now.difference(_lastQueryReply) > const Duration(milliseconds: 500)) {
        _lastQueryReply = now;
        _sendPacket(_buildAnnouncement(ttl: 120));
      }
    }

    final records = [...packet.answers, ...packet.additionals];
    if (records.isEmpty) return;

    final discovered = extractPeers(
      records: records,
      serviceType: targetService,
      fallbackAddress: datagram.address,
    );
    for (final peer in discovered) {
      if (peer.fingerprint != null &&
          peer.fingerprint!.toLowerCase() == self.fingerprint.toLowerCase()) {
        continue;
      }
      if (peer.protocol == ProtocolScheme.http) continue;
      if (peer.fingerprint != null && peer.fingerprint!.length == 64) {
        final info = DeviceInfo(
          alias: peer.alias ?? 'Unknown',
          fingerprint: peer.fingerprint!,
          version: peer.version ?? zajelProtocolVersion,
          deviceModel: peer.deviceModel,
          deviceType: peer.deviceType ?? DeviceType.desktop,
          port: peer.port,
          protocol: ProtocolScheme.https,
        );
        if (!_devices.isClosed) {
          _devices.add(DiscoveredDevice(info, peer.address));
        }
        unawaited(_registerWithPeer(peer.address, peer.port, expectedFingerprint: info.fingerprint));
      } else {
        // Official LocalSend or minimal mDNS record without TXT fingerprint:
        // verify identity over HTTPS and bind peer.fingerprint to cert DER.
        unawaited(_registerWithPeer(peer.address, peer.port));
      }
    }
  }

  Future<void> _registerWithPeer(
    InternetAddress address,
    int targetPort, {
    String? expectedFingerprint,
  }) async {
    String? seenFingerprint;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 3)
      ..badCertificateCallback = (cert, host, port) {
        final fp = DeviceIdentity.fingerprintOfDer(cert.der);
        seenFingerprint = fp;
        if (expectedFingerprint != null) {
          return fp == expectedFingerprint.toLowerCase();
        }
        return fp.length == 64;
      };
    try {
      final request = await client.postUrl(
        Uri(
          scheme: 'https',
          host: address.address,
          port: targetPort,
          path: '$localSendApiPrefix/register',
        ),
      );
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(self.toJson()));
      final response = await request.close().timeout(const Duration(seconds: 3));
      if (response.statusCode != 200) {
        await response.drain<void>();
        return;
      }
      final body = await _readBoundedUtf8(response, maxBytes: 16 * 1024);
      if (body == null) return;
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) return;
      final raw = DeviceInfo.fromJson({
        ...json,
        'port': targetPort,
        'protocol': ProtocolScheme.https.name,
      });
      if (raw.fingerprint.isEmpty || seenFingerprint == null) return;
      if (raw.fingerprint.toLowerCase() != seenFingerprint) return;
      if (raw.fingerprint.toLowerCase() == self.fingerprint.toLowerCase()) return;
      if (!_devices.isClosed) {
        _devices.add(DiscoveredDevice(raw, address));
      }
    } catch (_) {
      // Peer unreachable or certificate did not match.
    } finally {
      client.close(force: true);
    }
  }

  static Future<String?> _readBoundedUtf8(
    HttpClientResponse response, {
    required int maxBytes,
  }) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (builder.length + chunk.length > maxBytes) return null;
      builder.add(chunk);
    }
    return utf8.decode(builder.takeBytes(), allowMalformed: true);
  }

  static String _truncateUtf8(String value, int maxBytes) {
    final bytes = utf8.encode(value);
    if (bytes.length <= maxBytes) return value;
    final out = StringBuffer();
    var used = 0;
    for (final rune in value.runes) {
      final piece = String.fromCharCode(rune);
      final len = utf8.encode(piece).length;
      if (used + len > maxBytes) break;
      out.write(piece);
      used += len;
    }
    return out.toString();
  }
}

// ---------------------------------------------------------------------------
// Minimal RFC 1035 / RFC 6762 / RFC 6763 DNS wire codec (pure Dart)
// ---------------------------------------------------------------------------

const dnsTypeA = 1;
const dnsTypePtr = 12;
const dnsTypeTxt = 16;
const dnsTypeSrv = 33;
const dnsTypeAny = 255;
const dnsClassIn = 1;

@visibleForTesting
class MdnsQuestion {
  const MdnsQuestion({required this.name, required this.type});
  final String name;
  final int type;
}

@visibleForTesting
class MdnsRecord {
  const MdnsRecord({
    required this.name,
    required this.type,
    required this.ttl,
    required this.rdata,
    this.ptrTarget,
    this.srvPort,
    this.srvTarget,
    this.txt,
    this.ipv4,
  });

  final String name;
  final int type;
  final int ttl;
  final Uint8List rdata;
  final String? ptrTarget;
  final int? srvPort;
  final String? srvTarget;
  final Map<String, String>? txt;
  final InternetAddress? ipv4;
}

@visibleForTesting
class MdnsPacket {
  const MdnsPacket({
    required this.isResponse,
    required this.questions,
    required this.answers,
    required this.additionals,
  });

  final bool isResponse;
  final List<MdnsQuestion> questions;
  final List<MdnsRecord> answers;
  final List<MdnsRecord> additionals;
}

@visibleForTesting
class MdnsDiscoveredPeer {
  const MdnsDiscoveredPeer({
    required this.instanceName,
    required this.address,
    required this.port,
    this.alias,
    this.fingerprint,
    this.version,
    this.deviceModel,
    this.deviceType,
    this.protocol,
  });

  final String instanceName;
  final InternetAddress address;
  final int port;
  final String? alias;
  final String? fingerprint;
  final String? version;
  final String? deviceModel;
  final DeviceType? deviceType;
  final ProtocolScheme? protocol;
}

@visibleForTesting
Uint8List buildQueryPacket(String serviceType) {
  final out = BytesBuilder(copy: false);
  // Header: ID=0, Flags=0 (standard query), QD=1, AN=0, NS=0, AR=0
  out.add([0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
  _writeName(out, serviceType);
  _writeUint16(out, dnsTypePtr);
  _writeUint16(out, dnsClassIn);
  return out.toBytes();
}

@visibleForTesting
Uint8List buildAnnouncementPacket({
  required String serviceType,
  required String instanceName,
  required String hostName,
  required int port,
  required Map<String, String> txt,
  required List<InternetAddress> addresses,
  int ttl = 120,
}) {
  final ipv4s = addresses
      .where((a) => a.type == InternetAddressType.IPv4 && a.rawAddress.length == 4)
      .toList();
  final answerCount = 3 + ipv4s.length; // PTR + SRV + TXT + A*n
  final out = BytesBuilder(copy: false);
  // Header: ID=0, Flags=0x8400 (QR=1, AA=1), QD=0, AN=answerCount, NS=0, AR=0
  out.add([
    0,
    0,
    0x84,
    0x00,
    0,
    0,
    (answerCount >> 8) & 0xFF,
    answerCount & 0xFF,
    0,
    0,
    0,
    0,
  ]);

  // 1. PTR: serviceType -> instanceName
  final ptrData = BytesBuilder(copy: false);
  _writeName(ptrData, instanceName);
  _writeRecord(out, name: serviceType, type: dnsTypePtr, ttl: ttl, rdata: ptrData.toBytes());

  // 2. SRV: instanceName -> priority=0, weight=0, port, hostName
  final srvData = BytesBuilder(copy: false);
  _writeUint16(srvData, 0);
  _writeUint16(srvData, 0);
  _writeUint16(srvData, port);
  _writeName(srvData, hostName);
  _writeRecord(out, name: instanceName, type: dnsTypeSrv, ttl: ttl, rdata: srvData.toBytes());

  // 3. TXT: instanceName -> length-prefixed key=value strings
  final txtData = BytesBuilder(copy: false);
  for (final entry in txt.entries) {
    final encoded = utf8.encode('${entry.key}=${entry.value}');
    if (encoded.isEmpty || encoded.length > 255) continue;
    txtData.addByte(encoded.length);
    txtData.add(encoded);
  }
  final txtBytes = txtData.length == 0 ? Uint8List.fromList([0]) : txtData.toBytes();
  _writeRecord(out, name: instanceName, type: dnsTypeTxt, ttl: ttl, rdata: txtBytes);

  // 4. A records: hostName -> IPv4
  for (final ip in ipv4s) {
    _writeRecord(
      out,
      name: hostName,
      type: dnsTypeA,
      ttl: ttl,
      rdata: Uint8List.fromList(ip.rawAddress),
    );
  }
  return out.toBytes();
}

@visibleForTesting
MdnsPacket? parseMdnsPacket(Uint8List data) {
  if (data.length < 12) return null;
  final flags = (data[2] << 8) | data[3];
  final isResponse = (flags & 0x8000) != 0;
  final qdCount = (data[4] << 8) | data[5];
  final anCount = (data[6] << 8) | data[7];
  final nsCount = (data[8] << 8) | data[9];
  final arCount = (data[10] << 8) | data[11];

  var offset = 12;
  final questions = <MdnsQuestion>[];
  for (var i = 0; i < qdCount; i++) {
    final nameRes = _readName(data, offset);
    if (nameRes == null) return null;
    offset = nameRes.nextOffset;
    if (offset + 4 > data.length) return null;
    final type = (data[offset] << 8) | data[offset + 1];
    offset += 4; // qtype + qclass
    questions.add(MdnsQuestion(name: nameRes.name, type: type));
  }

  List<MdnsRecord>? readSection(int count) {
    final out = <MdnsRecord>[];
    for (var i = 0; i < count; i++) {
      final nameRes = _readName(data, offset);
      if (nameRes == null) return null;
      offset = nameRes.nextOffset;
      if (offset + 10 > data.length) return null;
      final type = (data[offset] << 8) | data[offset + 1];
      final ttl =
          (data[offset + 4] << 24) |
          (data[offset + 5] << 16) |
          (data[offset + 6] << 8) |
          data[offset + 7];
      final rdLength = (data[offset + 8] << 8) | data[offset + 9];
      offset += 10;
      if (offset + rdLength > data.length) return null;
      final rdataStart = offset;
      final rdata = Uint8List.sublistView(data, rdataStart, rdataStart + rdLength);
      offset += rdLength;

      String? ptrTarget;
      int? srvPort;
      String? srvTarget;
      Map<String, String>? txt;
      InternetAddress? ipv4;

      if (type == dnsTypePtr) {
        ptrTarget = _readName(data, rdataStart)?.name;
      } else if (type == dnsTypeSrv && rdLength >= 6) {
        srvPort = (data[rdataStart + 4] << 8) | data[rdataStart + 5];
        srvTarget = _readName(data, rdataStart + 6)?.name;
      } else if (type == dnsTypeTxt) {
        txt = _parseTxt(rdata);
      } else if (type == dnsTypeA && rdLength == 4) {
        ipv4 = InternetAddress.fromRawAddress(Uint8List.fromList(rdata));
      }

      out.add(
        MdnsRecord(
          name: nameRes.name,
          type: type,
          ttl: ttl,
          rdata: rdata,
          ptrTarget: ptrTarget,
          srvPort: srvPort,
          srvTarget: srvTarget,
          txt: txt,
          ipv4: ipv4,
        ),
      );
    }
    return out;
  }

  final answers = readSection(anCount);
  if (answers == null) return null;
  if (readSection(nsCount) == null) return null;
  final additionals = readSection(arCount);
  if (additionals == null) return null;

  return MdnsPacket(
    isResponse: isResponse,
    questions: questions,
    answers: answers,
    additionals: additionals,
  );
}

@visibleForTesting
List<MdnsDiscoveredPeer> extractPeers({
  required List<MdnsRecord> records,
  required String serviceType,
  required InternetAddress fallbackAddress,
}) {
  final suffix = '.${serviceType.toLowerCase()}';
  final ptrInstances = <String>{};
  final srvByInstance = <String, MdnsRecord>{};
  final txtByInstance = <String, Map<String, String>>{};
  final aByHost = <String, InternetAddress>{};

  for (final r in records) {
    if (r.ttl == 0) continue; // Ignore goodbye records.
    final lowerName = r.name.toLowerCase();
    if (r.type == dnsTypePtr &&
        lowerName == serviceType.toLowerCase() &&
        r.ptrTarget != null) {
      ptrInstances.add(r.ptrTarget!.toLowerCase());
    } else if (r.type == dnsTypeSrv && r.srvPort != null && r.srvTarget != null) {
      srvByInstance[lowerName] = r;
    } else if (r.type == dnsTypeTxt && r.txt != null) {
      txtByInstance[lowerName] = r.txt!;
    } else if (r.type == dnsTypeA && r.ipv4 != null) {
      aByHost.putIfAbsent(lowerName, () => r.ipv4!);
    }
  }

  final out = <MdnsDiscoveredPeer>[];
  for (final entry in srvByInstance.entries) {
    final instance = entry.key;
    if (!ptrInstances.contains(instance) && !instance.endsWith(suffix)) {
      continue;
    }
    final srv = entry.value;
    final port = srv.srvPort!;
    if (port <= 0 || port > 65535) continue;
    final hostKey = srv.srvTarget!.toLowerCase();
    final ip = aByHost[hostKey] ?? fallbackAddress;
    final txt = txtByInstance[instance] ?? const <String, String>{};
    final protocol = txt.containsKey('protocol')
        ? ProtocolScheme.parse(txt['protocol'])
        : null;
    final deviceType = txt.containsKey('deviceType')
        ? DeviceType.parse(txt['deviceType'])
        : null;
    out.add(
      MdnsDiscoveredPeer(
        instanceName: srv.name,
        address: ip,
        port: port,
        alias: txt['alias'],
        fingerprint: txt['fp'] ?? txt['fingerprint'],
        version: txt['version'],
        deviceModel: txt['deviceModel'],
        deviceType: deviceType,
        protocol: protocol,
      ),
    );
  }
  return out;
}

void _writeUint16(BytesBuilder out, int value) {
  out.addByte((value >> 8) & 0xFF);
  out.addByte(value & 0xFF);
}

void _writeUint32(BytesBuilder out, int value) {
  out.addByte((value >> 24) & 0xFF);
  out.addByte((value >> 16) & 0xFF);
  out.addByte((value >> 8) & 0xFF);
  out.addByte(value & 0xFF);
}

void _writeName(BytesBuilder out, String name) {
  for (final label in name.split('.')) {
    if (label.isEmpty) continue;
    final bytes = utf8.encode(label);
    final capped = bytes.length > 63 ? bytes.sublist(0, 63) : bytes;
    out.addByte(capped.length);
    out.add(capped);
  }
  out.addByte(0);
}

void _writeRecord(
  BytesBuilder out, {
  required String name,
  required int type,
  required int ttl,
  required Uint8List rdata,
}) {
  _writeName(out, name);
  _writeUint16(out, type);
  _writeUint16(out, dnsClassIn);
  _writeUint32(out, ttl);
  _writeUint16(out, rdata.length);
  out.add(rdata);
}

({String name, int nextOffset})? _readName(Uint8List data, int startOffset) {
  final labels = <String>[];
  var offset = startOffset;
  var nextOffset = -1;
  var jumps = 0;

  while (true) {
    if (offset >= data.length) return null;
    final len = data[offset];
    if (len == 0) {
      if (nextOffset == -1) nextOffset = offset + 1;
      break;
    }
    if ((len & 0xC0) == 0xC0) {
      if (offset + 1 >= data.length) return null;
      if (nextOffset == -1) nextOffset = offset + 2;
      final pointer = ((len & 0x3F) << 8) | data[offset + 1];
      if (pointer >= data.length || ++jumps > 16) return null;
      offset = pointer;
      continue;
    }
    if ((len & 0xC0) != 0) return null; // Reserved label bits.
    offset++;
    if (offset + len > data.length) return null;
    labels.add(utf8.decode(Uint8List.sublistView(data, offset, offset + len), allowMalformed: true));
    offset += len;
  }
  return (name: labels.join('.'), nextOffset: nextOffset);
}

Map<String, String> _parseTxt(Uint8List rdata) {
  final map = <String, String>{};
  var offset = 0;
  while (offset < rdata.length) {
    final len = rdata[offset++];
    if (len == 0) continue;
    if (offset + len > rdata.length) break;
    final entry = utf8.decode(
      Uint8List.sublistView(rdata, offset, offset + len),
      allowMalformed: true,
    );
    offset += len;
    final eq = entry.indexOf('=');
    if (eq > 0) {
      map[entry.substring(0, eq)] = entry.substring(eq + 1);
    }
  }
  return map;
}
