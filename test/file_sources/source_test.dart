import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/file_sources/file_source.dart';
import 'package:plezy/file_sources/media_bridge.dart';
import 'package:plezy/file_sources/source_session.dart';
import 'package:plezy/file_sources/webdav_source.dart';
import 'package:plezy/services/base_shared_preferences_service.dart';
import 'package:plezy/services/credential_vault.dart';
import 'package:plezy/services/sensitive_prefs.dart';

import '../test_helpers/prefs.dart';

void main() {
  test('validate server roots, keep credentials and folder paths separate', () {
    for (final bad in [
      'nas',
      'http://nas/video',
      'smb://me:pw@nas/share',
      'nas/a?b',
      'nas/a%2fb',
      'nas/a%0D%0A',
      'nas:66000/share',
    ]) {
      expect(() => FileSource.parseAddress(FileSourceKind.smb, bad), throwsFormatException, reason: bad);
    }
    expect(FileSource.parseAddress(FileSourceKind.webdav, 'nas/media').scheme, 'https');
    expect(FileSource.parseAddress(FileSourceKind.smb, 'nas/TV Shows').pathSegments, ['TV Shows']);
    expect(FileSource.parseAddress(FileSourceKind.nfs, 'nas/export').host, 'nas');
    expect(validChildName('..'), isFalse);
    expect(validChildName('../foo'), isFalse);
    expect(const FileEntry('show.MKV').playable, isTrue);
    expect(const FileEntry('show.pdf').playable, isFalse);
  });

  test('credentials are vault protected and isolated by profile through CRUD', () async {
    resetSharedPreferencesForTest();
    CredentialVault.resetKeyForTesting();
    final store = FileSourceStore('profile-a');
    const saved = FileSource(
      id: '123',
      kind: FileSourceKind.smb,
      name: 'NAS',
      address: 'server/share',
      password: 'password',
    );
    await store.save([saved]);
    expect(isSensitivePrefKey(store.key), isTrue);
    final prefs = await BaseSharedPreferencesService.sharedCache();
    final raw = prefs.getString(store.key)!;
    expect(CredentialVault.isProtected(raw), isTrue);
    expect(raw, isNot(contains('password')));
    expect(raw, isNot(contains('server/share')));
    expect(await FileSourceStore('profile-b').load(), isEmpty);
    expect((await store.load()).single.toJson(), saved.toJson());
    await store.save([
      FileSource.fromJson({...saved.toJson(), 'name': 'New'}),
    ]);
    expect((await store.load()).single.name, 'New');
    await store.save([]);
    expect(prefs.getString(store.key), isNull);
    await prefs.setString(store.key, 'enc:v1:broken');
    await expectLater(store.load(), throwsFormatException);
  });

  test('local folder skips symlinks and single file cannot open a sibling', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final file = File('${root.path}/movie.mkv');
    await file.writeAsString('hello');
    await Link('${root.path}/link.mkv').create(file.path);
    await Directory('${root.path}/Episodes').create();
    final session = await openFileSource(
      FileSource(id: 'id', kind: FileSourceKind.folder, name: 'Test', address: root.path),
    );
    addTearDown(session.close);
    final files = await session.list([]);
    expect(files.map((f) => f.name), unorderedEquals(['movie.mkv', 'Episodes']));
    expect(files.singleWhere((f) => f.folder).name, 'Episodes');
    expect(await utf8.decoder.bind(session.read(['movie.mkv'], 1, 3)).join(), 'el');
    final single = await openFileSource(
      FileSource(id: 'id', kind: FileSourceKind.file, name: 'Renamed', address: file.path),
    );
    addTearDown(single.close);
    expect((await single.list([])).single.name, 'movie.mkv');
    await expectLater(single.read(['link.mkv'], 0, null).drain<void>(), throwsFormatException);
  });

  test('WebDAV restricts listings to direct children on the same origin', () {
    final rows = WebDavSource.parseListing(Uri.parse('https://nas/share/'), '''
      <multistatus xmlns="DAV:">
      <response><href>/share/</href></response>
      <response><href>https://other/share/secret.mp4</href></response>
      <response><href>/share/sub/video.mp4</href></response>
      <response><href>/share/..%2Ffile</href></response>
      <response><href>/share/Movies/</href><propstat><prop><resourcetype><collection/></resourcetype></prop></propstat></response>
      </multistatus>''');
    expect(rows.single.name, 'Movies');
    expect(rows.single.folder, isTrue);
  });

  test('WebDAV bridge forwards ranges, rejects invalid ranges and hides credentials', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final dav = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => dav.close(force: true));
      final ranges = <String>[];
      dav.listen((request) async {
        await request.drain<void>();
        expect(request.headers.value('authorization'), 'Basic ${base64Encode(utf8.encode('test:pass'))}');
        if (request.method == 'PROPFIND') {
          expect(request.headers.value('depth'), '1');
          expect(request.uri.path, '/share/');
          request.response.statusCode = 207;
          request.response.write('''<d:multistatus xmlns:d="DAV:"><d:response>
            <d:href>/share/TV%20Show.mp4</d:href><d:propstat><d:prop><d:getcontentlength>5</d:getcontentlength></d:prop>
            <d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>''');
        } else {
          expect(request.uri.pathSegments, ['share', 'TV Show.mp4']);
          final header = request.headers.value('range')!;
          ranges.add(header);
          final bounds = header.substring(6).split('-').map(int.parse).toList();
          request.response.statusCode = 206;
          request.response.headers.set('content-range', 'bytes ${bounds.first}-${bounds.last}/5');
          request.response.write('abcde'.substring(bounds.first, bounds.last + 1));
        }
        await request.response.close();
      });
      final session = await openFileSource(
        FileSource(
          id: 'id',
          kind: FileSourceKind.webdav,
          name: 'Test',
          address: 'http://127.0.0.1:${dav.port}/share',
          username: 'test',
          password: 'pass',
        ),
      );
      addTearDown(session.close);
      final entry = (await session.list([])).single;
      expect(entry.size, 5);
      final bridge = await MediaBridge.open(session, [], entry);
      addTearDown(bridge.close);
      expect(bridge.uri.host, '127.0.0.1');
      expect(bridge.uri.toString(), isNot(contains('pass')));
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<String> get(int code, {String? range, String method = 'GET', Uri? url}) async {
        final request = await client.openUrl(method, url ?? bridge.uri);
        if (range != null) request.headers.set('range', range);
        final response = await request.close();
        expect(response.statusCode, code);
        return utf8.decoder.bind(response).join();
      }

      expect(await get(200, method: 'HEAD'), '');
      expect(await get(404, url: bridge.uri.replace(path: '/other')), '');
      expect(await get(416, range: 'bytes=5-'), '');
      expect(await get(416, range: 'bytes=2-1'), '');
      expect(await get(206, range: 'bytes=1-2'), 'bc');
      expect(await get(206, range: 'bytes=-2'), 'de');
      expect(await get(206, range: 'bytes=3-'), 'de');
      expect(await get(200), 'abcde');
      expect(ranges, ['bytes=1-2', 'bytes=3-4', 'bytes=3-4', 'bytes=0-4']);
    }, _RealHttp());
  });
}

class _RealHttp extends HttpOverrides {}
