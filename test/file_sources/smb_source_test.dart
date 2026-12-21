import 'dart:io';

import 'package:dart_smb2/dart_smb2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/file_sources/file_source.dart';
import 'package:plezy/file_sources/source_session.dart';

void main() {
  test('SMB reaches the selected endpoint and surfaces a refused negotiation', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final request = server.first.then((socket) async {
      try {
        final packet = <int>[];
        await for (final chunk in socket) {
          packet.addAll(chunk);
          if (packet.length >= 8) break;
        }
        expect(packet.sublist(5, 8), [83, 77, 66]); // SMB signature
      } finally {
        socket.destroy();
      }
    });
    final source = FileSource(
      id: 'test',
      kind: FileSourceKind.smb,
      name: 'Test',
      address: 'smb://127.0.0.1:${server.port}/media',
    );
    await expectLater(openFileSource(source), throwsA(isA<Smb2Exception>()));
    await request.timeout(const Duration(seconds: 5));
  });
}
