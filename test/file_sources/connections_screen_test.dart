import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/connection/connection.dart';
import 'package:plezy/connection/connection_registry.dart';
import 'package:plezy/file_sources/file_source.dart';
import 'package:plezy/focus/input_mode_tracker.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/models/plex/plex_home_user.dart';
import 'package:plezy/profiles/active_profile_provider.dart';
import 'package:plezy/profiles/plex_home_service.dart';
import 'package:plezy/profiles/profile.dart';
import 'package:plezy/profiles/profile_connection.dart';
import 'package:plezy/profiles/profile_connection_registry.dart';
import 'package:plezy/providers/multi_server_provider.dart';
import 'package:plezy/screens/connections_screen.dart';
import 'package:plezy/services/credential_vault.dart';
import 'package:provider/provider.dart';

import '../test_helpers/prefs.dart';
import '../test_helpers/theme.dart';

class _Profiles extends Fake implements ActiveProfileProvider {
  @override
  Profile get active => Profile.local(id: 'local-me', displayName: 'Me', createdAt: DateTime(2026));
}

class _Joins extends Fake implements ProfileConnectionRegistry {
  @override
  Stream<List<ProfileConnection>> watchForProfile(String profileId) => Stream.value([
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

void main() {
  testWidgets('Files shows the active server and saves a share on a narrow screen', (tester) async {
    resetSharedPreferencesForTest();
    CredentialVault.resetKeyForTesting();
    LocaleSettings.setLocaleSync(AppLocale.en);
    await tester.binding.setSurfaceSize(const Size(360, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      TranslationProvider(
        child: MultiProvider(
          providers: [
            InheritedProvider<ActiveProfileProvider>.value(value: _Profiles()),
            Provider<ProfileConnectionRegistry>.value(value: _Joins()),
            Provider<ConnectionRegistry>.value(value: _Servers()),
            Provider<PlexHomeService>.value(value: _Home()),
            InheritedProvider<MultiServerProvider>.value(value: _Online()),
          ],
          child: InputModeTracker(
            child: MaterialApp(
              theme: ThemeData(extensions: const [testMonoTokens]),
              home: const ConnectionsScreen(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Home media'), findsOneWidget);
    expect(find.text(t.watchTogether.connected), findsOneWidget);
    expect(find.text(t.fileSources.folder), findsOneWidget);
    expect(find.text(t.fileSources.file), findsOneWidget);
    await tester.tap(find.text(t.connections.addConnection));
    await tester.pumpAndSettle();
    for (final option in ['Plex', 'Jellyfin', 'Emby', 'SMB', 'FTP', 'NFS', 'WebDAV']) {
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
