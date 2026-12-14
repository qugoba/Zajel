import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/format.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/transfer/transfer_providers.dart';
import '../../core/transport/transport_manager.dart';
import '../../core/widgets/transfer_widgets.dart';
import '../../core/widgets/zajel_widgets.dart';
import '../../l10n/l10n.dart';
import '../qr/transport_messages.dart';
import 'radar_view.dart';

class TransferProgressScreen extends ConsumerStatefulWidget {
  const TransferProgressScreen({super.key});

  @override
  ConsumerState<TransferProgressScreen> createState() =>
      _TransferProgressScreenState();
}

class _TransferProgressScreenState
    extends ConsumerState<TransferProgressScreen> {
  Future<void> _askPin() async {
    final controller = TextEditingController();
    final l10n = context.l10n;
    final pin = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.enterPin),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.pinRequiredHint),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType: TextInputType.number,
              onSubmitted: (value) => Navigator.of(context).pop(value),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: Text(l10n.ok),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted) return;

    final job = ref.read(sendJobProvider);
    if (pin == null || pin.isEmpty || job.target == null) {
      ref.read(sendJobProvider.notifier).reset();
      context.go(AppRoutes.home);
      return;
    }
    await ref.read(sendJobProvider.notifier).submitPin(pin);
  }

  /// When joining the hotspot automatically fails (some phones refuse it), the
  /// user can join it in the system's Wi-Fi settings; the send then continues.
  Future<void> _joinManually() async {
    final notifier = ref.read(sendJobProvider.notifier);
    final payload = notifier.lastQrPayload;
    if (payload == null) return;
    final l10n = context.l10n;
    final connected = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.joinManually),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.joinManuallyIntro),
            const SizedBox(height: 16),
            _CopyField(label: l10n.qrNetworkLabel, value: payload.ssid),
            const SizedBox(height: 8),
            _CopyField(label: l10n.joinPassword, value: payload.passphrase),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.joinConnected),
          ),
        ],
      ),
    );
    if (connected != true || !mounted) return;
    await notifier.sendVia([QrRoute(payload, alreadyJoined: true)]);
  }

  /// Back during a transfer: stop it only if the user says so.
  Future<void> _confirmStop() async {
    final l10n = context.l10n;
    final stop = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.stopTransferTitle),
        content: Text(l10n.stopTransferBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.keepTransferring),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.stopTransferConfirm),
          ),
        ],
      ),
    );
    if (stop != true || !mounted) return;
    await ref.read(sendJobProvider.notifier).cancel();
    if (mounted) context.go(AppRoutes.home);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final job = ref.watch(sendJobProvider);

    ref.listen(sendJobProvider.select((j) => j.status), (_, status) {
      if (status == SendStatus.sending) {
        // Re-read Wi-Fi info after joining a direct hotspot so SlowLinkHint
        // reflects the active link instead of the previous router.
        ref.invalidate(wifiInfoProvider);
      }
      if (status == SendStatus.done) {
        context.go(AppRoutes.done);
      }
      if (status == SendStatus.needsPin) _askPin();
    });

    final failed = job.status == SendStatus.failed;
    final remaining = job.totalBytes - job.sentBytes;
    final etaSeconds = job.bytesPerSecond > 0
        ? (remaining / job.bytesPerSecond).ceil()
        : null;
    final finished = job.files
        .where(
          (f) =>
              job.sentPerFile.containsKey(f.id) &&
              job.sentPerFile[f.id]! >= f.size,
        )
        .length;
    final target = job.target;

    // While a transfer runs, Back must not leave it going with no screen (a
    // second send could then start on top of it): it asks first.
    final busy =
        job.status == SendStatus.connecting || job.status == SendStatus.sending;

    return PopScope(
      canPop: !busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmStop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.transferTitle),
          automaticallyImplyLeading: !busy,
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (target != null)
                              ZajelCard(
                                child: Row(
                                  children: [
                                    IconBadge(
                                      icon: deviceIconFor(target.info.deviceType),
                                      color: context.zajelColors.secondaryText,
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            l10n.connectedTo,
                                            style: theme.textTheme.bodySmall,
                                          ),
                                          Text(
                                            target.info.alias,
                                            style: theme.textTheme.titleMedium
                                                ?.copyWith(fontWeight: FontWeight.w700),
                                          ),
                                          // Before the route is set up there is no address yet.
                                          if (!target.address.isLoopback)
                                            Text(
                                              target.address.address,
                                              style: theme.textTheme.bodySmall,
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            const SizedBox(height: 14),
                            if (failed)
                              ZajelCard(
                                child: Column(
                                  children: [
                                    Icon(
                                      Icons.error_outline,
                                      size: 56,
                                      color: scheme.error,
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      job.error == 'unreachable'
                                          ? l10n.deviceGone
                                          : job.error == 'declined'
                                          ? l10n.declinedByReceiver
                                          : job.error == 'busy'
                                          ? l10n.receiverBusy
                                          : job.error == 'service'
                                          ? l10n.serviceFailed
                                          : job.error == 'nospace'
                                          ? l10n.receiverNoSpace
                                          : job.error == 'interrupted'
                                          ? l10n.sendInterrupted
                                          : job.error == 'refused'
                                          ? l10n.sendRefused
                                          : job.error == 'damaged'
                                          ? l10n.sendDamaged
                                          : transportFailureOf(job.error) != null
                                          ? transportMessage(
                                              l10n,
                                              transportFailureOf(job.error)!,
                                            )
                                          : l10n.sendFailedGeneric,
                                      textAlign: TextAlign.center,
                                    ),
                                    if (transportFailureOf(job.error) != null &&
                                        ref
                                                .read(sendJobProvider.notifier)
                                                .lastQrPayload !=
                                            null) ...[
                                      const SizedBox(height: 12),
                                      OutlinedButton.icon(
                                        icon: const Icon(Icons.wifi_password),
                                        label: Text(l10n.joinManually),
                                        onPressed: _joinManually,
                                      ),
                                    ],
                                  ],
                                ),
                              )
                            else
                              ZajelCard(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      crossAxisAlignment: CrossAxisAlignment.baseline,
                                      textBaseline: TextBaseline.alphabetic,
                                      children: [
                                        Text(
                                          (job.bytesPerSecond / (1024 * 1024))
                                              .toStringAsFixed(1),
                                          style: ZajelTypography.speedHero(
                                            context.zajelColors.send,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          'MB/s',
                                          style: theme.textTheme.titleMedium?.copyWith(
                                            color: context.zajelColors.send,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 16),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: StatTile(
                                            label: l10n.transferredSoFar,
                                            value:
                                                '${formatBytes(job.sentBytes)} / ${formatBytes(job.totalBytes)}',
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: StatTile(
                                            label: l10n.etaLabel,
                                            value: etaSeconds == null
                                                ? '—'
                                                : formatEta(context, etaSeconds),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 16),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            l10n.overallProgress,
                                            style: theme.textTheme.bodySmall,
                                          ),
                                        ),
                                        Text(
                                          '${(job.fraction * 100).round()}%',
                                          style: ZajelTypography.numericMeta(
                                            context,
                                            color: context.zajelColors.primaryText,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    ZajelProgressBar(
                                      value: job.status == SendStatus.connecting
                                          ? null
                                          : job.fraction,
                                      height: 6,
                                    ),
                                  ],
                                ),
                              ),
                            if (!failed)
                              SlowLinkHint(
                                bytesPerSecond: job.bytesPerSecond,
                                transferredBytes: job.sentBytes,
                              ),
                            const SizedBox(height: 22),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    l10n.fileListTitle(job.files.length),
                                    style: theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                Text(
                                  '$finished / ${job.files.length}',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      sliver: SliverList.separated(
                        itemCount: job.files.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final file = job.files[index];
                          return _FileRow(
                            name: file.name,
                            size: file.size,
                            sent: job.sentPerFile[file.id] ?? 0,
                            started: job.sentPerFile.containsKey(file.id),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: failed
                    // After a failure the files stay selected: try the same
                    // device again, pick another one, or leave.
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (ref.read(sendJobProvider.notifier).canRetry) ...[
                            FilledButton.icon(
                              icon: const Icon(Icons.refresh),
                              label: Text(l10n.tryAgain),
                              onPressed: () => ref.read(sendJobProvider.notifier).retry(),
                            ),
                            const SizedBox(height: 10),
                          ],
                          OutlinedButton.icon(
                            icon: const Icon(Icons.devices),
                            label: Text(l10n.chooseAnotherDevice),
                            onPressed: () {
                              ref.read(sendJobProvider.notifier).reset();
                              // Home stays underneath, so Back does not close the app.
                              context.go(AppRoutes.home);
                              context.push(AppRoutes.discovery);
                            },
                          ),
                          TextButton(
                            onPressed: () {
                              ref.read(sendJobProvider.notifier).reset();
                              context.go(AppRoutes.home);
                            },
                            child: Text(l10n.ok),
                          ),
                        ],
                      )
                    : OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          backgroundColor: context.zajelColors.surface,
                          foregroundColor: context.zajelColors.error,
                          side: BorderSide(color: context.zajelColors.error),
                        ),
                        icon: const Icon(Icons.close),
                        onPressed: () async {
                          await ref.read(sendJobProvider.notifier).cancel();
                          if (context.mounted) context.go(AppRoutes.home);
                        },
                        label: Text(l10n.cancel),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A labelled value with a copy button, for a network name or password.
class _CopyField extends StatelessWidget {
  const _CopyField({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.bodySmall),
              SelectableText(
                value,
                textDirection: TextDirection.ltr,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          icon: const Icon(Icons.copy),
          tooltip: context.l10n.copy,
          onPressed: () => Clipboard.setData(ClipboardData(text: value)),
        ),
      ],
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.name,
    required this.size,
    required this.sent,
    required this.started,
  });

  final String name;
  final int size;
  final int sent;
  final bool started;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final done = started && sent >= size;
    final active = started && !done;
    final fraction = size == 0 ? 1.0 : (sent / size).clamp(0.0, 1.0);
    final success = context.zajelColors.success;
    final accent = context.zajelColors.primaryText;

    final (label, color) = done
        ? (l10n.fileDone, success)
        : active
        ? (l10n.fileSending, accent)
        : (l10n.fileWaiting, scheme.onSurface.withValues(alpha: 0.6));

    return ZajelCard(
      accent: active ? accent : null,
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Row(
            children: [
              IconBadge(
                icon: fileIconFor(name),
                color: done ? success : accent,
                size: 44,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '$label · ${formatBytes(size)}',
                      style: theme.textTheme.bodySmall?.copyWith(color: color),
                    ),
                  ],
                ),
              ),
              if (done)
                Icon(Icons.check_circle, color: success)
              else if (active)
                Text(
                  '${(fraction * 100).round()}%',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: accent,
                  ),
                )
              else
                Icon(Icons.hourglass_empty, color: color),
            ],
          ),
          if (active) ...[
            const SizedBox(height: 10),
            ZajelProgressBar(value: fraction, height: 6),
          ],
        ],
      ),
    );
  }
}
