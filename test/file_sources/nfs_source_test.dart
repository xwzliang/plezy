import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/file_sources/file_source.dart';
import 'package:plezy/file_sources/nfs_source.dart';

Uint8List _words(List<int> values) {
  final data = ByteData(values.length * 4);
  for (var i = 0; i < values.length; i++) {
    data.setUint32(i * 4, values[i]);
  }
  return data.buffer.asUint8List();
}

void main() {
  test('NFSv3 mounts an export, follows cookies and reads a byte range', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final calls = <int>[];
    server.listen((socket) async {
      final buffer = <int>[];
      await for (final chunk in socket) {
        buffer.addAll(chunk);
        if (buffer.length < 4) continue;
        final request = ByteData.sublistView(Uint8List.fromList(buffer));
        final length = request.getUint32(0) & 0x7fffffff;
        if (buffer.length < length + 4) continue;
        final xid = request.getUint32(4);
        final program = request.getUint32(16);
        final procedure = request.getUint32(24);
        calls.add(procedure);
        final args = 36 + request.getUint32(32) + 8;
        final reply = <int>[xid, 1, 0, 0, 0, 0];
        switch ((program, procedure)) {
          case (100000, 3):
            expect(request.getUint32(args), 100005);
            reply.add(server.port);
          case (100005, 1):
            expect(utf8.decode(buffer.sublist(args + 4, args + 10)), '/media');
            reply.addAll([0, 4, 1, 1, 1]);
          case (100003, 17):
            final cookie = request.getUint64(args + 8);
            expect(request.getUint64(args + 16), cookie == 0 ? 0 : 23);
            reply.addAll([0, 0, 0, 23]);
            if (cookie == 0) {
              reply.addAll([
                1, 0, 17, 5, 0x612e6d70, 0x34000000, 0, 19, // a.mp4, cookie 19
                1, 1, 0, 0, 0, 0, 0, 5, ...List.filled(14, 0), // regular file, 5 bytes
                1, 4, 7, 0, 0, // handle, end of list, not EOF
              ]);
            } else {
              expect(cookie, 19);
              reply.addAll([0, 1]);
            }
          case (100003, 3):
            expect(utf8.decode(buffer.sublist(args + 12, args + 17)), 'a.mp4');
            reply.addAll([0, 4, 7, 0, 0]);
          case (100003, 6):
            expect(request.getUint32(args + 4), 7);
            expect(request.getUint64(args + 8), 2);
            expect(request.getUint32(args + 16), 3);
            reply.addAll([0, 0, 3, 1, 3, 0x63646500]);
          default:
            fail('Unexpected procedure $program $procedure');
        }
        buffer.clear();
        // Fragment even the small responses across multiple RPC records.
        socket.add(_words([8, ...reply.take(2), 0x80000000 | ((reply.length - 2) * 4), ...reply.skip(2)]));
      }
      socket.destroy();
    });
    final source = await NfsSource.connect(
      FileSource(id: 'test', kind: FileSourceKind.nfs, name: 'NAS', address: 'nfs://127.0.0.1:${server.port}/media'),
      portmapperPort: server.port,
    );
    final entry = (await source.list([])).single;
    expect(entry.name, 'a.mp4');
    expect(entry.size, 5);
    expect(await utf8.decoder.bind(source.read([entry.name], 2, 5)).join(), 'cde');
    expect(calls, [3, 1, 17, 17, 3, 6]);
    await source.close();
  });
}
