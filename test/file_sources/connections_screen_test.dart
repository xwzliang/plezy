import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/connection/connection.dart';
import 'package:plezy/connection/connection_registry.dart';
import 'package:plezy/file_sources/file_source.dart';
import 'package:plezy/focus/input_mode_tracker.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_library.dart';
import 'package:plezy/models/plex/plex_home_user.dart';
import 'package:plezy/profiles/active_profile_provider.dart';
import 'package:plezy/profiles/plex_home_service.dart';
import 'package:plezy/profiles/profile.dart';
import 'package:plezy/profiles/profile_connection.dart';
import 'package:plezy/profiles/profile_connection_registry.dart';
import 'package:plezy/providers/hidden_libraries_provider.dart';
import 'package:plezy/providers/libraries_provider.dart';
import 'package:plezy/providers/multi_server_provider.dart';
import 'package:plezy/screens/connections_screen.dart';
import 'package:plezy/services/credential_vault.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:provider/provider.dart';

import '../test_helpers/prefs.dart';
import '../test_helpers/theme.dart';

class _Profiles extends Fake implements ActiveProfileProvider {
  @override
  Profile get active => Profile.local(id: 'local-me', displayName: 'Me', createdAt: DateTime(2026));
}

class _Joins extends Fake implements ProfileConnectionRegistry {
  final bool hasServer;
  _Joins(this.hasServer);

  @override
  Stream<List<ProfileConnection>> watchForProfile(String profileId) => Stream.value([
    if (hasServer)
      ProfileConnection(profileId: profileId, connectionId: 'server', userIdentifier: 'me', isDefault: true),
  ]);
}

class _Servers extends Fake implements ConnectionRegistry {
  @override
  Stream<List<Connection>> watchConnections() => Stream.value([
    JellyfinConnection(
      id: 'server',
      baseUrl: 'https://example.com',
      serverName: 'Home media',
      serverMachineId: 'machine',
      userId: 'me',
      userName: 'Me',
      accessToken: 'token',
      deviceId: 'device',
      createdAt: DateTime(2026),
    ),
  ]);
}

class _Home extends Fake implements PlexHomeService {
  @override
  Map<String, List<PlexHomeUser>> get current => const {};
  @override
  Stream<Map<String, List<PlexHomeUser>>> get stream => Stream.value(current);
}

class _Online extends Fake implements MultiServerProvider {
  @override
  List<String> get onlineServerIds => ['machine'];
}

const _movies = MediaLibrary(id: '1', title: 'Movies', backend: MediaBackend.jellyfin, serverId: 'machine');
const _hidden = MediaLibrary(id: '2', title: 'Hidden', backend: MediaBackend.jellyfin, serverId: 'machine');

class _Libraries extends Fake implements LibrariesProvider {
  @override
  List<MediaLibrary> get libraries => const [
    _movies,
    _hidden,
    MediaLibrary(id: '3', title: 'Another server', backend: MediaBackend.jellyfin, serverId: 'other'),
  ];
}

class _Hidden extends Fake implements HiddenLibrariesProvider {
  @override
  Set<String> get hiddenLibraryKeys => {_hidden.globalKey};
}

