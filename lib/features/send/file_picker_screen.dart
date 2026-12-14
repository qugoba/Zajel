import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/format.dart';
import '../../core/media/media_library.dart';
import '../../core/platform/platform_api.g.dart';
import '../../core/platform/platform_providers.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/transfer/send_client.dart';
import '../../core/transfer/transfer_providers.dart';
import '../../core/transport/transport_manager.dart';
import '../../core/widgets/zajel_widgets.dart';
import '../../l10n/l10n.dart';
import 'media_grid.dart';

enum _PickerTab { photos, videos, apps, files }

class FilePickerScreen extends ConsumerStatefulWidget {
  const FilePickerScreen({super.key});

  @override
  ConsumerState<FilePickerScreen> createState() => _FilePickerScreenState();
}

class _FilePickerScreenState extends ConsumerState<FilePickerScreen> {
  _PickerTab _tab = _PickerTab.photos;

  // A tab is built the first time it is opened and then kept, so scrolling and
  // loaded pictures survive switching tabs, while permission prompts only
  // appear for the tabs the user actually opens.
  final _opened = <_PickerTab>{_PickerTab.photos};

  /// Adds picked paths to the selection. [source] goes into the id ("file",
  /// "app"), so each tab can list what was picked in it.
  Future<void> _addPaths(Iterable<({String path, String name})> picked, {required String source}) async {
    final notifier = ref.read(selectedFilesProvider.notifier);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final files = <SendFile>[];
    for (final item in picked) {
      files.add(
        await SendFile.fromPath(item.path, id: '$source-$stamp-${files.length}', name: item.name),
      );
    }
    // The system picker hands back a fresh copy each time, so the same file
    // picked twice has two paths: it is the same file if name and size match.
    final current = ref.read(selectedFilesProvider);
    notifier.addAll([
      for (final file in files)
        if (!current.any((f) => f.id.startsWith('$source-') && f.name == file.name && f.size == file.size)) file,
    ]);
  }

  /// The system picker copies each chosen file into the app's cache before it
  /// answers, which takes a while for big files. Until it is done the Files
  /// tab says so, instead of looking as if nothing was chosen.
  bool _preparing = false;

