import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/transfer/protocol_models.dart';

IconData deviceIconFor(DeviceType type) => switch (type) {
  DeviceType.mobile => Icons.smartphone,
  DeviceType.desktop => Icons.computer,
  DeviceType.web => Icons.language,
  DeviceType.headless => Icons.terminal,
  DeviceType.server => Icons.dns,
};

/// One device on the radar. It may be reachable more than one way; the screen
/// decides what tapping it does.
class RadarItem {
  const RadarItem({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    this.badge,
  });

  final String id;
  final String title;
  final String subtitle;
  final IconData icon;

  /// Short label such as "Direct", for a device found over Wi-Fi Direct.
  final String? badge;
  final VoidCallback onTap;
}

/// Phoenix / Nawat radar: a 14dp ember "Nawat core" dot in the center radiating
/// 3 lightweight expanding rings (zero heavy blur), with nearby devices shown
/// as 52dp amber-ringed circles and their names beneath.
class RadarView extends StatefulWidget {
  const RadarView({
    required this.selfName,
    required this.items,
    super.key,
  });

  final String selfName;
  final List<RadarItem> items;

  @override
  State<RadarView> createState() => _RadarViewState();
}

class _RadarViewState extends State<RadarView> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  )..repeat();

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.zajelColors;
    final devices = [...widget.items]..sort((a, b) => a.id.compareTo(b.id));

    return LayoutBuilder(
      builder: (context, constraints) {
        final side = math.min(constraints.maxWidth, constraints.maxHeight);
        final center = Offset(constraints.maxWidth / 2, constraints.maxHeight / 2);
        const bubbleWidth = 112.0;
        const bubbleHeight = 88.0;

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _pulse,
                  builder: (context, _) => CustomPaint(
                    painter: _PhoenixRadarPainter(
                      coreColor: colors.send,
                      ringColor: colors.receive,
                      progress: _pulse.value,
                      radius: side / 2,
                    ),
                  ),
                ),
              ),
            ),
            // Center Nawat core point (14dp ember dot) + self device label pill.
            Positioned(
              left: center.dx - 70,
              top: center.dy - 14,
              width: 140,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: Center(
                      child: Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors.send,
                          border: Border.all(
                            color: colors.bg,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (widget.selfName.trim().isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: colors.surfaceElevated,
                        borderRadius: BorderRadius.circular(ZajelRadii.pill),
                        border: Border.all(color: colors.border),
                      ),
                      child: Text(
                        widget.selfName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: colors.textSecondary,
                          fontSize: 10,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            for (var i = 0; i < devices.length; i++)
              _positioned(
                devices[i],
                index: i,
                count: devices.length,
                center: center,
                radius: side / 2,
                size: const Size(bubbleWidth, bubbleHeight),
                bounds: constraints.biggest,
              ),
          ],
        );
      },
    );
  }

  Widget _positioned(
    RadarItem item, {
    required int index,
    required int count,
    required Offset center,
    required double radius,
    required Size size,
    required Size bounds,
  }) {
    final angle = -math.pi / 2 + 2 * math.pi * index / count + (count == 1 ? 0.6 : 0);
    final distance = radius * (index.isEven ? 0.62 : 0.82);
    final spot = center + Offset(math.cos(angle), math.sin(angle)) * distance;
    final left = (spot.dx - size.width / 2)
        .clamp(0.0, math.max(0.0, bounds.width - size.width))
        .toDouble();
    final top = (spot.dy - size.height / 2)
        .clamp(0.0, math.max(0.0, bounds.height - size.height))
        .toDouble();

    return Positioned(
      left: left,
      top: top,
      width: size.width,
      child: _DeviceBubble(item: item),
    );
  }
}

class _DeviceBubble extends StatelessWidget {
  const _DeviceBubble({required this.item});

  final RadarItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.zajelColors;
    return InkWell(
      onTap: item.onTap,
      borderRadius: BorderRadius.circular(ZajelRadii.card),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.surfaceElevated,
                border: Border.all(color: colors.receive, width: 1.5),
              ),
              child: Icon(item.icon, color: colors.receive, size: 24),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(ZajelRadii.pill),
                border: Border.all(color: colors.border),
              ),
              child: Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (item.badge != null)
              Container(
                margin: const EdgeInsets.only(top: 2),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: colors.receive.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(ZajelRadii.pill),
                ),
                child: Text(
                  item.badge!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.receive,
                    fontSize: 10,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PhoenixRadarPainter extends CustomPainter {
  _PhoenixRadarPainter({
    required this.coreColor,
    required this.ringColor,
    required this.progress,
    required this.radius,
  });

  final Color coreColor;
  final Color ringColor;
  final double progress;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final maxR = radius * 0.96;

    // Subtle static reference rings.
    final staticPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = ringColor.withValues(alpha: 0.12);
    for (final f in const [0.35, 0.66, 0.96]) {
      canvas.drawCircle(center, radius * f, staticPaint);
    }

    // 3 lightweight expanding ember rings with fading opacity (zero blur).
    final wavePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (var i = 0; i < 3; i++) {
      final phase = (progress + i / 3.0) % 1.0;
      final r = 10 + phase * (maxR - 10);
      final opacity = ((1.0 - phase) * 0.42).clamp(0.0, 0.42);
      wavePaint.color = coreColor.withValues(alpha: opacity);
      canvas.drawCircle(center, r, wavePaint);
    }
  }

  @override
  bool shouldRepaint(_PhoenixRadarPainter old) =>
      old.progress != progress ||
      old.coreColor != coreColor ||
      old.ringColor != ringColor ||
      old.radius != radius;
}
