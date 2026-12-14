import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'features/history/history_store.dart';
import 'features/receive/incoming_transfer_host.dart';
import 'features/settings/app_settings.dart';
import 'l10n/l10n.dart';

class ZajelApp extends ConsumerWidget {
  const ZajelApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    ref.watch(historyRecorderProvider); // records received files

    return MaterialApp.router(
      onGenerateTitle: (context) => context.l10n.appName,
      routerConfig: ref.watch(appRouterProvider),
      builder: (context, child) {
        final content = IncomingTransferHost(child: child ?? const SizedBox.shrink());
        return LayoutBuilder(
          builder: (context, constraints) {
            // Phase 4 Desktop responsive layout: center content in a balanced
            // column on wide windows while remaining full-bleed on phones/tablets.
            if (constraints.maxWidth <= 900) return content;
            final theme = Theme.of(context);
            return ColoredBox(
              color: theme.colorScheme.surfaceContainerLowest,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.symmetric(
                        vertical: BorderSide(color: theme.dividerColor.withValues(alpha: 0.4)),
                      ),
                    ),
                    child: ClipRect(child: content),
                  ),
                ),
              ),
            );
          },
        );
      },
      theme: AppTheme.light(settings.locale),
      darkTheme: AppTheme.dark(settings.locale),
      themeMode: settings.themeMode,
      locale: settings.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
    );
  }
}
