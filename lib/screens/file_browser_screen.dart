import 'dart:async';
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:uuid/uuid.dart';

import '../file_sources/file_source.dart';
import '../file_sources/media_bridge.dart';
import '../file_sources/source_session.dart';
import '../file_sources/video_thumbnails.dart';
import '../i18n/strings.g.dart';
import '../media/media_backend.dart';
import '../media/media_item.dart';
import '../media/media_kind.dart';
import '../services/settings_service.dart';
import '../utils/formatters.dart';
import '../utils/snackbar_helper.dart';
import '../utils/video_player_navigation.dart';
import '../widgets/app_icon.dart';
import '../widgets/file_entry_art.dart';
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
  final List<ModalRoute<dynamic>> _ancestors;
  final Future<FileSourceSession> Function(FileSource) openSession;
  final FolderFrameLoader loadFrame;

  const FileBrowserScreen({
    super.key,
    required this.source,
    this.openSession = openFileSource,
    this.loadFrame = folderVideoFrame,
  }) : _parent = null,
       _path = const [],
       _ancestors = const [];
  const FileBrowserScreen._(this.source, this._parent, this._path, this._ancestors, this.loadFrame)
    : openSession = openFileSource;

  @override
  State<FileBrowserScreen> createState() => _FileBrowserScreenState();
}

class _FileBrowserScreenState extends State<FileBrowserScreen> {
  FileSourceSession? _session;
  late VideoThumbnails<FileEntry> _thumbnails;
  late Future<List<FileEntry>> _entries = _load();
  final _search = TextEditingController();
  bool _opening = false;

  Future<List<FileEntry>> _load() async {
    if (widget._parent == null) await _session?.close();
    final session = widget._parent ?? await widget.openSession(widget.source);
    if (!mounted) {
      if (widget._parent == null) await session.close();
      return [];
    }
    _session = session;
    final directory = widget._path;
    final loadFrame = widget.loadFrame;
    _thumbnails = VideoThumbnails((entry) => loadFrame(session, directory, entry));
    final entries = await session.list(widget._path);
    entries.removeWhere((entry) {
      if (entry.folder) return false;
      // Hide dot-prefixed videos (including macOS ._ sidecars) only while browsing.
      return !entry.playable || (entry.name.startsWith('.') && FileEntry.videoExtensions.contains(entry.extension));
    });
    entries.sort((a, b) => compareAsciiLowerCaseNatural(a.name, b.name));
    return entries;
  }

  @override
  void dispose() {
    _search.dispose();
    if (widget._parent == null) unawaited(_session?.close());
    super.dispose();
  }

