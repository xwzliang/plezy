import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../file_sources/file_source.dart';
import '../file_sources/source_session.dart';
import '../file_sources/video_thumbnails.dart';
import '../focus/input_mode_tracker.dart';
import '../i18n/strings.g.dart';
import '../media/media_backend.dart';
import '../media/media_browser_dialect.dart';
import '../media/media_library.dart';
import '../mixins/refreshable.dart';
import '../profiles/active_profile_provider.dart';
import '../profiles/profile.dart';
import '../providers/hidden_libraries_provider.dart';
import '../providers/libraries_provider.dart';
import '../providers/multi_server_provider.dart';
import '../services/settings_service.dart';
import '../theme/infuse_style.dart';
import '../utils/content_utils.dart';
import '../utils/dialogs.dart';
import '../utils/platform_detector.dart';
import '../utils/snackbar_helper.dart';
import '../widgets/app_icon.dart';
import '../widgets/app_menu.dart';
import '../widgets/backend_badge.dart';
import '../widgets/desktop_app_bar.dart';
import '../widgets/file_source_tile.dart';
import '../widgets/focusable_popup_menu_button.dart';
import '../widgets/focused_scroll_scaffold.dart';
import '../widgets/settings_section.dart';
import '../widgets/system_bottom_inset.dart';
import 'file_browser_screen.dart';
import 'profile/borrow_connection_screen.dart';
import 'profile/profile_detail_screen.dart';
import 'settings/add_jellyfin_screen.dart';
import 'settings/add_plex_account_screen.dart';

extension _SourcePresentation on FileSourceKind {
  String get label => switch (this) {
    FileSourceKind.smb => 'SMB',
    FileSourceKind.ftp => 'FTP',
    FileSourceKind.webdav => 'WebDAV',
    FileSourceKind.nfs => 'NFS',
    FileSourceKind.folder => t.fileSources.folder,
    FileSourceKind.file => t.fileSources.file,
  };
  IconData get icon => switch (this) {
    FileSourceKind.smb => Symbols.dns_rounded,
    FileSourceKind.ftp => Symbols.swap_vert_rounded,
    FileSourceKind.webdav => Symbols.cloud_rounded,
    FileSourceKind.nfs => Symbols.lan_rounded,
    FileSourceKind.folder => Symbols.folder_rounded,
    FileSourceKind.file => Symbols.video_file_rounded,
  };
  String get example => switch (this) {
    FileSourceKind.smb => 'smb://nas.local/Movies',
    FileSourceKind.ftp => 'ftp://nas.local/Movies',
    FileSourceKind.webdav => 'https://example.com/dav/',
    FileSourceKind.nfs => 'nfs://nas.local/volume1/Movies',
    _ => '',
  };
}

enum _Order { type, ascending, descending }

extension on MediaBackend {
  String get label => switch (this) {
    MediaBackend.plex => 'Plex',
    MediaBackend.jellyfin => 'Jellyfin',
    MediaBackend.emby => 'Emby',
  };
}

class ConnectionsScreen extends StatefulWidget {
  final ValueChanged<String>? onSelectLibrary;
  const ConnectionsScreen({super.key, this.onSelectLibrary});
  @override
  State<ConnectionsScreen> createState() => _ConnectionsScreenState();
}

class _ConnectionsScreenState extends State<ConnectionsScreen> with FocusableTab {
  final _add = FocusNode();
  @override
  void focusActiveTabIfReady() => _add.requestFocus();
  @override
  void dispose() {
    _add.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final profile = context.watch<ActiveProfileProvider>().active;
    if (profile == null) return const Center(child: CircularProgressIndicator());
    return _ProfileFiles(
      key: ValueKey(profile.id),
      profile: profile,
      addFocus: _add,
      onSelectLibrary: widget.onSelectLibrary,
    );
  }
}

class _ProfileFiles extends StatefulWidget {
  final Profile profile;
  final FocusNode addFocus;
  final ValueChanged<String>? onSelectLibrary;
  const _ProfileFiles({super.key, required this.profile, required this.addFocus, required this.onSelectLibrary});
  @override
  State<_ProfileFiles> createState() => _ProfileFilesState();
}

