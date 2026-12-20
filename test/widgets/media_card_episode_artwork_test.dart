import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/theme/mono_theme.dart';
import 'package:plezy/widgets/media_card.dart';
import 'package:plezy/widgets/optimized_media_image.dart';

import '../test_helpers/media_items.dart';
import '../test_helpers/prefs.dart';

void main() {
  testWidgets('series poster failure retries the episode still only when spoilers are allowed', (tester) async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    final settings = await SettingsService.getInstance();
    final item = testMediaItem(
      id: 'special',
      kind: MediaKind.episode,
      title: 'Special',
      grandparentTitle: 'Series',
      grandparentThumbPath: '/show-cover',
      thumbPath: '/episode-still',
    );

    Future<Widget> failedPoster(bool hideSpoilers) async {
      await settings.write(SettingsService.hideSpoilers, hideSpoilers);
      await tester.pumpWidget(
        MaterialApp(
          theme: monoTheme(MonoPalette.dark),
          home: Scaffold(
            body: Center(
              child: MediaCard(
                item: item,
                isOffline: true,
                width: 126,
                height: 180,
                viewModeOverride: ViewMode.grid,
                episodePosterModeOverride: EpisodePosterMode.seriesPoster,
              ),
            ),
          ),
        ),
      );
      final finder = find.byType(OptimizedMediaImage).first;
      final primary = tester.widget<OptimizedMediaImage>(finder);
      expect(primary.imagePath, '/show-cover');
      return primary.errorWidget!(tester.element(finder), '/show-cover', const UnresolvedImageUrl('/show-cover'));
    }

    final retry = await failedPoster(false);
    expect((retry as OptimizedMediaImage).imagePath, '/episode-still');
    expect(await failedPoster(true), isNot(isA<OptimizedMediaImage>()));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