  Future<void> _open(FileEntry entry) async {
    final session = _session;
    if (_opening || session == null) return;
    final path = [...widget._path, entry.name];
    if (entry.folder) {
      final ancestors = [...widget._ancestors, ModalRoute.of(context)!];
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => FileBrowserScreen._(widget.source, session, path, ancestors, widget.loadFrame),
        ),
      );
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
    return FutureBuilder<List<FileEntry>>(
      future: _entries,
      builder: (context, snapshot) {
        final busy = snapshot.connectionState != ConnectionState.done;
        return LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth - MediaQuery.paddingOf(context).horizontal;
            return FocusedScrollScaffold(
              title: _pathBar(),
              focusableAppBarActions: true,
              actions: [
                IconButton(
                  tooltip: t.common.refresh,
                  onPressed: busy || _opening ? null : _refresh,
                  icon: const AppIcon(Symbols.refresh_rounded),
                ),
              ],
              slivers: [
                ValueListenableBuilder<ViewMode>(
                  valueListenable: SettingsService.instance.listenable(SettingsService.fileBrowserView),
                  builder: (context, view, _) => _contents(snapshot, width, view),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _contents(AsyncSnapshot<List<FileEntry>> snapshot, double width, ViewMode view) {
    final busy = snapshot.connectionState != ConnectionState.done;
    final query = _search.text.trim().toLowerCase();
    final folders = <FileEntry>[];
    final files = <FileEntry>[];
    for (final entry in snapshot.data ?? const <FileEntry>[]) {
      if (query.isNotEmpty && !entry.name.toLowerCase().contains(query)) continue;
      (entry.folder ? folders : files).add(entry);
    }
    final maxWidth = view == ViewMode.grid ? 1520.0 : 1040.0;
    final inset = math.max(width < 640 ? 16.0 : 36.0, (width - maxWidth) / 2);
    final available = width - 2 * inset;
    final hasFolders = folders.isNotEmpty;
    final empty = !hasFolders && files.isEmpty;
    final header = _Heading(
      label: hasFolders ? t.libraries.groupings.folders : t.fileSources.files,
      count: busy || snapshot.hasError ? null : (hasFolders ? folders.length : files.length),
    );
    final controls = _controls(view);
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(inset, 18, inset, 32),
      sliver: SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: available >= 680
                ? Row(
                    children: [
                      Expanded(child: header),
                      SizedBox(width: 410, child: controls),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [controls, const SizedBox(height: 22), header],
                  ),
          ),
          if (busy || _opening)
            const SliverToBoxAdapter(
              child: Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator(minHeight: 2)),
            ),
          if (!busy && (snapshot.hasError || empty))
            SliverToBoxAdapter(child: _message(snapshot.hasError, query.isNotEmpty))
          else if (!busy) ...[
            if (hasFolders) _section(folders, view, available),
            if (hasFolders && files.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 26),
                  child: _Heading(label: t.fileSources.files, count: files.length),
                ),
              ),
            if (files.isNotEmpty) _section(files, view, available),
          ],
        ],
      ),
    );
  }

  Widget _pathBar() {
    final path = [widget.source.name, ...widget._path];
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        // Start at the current folder even on very deep paths. Jump back to
        // the original route so its search and scroll position survive.
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          reverse: true,
          primary: false,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(
                widget.source.kind.isLocal ? Symbols.hard_drive_rounded : Symbols.dns_rounded,
                size: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              for (var i = 0; i < path.length; i++) ...[
                if (i > 0) AppIcon(Symbols.chevron_right_rounded, size: 18, color: theme.colorScheme.onSurfaceVariant),
                Tooltip(
                  message: path[i],
                  excludeFromSemantics: true,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: i == path.length - 1
                        ? null
                        : () => Navigator.of(context).popUntil((route) => route == widget._ancestors[i]),
                    child: Container(
                      constraints: BoxConstraints(maxWidth: math.max(80, constraints.maxWidth * .7)),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                      child: Text(
                        path[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: i == path.length - 1 ? FontWeight.w700 : FontWeight.w500,
                          color: i == path.length - 1
                              ? theme.colorScheme.onSurface
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _controls(ViewMode view) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(13);
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            style: Theme.of(context).textTheme.bodyMedium,
            decoration: InputDecoration(
              hintText: t.common.search,
              isDense: true,
              filled: true,
              fillColor: scheme.surfaceContainerHigh,
              contentPadding: const EdgeInsets.symmetric(vertical: 13),
              prefixIcon: const AppIcon(Symbols.search_rounded, size: 20, weight: 500),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: t.common.clear,
                      icon: const AppIcon(Symbols.close_rounded, size: 18),
                      onPressed: () => setState(_search.clear),
                    ),
              enabledBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
              focusedBorder: OutlineInputBorder(
                borderRadius: radius,
                borderSide: BorderSide(color: scheme.primary),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Material(
          borderRadius: radius,
          color: scheme.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final mode in ViewMode.values)
                  Semantics(
                    selected: mode == view,
                    child: IconButton(
                      tooltip: mode == ViewMode.grid ? t.settings.gridView : t.settings.listView,
                      onPressed: () => SettingsService.instance.write(SettingsService.fileBrowserView, mode),
                      style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        minimumSize: const Size(42, 38),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        backgroundColor: mode == view ? scheme.onSurface.withValues(alpha: .15) : Colors.transparent,
                        foregroundColor: mode == view ? scheme.onSurface : scheme.onSurfaceVariant,
                      ),
                      icon: AppIcon(
                        mode == ViewMode.grid ? Symbols.grid_view_rounded : Symbols.view_list_rounded,
                        size: 20,
                        weight: 500,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _section(List<FileEntry> entries, ViewMode mode, double available) {
    final list = mode == ViewMode.list;
    final folders = entries.first.folder;
    final scale = MediaQuery.textScalerOf(context);
    final titleHeight = scale.scale(15) * 1.35;
    final minWidth = math.max(142.0, titleHeight * 6.6);
    final columns = math.max(1, (available / (available < 600 ? minWidth : math.max(178, minWidth))).floor());
    final height = 110 + titleHeight * 2 + (folders ? 0 : 6 + scale.scale(12) * 1.4);
    Widget tile(BuildContext context, int index) =>
        _EntryTile(entry: entries[index], thumbnails: _thumbnails, list: list, onTap: () => _open(entries[index]));
    return SliverPadding(
      padding: EdgeInsets.only(top: list ? 12 : 20),
      sliver: list
          ? SliverList.separated(
              itemCount: entries.length,
              itemBuilder: tile,
              separatorBuilder: (_, _) =>
                  Divider(height: 1, indent: 70, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: .1)),
            )
          : SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisExtent: height.ceilToDouble(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 8,
              ),
              itemCount: entries.length,
              itemBuilder: tile,
            ),
    );
  }

  Widget _message(bool failed, bool filtered) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: MediaQuery.sizeOf(context).height * .14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(
            failed
                ? Symbols.link_off_rounded
                : filtered
                ? Symbols.search_off_rounded
                : Symbols.folder_open_rounded,
            color: theme.colorScheme.onSurfaceVariant,
            size: 52,
            weight: 400,
          ),
          const SizedBox(height: 14),
          Text(
            failed
                ? t.fileSources.error
                : filtered
                ? t.fileSources.noMatches
                : t.fileSources.empty,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge,
          ),
          if (failed || filtered)
            TextButton(
              onPressed: failed ? _refresh : () => setState(_search.clear),
              child: Text(failed ? t.common.retry : t.common.clear),
            ),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  final String label;
  final int? count;
  const _Heading({required this.label, required this.count});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      header: true,
      child: Row(
        children: [
          Flexible(
            child: Text(
              label,
              style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -.5),
            ),
          ),
          if (count != null) ...[
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                '$count',
                style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  final FileEntry entry;
  final bool list;
  final VoidCallback onTap;
  final VideoThumbnails<FileEntry> thumbnails;
  const _EntryTile({required this.entry, required this.thumbnails, required this.list, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = entry.name;
    final art = FileEntryArt(entry: entry, compact: list, thumbnails: thumbnails);
    final dot = name.lastIndexOf('.');
    final title = Text(
      list || entry.folder || dot <= 0 ? name : name.substring(0, dot),
      textAlign: list ? TextAlign.start : TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 15, height: 1.35, fontWeight: FontWeight.w500, color: scheme.onSurface),
    );
    final detail = Text(
      [entry.extension.toUpperCase(), if (entry.size case final size?) ByteFormatter.formatBytes(size)].join('  ·  '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 12, height: 1.4),
    );
    return Tooltip(
      message: name,
      excludeFromSemantics: true,
      waitDuration: const Duration(milliseconds: 650),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          hoverColor: scheme.onSurface.withValues(alpha: .07),
          focusColor: scheme.onSurface.withValues(alpha: .18),
          child: list
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  child: Row(
                    children: [
                      art,
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [title, if (!entry.folder) detail],
                        ),
                      ),
                      const SizedBox(width: 10),
                      AppIcon(
                        entry.folder ? Symbols.chevron_right_rounded : Symbols.play_arrow_rounded,
                        color: Theme.of(context).textTheme.bodySmall?.color,
                        size: 20,
                      ),
                    ],
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Column(
                    children: [
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 88,
                        child: Center(
                          child: FittedBox(fit: BoxFit.scaleDown, child: art),
                        ),
                      ),
                      const SizedBox(height: 10),
                      title,
                      if (!entry.folder) ...[const SizedBox(height: 4), detail],
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