class _ProfileFilesState extends State<_ProfileFiles> {
  late final _store = FileSourceStore(widget.profile.id);
  late Future<List<FileSource>> _saved = _store.load();
  final _thumbnails = VideoThumbnails<FileSource>(savedVideoFrame);
  _Order _order = _Order.type;
  bool _saving = false;
  bool get _localAllowed => !PlatformDetector.isAppleTV();

  Future<void> _save(FileSource source, {bool remove = false}) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final sources = await _store.load();
      final i = sources.indexWhere((s) => s.id == source.id);
      if (remove) {
        sources.removeWhere((s) => s.id == source.id);
      } else if (i < 0) {
        sources.add(source);
      } else {
        sources[i] = source;
      }
      await _store.save(sources);
      if (mounted) setState(() => _saved = Future.value(sources));
    } catch (_) {
      if (mounted) showErrorSnackBar(context, t.fileSources.storageError);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit(FileSourceKind kind, [FileSource? source]) async {
    try {
      if (kind.isLocal && source == null) {
        final picked = await LocalSource.pick(kind);
        if (picked != null && mounted) await _save(picked);
        return;
      }
      final result = await Navigator.of(context).push<FileSource>(
        MaterialPageRoute(
          builder: (_) => _EditSource(kind: kind, source: source),
        ),
      );
      if (result != null && mounted) await _save(result);
    } on FormatException {
      if (mounted) showErrorSnackBar(context, t.fileSources.unsupported);
    } catch (_) {
      if (mounted) showErrorSnackBar(context, t.fileSources.error);
    }
  }

  Future<void> _remove(FileSource source) async {
    final confirmed = await showConfirmDialog(
      context,
      title: t.profiles.removeConnectionTitle,
      message: t.fileSources.remove(name: source.name),
      confirmText: t.profiles.removeConnection,
      isDestructive: true,
    );
    if (confirmed && mounted) await _save(source, remove: true);
  }

  Future<void> _add() async {
    final profile = widget.profile;
    final choice = await showDialog<Object>(
      context: context,
      builder: (dialog) {
        Widget option(Object value, Widget leading, String label) =>
            ListTile(leading: leading, title: Text(label), onTap: () => Navigator.of(dialog).pop(value));
        return SimpleDialog(
          title: Text(t.fileSources.addFiles),
          children: [
            SettingsSectionHeader(t.fileSources.servers),
            for (final backend in [MediaBackend.plex, MediaBackend.jellyfin, MediaBackend.emby])
              option(backend, BackendBadge(backend: backend, size: 24), backend.label),
            option('borrow', const AppIcon(Symbols.share_rounded), t.addServer.borrowFromAnotherProfile),
            for (final local in [false, if (_localAllowed) true]) ...[
              SettingsSectionHeader(local ? t.fileSources.device : t.fileSources.network),
              for (final kind in FileSourceKind.values.where((k) => k.isLocal == local))
                option(kind, AppIcon(kind.icon), kind.label),
            ],
          ],
        );
      },
    );
    if (!mounted || choice == null) return;
    if (choice is FileSourceKind) return _edit(choice);
    await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => switch (choice) {
          MediaBackend.plex => AddPlexAccountScreen(targetProfile: profile),
          MediaBackend.jellyfin => AddJellyfinScreen(targetProfile: profile, dialect: MediaBrowserDialect.jellyfin),
          MediaBackend.emby => AddJellyfinScreen(targetProfile: profile, dialect: MediaBrowserDialect.emby),
          _ => BorrowConnectionScreen(targetProfile: profile),
        },
      ),
    );
  }

  Future<void> _openServer(BuildContext tile, ProfileConnectionItem server, Set<String> online) async {
    final select = widget.onSelectLibrary;
    final libraries = <MediaLibrary>[];
    if (select != null) {
      final hidden = context.read<HiddenLibrariesProvider>().hiddenLibraryKeys;
      for (final library in context.read<LibrariesProvider>().libraries) {
        if (server.serverIds.contains(library.serverId) &&
            online.contains(library.serverId) &&
            !library.hidden &&
            !hidden.contains(library.globalKey)) {
          libraries.add(library);
        }
      }
    }
    final box = tile.findRenderObject() as RenderBox;
    final result = await showAdaptiveAppMenu<Object>(
      tile,
      title: server.name,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      focusFirstItem: InputModeTracker.isKeyboardMode(tile, listen: false),
      entries: [
        if (libraries.isNotEmpty) ...[
          AppMenuHeader(label: t.navigation.libraries),
          for (final library in libraries)
            AppMenuItem(
              value: library,
              label: library.title,
              subtitle: server.serverIds.length > 1 ? library.serverName : null,
              icon: ContentTypeHelper.getLibraryIcon(library.kind.id),
            ),
          const AppMenuDivider(),
        ],
        AppMenuHeader(label: t.profiles.manage),
        ...server.actions,
      ],
    );
    if (!mounted || !tile.mounted) return;
    if (result is MediaLibrary) select?.call(result.globalKey);
    if (result is String) server.onSelected(result);
  }

  List<Widget> _toolbar(ViewMode view, double width) {
    final theme = Theme.of(context);
    final compact = width < 340 || MediaQuery.textScalerOf(context).scale(14) > 19;
    final next = view == ViewMode.grid ? ViewMode.list : ViewMode.grid;
    final fill = theme.colorScheme.onSurface.withValues(alpha: .085);
    final buttonStyle = FilledButton.styleFrom(
      backgroundColor: InfuseStyle.accentOf(context),
      foregroundColor: InfuseStyle.onAccentOf(context),
      minimumSize: const Size(42, 40),
      padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 18),
      shape: const StadiumBorder(),
      textStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
    );
    return [
      IconButton(
        tooltip: next == ViewMode.list ? t.settings.listView : t.settings.gridView,
        style: IconButton.styleFrom(backgroundColor: fill),
        icon: AppIcon(next == ViewMode.list ? Symbols.view_list_rounded : Symbols.grid_view_rounded, size: 20),
        onPressed: () => SettingsService.instance.write(SettingsService.fileSourcesView, next),
      ),
      const SizedBox(width: 5),
      FocusablePopupMenuButton<_Order>(
        tooltip: t.libraries.sortBy,
        anchorAlignment: AppMenuAnchorAlignment.end,
        itemBuilder: (_) => [
          AppMenuHeader(label: t.libraries.sortBy),
          for (final order in _Order.values)
            AppMenuItem(
              value: order,
              selected: _order == order,
              label: switch (order) {
                _Order.type => t.fileSources.sourceType,
                _Order.ascending => t.fileSources.nameAscending,
                _Order.descending => t.fileSources.nameDescending,
              },
            ),
        ],
        onSelected: (order) => setState(() => _order = order),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: ShapeDecoration(color: fill, shape: const StadiumBorder()),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const AppIcon(Symbols.more_horiz_rounded, size: 20),
              if (width >= 440) const AppIcon(Symbols.keyboard_arrow_down_rounded, size: 16),
            ],
          ),
        ),
      ),
      const SizedBox(width: 10),
      Tooltip(
        message: t.fileSources.addFiles,
        child: FilledButton(
          focusNode: widget.addFocus,
          style: buttonStyle,
          onPressed: _saving ? null : _add,
          child: compact ? const AppIcon(Symbols.add_rounded) : Text(t.fileSources.addFiles),
        ),
      ),
    ];
  }

  Widget _collection(
    BuildContext context,
    List<ProfileConnectionItem> servers,
    AsyncSnapshot<List<FileSource>> snapshot,
    ViewMode view,
  ) {
    final online = context.watch<MultiServerProvider>().onlineServerIds.toSet();
    final list = view == ViewMode.list;
    final files = snapshot.data ?? const <FileSource>[];
    final sources = [
      for (final server in servers)
        FileSourceTile(
          key: ValueKey('server-${server.id}'),
          name: server.name,
          type: server.backend.label,
          detail: server.subtitle,
          connected: server.serverIds.any(online.contains),
          icon: (size, color) => BackendBadge(backend: server.backend, size: size, color: color),
          list: list,
          onOpen: (tile) => _openServer(tile, server, online),
          actions: server.actions,
          onSelected: server.onSelected,
        ),
      for (final local in [false, if (_localAllowed) true])
        for (final source in files.where((s) => s.kind.isLocal == local))
          FileSourceTile(
            key: ValueKey('file-${source.id}'),
            name: source.name,
            preview: source.kind == FileSourceKind.file ? (file: source, thumbnails: _thumbnails) : null,
            type: source.kind.label,
            detail: source.address,
            icon: (size, color) => AppIcon(source.kind.icon, size: size, color: color, weight: 450, fill: 0),
            list: list,
            onOpen: (_) => openSavedSource(context, source),
            actions: [
              AppMenuItem(value: 'edit', icon: Symbols.edit_rounded, label: t.common.edit),
              AppMenuItem(
                value: 'remove',
                icon: Symbols.link_off_rounded,
                label: t.profiles.removeConnection,
                destructive: true,
              ),
            ],
            onSelected: (choice) => choice == 'edit' ? _edit(source.kind, source) : _remove(source),
          ),
    ];
    if (_order != _Order.type) {
      sources.sort(
        (a, b) => _order == _Order.ascending
            ? compareAsciiLowerCaseNatural(a.name, b.name)
            : compareAsciiLowerCaseNatural(b.name, a.name),
      );
    }
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final inset = list ? math.max(16.0, (width - 1040) / 2) : (width < 600 ? 16.0 : 32.0);
        final gap = width < 600 ? 16.0 : 22.0;
        final available = math.max(1.0, width - 2 * inset);
        final columns = math.max(1, ((available + gap) / ((width < 600 ? 135 : 155) + gap)).floor());
        final cardWidth = (available - gap * (columns - 1)) / columns;
        return CustomScrollView(
          primary: false,
          slivers: [
            DesktopSliverAppBar(
              title: Text(t.fileSources.files, maxLines: 1, overflow: TextOverflow.ellipsis),
              pinned: true,
              actions: _toolbar(view, width),
            ),
            if (snapshot.hasError)
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text(t.fileSources.storageError),
                  trailing: TextButton(
                    onPressed: () => setState(() => _saved = _store.load()),
                    child: Text(t.common.retry),
                  ),
                ),
              )
            else if (!snapshot.hasData)
              const SliverToBoxAdapter(child: LinearProgressIndicator())
            else if (sources.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppIcon(
                          Symbols.folder_open_rounded,
                          size: 64,
                          weight: 400,
                          color: InfuseStyle.accentOf(context),
                        ),
                        const SizedBox(height: 16),
                        Text(t.fileSources.noServers, textAlign: TextAlign.center),
                      ],
                    ),
                  ),
                ),
              ),
            if (sources.isNotEmpty)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, list ? 12 : 24, inset, 32),
                sliver: list
                    ? SliverList.separated(
                        itemCount: sources.length,
                        itemBuilder: (_, i) => sources[i],
                        separatorBuilder: (_, _) => Divider(
                          indent: 82,
                          height: 1,
                          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: .10),
                        ),
                      )
                    : SliverGrid.builder(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          crossAxisSpacing: gap,
                          mainAxisSpacing: 20,
                          mainAxisExtent: cardWidth * 1.47 + FileSourceTile.captionHeight(scaler),
                        ),
                        itemCount: sources.length,
                        itemBuilder: (_, i) => sources[i],
                      ),
              ),
            const SliverSystemBottomInset(),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      top: false,
      bottom: false,
      child: ProfileConnections(
        profile: widget.profile,
        builder: (servers) => FutureBuilder<List<FileSource>>(
          future: _saved,
          builder: (context, snapshot) => ValueListenableBuilder<ViewMode>(
            valueListenable: SettingsService.instance.listenable(SettingsService.fileSourcesView),
            builder: (context, view, _) => _collection(context, servers, snapshot, view),
          ),
        ),
      ),
    ),
  );
}

