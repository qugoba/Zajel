import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/format.dart';
import '../../core/platform/platform_api.g.dart';
import '../../core/platform/platform_providers.dart';
import '../../core/router/app_router.dart';
import '../../core/transfer/localsend_service.dart';
import '../../core/transfer/transfer_providers.dart';
import '../../l10n/l10n.dart';

/// Sits above the router and shows the accept/decline dialog whenever another
/// device asks to send files, whichever screen is open. Also registers the
/// Android Pigeon callback for direct Accept/Decline notification actions (A6).
class IncomingTransferHost extends ConsumerStatefulWidget {
  const IncomingTransferHost({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<IncomingTransferHost> createState() => _IncomingTransferHostState();
}

class _IncomingTransferHostState extends ConsumerState<IncomingTransferHost>
    implements IncomingActionCallbacks {
  @override
  void initState() {
    super.initState();
    if (!kIsWeb && Platform.isAndroid) {
      IncomingActionCallbacks.setUp(this);
    }
  }

  @override
  void dispose() {
    if (!kIsWeb && Platform.isAndroid) {
      IncomingActionCallbacks.setUp(null);
    }
    super.dispose();
  }

  @override
  void onIncomingAction(bool accept) {
    ref.read(localSendServiceProvider).value?.respondToIncoming(accept: accept);
  }

  @override
  Widget build(BuildContext context) {
    // Starts the service as soon as the app opens.
    ref.watch(localSendServiceProvider);

    ref.listen(incomingTransferProvider, (_, next) {
      final pending = next.value;
      if (pending == null || pending.isDecided) return;
      final dialogContext = rootNavigatorKey.currentContext;
      if (dialogContext == null) {
        pending.decline();
        return;
      }
      // Not on screen (another app is in front, or the screen is off): the
      // dialog alone would go unseen until the request times out.
      final onScreen = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      if (!onScreen && !kIsWeb && Platform.isAndroid) {
        final l10n = dialogContext.l10n;
        final transfer = pending.transfer;
        final platform = ref.read(platformApiProvider);
        unawaited(
          platform
              .showIncomingNotification(
                l10n.incomingTitle,
                l10n.incomingBody(
                  transfer.sender.alias,
                  transfer.files.length,
                  formatBytes(transfer.totalBytes),
                ),
                l10n.accept,
                l10n.decline,
              )
              .catchError((_) {}),
        );
        unawaited(
          pending.decision.then((_) => platform.cancelIncomingNotification()).catchError((_) {}),
        );
      }
      unawaited(
        showDialog<void>(
          context: dialogContext,
          barrierDismissible: false,
          builder: (_) => _IncomingDialog(pending: pending),
        ).then((_) async {
          // Once the user accepts, show the receiving screen at once, so they
          // can see the transfer, its speed and where the files are saved.
          //
          // Pushed on top, never "go": the screen underneath may be the one
          // that owns the network the transfer runs on (the QR hotspot, or
          // being visible over Wi-Fi Direct). Replacing it would close that
          // network a moment after Accept, and the transfer with it.
          final accepted = await pending.decision;
          final context = rootNavigatorKey.currentContext;
          if (accepted != null && context != null && context.mounted) {
            final router = GoRouter.of(context);
            if (router.routerDelegate.currentConfiguration.uri.path != AppRoutes.receive) {
              unawaited(router.push(AppRoutes.receive));
            }
          }
        }),
      );
    });
    return widget.child;
  }
}

class _IncomingDialog extends StatefulWidget {
  const _IncomingDialog({required this.pending});

  final PendingIncoming pending;

  @override
  State<_IncomingDialog> createState() => _IncomingDialogState();
}

class _IncomingDialogState extends State<_IncomingDialog> {
  @override
  void initState() {
    super.initState();
    // Closes on any answer, including the receiver-side timeout.
    widget.pending.decision.then((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final transfer = widget.pending.transfer;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) widget.pending.decline();
      },
      child: AlertDialog(
        title: Text(l10n.incomingTitle),
        content: Text(
          '${l10n.incomingBody(transfer.sender.alias, transfer.files.length, formatBytes(transfer.totalBytes))}\n\n'
          '${transfer.files.values.take(5).map((f) => f.fileName).join('\n')}',
        ),
        actions: [
          TextButton(
            onPressed: widget.pending.decline,
            child: Text(l10n.decline),
          ),
          FilledButton(
            onPressed: widget.pending.accept,
            child: Text(l10n.accept),
          ),
        ],
      ),
    );
  }
}
