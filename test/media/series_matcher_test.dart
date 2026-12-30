import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/media/series_matcher.dart';

import '../test_helpers/media_items.dart';

void main() {
  final shows = [
    testMediaItem(id: 'bb', kind: MediaKind.show, title: 'Breaking Bad', serverId: 's1'),
    testMediaItem(id: 'bcs', kind: MediaKind.show, title: 'Better Call Saul', serverId: 's1'),
    testMediaItem(id: 'frieren', kind: MediaKind.show, title: 'Frieren: Beyond Journey\'s End', serverId: 's1'),
    testMediaItem(id: 'office', kind: MediaKind.show, title: 'The Office', serverId: 's1'),
    testMediaItem(
      id: 'aot',
      kind: MediaKind.show,
      title: 'Attack on Titan',
      originalTitle: 'Shingeki no Kyojin',
      serverId: 's1',
    ),
    testMediaItem(id: 'movie', kind: MediaKind.movie, title: 'Breaking Bad Movie', serverId: 's1'),
  ];

  group('matchSeriesByName', () {
    test('ranks exact and article-insensitive matches first', () {
      expect(matchSeriesByName(shows, 'Breaking Bad').first.show.id, 'bb');
      expect(matchSeriesByName(shows, 'office').first.show.id, 'office');
    });

    test('matches typos, abbreviations, and subsequences', () {
      expect(matchSeriesByName(shows, 'brkng bd').first.show.id, 'bb');
      expect(matchSeriesByName(shows, 'freren').first.show.id, 'frieren');
      expect(matchSeriesByName(shows, 'beter cal saul').first.show.id, 'bcs');
    });

    test('matches acronyms and original titles', () {
      expect(matchSeriesByName(shows, 'aot').first.show.id, 'aot');
      expect(matchSeriesByName(shows, 'shingeki').first.show.id, 'aot');
    });

    test('ignores non-show items and rejects unrelated queries', () {
      final matches = matchSeriesByName(shows, 'Breaking Bad');
      expect(matches.any((m) => m.show.id == 'movie'), isFalse);
      expect(matchSeriesByName(shows, 'zzzzqqqq'), isEmpty);
    });
  });

  group('pickLatestUnwatchedEpisode', () {
    final episodes = [
      testMediaItem(id: 'sp', kind: MediaKind.episode, parentIndex: 0, index: 1, title: 'Special', viewCount: 0),
      testMediaItem(id: 's1e1', kind: MediaKind.episode, parentIndex: 1, index: 1, title: 'E1', viewCount: 1),
      testMediaItem(id: 's1e2', kind: MediaKind.episode, parentIndex: 1, index: 2, title: 'E2', viewCount: 1),
      testMediaItem(id: 's1e3', kind: MediaKind.episode, parentIndex: 1, index: 3, title: 'E3', viewCount: 0),
      testMediaItem(id: 's2e1', kind: MediaKind.episode, parentIndex: 2, index: 1, title: 'S2E1', viewCount: 0),
    ];

    test('default mode prefers on-deck, otherwise first unwatched (specials last)', () {
      final onDeck = episodes[4];
      expect(pickLatestUnwatchedEpisode(episodes, onDeckEpisode: onDeck)?.id, 's2e1');
      expect(pickLatestUnwatchedEpisode(episodes)?.id, 's1e3');
    });

    test('newest mode picks highest-numbered unwatched episode (specials last)', () {
      expect(pickLatestUnwatchedEpisode(episodes, newest: true)?.id, 's2e1');
    });

    test('falls back cleanly when all episodes are watched', () {
      final watched = [
        testMediaItem(id: 'e1', kind: MediaKind.episode, parentIndex: 1, index: 1, viewCount: 1),
        testMediaItem(id: 'e2', kind: MediaKind.episode, parentIndex: 1, index: 2, viewCount: 1),
      ];
      expect(pickLatestUnwatchedEpisode(watched)?.id, 'e1');
      expect(pickLatestUnwatchedEpisode(watched, newest: true)?.id, 'e2');
    });
  });
}