  Future<void> _pickAny() async {
    if (_preparing) return;
    setState(() => _preparing = true);
    try {
      if (!kIsWeb && Platform.isAndroid) {
        // Native ACTION_OPEN_DOCUMENT picker: returns content:// URIs directly
        // without copying files into cacheDir (AUDIT.md, C2).
        final nativePicked = await ref.read(platformApiProvider).pickDocumentFiles();
        if (nativePicked.isEmpty) return;
        final notifier = ref.read(selectedFilesProvider.notifier);
        final stamp = DateTime.now().microsecondsSinceEpoch;
        final current = ref.read(selectedFilesProvider);
        final toAdd = <SendFile>[];
        for (var i = 0; i < nativePicked.length; i++) {
          final item = nativePicked[i];
          if (current.any(
            (f) =>
                f.sourcePath == item.uri ||
                (f.id.startsWith('file-') && f.name == item.name && f.size == item.size),
          )) {
            continue;
          }
          toAdd.add(
            SendFile.fromContentUri(
              id: 'file-$stamp-$i',
              uri: item.uri,
              name: item.name,
              size: item.size,
              mimeType: item.mimeType,
              modified: item.lastModifiedMs == null
                  ? null
                  : DateTime.fromMillisecondsSinceEpoch(item.lastModifiedMs!),
            ),
          );
        }
        notifier.addAll(toAdd);
        return;
      }
      final picked = await FilePicker.pickFiles();
      await _addPaths([
        for (final f in picked)
          if (f.path != null) (path: f.path!, name: f.name),
      ], source: 'file');
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  void _toggleApp(NativeAppInfo app, bool selected) {
    final notifier = ref.read(selectedFilesProvider.notifier);
    final splits = app.splitPaths ?? const <String>[];
    if (!selected) {
      final paths = {app.apkPath, ...splits};
      notifier.removeWhere((f) => paths.contains(f.file.path));
    } else if (splits.isEmpty) {
      _addPaths([(path: app.apkPath, name: '${app.name}.apk')], source: 'app');
    } else {
      // An app in several parts: all of them go, in a folder with the app's
      // name. The base APK alone would not install on the other phone.
      String part(String path) => path.split('/').last;
      _addPaths([
        (path: app.apkPath, name: '${app.name}/base.apk'),
        for (final split in splits) (path: split, name: '${app.name}/${part(split)}'),
      ], source: 'app');
    }
  }

  /// Send: to the device whose QR code was scanned just before coming here,
  /// if there is one; otherwise to the radar to choose a device.
  void _send() {
    final scanned = ref.read(pendingQrProvider.notifier).take();
    if (scanned == null) {
      context.push(AppRoutes.discovery);
      return;
    }
    ref.read(sendJobProvider.notifier).sendVia([QrRoute(scanned)]);
    context.pushReplacement(AppRoutes.transfer);
  }

  void _review() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _SelectionSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = context.zajelColors;
    final files = ref.watch(selectedFilesProvider);
    final total = files.fold<int>(0, (sum, f) => sum + f.size);

    Widget tabBody(_PickerTab tab) {
      if (!_opened.contains(tab)) return const SizedBox.shrink();
      return switch (tab) {
        _PickerTab.photos => const MediaGrid(kind: MediaKind.image),
        _PickerTab.videos => const MediaGrid(kind: MediaKind.video),
        _PickerTab.apps => _AppsList(onToggle: _toggleApp),
        _PickerTab.files => _FilesTab(onPick: _pickAny, preparing: _preparing),
      };
    }

    final tabs = [
      (_PickerTab.photos, l10n.tabPhotos),
      (_PickerTab.videos, l10n.tabVideos),
      (_PickerTab.apps, l10n.tabApps),
      (_PickerTab.files, l10n.tabFiles),
    ];

    return Scaffold(
      appBar: AppBar(title: Text(l10n.filePickerTitle)),
      body: SafeArea(
        child: Column(
          children: [
            // Clean underline tab bar with 2dp Phoenix Ember active indicator.
            Container(
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: colors.border)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  for (final (tab, label) in tabs)
                    Expanded(
                      child: InkWell(
                        onTap: () => setState(() {
                          _tab = tab;
                          _opened.add(_tab);
                        }),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: _tab == tab ? colors.send : Colors.transparent,
                                width: 2,
                              ),
                            ),
                          ),
                          child: Text(
                            label,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: _tab == tab ? colors.primaryText : colors.textSecondary,
                              fontWeight: _tab == tab ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: IndexedStack(
                  index: _PickerTab.values.indexOf(_tab),
                  children: [for (final tab in _PickerTab.values) tabBody(tab)],
                ),
              ),
            ),
            // Sticky bottom bar: surfaceElevated + top 1dp border + solid ember Send button.
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              decoration: BoxDecoration(
                color: colors.surfaceElevated,
                border: Border(top: BorderSide(color: colors.border)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: files.isEmpty ? null : _review,
                      borderRadius: BorderRadius.circular(ZajelRadii.control),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              files.isEmpty ? l10n.noFilesSelected : l10n.selectedItems(files.length),
                              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            if (files.isNotEmpty)
                              Text(
                                '${l10n.readyToSendSize(formatBytes(total))} · ${l10n.reviewSelection}',
                                style: theme.textTheme.bodySmall?.copyWith(color: colors.primaryText),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(140, 48)),
                    onPressed: files.isEmpty ? null : _send,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(l10n.sendCount(files.length)),
                        const SizedBox(width: 6),
                        const Icon(Icons.north_east, size: 18),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilesTab extends ConsumerWidget {
  const _FilesTab({required this.onPick, this.preparing = false});

  final VoidCallback onPick;

  /// Files are being chosen or copied by the system picker.
  final bool preparing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    // Only what was picked in this tab: photos, videos and apps show their
    // own selection, and the send bar's review lists everything.
    final files = [
      for (final f in ref.watch(selectedFilesProvider))
        if (f.id.startsWith('file-')) f,
    ];
    return ListView(
      children: [
        OutlinedButton.icon(
          icon: preparing
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.add),
          label: Text(preparing ? l10n.preparingFiles : l10n.chooseFiles),
          onPressed: preparing ? null : onPick,
        ),
        const SizedBox(height: 10),
        Text(l10n.filesAndroidNote, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 16),
        for (final file in files) ...[
          SelectedFileTile(
            file: file,
            onRemove: () => ref.read(selectedFilesProvider.notifier).remove(file.id),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

/// A selected file with a small picture if it is an image, and a remove button.
class SelectedFileTile extends StatelessWidget {
  const SelectedFileTile({required this.file, required this.onRemove, super.key});

  final SendFile file;
  final VoidCallback onRemove;

  static const _imageTypes = {'jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp'};

  @override
  Widget build(BuildContext context) {
    final dot = file.name.lastIndexOf('.');
    final ext = dot < 0 ? '' : file.name.substring(dot + 1).toLowerCase();
    final isImage = _imageTypes.contains(ext) && !kIsWeb && !file.isContentUri;

    return ZajelCard(
      padding: const EdgeInsets.all(10),
      child: Row(
        children: [
          if (isImage)
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.file(
                File(file.file.path),
                width: 48,
                height: 48,
                fit: BoxFit.cover,
                cacheWidth: 96, // decode small: the original may be huge
                errorBuilder: (_, _, _) => IconBadge(icon: fileIconFor(file.name)),
              ),
            )
          else
            IconBadge(icon: fileIconFor(file.name)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(formatBytes(file.size), style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          IconButton(icon: const Icon(Icons.close), onPressed: onRemove),
        ],
      ),
    );
  }
}

class _SelectionSheet extends ConsumerWidget {
  const _SelectionSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final files = ref.watch(selectedFilesProvider);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.selectedItems(files.length),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      ref.read(selectedFilesProvider.notifier).clear();
                      Navigator.of(context).pop();
                    },
                    child: Text(l10n.clearSelection),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: files.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) => SelectedFileTile(
                    file: files[i],
                    onRemove: () => ref.read(selectedFilesProvider.notifier).set([...files]..removeAt(i)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AppsList extends ConsumerStatefulWidget {
  const _AppsList({required this.onToggle});

  final void Function(NativeAppInfo app, bool selected) onToggle;

  @override
  ConsumerState<_AppsList> createState() => _AppsListState();
}

class _AppsListState extends ConsumerState<_AppsList> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final apps = ref.watch(installedAppsProvider);
    final selectedPaths = ref.watch(
      selectedFilesProvider.select((files) => {for (final f in files) f.file.path}),
    );

    return apps.when(
      loading: () => Center(child: Text(l10n.appsLoading)),
      error: (_, _) => Center(child: Text(l10n.appsUnsupported)),
      data: (list) {
        if (list.isEmpty) {
          return Center(
            child: Text(!kIsWeb && Platform.isAndroid ? l10n.appsNone : l10n.appsUnsupported),
          );
        }
        final shown = [
          for (final app in list)
            if (app.name.toLowerCase().contains(_query.toLowerCase())) app,
        ];
        return Column(
          children: [
            TextField(
              onChanged: (q) => setState(() => _query = q),
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search)),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: shown.length,
                itemBuilder: (context, index) {
                  final app = shown[index];
                  return CheckboxListTile(
                    key: ValueKey(app.packageName),
                    value: selectedPaths.contains(app.apkPath),
                    onChanged: (value) => widget.onToggle(app, value ?? false),
                    secondary: _AppIcon(packageName: app.packageName),
                    title: Text(app.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      (app.splitPaths ?? const []).isEmpty
                          ? formatBytes(app.size)
                          : '${formatBytes(app.size)} · ${context.l10n.appInParts((app.splitPaths!.length + 1))}',
                    ),
                    isThreeLine: (app.splitPaths ?? const []).isNotEmpty,
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The app's real icon, drawn when the row scrolls into view.
class _AppIcon extends ConsumerWidget {
  const _AppIcon({required this.packageName});

  final String packageName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytes = ref.watch(appIconProvider(packageName)).value;
    if (bytes == null) return const IconBadge(icon: Icons.android, size: 44);
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.memory(bytes, width: 44, height: 44, gaplessPlayback: true),
    );
  }
}
