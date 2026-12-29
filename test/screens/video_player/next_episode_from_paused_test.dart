import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/ids.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_item.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/media/media_server_client.dart';
import 'package:plezy/media/media_source_info.dart';
import 'package:plezy/media/server_capabilities.dart';
import 'package:plezy/models/transcode_quality_preset.dart';
import 'package:plezy/mpv/player/player_base.dart';
import 'package:plezy/providers/account_preferences_controller.dart';
import 'package:plezy/providers/companion_remote_provider.dart';
import 'package:plezy/providers/multi_server_provider.dart';
import 'package:plezy/providers/playback_state_provider.dart';
import 'package:plezy/providers/shader_provider.dart';
import 'package:plezy/screens/video_player_screen.dart';
import 'package:plezy/services/download_storage_service.dart';
import 'package:plezy/services/episode_navigation_service.dart';
import 'package:plezy/services/music/music_playback_service.dart';
import 'package:plezy/services/offline_watch_sync_service.dart';
import 'package:plezy/services/playback_coordinator.dart';
import 'package:plezy/services/playback_initialization_types.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/utils/video_player_navigation.dart';
import 'package:plezy/watch_together/providers/watch_together_provider.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/hdr_startup.dart';
import '../../test_helpers/io_fakes.dart';
import '../../test_helpers/media_items.dart';
import '../../test_helpers/mock_player_channels.dart';
import '../../test_helpers/multi_server_fixtures.dart';
import '../../test_helpers/playback_report_fakes.dart';
import '../../test_helpers/pump.dart';
import '../../test_helpers/stub_music_playback_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpRoot;
  late PathProviderPlatform previousPathProvider;
  late AppDatabase db;

  setUp(() async {
    LocaleSettings.setLocaleSync(AppLocale.en);
    await initializeDateFormatting('en');
    tmpRoot = await Directory.systemTemp.createTemp('next_episode_from_paused_test_');
    previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = FakePathProvider(tmpRoot);
    await installHdrStartupHarness();
    DownloadStorageService.resetForTesting();
    await DownloadStorageService.instance.initialize(SettingsService.instance);
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
    DownloadStorageService.resetForTesting();
    SettingsService.resetForTesting();
    PathProviderPlatform.instance = previousPathProvider;
    if (await tmpRoot.exists()) {
      await tmpRoot.delete(recursive: true);
    }
  });

  testWidgets('clicking Next Episode while paused starts playing the next episode', (tester) async {
    final client = _EpisodeClient();
    final multi = testMultiServer(clients: [client]);
    final offlineWatch = OfflineWatchSyncService(database: db, serverManager: multi.manager);
    final accountPreferences = AccountPreferencesController();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const windowChannel = MethodChannel('window_manager');
    const mediaControlMethods = MethodChannel('com.edde746.os_media_controls/methods');
    const mediaControlEvents = MethodChannel('com.edde746.os_media_controls/events');
    messenger.setMockMethodCallHandler(windowChannel, (call) async => call.method.startsWith('is') ? false : null);
    messenger.setMockMethodCallHandler(mediaControlMethods, (call) async => null);
    messenger.setMockMethodCallHandler(mediaControlEvents, (call) async => null);
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      messenger.setMockMethodCallHandler(windowChannel, null);
      messenger.setMockMethodCallHandler(mediaControlMethods, null);
      messenger.setMockMethodCallHandler(mediaControlEvents, null);
      tester.view.reset();
      offlineWatch.dispose();
      accountPreferences.dispose();
    });

    final navigator = GlobalKey<NavigatorState>();
    final key = GlobalKey<VideoPlayerScreenState>();
    final loadfileUrls = <String>[];
    final events = <String>[];
    var nativePaused = true;

    PlayerBase player() => key.currentState!.player! as PlayerBase;

    await withMockPlayerChannels(
      methodChannelName: 'com.plezy/mpv_player',
      eventChannelName: 'com.plezy/mpv_player/events',
      methodHandler: (call) async {
        if (call.method == 'initialize') return true;
        if (call.method == 'getProperty' && (call.arguments as Map?)?['name'] == 'pause') {
          return nativePaused ? 'yes' : 'no';
        }
        if (call.method == 'setProperty' && (call.arguments as Map?)?['name'] == 'pause') {
          final value = (call.arguments as Map)['value'] as String;
          events.add('pause=$value');
          nativePaused = value == 'yes';
          player().handlePropertyChange('pause', nativePaused);
          return null;
        }
        if (call.method != 'command') return null;
        final args = (call.arguments as Map?)?['args'];
        if (args is! List || args.isEmpty || args.first != 'loadfile') return null;
        final url = args[1] as String;
        loadfileUrls.add(url);
        events.add('loadfile:$url');
        if (loadfileUrls.length == 1) {
          player().handlePlayerEvent('start-file', {'sourceId': 1});
          player().handlePlayerEvent('file-loaded', {'sourceId': 1});
          player().handlePlayerEvent('playback-restart', {'sourceId': 1, 'positionSeconds': 0.0});
        }
        return {'playlistEntryId': loadfileUrls.length};
      },
      testBody: () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        try {
          final episode1 = testMediaItem(
            id: 'ep-1',
            serverId: 'srv-1',
            title: 'Episode 1',
            kind: MediaKind.episode,
            backend: MediaBackend.jellyfin,
          );
          final episode2 = testMediaItem(
            id: 'ep-2',
            serverId: 'srv-1',
            title: 'Episode 2',
            kind: MediaKind.episode,
            backend: MediaBackend.jellyfin,
          );

          await tester.pumpWidget(
            MultiProvider(
              providers: [
                ChangeNotifierProvider(create: (_) => PlaybackStateProvider()),
                ChangeNotifierProvider<MultiServerProvider>.value(value: multi.provider),
                ChangeNotifierProvider<OfflineWatchSyncService>.value(value: offlineWatch),
                ChangeNotifierProvider<AccountPreferencesController>.value(value: accountPreferences),
                ChangeNotifierProvider(create: (_) => CompanionRemoteProvider()),
                ChangeNotifierProvider(create: (_) => WatchTogetherProvider()),
                ChangeNotifierProvider(create: (_) => ShaderProvider()),
                ChangeNotifierProvider<MusicPlaybackService>(create: (_) => StubMusicPlaybackService()),
                Provider<AppDatabase>.value(value: db),
              ],
              child: MaterialApp(
                navigatorKey: navigator,
                home: const Scaffold(body: Text('Browse')),
              ),
            ),
          );

          unawaited(
            VideoPlayerRoute(
              builder: (_) => VideoPlayerScreen(
                key: key,
                metadata: episode1,
                selectedQualityPreset: TranscodeQualityPreset.original,
              ),
            ).push(navigator.currentState!),
          );

          await pumpUntil(
            tester,
            () => loadfileUrls.length == 1 && key.currentState?.player?.state.playing == true,
            describe: () => 'episode 1 never started playing (events=$events)',
          );

          key.currentState!.debugCommitAdjacentEpisodesForTesting(
            AdjacentEpisodes(
              next: episode2,
              previous: null,
              nextStatus: QueueNavigationStatus.found,
              previousStatus: QueueNavigationStatus.boundary,
            ),
          );
          await tester.pump();

          // Stop/pause playback of episode 1 before clicking Next Episode.
          key.currentState!.debugMediaControlRouterForTesting().onPause();
          await pumpUntil(
            tester,
            () => player().state.playing == false,
            describe: () => 'episode 1 did not pause (events=$events)',
          );

          events.clear();
          final nextButton = find.bySemanticsLabel(t.videoControls.nextButton);
          expect(nextButton, findsOneWidget);
          await tester.tap(nextButton);

          for (var i = 0; i < 400 && loadfileUrls.length < 2; i++) {
            await tester.pump(const Duration(milliseconds: 50));
            if (loadfileUrls.length < 2) {
              await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
            }
          }
          expect(loadfileUrls, hasLength(2));
          expect(loadfileUrls[1], endsWith('/ep-2'));

          final loadIndex = events.indexOf('loadfile:https://example.invalid/ep-2');
          expect(loadIndex, greaterThanOrEqualTo(0));
          expect(
            events.skip(loadIndex + 1),
            contains('pause=no'),
            reason: 'clicking Next Episode from a paused state must open with play: true',
          );
          expect(player().state.playing, isTrue);

          // Even if the backend stays paused until file-loaded, promoted play
          // intent ensures auto-play recovery resumes playback.
          final eventsBeforeReloadFinish = events.length;
          nativePaused = true;
          player().handlePropertyChange('pause', true);
          player().handlePlayerEvent('end-file', {'sourceId': 1, 'reason': 2});
          player().handlePlayerEvent('start-file', {'sourceId': 2});
          player().handlePlayerEvent('file-loaded', {'sourceId': 2});

          await pumpUntil(
            tester,
            () => events.skip(eventsBeforeReloadFinish).contains('pause=no') && player().state.playing,
            describe: () => 'auto-play recovery did not resume after Next Episode from paused (events=$events)',
          );

          var shutdownDone = false;
          final shutdown = PlaybackCoordinator.instance.shutdownVideo().whenComplete(() => shutdownDone = true);
          await pumpUntil(tester, () => shutdownDone);
          await shutdown;
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  });
}

