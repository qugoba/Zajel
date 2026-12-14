import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../theme/app_theme.dart';

/// A clean Phoenix surface block with crisp 1dp border in dark mode and soft
/// elevation in light mode.
class ZajelCard extends StatelessWidget {
  const ZajelCard({
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.accent,
    this.color,
    this.borderColor,
    this.borderWidth = 1,
    this.radius = ZajelRadii.card,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  /// A colored strip on the leading edge, used to mark the active item.
  final Color? accent;
  final Color? color;
  final Color? borderColor;
  final double borderWidth;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = context.zajelColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: color ?? colors.surface,
      elevation: isDark ? 0 : 1,
      shadowColor: isDark ? Colors.transparent : Colors.black12,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(
          color: borderColor ?? colors.border,
          width: borderWidth,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: accent == null
              ? null
              : BoxDecoration(
                  border: BorderDirectional(
                    start: BorderSide(color: accent!, width: 3.5),
                  ),
                ),
          padding: padding,
          child: child,
        ),
      ),
    );
  }
}

/// Phoenix 6dp pill progress bar with linear gradient from Ember (`send`) to
/// Golden Amber (`receive`). Falls back to indeterminate indicator when [value]
/// is null.
class ZajelProgressBar extends StatelessWidget {
  const ZajelProgressBar({
    required this.value,
    this.height = 6,
    super.key,
  });

  final double? value;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = context.zajelColors;
    final v = value;
    if (v == null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(ZajelRadii.pill),
        child: LinearProgressIndicator(
          minHeight: height,
          backgroundColor: colors.surfaceElevated,
          color: colors.send,
        ),
      );
    }
    final clamped = v.clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(ZajelRadii.pill),
      child: Container(
        height: height,
        width: double.infinity,
        color: colors.surfaceElevated,
        alignment: AlignmentDirectional.centerStart,
        child: FractionallySizedBox(
          widthFactor: clamped,
          heightFactor: 1,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(ZajelRadii.pill),
              gradient: LinearGradient(
                colors: [colors.send, colors.receive],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A small icon in a tinted rounded square.
class IconBadge extends StatelessWidget {
  const IconBadge({
    required this.icon,
    this.color,
    this.size = 44,
    super.key,
  });

  final IconData icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? context.zajelColors.primaryText;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(ZajelRadii.control),
      ),
      child: Icon(icon, color: tint, size: size * 0.5),
    );
  }
}

/// Framed 40×40 Phoenix surface icon button used in top app bars (Stitch spec).
class ZajelIconButton extends StatelessWidget {
  const ZajelIconButton({
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.color,
    super.key,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = context.zajelColors;
    final button = Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ZajelRadii.control),
        side: BorderSide(color: colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Icon(icon, size: 20, color: color ?? colors.textPrimary),
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

/// Geometric Origami Phoenix emblem painted directly from [ZajelColors] tokens
/// so it renders crisply at any DPR with zero extra image asset overhead.
class ZajelBrandMark extends StatelessWidget {
  const ZajelBrandMark({this.size = 24, super.key});

  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.zajelColors;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _OrigamiPhoenixPainter(
          ember: colors.send,
          amber: colors.receive,
          core: colors.textPrimary,
        ),
      ),
    );
  }
}

class _OrigamiPhoenixPainter extends CustomPainter {
  const _OrigamiPhoenixPainter({
    required this.ember,
    required this.amber,
    required this.core,
  });

  final Color ember;
  final Color amber;
  final Color core;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Back golden wing facet.
    final backWing = Path()
      ..moveTo(w * 0.52, h * 0.56)
      ..lineTo(w * 0.10, h * 0.18)
      ..lineTo(w * 0.44, h * 0.34)
      ..close();
    canvas.drawPath(backWing, Paint()..color = amber);

    // Front ember primary wing + torso.
    final mainWing = Path()
      ..moveTo(w * 0.14, h * 0.40)
      ..lineTo(w * 0.56, h * 0.34)
      ..lineTo(w * 0.62, h * 0.64)
      ..lineTo(w * 0.24, h * 0.88)
      ..lineTo(w * 0.44, h * 0.58)
      ..close();
    canvas.drawPath(mainWing, Paint()..color = ember);

    // Head & beak pointing forward-up.
    final head = Path()
      ..moveTo(w * 0.56, h * 0.34)
      ..lineTo(w * 0.76, h * 0.28)
      ..lineTo(w * 0.92, h * 0.40)
      ..lineTo(w * 0.62, h * 0.64)
      ..close();
    canvas.drawPath(head, Paint()..color = amber);

    // Tail ember accent.
    final tail = Path()
      ..moveTo(w * 0.44, h * 0.62)
      ..lineTo(w * 0.62, h * 0.64)
      ..lineTo(w * 0.38, h * 0.92)
      ..close();
    canvas.drawPath(tail, Paint()..color = ember.withValues(alpha: 0.85));

    // Luminous Nawat core dot.
    canvas.drawCircle(
      Offset(w * 0.56, h * 0.50),
      w * 0.065,
      Paint()..color = core,
    );
  }

  @override
  bool shouldRepaint(_OrigamiPhoenixPainter old) =>
      old.ember != ember || old.amber != amber || old.core != core;
}

/// An icon that suggests a file's kind from its name.
IconData fileIconFor(String name) {
  final dot = name.lastIndexOf('.');
  final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  return switch (ext) {
    'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' || 'heic' || 'bmp' => Icons.image_outlined,
    'mp4' || 'mkv' || 'mov' || 'avi' || 'webm' || '3gp' => Icons.movie_outlined,
    'mp3' || 'flac' || 'wav' || 'm4a' || 'ogg' || 'aac' => Icons.audiotrack_outlined,
    'apk' || 'aab' => Icons.android,
    'pdf' => Icons.picture_as_pdf_outlined,
    'zip' || 'rar' || '7z' || 'tar' || 'gz' => Icons.folder_zip_outlined,
    'doc' || 'docx' || 'txt' || 'odt' || 'rtf' => Icons.description_outlined,
    _ => Icons.insert_drive_file_outlined,
  };
}

/// A round avatar with the first letter of a device name.
class DeviceAvatar extends StatelessWidget {
  const DeviceAvatar({required this.name, this.radius = 24, super.key});

  final String name;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = context.zajelColors;
    final letter = name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();
    return CircleAvatar(
      radius: radius,
      backgroundColor: colors.send,
      foregroundColor: Colors.white,
      child: Text(
        letter,
        style: TextStyle(fontSize: radius * 0.9, fontWeight: FontWeight.w800),
      ),
    );
  }
}

/// "12 s", "3 min 5 s", or "2 h 15 min", from a number of seconds.
String formatEta(BuildContext context, int seconds) {
  final l10n = context.l10n;
  final clamped = seconds < 0 ? 0 : seconds;
  if (clamped < 60) return l10n.etaSeconds(clamped);
  if (clamped < 3600) return l10n.etaMinutes(clamped ~/ 60, clamped % 60);
  return l10n.etaHours(clamped ~/ 3600, (clamped % 3600) ~/ 60);
}
