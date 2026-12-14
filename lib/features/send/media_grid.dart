
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/media/media_library.dart';
import '../../core/theme/app_theme.dart';
import '../../core/transfer/send_client.dart';
import '../../core/transfer/transfer_providers.dart';
import '../../l10n/l10n.dart';

/// The id a selected media item gets in the send list, so the grid can tell
/// which tiles are selected.
String mediaSendId(MediaItem item) => 'media-${item.id}';

/// Photos or videos of the device as a grid of pictures, loaded as you scroll.
/// Tapping a tile selects it for sending.
class MediaGrid extends ConsumerStatefulWidget {
  const MediaGrid({required this.kind, super.key});

  final MediaKind kind;

  @override
  ConsumerState<MediaGrid> createState() => _MediaGridState();
}

class _MediaGridState extends ConsumerState<MediaGrid> {
  static const _pageSize = 90;

  final _scroll = ScrollController();
  final _items = <MediaItem>[];
  MediaAccess? _access;
  bool _supported = true;
  bool _loading = false;
  bool _hasMore = true;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_loadMoreNearEnd);
    _start();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final library = ref.read(mediaLibraryProvider);
    if (library == null) {
      setState(() => _supported = false);
      return;
    }
    MediaAccess access;
    try {
      access = await library.requestAccess(widget.kind);
    } catch (_) {
      access = MediaAccess.denied;
    }
    if (!mounted) return;
    setState(() => _access = access);
    if (access != MediaAccess.denied) await _loadMore();
  }

  void _loadMoreNearEnd() {
    if (_scroll.hasClients && _scroll.position.extentAfter < 600) _loadMore();
  }

  Future<void> _loadMore() async {
    final library = ref.read(mediaLibraryProvider);
    if (library == null || _loading || !_hasMore) return;
    setState(() => _loading = true);
    try {
      final next = await library.page(widget.kind, page: _page, size: _pageSize);
      if (!mounted) return;
      setState(() {
        _items.addAll(next);
        _page++;
        _hasMore = next.length == _pageSize;
      });
    } catch (_) {
      if (mounted) setState(() => _hasMore = false);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Ids of the tiles whose file is being looked up right now. Finding the
  /// real file can take a moment (a big video may be copied first); meanwhile
  /// the tile shows a spinner and further taps on it are ignored, so the file
  /// is never added twice.
  final _pending = <String>{};

  Future<void> _toggle(MediaItem item, bool selected) async {
    final notifier = ref.read(selectedFilesProvider.notifier);
    final id = mediaSendId(item);
    if (_pending.contains(id)) return;
    if (selected) {
      notifier.remove(id);
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final unreadable = context.l10n.mediaUnreadable;
    setState(() => _pending.add(id));
    try {
      final resolved = await item.resolve();
      if (resolved == null) {
        messenger.showSnackBar(SnackBar(content: Text(unreadable)));
        return;
      }
      notifier.add(await SendFile.fromPath(resolved.path, id: id, name: resolved.name));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(unreadable)));
    } finally {
      _pending.remove(id);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);

    if (!_supported) return _Message(icon: Icons.info_outline, text: l10n.mediaUnsupported);
    if (_access == null) return const Center(child: CircularProgressIndicator());
    if (_access == MediaAccess.denied) {
      final library = ref.read(mediaLibraryProvider)!;
      return _Message(
        icon: Icons.lock_outline,
        text: l10n.mediaDenied,
        actions: [
          FilledButton(onPressed: _start, child: Text(l10n.mediaAllow)),
          TextButton(onPressed: library.openSettings, child: Text(l10n.mediaOpenSettings)),
        ],
      );
    }
    if (_items.isEmpty && !_loading) return _Message(icon: Icons.photo_outlined, text: l10n.mediaEmpty);

    final selectedIds = ref.watch(
      selectedFilesProvider.select((files) => {for (final f in files) f.id}),
    );

    return Column(
      children: [
        if (_access == MediaAccess.limited)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.secondary.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(l10n.mediaLimited, style: theme.textTheme.bodySmall),
          ),
        Expanded(
          child: GridView.builder(
            controller: _scroll,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
            ),
            itemCount: _items.length + (_loading ? 1 : 0),
            itemBuilder: (context, index) {
              if (index >= _items.length) {
                return const Center(child: CircularProgressIndicator(strokeWidth: 2));
              }
              final item = _items[index];
              final selected = selectedIds.contains(mediaSendId(item));
              return _Tile(
                key: ValueKey(item.id),
                item: item,
                selected: selected,
                pending: _pending.contains(mediaSendId(item)),
                onTap: () => _toggle(item, selected),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Tile extends StatefulWidget {
  const _Tile({
    required this.item,
    required this.selected,
    required this.onTap,
    this.pending = false,
    super.key,
  });

  final MediaItem item;
  final bool selected;

  /// The file behind this tile is being prepared after a tap.
  final bool pending;
  final VoidCallback onTap;

  @override
  State<_Tile> createState() => _TileState();
}

class _TileState extends State<_Tile> {
  // Asked once per tile, not on every rebuild.
  late final Future<Uint8List?> _picture = widget.item.thumbnail(256);

  String _duration(Duration d) {
    final m = d.inMinutes;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.zajelColors;
    final item = widget.item;

    return RepaintBoundary(
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(ZajelRadii.control),
            border: widget.selected
                ? Border.all(color: colors.send, width: 2)
                : Border.all(color: colors.border, width: 0.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              FutureBuilder<Uint8List?>(
                future: _picture,
                builder: (context, snapshot) {
                  final bytes = snapshot.data;
                  if (bytes == null) {
                    return ColoredBox(color: colors.surface);
                  }
                  return Image.memory(
                    bytes,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    cacheWidth: 256,
                  );
                },
              ),
              if (widget.selected)
                ColoredBox(color: colors.send.withValues(alpha: 0.16)),
              if (widget.pending)
                ColoredBox(
                  color: colors.surface.withValues(alpha: 0.65),
                  child: const Center(
                    child: SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
                  ),
                ),
              if (item.duration != null)
                PositionedDirectional(
                  start: 6,
                  bottom: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: colors.bg.withValues(alpha: 0.78),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.play_arrow, size: 14, color: Colors.white),
                        Text(
                          _duration(item.duration!),
                          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ),
              PositionedDirectional(
                top: 6,
                end: 6,
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.selected ? colors.send : colors.bg.withValues(alpha: 0.55),
                    border: Border.all(
                      color: widget.selected ? colors.send : Colors.white.withValues(alpha: 0.7),
                      width: 1.5,
                    ),
                  ),
                  child: widget.selected ? const Icon(Icons.check, size: 15, color: Colors.white) : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text, this.actions = const []});

  final IconData icon;
  final String text;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6)),
            const SizedBox(height: 14),
            Text(text, textAlign: TextAlign.center),
            for (final action in actions) ...[const SizedBox(height: 10), action],
          ],
        ),
      ),
    );
  }
}
