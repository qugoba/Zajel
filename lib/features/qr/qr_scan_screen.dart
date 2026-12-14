import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_code_scanner_plus/qr_code_scanner_plus.dart';

import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/transfer/transfer_providers.dart';
import '../../core/transport/pairing_payload.dart';
import '../../core/transport/transport_manager.dart';
import '../../l10n/l10n.dart';

/// Builds the camera view. Calls [onCode] with the text of each QR code seen.
/// A provider, so tests can stand in for the camera.
typedef QrScannerBuilder = Widget Function(BuildContext context, ValueChanged<String> onCode);

final qrScannerBuilderProvider = Provider<QrScannerBuilder>(
  (ref) =>
      (context, onCode) => _CameraScanner(onCode: onCode),
);

/// The sending side of a QR pairing: scan, join the hotspot, send.
class QrScanScreen extends ConsumerStatefulWidget {
  const QrScanScreen({super.key});

  @override
  ConsumerState<QrScanScreen> createState() => _QrScanScreenState();
}

class _QrScanScreenState extends ConsumerState<QrScanScreen> {
  bool _busy = false;
  DateTime _lastInvalid = DateTime.fromMillisecondsSinceEpoch(0);

  void _onCode(String raw) {
    if (_busy) return;
    final l10n = context.l10n;

    final PairingPayload payload;
    try {
      payload = PairingPayload.parse(raw);
    } on PairingFormatException {
      // The camera sees the same code many times a second: warn once in a while.
      final now = DateTime.now();
      if (now.difference(_lastInvalid) > const Duration(seconds: 3)) {
        _lastInvalid = now;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.qrInvalid)));
      }
      return;
    }

    if (ref.read(selectedFilesProvider).isEmpty) {
      _busy = true;
      // Keep the code: once files are chosen, Send goes on with it.
      ref.read(pendingQrProvider.notifier).remember(payload);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.pickFilesFirst)));
      context.pushReplacement(AppRoutes.filePicker);
      return;
    }

    setState(() => _busy = true);
    // Join the hotspot and send. The progress screen shows each step and any
    // failure with a message that says what to do.
    ref.read(sendJobProvider.notifier).sendVia([QrRoute(payload)]);
    context.pushReplacement(AppRoutes.transfer);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = context.zajelColors;
    final scanner = ref.watch(qrScannerBuilderProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.qrScanTitle)),
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(child: scanner(context, _onCode)),
            // Dark 65% volcanic mask with rounded 24dp cutout and ember corners.
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _ScannerOverlayPainter(
                    maskColor: ZajelColors.dark.bg.withValues(alpha: 0.65),
                    cornerColor: colors.send,
                    cutoutSize: 256,
                    cornerRadius: ZajelRadii.scannerFrame,
                  ),
                ),
              ),
            ),
            Positioned(
              left: 20,
              right: 20,
              bottom: 24,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: colors.surface.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(ZajelRadii.pill),
                  border: Border.all(color: colors.border),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.center_focus_strong, size: 18, color: colors.send),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        _busy ? l10n.qrConnecting : l10n.qrScanHint,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The camera, using ZXing on the device. (The usual Google ML Kit scanner is
/// avoided on purpose: it ships telemetry code that talks to Google, which an
/// offline app with no analytics must not contain.)
class _CameraScanner extends StatefulWidget {
  const _CameraScanner({required this.onCode});

  final ValueChanged<String> onCode;

  @override
  State<_CameraScanner> createState() => _CameraScannerState();
}

class _CameraScannerState extends State<_CameraScanner> with WidgetsBindingObserver {
  final _viewKey = GlobalKey(debugLabel: 'zajel-qr-view');
  QRViewController? _controller;
  StreamSubscription<Barcode>? _subscription;
  bool _denied = false;
  bool _flashOn = false;

  bool get _cameraSupported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controller;
    if (controller == null) return;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      unawaited(controller.pauseCamera().catchError((_) {}));
    } else if (state == AppLifecycleState.resumed) {
      unawaited(controller.resumeCamera().catchError((_) {}));
    }
  }

  void _onCreated(QRViewController controller) {
    _controller = controller;
    _subscription = controller.scannedDataStream.listen((barcode) {
      final value = barcode.code;
      if (value != null) widget.onCode(value);
    });
  }

  Future<void> _toggleFlash() async {
    final controller = _controller;
    if (controller == null) return;
    try {
      await controller.toggleFlash();
      final on = await controller.getFlashStatus();
      if (mounted) setState(() => _flashOn = on ?? !_flashOn);
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (!_cameraSupported) {
      return ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.no_photography_outlined, size: 56),
                const SizedBox(height: 16),
                Text(l10n.tfUnsupported, textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      );
    }
    return Stack(
      children: [
        QRView(
          key: _viewKey,
          onQRViewCreated: _onCreated,
          formatsAllowed: const [BarcodeFormat.qrcode],
          onPermissionSet: (_, granted) {
            if (mounted) setState(() => _denied = !granted);
          },
        ),
        if (!_denied)
          Positioned(
            left: 0,
            right: 0,
            bottom: 92,
            child: Center(
              child: IconButton.filled(
                style: IconButton.styleFrom(
                  backgroundColor: _flashOn
                      ? context.zajelColors.send
                      : context.zajelColors.surfaceElevated.withValues(alpha: 0.9),
                  foregroundColor: _flashOn
                      ? Colors.white
                      : context.zajelColors.textPrimary,
                  minimumSize: const Size(52, 52),
                ),
                onPressed: _toggleFlash,
                icon: Icon(_flashOn ? Icons.flash_on : Icons.flash_off),
              ),
            ),
          ),
        if (_denied)
          Positioned.fill(
            child: ColoredBox(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.no_photography_outlined, size: 56),
                      const SizedBox(height: 16),
                      Text(l10n.cameraDenied, textAlign: TextAlign.center),
                      const SizedBox(height: 16),
                      // After allowing access in the system dialog or settings.
                      FilledButton(
                        onPressed: () {
                          setState(() => _denied = false);
                          _controller?.resumeCamera();
                        },
                        child: Text(l10n.retry),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Draws a 65% dark volcanic mask with a clear rounded 24dp cutout and four
/// luminous Phoenix Ember corner brackets.
class _ScannerOverlayPainter extends CustomPainter {
  _ScannerOverlayPainter({
    required this.maskColor,
    required this.cornerColor,
    required this.cutoutSize,
    required this.cornerRadius,
  });

  final Color maskColor;
  final Color cornerColor;
  final double cutoutSize;
  final double cornerRadius;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: cutoutSize,
      height: cutoutSize,
    );
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(cornerRadius));

    final mask = Path()
      ..addRect(Offset.zero & size)
      ..addRRect(rrect)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(mask, Paint()..color = maskColor);

    // Four crisp ember corner arcs.
    final paint = Paint()
      ..color = cornerColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;

    const arm = 26.0;
    final r = cornerRadius;
    // Top-left
    canvas.drawPath(
      Path()
        ..moveTo(rect.left, rect.top + r + arm)
        ..lineTo(rect.left, rect.top + r)
        ..arcToPoint(Offset(rect.left + r, rect.top), radius: Radius.circular(r))
        ..lineTo(rect.left + r + arm, rect.top),
      paint,
    );
    // Top-right
    canvas.drawPath(
      Path()
        ..moveTo(rect.right - r - arm, rect.top)
        ..lineTo(rect.right - r, rect.top)
        ..arcToPoint(Offset(rect.right, rect.top + r), radius: Radius.circular(r))
        ..lineTo(rect.right, rect.top + r + arm),
      paint,
    );
    // Bottom-right
    canvas.drawPath(
      Path()
        ..moveTo(rect.right, rect.bottom - r - arm)
        ..lineTo(rect.right, rect.bottom - r)
        ..arcToPoint(Offset(rect.right - r, rect.bottom), radius: Radius.circular(r))
        ..lineTo(rect.right - r - arm, rect.bottom),
      paint,
    );
    // Bottom-left
    canvas.drawPath(
      Path()
        ..moveTo(rect.left + r + arm, rect.bottom)
        ..lineTo(rect.left + r, rect.bottom)
        ..arcToPoint(Offset(rect.left, rect.bottom - r), radius: Radius.circular(r))
        ..lineTo(rect.left, rect.bottom - r - arm),
      paint,
    );

    // Subtle Phoenix Ember horizontal scan guide line across the frame center.
    final scanLinePaint = Paint()
      ..color = cornerColor.withValues(alpha: 0.55)
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(rect.left + 16, rect.center.dy),
      Offset(rect.right - 16, rect.center.dy),
      scanLinePaint,
    );
  }

  @override
  bool shouldRepaint(_ScannerOverlayPainter old) =>
      old.maskColor != maskColor ||
      old.cornerColor != cornerColor ||
      old.cutoutSize != cutoutSize;
}
