import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/file_sources/file_source.dart';
import 'package:plezy/file_sources/media_bridge.dart';
import 'package:plezy/file_sources/video_frame.dart';
import 'package:plezy/file_sources/video_thumbnails.dart';

class _RealHttp extends HttpOverrides {}

class _Share extends FileSourceSession {
  final Uint8List bytes;
  final reads = <(int, int)>[];
  _Share(this.bytes);

  @override
  Future<List<FileEntry>> list(List<String> directory) async => [];

  @override
  Stream<List<int>> read(List<String> path, int start, int? end) async* {
    reads.add((start, end!));
    yield Uint8List.sublistView(bytes, start, end);
  }

  @override
  Future<void> close() async {}
}

void main() {
  test('a queue serializes probes, skips recycled tiles and recovers from decoder errors', () async {
    final started = <String>[];
    final gate = Completer<void>();
    final queue = VideoThumbnails<FileEntry>((entry) async {
      started.add(entry.name);
      await gate.future;
      if (entry.name == 'bad.mkv') throw const FormatException();
      return Uint8List.fromList([42]);
    });
    const good = FileEntry('good.mp4');
    final first = queue.request(const FileEntry('bad.mkv'), () => true);
    var visible = true;
    final stale = queue.request(const FileEntry('old.mp4'), () => visible);
    final next = queue.request(good, () => true);
    final repeat = queue.request(good, () => true);
    await Future<void>.delayed(Duration.zero);
    expect(started, ['bad.mkv']);
    visible = false;
    gate.complete();
    expect(await first, isNull);
    expect(await stale, isNull);
    expect(await next, [42]);
    expect(await repeat, same(queue.cached(good)));
    expect(started, ['bad.mkv', 'good.mp4']);
  });

  test('previews have a shared byte budget for all seeks and release their loopback endpoint', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final share = _Share(Uint8List(120));
      const video = FileEntry('private.mkv', size: 120);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final bridge = await MediaBridge.open(share, ['shows'], video, previewByteLimit: 8);
      addTearDown(bridge.close);
      Future<int> read(String range) async {
        final request = await client.getUrl(bridge.uri);
        request.headers.set(HttpHeaders.rangeHeader, range);
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      }

      expect(await read('bytes=0-3'), 206);
      expect(await read('bytes=116-119'), 206);
      expect(await read('bytes=4-7'), 403);
      expect(share.reads, [(0, 4), (116, 120)]);

      late Uri temporary;
      await folderVideoFrame(
        share,
        ['shows'],
        video,
        decode: (url, ext) async {
          temporary = Uri.parse(url);
          expect(temporary.host, '127.0.0.1');
          expect(url, isNot(contains('private')));
          expect(ext, 'mkv');
          return null;
        },
      );
      await expectLater(client.getUrl(temporary), throwsA(isA<SocketException>()));
    }, _RealHttp());
  });

  test('an open-ended preview read is bounded even when the file size is unknown', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final share = _Share(Uint8List(120));
      final bridge = await MediaBridge.open(share, [], const FileEntry('large.mov'), previewByteLimit: 8);
      addTearDown(bridge.close);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(bridge.uri);
      final response = await request.close();
      expect(await response.fold<int>(0, (sum, bytes) => sum + bytes.length), 8);
      expect(share.reads, [(0, 8)]);
    }, _RealHttp());
  });

  // Flutter's headless test runner does not link the app's native player.
  // Set PLEZY_TEST_LIBMPV to a host build to exercise the real decoder.
  final lib = Platform.environment['PLEZY_TEST_LIBMPV'];
  if (lib != null) {
    for (final name in ['mediacodec_teardown.mp4', 'subtitle_geometry.mkv']) {
      test('bundled decoder returns JPEG frames for local and bridged $name', () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          final file = File('android/app/src/androidTest/assets/ffmpeg/$name').absolute;
          final share = _Share(await file.readAsBytes());
          final entry = FileEntry(name, size: share.bytes.length);
          Future<Uint8List?> decode(String url, String ext) =>
              Isolate.run(() => extractVideoFrame(DynamicLibrary.open(lib), url, ext));
          final local = await decode(file.path, entry.extension);
          expect(local?.take(2), [0xff, 0xd8]);
          final remote = await folderVideoFrame(share, [], entry, decode: decode);
          expect(remote?.take(2), [0xff, 0xd8]);
          expect(share.reads, isNotEmpty);
        }, _RealHttp());
      });
    }
  }
}
