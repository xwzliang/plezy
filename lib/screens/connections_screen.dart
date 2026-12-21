import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../file_sources/file_source.dart';
import '../file_sources/source_session.dart';
import '../i18n/strings.g.dart';
import '../media/media_backend.dart';
import '../media/media_browser_dialect.dart';
import '../mixins/refreshable.dart';
import '../profiles/active_profile_provider.dart';
import '../profiles/profile.dart';
import '../utils/dialogs.dart';
import '../utils/platform_detector.dart';
import '../utils/snackbar_helper.dart';
import '../widgets/app_icon.dart';
import '../widgets/app_menu.dart';
import '../widgets/backend_badge.dart';
import '../widgets/desktop_app_bar.dart';
import '../widgets/focusable_popup_menu_button.dart';
import '../widgets/focused_scroll_scaffold.dart';
import '../widgets/settings_section.dart';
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

class ConnectionsScreen extends StatefulWidget {
  const ConnectionsScreen({super.key});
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
    return _ProfileFiles(key: ValueKey(profile.id), profile: profile, addFocus: _add);
  }
}

class _ProfileFiles extends StatefulWidget {
  final Profile profile;
  final FocusNode addFocus;
  const _ProfileFiles({super.key, required this.profile, required this.addFocus});
  @override
  State<_ProfileFiles> createState() => _ProfileFilesState();
}

class _ProfileFilesState extends State<_ProfileFiles> {
  late final _store = FileSourceStore(widget.profile.id);
  late Future<List<FileSource>> _saved = _store.load();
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
          title: Text(t.connections.addConnection),
          children: [
            SettingsSectionHeader(t.fileSources.servers),
            for (final backend in [MediaBackend.plex, MediaBackend.jellyfin, MediaBackend.emby])
              option(backend, BackendBadge(backend: backend, size: 24), switch (backend) {
                MediaBackend.plex => 'Plex',
                MediaBackend.jellyfin => 'Jellyfin',
                MediaBackend.emby => 'Emby',
              }),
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

  Widget _group(List<FileSource> sources, bool local) {
    final items = sources.where((s) => s.kind.isLocal == local);
    final kinds = FileSourceKind.values.where((k) => k.isLocal == local);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSectionHeader(local ? t.fileSources.device : t.fileSources.network),
        if (items.isNotEmpty)
          SettingsGroup(
            margin: EdgeInsets.zero,
            children: [
              for (final source in items)
                ListTile(
                  leading: AppIcon(source.kind.icon, fill: 1, color: Theme.of(context).colorScheme.primary),
                  title: Text(source.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    '${source.kind.label}  ·  ${source.address}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => openSavedSource(context, source),
                  trailing: FocusablePopupMenuButton<String>(
                    tooltip: t.profiles.manage,
                    icon: const AppIcon(Symbols.more_vert_rounded),
                    onSelected: (choice) => choice == 'edit' ? _edit(source.kind, source) : _remove(source),
                    itemBuilder: (_) => [
                      AppMenuItem(value: 'edit', icon: Symbols.edit_rounded, label: t.common.edit),
                      AppMenuItem(
                        value: 'remove',
                        icon: Symbols.link_off_rounded,
                        label: t.profiles.removeConnection,
                        destructive: true,
                      ),
                    ],
                  ),
                ),
            ],
          )
        else
          LayoutBuilder(
            builder: (context, bounds) {
              final columns = bounds.maxWidth >= 540 ? kinds.length : 2;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final kind in kinds)
                    SizedBox(
                      width: (bounds.maxWidth - (columns - 1) * 8) / columns,
                      child: Material(
                        color: Theme.of(context).colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(16),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => _edit(kind),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    AppIcon(kind.icon, fill: 1, color: Theme.of(context).colorScheme.primary),
                                    const Spacer(),
                                    AppIcon(
                                      Symbols.add_rounded,
                                      size: 18,
                                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Text(kind.label, style: Theme.of(context).textTheme.titleSmall),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: CustomScrollView(
      primary: false,
      slivers: [
        DesktopSliverAppBar(title: Text(t.connections.sectionTitle), pinned: true),
        SliverToBoxAdapter(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 48),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        Text(widget.profile.displayName, style: Theme.of(context).textTheme.titleLarge),
                        FilledButton.icon(
                          focusNode: widget.addFocus,
                          onPressed: _saving ? null : _add,
                          icon: const AppIcon(Symbols.add_rounded),
                          label: Text(t.connections.addConnection),
                        ),
                      ],
                    ),
                    SettingsSectionHeader(t.fileSources.servers),
                    ProfileConnections(profile: widget.profile, showStatus: true),
                    FutureBuilder<List<FileSource>>(
                      future: _saved,
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return ListTile(
                            title: Text(t.fileSources.storageError),
                            trailing: TextButton(
                              onPressed: () => setState(() => _saved = _store.load()),
                              child: Text(t.common.retry),
                            ),
                          );
                        }
                        final sources = snapshot.data;
                        if (sources == null) return const LinearProgressIndicator();
                        return Column(children: [_group(sources, false), if (_localAllowed) _group(sources, true)]);
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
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
