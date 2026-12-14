import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/format.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/transfer/transfer_providers.dart';
import '../../core/widgets/zajel_widgets.dart';
import '../../l10n/l10n.dart';

class DoneScreen extends ConsumerWidget {
  const DoneScreen({super.key});

  void _finish(WidgetRef ref) {
    ref.read(sendJobProvider.notifier).reset();
    ref.read(selectedFilesProvider.notifier).clear();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final success = context.zajelColors.success;
    final job = ref.watch(sendJobProvider);

    // This screen is alone on the stack, so a plain Back would close the app.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _finish(ref);
        context.go(AppRoutes.home);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.doneTitle),
          automaticallyImplyLeading: false,
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 88,
                          height: 88,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: success.withValues(alpha: 0.15),
                            border: Border.all(
                              color: success.withValues(alpha: 0.35),
                              width: 1.5,
                            ),
                          ),
                          child: Icon(
                            Icons.check_circle,
                            size: 52,
                            color: success,
                          ),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          l10n.doneTitle,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 16),
                        ZajelCard(
                          padding: EdgeInsets.zero,
                          child: Column(
                            children: [
                              Padding(
                                padding: const EdgeInsets.all(14),
                                child: Row(
                                  children: [
                                    IconBadge(
                                      icon: Icons.folder_outlined,
                                      color: success,
                                      size: 40,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        '${l10n.filesCount(job.files.length)} · ${formatBytes(job.totalBytes)}',
                                        style: theme.textTheme.titleSmall?.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (job.target != null) ...[
                                Divider(height: 1, color: context.zajelColors.border),
                                Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Row(
                                    children: [
                                      IconBadge(
                                        icon: Icons.smartphone,
                                        color: context.zajelColors.receive,
                                        size: 40,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          job.target!.info.alias,
                                          style: theme.textTheme.titleSmall?.copyWith(
                                            color: context.zajelColors.receive,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                FilledButton(
                  onPressed: () {
                    _finish(ref);
                    // Home stays underneath, so Back from the picker goes there.
                    context.go(AppRoutes.home);
                    context.push(AppRoutes.filePicker);
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(l10n.sendMore),
                      const SizedBox(width: 8),
                      const Icon(Icons.north_east, size: 18),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    backgroundColor: context.zajelColors.surface,
                  ),
                  onPressed: () {
                    _finish(ref);
                    context.go(AppRoutes.home);
                  },
                  child: Text(l10n.appName),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
