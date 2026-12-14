import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/transfer/localsend_service.dart';
import '../../core/transfer/transfer_providers.dart';
import '../../core/transport/pairing_payload.dart';
import '../../core/transport/transport_manager.dart';

sealed class QrHostState {
  const QrHostState();
}

class QrHostStarting extends QrHostState {
  const QrHostStarting();
}

class QrHostReady extends QrHostState {
  const QrHostReady(this.payload);

  final PairingPayload payload;
}

class QrHostFailed extends QrHostState {
  const QrHostFailed(this.reason);

  final TransportFailure reason;
}

/// Hosts a hotspot and shows its QR code, while accepting one pairing.
///
/// The receiver arms a one-time token and PIN; the hotspot and the arming are
/// undone when the screen goes away, so a QR code never outlives its screen.
class QrHostNotifier extends Notifier<QrHostState> {
  final _random = Random.secure();
  bool _started = false;

  // Kept so that cleanup does not need `ref`, which is gone once disposed.
  LocalSendService? _service;
  TransportManager? _manager;
  StreamSubscription<void>? _stopped;

  @override
  QrHostState build() {
    ref.onDispose(() {
      if (_started) _undo();
    });
    return const QrHostStarting();
  }

  Future<void> start() async {
    if (_started) await _undo();
    state = const QrHostStarting();

    final manager = ref.read(transportManagerProvider);
    final service = await ref.read(localSendServiceProvider.future);
    if (!ref.mounted) return;
    if (manager == null || service == null) {
      state = const QrHostFailed(TransportFailure.unsupported);
      return;
    }
    try {
      final hotspot = await manager.startHotspot();
      if (!ref.mounted) {
        // The QR screen was closed while the hotspot was still starting:
        // stop it now so it does not stay active with no screen.
        try {
          await manager.stopHotspot();
        } catch (_) {}
        return;
      }
      _started = true;
      _service = service;
      _manager = manager;
      final token = base64Url.encode(List.generate(18, (_) => _random.nextInt(256))).replaceAll('=', '');
      final pin = (100000 + _random.nextInt(900000)).toString();
      service.armPairing(token: token, pin: pin);
      final payload = PairingPayload(
        ssid: hotspot.credentials.ssid,
        passphrase: hotspot.credentials.passphrase,
        ip: hotspot.address.address,
        port: service.device.port,
        fingerprint: service.device.fingerprint,
        token: token,
        pin: pin,
        alias: service.device.alias,
      );
      // A sender on the same Wi-Fi gets the way in by asking, without scanning:
      // the hotspot and the one-time token, but not the PIN. The PIN is for a
      // person reading it off this screen and stays on this screen.
      service.directOffer = PairingPayload(
        ssid: payload.ssid,
        passphrase: payload.passphrase,
        ip: payload.ip,
        port: payload.port,
        fingerprint: payload.fingerprint,
        token: payload.token,
        pin: '000000',
        alias: payload.alias,
      ).encode();
      // A code for a network that is gone would only send the other phone
      // looking for it: say so, with a retry that makes a new one.
      _stopped = manager.hotspotStopped.listen((_) async {
        if (!_started) return;
        await _undo();
        if (ref.mounted) state = const QrHostFailed(TransportFailure.hotspotStopped);
      });
      state = QrHostReady(payload);
    } on TransportException catch (e) {
      if (!ref.mounted) return;
      state = QrHostFailed(e.reason);
    }
  }

  Future<void> _undo() async {
    _started = false;
    unawaited(_stopped?.cancel());
    _stopped = null;
    _service?.disarmPairing();
    _service?.directOffer = null;
    try {
      await _manager?.stopHotspot();
    } catch (_) {}
    _service = null;
    _manager = null;
  }
}

final qrHostProvider = NotifierProvider.autoDispose<QrHostNotifier, QrHostState>(
  QrHostNotifier.new,
);