class _EditSource extends StatefulWidget {
  final FileSourceKind kind;
  final FileSource? source;
  const _EditSource({required this.kind, this.source});
  @override
  State<_EditSource> createState() => _EditSourceState();
}

class _EditSourceState extends State<_EditSource> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.source?.name);
  late final _address = TextEditingController(text: widget.source?.address);
  late final _user = TextEditingController(text: widget.source?.username);
  late final _password = TextEditingController(text: widget.source?.password);
  late String? _bookmark = widget.source?.bookmark;
  bool _testing = false;
  String? _error;
  bool _verified = false;
  FileSourceKind get kind => widget.kind;

  @override
  void dispose() {
    for (final field in [_name, _address, _user, _password]) {
      field.dispose();
    }
    super.dispose();
  }

  FileSource? _value() {
    if (!_form.currentState!.validate()) return null;
    final address = kind.isLocal ? _address.text : _address.text.trim();
    return FileSource(
      id: widget.source?.id ?? const Uuid().v4(),
      name: _name.text.trim().isEmpty
          ? (kind.isLocal ? widget.source!.name : FileSource.parseAddress(kind, address).host)
          : _name.text.trim(),
      kind: kind,
      address: address,
      username: _user.text.trim(),
      password: _password.text,
      bookmark: _bookmark,
    );
  }

  Future<void> _test() async {
    final value = _value();
    if (value == null) return;
    setState(() {
      _testing = true;
      _error = null;
      _verified = false;
    });
    FileSourceSession? session;
    try {
      session = await openFileSource(value);
      await session.list([]);
      if (mounted) setState(() => _verified = true);
    } catch (_) {
      if (mounted) setState(() => _error = t.fileSources.error);
    } finally {
      if (mounted) setState(() => _testing = false);
      await session?.close();
    }
  }

  Future<void> _choose() async {
    try {
      final picked = await LocalSource.pick(kind);
      if (picked == null || !mounted) return;
      setState(() {
        _address.text = picked.address;
        _bookmark = picked.bookmark;
        _name.text = picked.name;
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = t.fileSources.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final insecure =
        kind == FileSourceKind.ftp ||
        (kind == FileSourceKind.webdav && _address.text.trim().toLowerCase().startsWith('http://'));
    return FocusedScrollScaffold(
      title: Text(kind.label),
      slivers: [
        SliverToBoxAdapter(
          child: Center(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 600),
              padding: const EdgeInsets.all(20),
              child: Form(
                key: _form,
                onChanged: () => setState(() {
                  _error = null;
                  _verified = false;
                }),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      controller: _name,
                      enabled: !_testing,
                      decoration: InputDecoration(labelText: t.fileSources.name),
                    ),
                    const SizedBox(height: 16),
                    if (kind.isLocal) ...[
                      Text(_address.text),
                      TextButton(onPressed: _choose, child: Text(t.fileSources.choose)),
                    ] else ...[
                      TextFormField(
                        controller: _address,
                        enabled: !_testing,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: t.fileSources.address,
                          hintText: kind.example,
                          helperText: kind.example,
                          errorMaxLines: 3,
                        ),
                        validator: (value) {
                          try {
                            FileSource.parseAddress(kind, value!);
                            return null;
                          } on FormatException {
                            return t.fileSources.badAddress;
                          }
                        },
                      ),
                      const SizedBox(height: 16),
                      if (kind == FileSourceKind.nfs)
                        Text(t.fileSources.nfsHint)
                      else ...[
                        TextFormField(
                          controller: _user,
                          enabled: !_testing,
                          autocorrect: false,
                          decoration: InputDecoration(labelText: t.addServer.username),
                        ),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: _password,
                          enabled: !_testing,
                          obscureText: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: InputDecoration(labelText: t.addServer.password),
                        ),
                        if (insecure)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(t.fileSources.insecure, style: Theme.of(context).textTheme.bodySmall),
                          ),
                      ],
                    ],
                    const SizedBox(height: 20),
                    if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    if (_verified) Text(t.fileSources.ready),
                    if (_testing) const LinearProgressIndicator(),
                    const SizedBox(height: 12),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        if (!kind.isLocal)
                          OutlinedButton(onPressed: _testing ? null : _test, child: Text(t.fileSources.test)),
                        FilledButton(
                          onPressed: _testing
                              ? null
                              : () {
                                  final source = _value();
                                  if (source != null) Navigator.of(context).pop(source);
                                },
                          child: Text(t.common.save),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
