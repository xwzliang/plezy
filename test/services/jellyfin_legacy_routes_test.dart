import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:plezy/exceptions/media_server_exceptions.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_item.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/media/media_server_client.dart';

import '../test_helpers/backend_client_fixtures.dart';
import '../test_helpers/http_fixtures.dart';
import '../test_helpers/media_items.dart';

MediaItem _episode() =>
    testMediaItem(id: 'ep-7', backend: MediaBackend.jellyfin, kind: MediaKind.episode, serverId: 'srv-1');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Jellyfin pre-10.9 legacy user-scoped route fallback', () {
    test('markWatched falls back from /UserPlayedItems to /Users/{uid}/PlayedItems and latches', () async {
      final seen = <String>[];
      final client = testJellyfinClient(
        handler: (request) async {
          seen.add('${request.method} ${request.url.path}');
          if (request.url.path.startsWith('/UserPlayedItems/') || request.url.path.startsWith('/UserItems/')) {
            return http.Response('', 404);
          }
          if (request.url.path == '/Users/user-1/PlayedItems/ep-7') {
            return jsonResponse({'Played': true, 'PlaybackPositionTicks': 10000000});
          }
          if (request.url.path == '/Users/user-1/Items/ep-7/UserData') {
            return jsonResponse({'Played': true, 'PlaybackPositionTicks': 0});
          }
          return http.Response('', 204);
        },
      );
      addTearDown(client.close);

      await client.markWatched(_episode());
      await client.markUnwatched(_episode());
      await client.setFavorite(_episode(), true);

      expect(client.paths.useUserScopedItemRoutes, isTrue);
      expect(seen, [
        'POST /UserPlayedItems/ep-7',
        'POST /Users/user-1/PlayedItems/ep-7',
        // Already latched, so follow-up calls skip the 10.9+ spelling entirely.
        'POST /Users/user-1/Items/ep-7/UserData',
        'DELETE /Users/user-1/PlayedItems/ep-7',
        'POST /Users/user-1/FavoriteItems/ep-7',
      ]);
    });

    test('genuine 404 on both routes throws 404 and does not latch legacy paths', () async {
      final seen = <String>[];
      final client = testJellyfinClient(
        handler: (request) async {
          seen.add('${request.method} ${request.url.path}');
          return http.Response('', 404);
        },
      );
      addTearDown(client.close);

      await expectLater(
        client.markWatched(_episode()),
        throwsA(isA<MediaServerHttpException>().having((e) => e.statusCode, 'statusCode', 404)),
      );
      expect(client.paths.useUserScopedItemRoutes, isFalse);
      expect(seen, ['POST /UserPlayedItems/ep-7', 'POST /Users/user-1/PlayedItems/ep-7']);
    });

    test('checkHealth falls back from /Users/Me on 400 or 404 and latches', () async {
      final seen = <String>[];
      final client = testJellyfinClient(
        handler: (request) async {
          seen.add('${request.method} ${request.url.path}');
          if (request.url.path == '/Users/Me') {
            return http.Response('Bad Request', 400);
          }
          if (request.url.path == '/Users/user-1') {
            return jsonResponse({
              'Policy': {'IsAdministrator': true},
            });
          }
          return http.Response('', 404);
        },
      );
      addTearDown(client.close);

      expect(await client.checkHealth(), HealthStatus.online);
      expect(await client.checkHealth(), HealthStatus.online);
      expect(client.paths.useUserScopedItemRoutes, isTrue);
      expect(seen, ['GET /Users/Me', 'GET /Users/user-1', 'GET /Users/user-1']);
    });

    test('fetchExtras falls back from /Items/{id}/LocalTrailers and SpecialFeatures', () async {
      final seen = <String>[];
      final client = testJellyfinClient(
        handler: (request) async {
          seen.add('${request.method} ${request.url.path}');
          if (request.url.path.startsWith('/Items/')) {
            return http.Response('', 404);
          }
          if (request.url.path.startsWith('/Users/user-1/Items/')) {
            return jsonResponse([]);
          }
          return http.Response('', 404);
        },
      );
      addTearDown(client.close);

      expect(await client.fetchExtras('item-9'), isEmpty);
      expect(client.paths.useUserScopedItemRoutes, isTrue);
      expect(seen, contains('GET /Users/user-1/Items/item-9/LocalTrailers'));
      expect(seen, contains('GET /Users/user-1/Items/item-9/SpecialFeatures'));
    });
  });
}
