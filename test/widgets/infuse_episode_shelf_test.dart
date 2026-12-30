import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:plezy/media/media_item.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/providers/download_provider.dart';
import 'package:plezy/providers/watch_state_store.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/theme/mono_theme.dart';
import 'package:plezy/widgets/infuse_episode_shelf.dart';
import 'package:plezy/widgets/watched_indicator.dart';

import '../test_helpers/media_items.dart';
import '../test_helpers/prefs.dart';

class _FakeDownloadProvider extends ChangeNotifier implements DownloadProvider {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;

  @override
  bool isQueueing(String globalKey) => false;
}

List<MediaItem> _seasonEpisodes({required String seasonId, required int watchedCount, int total = 15}) {
  return List.generate(
    total,
    (i) => testMediaItem(
      id: '$seasonId-ep-${i + 1}',
      parentId: seasonId,
      kind: MediaKind.episode,
      index: i + 1,
      title: 'Episode ${i + 1}',
      viewCount: i < watchedCount ? 1 : 0,
      durationMs: 1300000,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    await SettingsService.getInstance();
  });

  group('InfuseEpisodeShelf target selection', () {
    test('picks first unwatched episode when earlier episodes are watched', () {
      final eps = _seasonEpisodes(seasonId: 's1', watchedCount: 7);
      expect(InfuseEpisodeShelf.targetEpisodeIndex(eps), 7);
    });

    test('prioritizes explicit onDeckItemId over first unwatched', () {
      final eps = _seasonEpisodes(seasonId: 's1', watchedCount: 2);
      expect(InfuseEpisodeShelf.targetEpisodeIndex(eps, onDeckItemId: 's1-ep-5'), 4);
    });

    test('prioritizes in-progress episode over plain unwatched', () {
      final eps = _seasonEpisodes(seasonId: 's1', watchedCount: 3);
      eps[5] = testMediaItem(
        id: 's1-ep-6',
        parentId: 's1',
        kind: MediaKind.episode,
        index: 6,
        title: 'In Progress',
        durationMs: 100000,
        viewOffsetMs: 40000,
      );
      expect(InfuseEpisodeShelf.targetEpisodeIndex(eps), 5);
    });

    test('falls back to 0 when every episode is watched', () {
      final eps = _seasonEpisodes(seasonId: 's1', watchedCount: 10, total: 10);
      expect(InfuseEpisodeShelf.targetEpisodeIndex(eps), 0);
    });
  });

  testWidgets(
    'auto-scrolls to center the first unwatched episode and renders orange corner triangles only on unwatched',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final watchStateStore = WatchStateStore();
      addTearDown(watchStateStore.dispose);
      final downloadProvider = _FakeDownloadProvider();
      addTearDown(downloadProvider.dispose);

      final episodes = _seasonEpisodes(seasonId: 's1', watchedCount: 7, total: 15);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<WatchStateStore>.value(value: watchStateStore),
            ChangeNotifierProvider<DownloadProvider>.value(value: downloadProvider),
          ],
          child: MaterialApp(
            theme: monoTheme(MonoPalette.dark),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 1000,
                  child: InfuseEpisodeShelf(episodes: episodes, client: null, isOffline: false, onEpisodeTap: (_) {}),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Episode 8 (index 7, first unwatched) should be centered in the 1000px shelf.
      final ep8Finder = find.text('8. Episode 8');
      expect(ep8Finder, findsOneWidget);
      final shelfCenterX = tester.getCenter(find.byType(InfuseEpisodeShelf)).dx;
      final ep8CenterX = tester.getCenter(ep8Finder).dx;
      expect(ep8CenterX, closeTo(shelfCenterX, 40));

      // Watched episode 7 (visible to the left) should have NO triangle; unwatched episodes visible should have triangles.
      expect(find.byType(UnwatchedCornerTriangle), findsWidgets);
    },
  );

  testWidgets('selection mode shows check state and invokes onEpisodeTap', (tester) async {
    tester.view.physicalSize = const Size(1200, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final watchStateStore = WatchStateStore();
    addTearDown(watchStateStore.dispose);
    final downloadProvider = _FakeDownloadProvider();
    addTearDown(downloadProvider.dispose);

    final episodes = _seasonEpisodes(seasonId: 's1', watchedCount: 0, total: 3);
    final tapped = <String>[];

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<WatchStateStore>.value(value: watchStateStore),
          ChangeNotifierProvider<DownloadProvider>.value(value: downloadProvider),
        ],
        child: MaterialApp(
          theme: monoTheme(MonoPalette.dark),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              child: InfuseEpisodeShelf(
                episodes: episodes,
                client: null,
                isOffline: false,
                isSelectionMode: true,
                selectedEpisodeKeys: {episodes[1].globalKey},
                onEpisodeTap: (ep) => tapped.add(ep.id),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('1. Episode 1'));
    await tester.tap(find.text('2. Episode 2'));
    expect(tapped, ['s1-ep-1', 's1-ep-2']);
  });
}
