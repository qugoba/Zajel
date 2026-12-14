import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/format.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/transfer/transfer_providers.dart';
import '../../core/widgets/zajel_widgets.dart';
import '../../l10n/l10n.dart';
import '../history/history_store.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = context.zajelColors;
    final serviceState = ref.watch(localSendServiceProvider);
    final service = serviceState.value;
    // Riverpod tries a failed start again by itself; until one works, say so.
    final serviceFailed = serviceState.hasError && service == null;
    final history = ref.watch(historyProvider);

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ZajelBrandMark(size: 24),
            const SizedBox(width: 8),
            Text(l10n.appName),
          ],
        ),
        leadingWidth: 60,
        leading: Center(
          child: ZajelIconButton(
            icon: Icons.settings_outlined,
            tooltip: l10n.settingsTitle,
            onPressed: () => context.push(AppRoutes.settings),
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 12),
            child: Center(
              child: ZajelIconButton(
                icon: Icons.qr_code_scanner,
                tooltip: l10n.scanQr,
                onPressed: () => context.push(AppRoutes.qrScan),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            if (serviceFailed) ...[
              ZajelCard(
                accent: colors.error,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.error_outline, color: colors.error),
                        const SizedBox(width: 12),
                        Expanded(child: Text(l10n.serviceFailed)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.refresh),
                      label: Text(l10n.retry),
                      onPressed: () => ref.invalidate(localSendServiceProvider),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            // Readiness capsule: device alias + green ready indicator.
            ZajelCard(
              radius: ZajelRadii.pill,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: serviceFailed ? colors.error : colors.success,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      l10n.homeReadyTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  if (service != null) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: colors.surfaceElevated,
                        borderRadius: BorderRadius.circular(ZajelRadii.pill),
                        border: Border.all(color: colors.border),
                      ),
                      child: Text(
                        service.device.alias,
                        style: theme.textTheme.labelSmall?.copyWith(color: colors.textPrimary),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            // Two side-by-side 116dp hero cards: Phoenix Ember Send & Golden Amber Receive.
            Row(
              children: [
                Expanded(
                  child: _HeroActionCard(
                    height: 116,
                    background: colors.send,
                    borderColor: colors.send,
                    borderWidth: 1.5,
                    foreground: Colors.white,
                    iconBg: Colors.white.withValues(alpha: 0.18),
                    iconColor: Colors.white,
                    icon: Icons.north_east,
                    title: l10n.send,
                    subtitle: l10n.sendSubtitle,
                    onTap: () => context.push(AppRoutes.filePicker),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _HeroActionCard(
                    height: 116,
                    background: colors.surface,
                    borderColor: colors.receive.withValues(alpha: 0.8),
                    borderWidth: 1.5,
                    foreground: colors.textPrimary,
                    iconBg: colors.receive.withValues(alpha: 0.14),
                    iconColor: colors.receive,
                    icon: Icons.south_west,
                    title: l10n.receive,
                    subtitle: l10n.receiveSubtitle,
                    onTap: () => context.push(AppRoutes.qrShow),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // Compact horizontal shortcuts: Browser Link & QR.
            Row(
              children: [
                Expanded(
                  child: _CompactShortcut(
                    icon: Icons.link,
                    iconColor: colors.send,
                    label: l10n.directLink,
                    onTap: () => context.push(AppRoutes.webShare),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _CompactShortcut(
                    icon: Icons.qr_code_2,
                    iconColor: colors.receive,
                    label: l10n.qrTile,
                    onTap: () => context.push(AppRoutes.qrShow),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.recentTransfers,
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                if (history.isNotEmpty)
                  TextButton(
                    onPressed: () => ref.read(historyProvider.notifier).clear(),
                    child: Text(l10n.historyClear),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (history.isEmpty)
              ZajelCard(
                padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 16),
                child: Center(
                  child: Text(
                    l10n.noRecentTransfers,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              )
            else
              ZajelCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (var i = 0; i < history.take(8).length; i++) ...[
                      if (i > 0) Divider(height: 1, color: colors.border),
                      _HistoryRow(entry: history[i]),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _HeroActionCard extends StatelessWidget {
  const _HeroActionCard({
    required this.height,
    required this.background,
    required this.borderColor,
    required this.borderWidth,
    required this.foreground,
    required this.iconBg,
    required this.iconColor,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final double height;
  final Color background;
  final Color borderColor;
  final double borderWidth;
  final Color foreground;
  final Color iconBg;
  final Color iconColor;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Material(
      color: background,
      elevation: isDark ? 0 : 1,
      shadowColor: isDark ? Colors.transparent : Colors.black12,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ZajelRadii.card),
        side: BorderSide(color: borderColor, width: borderWidth),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: iconBg,
                    borderRadius: BorderRadius.circular(ZajelRadii.control),
                  ),
                  child: Icon(icon, color: iconColor, size: 22),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: foreground,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: foreground.withValues(alpha: 0.78),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CompactShortcut extends StatelessWidget {
  const _CompactShortcut({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.zajelColors;
    return ZajelCard(
      color: colors.surfaceElevated,
      radius: ZajelRadii.control,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      onTap: onTap,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 20, color: iconColor),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
          ),
        ],
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.entry});

  final HistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = context.zajelColors;
    final sent = entry.direction == TransferDirection.sent;
    final tint = sent ? colors.send : colors.receive;
    final when = DateFormat.yMd(Localizations.localeOf(context).toString())
        .add_Hm()
        .format(entry.at);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colors.surfaceElevated,
              borderRadius: BorderRadius.circular(ZajelRadii.control),
              border: Border.all(color: colors.border),
            ),
            child: Icon(fileIconFor(entry.name), color: colors.textPrimary, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  '${sent ? l10n.directionSent : l10n.directionReceived}'
                  '${entry.peer.isEmpty ? '' : ' · ${entry.peer}'} · $when',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                formatBytes(entry.size),
                style: ZajelTypography.numericMeta(context, color: colors.textSecondary),
              ),
              const SizedBox(width: 6),
              Icon(
                sent ? Icons.north_east : Icons.south_west,
                size: 16,
                color: tint,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
