import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:uuid/uuid.dart';

import '../file_sources/file_source.dart';
import '../file_sources/media_bridge.dart';
import '../file_sources/source_session.dart';
import '../i18n/strings.g.dart';
import '../media/media_backend.dart';
import '../media/media_item.dart';
import '../media/media_kind.dart';
import '../utils/formatters.dart';
import '../utils/snackbar_helper.dart';
import '../utils/video_player_navigation.dart';
import '../widgets/app_icon.dart';
import '../widgets/focused_scroll_scaffold.dart';
import 'video_player_screen.dart';

/// Opening a single document skips the one-item folder view.
Future<void> openSavedSource(BuildContext context, FileSource source) async {
  if (source.kind != FileSourceKind.file) {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => FileBrowserScreen(source: source)));
    return;
  }
  LocalSource? session;
  try {
    session = await LocalSource.open(source);
    final entry = (await session.list([])).single;
    if (context.mounted) await _playEntry(context, source, session, [], entry);
  } catch (_) {
    if (context.mounted) showErrorSnackBar(context, t.fileSources.error);
  } finally {
    await session?.close();
  }
}

Future<void> _playEntry(
  BuildContext context,
  FileSource source,
  FileSourceSession session,
  List<String> directory,
  FileEntry entry,
) async {
  final path = [...directory, entry.name];
  MediaBridge? bridge;
  try {
    final String url;
    if (session is LocalSource) {
      url = await session.location(path);
    } else {
      bridge = await MediaBridge.open(session, directory, entry);
      url = bridge.uri.toString();
    }
    if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
    // Synthetic items have no server id. Do not include addresses in ids.
    final item = MediaItem(
      id: const Uuid().v5(source.id, path.join('/')),
      backend: MediaBackend.plex,
      kind: MediaKind.movie,
      title: entry.name,
    );
    await VideoPlayerRoute(
      builder: (_) => VideoPlayerScreen(metadata: item, fileUrl: url),
    ).push(Navigator.of(context));
  } catch (_) {
    if (context.mounted) showErrorSnackBar(context, t.fileSources.error);
  } finally {
    await bridge?.close();
  }
}

/// A route per folder preserves scroll position and search when going back.
/// The root route owns the session, including any iOS security scope.
class FileBrowserScreen extends StatefulWidget {
  final FileSource source;
  final FileSourceSession? _parent;
  final List<String> _path;
  const FileBrowserScreen({super.key, required this.source}) : _parent = null, _path = const [];
  const FileBrowserScreen._(this.source, this._parent, this._path);

  @override
  State<FileBrowserScreen> createState() => _FileBrowserScreenState();
}

class _FileBrowserScreenState extends State<FileBrowserScreen> {
  FileSourceSession? _session;
  late Future<List<FileEntry>> _entries = _load();
  String _query = '';
  bool _opening = false;

  Future<List<FileEntry>> _load() async {
    if (widget._parent == null) await _session?.close();
    final session = widget._parent ?? await openFileSource(widget.source);
    if (!mounted) {
      if (widget._parent == null) await session.close();
      return [];
    }
    _session = session;
    final entries = await session.list(widget._path);
    entries.removeWhere((entry) => !entry.folder && !entry.playable);
    entries.sort((a, b) {
      if (a.folder != b.folder) return a.folder ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return entries;
  }

  @override
  void dispose() {
    if (widget._parent == null) unawaited(_session?.close());
    super.dispose();
  }

  Future<void> _open(FileEntry entry) async {
    final session = _session;
    if (_opening || session == null) return;
    final path = [...widget._path, entry.name];
    if (entry.folder) {
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => FileBrowserScreen._(widget.source, session, path)));
      return;
    }
    setState(() => _opening = true);
    try {
      await _playEntry(context, widget.source, session, widget._path, entry);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  void _refresh() => setState(() => _entries = _load());

  @override
  Widget build(BuildContext context) {
    final path = [widget.source.name, ...widget._path];
    return FutureBuilder<List<FileEntry>>(
      future: _entries,
      builder: (context, snapshot) {
        final busy = snapshot.connectionState != ConnectionState.done;
        final files = snapshot.data?.where((entry) => entry.name.toLowerCase().contains(_query)).toList() ?? [];
        return FocusedScrollScaffold(
          title: Text(path.last, maxLines: 1, overflow: TextOverflow.ellipsis),
          focusableAppBarActions: true,
          actions: [
            IconButton(
              tooltip: t.common.refresh,
              onPressed: busy || _opening ? null : _refresh,
              icon: const AppIcon(Symbols.refresh_rounded),
            ),
          ],
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (path.length > 1)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(path.join('  /  '), style: Theme.of(context).textTheme.bodySmall),
                      ),
                    TextField(
                      onChanged: (value) => setState(() => _query = value.toLowerCase().trim()),
                      decoration: InputDecoration(
                        hintText: t.common.search,
                        prefixIcon: const AppIcon(Symbols.search_rounded),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (busy || _opening) const SliverToBoxAdapter(child: LinearProgressIndicator()),
            if (!busy && (snapshot.hasError || files.isEmpty))
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppIcon(snapshot.hasError ? Symbols.link_off_rounded : Symbols.folder_open_rounded, size: 44),
                        const SizedBox(height: 12),
                        Text(
                          snapshot.hasError
                              ? t.fileSources.error
                              : (_query.isEmpty ? t.fileSources.empty : t.fileSources.noMatches),
                          textAlign: TextAlign.center,
                        ),
                        if (snapshot.hasError) TextButton(onPressed: _refresh, child: Text(t.common.retry)),
                      ],
                    ),
                  ),
                ),
              )
            else if (!busy)
              SliverList.builder(
                itemCount: files.length,
                itemBuilder: (context, i) {
                  final entry = files[i];
                  return ListTile(
                    leading: AppIcon(
                      entry.folder ? Symbols.folder_rounded : Symbols.play_circle_rounded,
                      fill: 1,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    title: Text(entry.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                    trailing: entry.folder
                        ? const AppIcon(Symbols.chevron_right_rounded)
                        : entry.size != null
                        ? Text(ByteFormatter.formatBytes(entry.size!))
                        : null,
                    onTap: () => _open(entry),
                  );
                },
              ),
          ],
        );
      },
    );
  }
}
