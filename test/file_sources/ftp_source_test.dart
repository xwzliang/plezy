import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/file_sources/file_source.dart';
import 'package:plezy/file_sources/ftp_source.dart';

void main() {
  for (final legacy in [true, false]) {
    test('FTP passive listing and seek with ${legacy ? 'PASV/LIST' : 'EPSV/MLSD'}', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final commands = <String>[];
      server.listen((control) async {
        control.write('220-Welcome\r\n220 Ready\r\n');
        Future<Socket>? pending;
        await for (final command in utf8.decoder.bind(control).transform(const LineSplitter())) {
          commands.add(command);
          switch (command.split(' ').first) {
            case 'USER':
              control.write('331 password\r\n');
            case 'PASS':
              control.write('230 logged in\r\n');
            case 'TYPE':
              control.write('200 OK\r\n');
            case 'CWD':
              control.write('250 OK\r\n');
            case 'REST':
              control.write('350 accepted\r\n');
            case 'EPSV' when legacy:
              control.write('500 unsupported\r\n');
            case 'EPSV':
            case 'PASV':
              final data = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
              final port = data.port;
              pending = data.first.whenComplete(data.close);
              control.write(
                legacy ? '227 passive (127,0,0,1,${port ~/ 256},${port % 256})\r\n' : '229 (|||$port|)\r\n',
              );
            case 'MLSD' when legacy:
              (await pending!).destroy();
              control.write('500 unsupported\r\n');
            default:
              control.write('150 data\r\n');
              final out = await pending!;
              out.write(switch (command) {
                'MLSD' => 'type=cdir; .\r\ntype=dir; Films\r\ntype=file;size=5; My film.mp4\r\n',
                'LIST' =>
                  'drwx------ 1 me staff 4096 Jun 1 2022 Films\r\n-rwx------ 1 me staff 5 Jun 1 12:30 My film.mp4\r\n',
                _ => 'cde',
              });
              await out.close();
              out.destroy();
              control.write('226 done\r\n');
          }
        }
        control.destroy();
      });
      final session = FtpSource(
        FileSource(id: 'id', kind: FileSourceKind.ftp, name: 'Test', address: 'ftp://127.0.0.1:${server.port}/root'),
      );
      final files = await session.list([]);
      expect(files.first.folder, isTrue);
      expect(files.last.size, 5);
      expect(files.last.name, 'My film.mp4');
      expect(await utf8.decoder.bind(session.read(['Films', 'My film.mp4'], 2, 4)).join(), 'cd');
      expect(
        commands,
        containsAllInOrder(['USER anonymous', 'CWD /root', 'MLSD', 'CWD /root/Films', 'REST 2', 'RETR My film.mp4']),
      );
      expect(() => session.read(['abc\r\ncommand'], 0, 1), throwsFormatException);
      await session.close();
    });
  }
}