class _EpisodeClient with PlaybackReportRecorder implements MediaServerClient {
  @override
  ServerId get serverId => ServerId('srv-1');
  @override
  String get serverName => 'Server';
  @override
  MediaBackend get backend => MediaBackend.jellyfin;
  @override
  ServerCapabilities get capabilities => ServerCapabilities.jellyfin;
  @override
  double get watchedThreshold => 0.9;
  @override
  bool get marksWatchedOnPlaybackStopped => true;
  @override
  Map<String, String> get streamHeaders => const {};

  @override
  void close() {}

  @override
  Future<MediaItem?> fetchItem(String id) async => null;

  @override
  Future<PlaybackExtras?> fetchPlaybackExtrasFromCacheOnly(
    String itemId, {
    String? introPattern,
    String? creditsPattern,
    bool forceChapterFallback = false,
  }) async => null;

  @override
  Future<PlaybackExtras> fetchPlaybackExtras(
    String itemId, {
    String? introPattern,
    String? creditsPattern,
    bool forceChapterFallback = false,
    bool forceRefresh = false,
  }) async => PlaybackExtras(chapters: const [], markers: const []);

  @override
  Future<PlaybackInitializationResult> getPlaybackInitialization(PlaybackInitializationOptions options) async =>
      PlaybackInitializationResult(
        availableVersions: const [],
        videoUrl: 'https://example.invalid/${options.metadata.id}',
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