Future<void> _show(
  WidgetTester tester, {
  Size size = const Size(960, 740),
  List<FileSource> saved = const [],
  bool hasServer = true,
  double scale = 1,
  ValueChanged<String>? onSelect,
}) async {
  resetSharedPreferencesForTest();
  CredentialVault.resetKeyForTesting();
  await SettingsService.getInstance();
  LocaleSettings.setLocaleSync(AppLocale.en);
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  if (saved.isNotEmpty) await FileSourceStore('local-me').save(saved);
  await tester.pumpWidget(
    TranslationProvider(
      child: MultiProvider(
        providers: [
          InheritedProvider<ActiveProfileProvider>.value(value: _Profiles()),
          Provider<ProfileConnectionRegistry>.value(value: _Joins(hasServer)),
          Provider<ConnectionRegistry>.value(value: _Servers()),
          Provider<PlexHomeService>.value(value: _Home()),
          InheritedProvider<LibrariesProvider>.value(value: _Libraries()),
          InheritedProvider<HiddenLibrariesProvider>.value(value: _Hidden()),
          InheritedProvider<MultiServerProvider>.value(value: _Online()),
        ],
        child: InputModeTracker(
          child: MaterialApp(
            theme: ThemeData(extensions: const [testMonoTokens]),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: ConnectionsScreen(onSelectLibrary: onSelect),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('empty profiles can add a source from the compact toolbar with large text', (tester) async {
    await _show(tester, size: const Size(320, 640), hasServer: false, scale: 1.6);
    expect(find.text(t.fileSources.noServers), findsOneWidget);
    expect(find.text('Home media'), findsNothing);
    await tester.tap(find.byTooltip(t.fileSources.addFiles));
    await tester.pumpAndSettle();
    expect(find.text(t.fileSources.addFiles), findsOneWidget);
    expect(find.text(t.fileSources.network), findsOneWidget);
  });

  testWidgets('server cards offer visible libraries on that server and retain account actions', (tester) async {
    String? selected;
    await _show(tester, onSelect: (key) => selected = key);
    await tester.tap(find.text('Home media'));
    await tester.pumpAndSettle();
    expect(find.text('Hidden'), findsNothing);
    expect(find.text('Another server'), findsNothing);
    expect(find.text(t.common.edit), findsOneWidget);
    expect(find.text(t.profiles.removeConnection), findsOneWidget);
    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle();
    expect(selected, _movies.globalKey);
  });

  testWidgets('cards sort naturally, then switch to a detailed list independently of folder layout', (tester) async {
    await _show(
      tester,
      saved: const [
        FileSource(id: '10', name: 'Archive 10', kind: FileSourceKind.smb, address: 'nas/ten'),
        FileSource(id: '2', name: 'Archive 2', kind: FileSourceKind.folder, address: '/archive'),
      ],
    );
    Offset position(String label) => tester.getTopLeft(find.text(label));
    expect(position('Home media').dx, lessThan(position('Archive 10').dx));
    expect(position('Home media').dy, position('Archive 2').dy);
    await tester.tap(find.byTooltip(t.libraries.sortBy));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.fileSources.nameAscending));
    await tester.pumpAndSettle();
    expect(position('Archive 2').dx, lessThan(position('Archive 10').dx));
    expect(position('Archive 10').dx, lessThan(position('Home media').dx));
    await tester.tap(find.byTooltip(t.settings.listView));
    await tester.pumpAndSettle();
    expect(position('Archive 2').dy, lessThan(position('Archive 10').dy));
    expect(find.textContaining('nas/ten'), findsOneWidget);
    expect(SettingsService.instance.read(SettingsService.fileSourcesView), ViewMode.list);
    expect(SettingsService.instance.read(SettingsService.fileBrowserView), ViewMode.grid);
    await tester.tap(
      find.descendant(of: find.byKey(const ValueKey('file-10')), matching: find.byTooltip(t.profiles.manage)),
    );
    await tester.pumpAndSettle();
    expect(find.text(t.profiles.removeConnection), findsOneWidget);
    await tester.tap(find.text(t.common.edit));
    await tester.pumpAndSettle();
    expect(find.text('nas/ten'), findsOneWidget);
  });

  testWidgets('Files shows the active server and saves a share on a narrow screen', (tester) async {
    await _show(tester, size: const Size(360, 740));
    expect(find.text('Home media'), findsOneWidget);
    expect(find.text(t.watchTogether.connected), findsOneWidget);
    expect(find.text(t.fileSources.folder), findsNothing);
    await tester.tap(find.text(t.fileSources.addFiles));
    await tester.pumpAndSettle();
    for (final option in [
      'Plex',
      'Jellyfin',
      'Emby',
      'SMB',
      'FTP',
      'NFS',
      'WebDAV',
      t.fileSources.folder,
      t.fileSources.file,
    ]) {
      expect(find.widgetWithText(ListTile, option), findsOneWidget);
    }
    await tester.tap(find.widgetWithText(ListTile, 'SMB'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Media');
    await tester.enterText(find.byType(TextFormField).at(1), 'nas');
    await tester.tap(find.text(t.common.save));
    await tester.pumpAndSettle();
    expect(find.text(t.fileSources.badAddress), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(1), 'nas/share');
    await tester.tap(find.text(t.common.save));
    await tester.pumpAndSettle();
    expect(find.text('Media'), findsOneWidget);
    expect((await FileSourceStore('local-me').load()).single.address, 'nas/share');
  });
}
