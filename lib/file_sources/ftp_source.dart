import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'file_source.dart';

const _timeout = Duration(seconds: 15);

/// Each transfer owns its control socket so cancelling a seek cannot race the
/// next REST command. Always use the control peer for passive data connections.
class FtpSource extends FileSourceSession {
  final FileSource source;
  FtpSource(this.source);

  Stream<List<int>> _transfer(List<String> directory, String command, {int start = 0}) async* {
    if (!directory.every(validChildName)) throw const FormatException();
    final url = source.endpoint;
    final control = await Socket.connect(url.host, url.hasPort ? url.port : 21, timeout: _timeout);
    final lines = StreamIterator(
      const Utf8Decoder(allowMalformed: true).bind(control.timeout(_timeout)).transform(const LineSplitter()),
    );
    Socket? data;
    Future<String> send([String? cmd]) async {
      if (cmd != null) {
        if (cmd.contains(RegExp(r'[\r\n\x00]'))) throw const FormatException();
        control.add(utf8.encode('$cmd\r\n'));
      }
      if (!await lines.moveNext() || lines.current.length < 3) throw const FormatException();
      final code = lines.current.substring(0, 3);
      if (lines.current.startsWith('$code-')) {
        do {
          if (!await lines.moveNext()) throw const FormatException();
        } while (!lines.current.startsWith('$code '));
      }
      return code;
    }

    void check(bool valid) {
      if (!valid) throw const SocketException('FTP transfer failed');
    }

    try {
      check(await send() == '220');
      final guest = source.username.isEmpty;
      var login = await send('USER ${guest ? 'anonymous' : source.username}');
      if (login == '331') login = await send('PASS ${guest ? 'plezy@' : source.password}');
      check(login == '230');
      check(await send('TYPE I') == '200');
      final path = [...url.pathSegments.where((s) => s.isNotEmpty), ...directory];
      if (path.isNotEmpty) check(await send('CWD /${path.join('/')}') == '250');
      Future<Socket> passive() async {
        int port;
        if (await send('EPSV') == '229') {
          port = int.parse(RegExp(r'\(\|\|\|(\d+)\|\)').firstMatch(lines.current)![1]!);
        } else {
          check(await send('PASV') == '227');
          final pair = RegExp(r',(\d+),(\d+)\)').firstMatch(lines.current)!;
          port = int.parse(pair[1]!) * 256 + int.parse(pair[2]!);
        }
        check(port > 0 && port <= 65535);
        return Socket.connect(control.remoteAddress, port, timeout: _timeout);
      }

      data = await passive();
      if (start > 0) check(await send('REST $start') == '350');
      var code = await send(command);
      if (command == 'MLSD' && code.startsWith('5')) {
        data.destroy();
        data = await passive();
        code = await send('LIST');
      }
      check(code == '150' || code == '125');
      yield* data.timeout(_timeout);
      check(['226', '250'].contains(await send()));
    } finally {
      data?.destroy();
      control.destroy();
      await lines.cancel();
    }
  }

  @override
  Future<List<FileEntry>> list(List<String> directory) async {
    final entries = <FileEntry>[];
    final unix = RegExp(r'^([d-])\S+\s+\d+\s+\S+\s+\S+\s+(\d+)\s+\S+\s+\d+\s+\S+\s+(.+)$');
    final dos = RegExp(r'^\d+-\d+-\d+\s+\S+\s+(<DIR>|\d+)\s+(.+)$', caseSensitive: false);
    await for (final line in utf8.decoder.bind(_transfer(directory, 'MLSD')).transform(const LineSplitter())) {
      final match = unix.firstMatch(line);
      final windows = dos.firstMatch(line);
      if (match != null && validChildName(match[3]!)) {
        entries.add(FileEntry(match[3]!, folder: match[1] == 'd', size: int.tryParse(match[2]!)));
      } else if (windows != null && validChildName(windows[2]!)) {
        final size = int.tryParse(windows[1]!);
        entries.add(FileEntry(windows[2]!, folder: size == null, size: size));
      } else {
        final split = line.indexOf(' ');
        if (split <= 0) continue;
        final name = line.substring(split + 1);
        final facts = Uri.splitQueryString(line.substring(0, split).replaceAll(';', '&').toLowerCase());
        final type = facts['type'];
        if (validChildName(name) && (type == 'file' || type == 'dir')) {
          entries.add(FileEntry(name, folder: type == 'dir', size: int.tryParse(facts['size'] ?? '')));
        }
      }
    }
    return entries;
  }

  @override
  Stream<List<int>> read(List<String> path, int start, int? end) {
    if (!validChildName(path.last)) throw const FormatException();
    return limitedBytes(
      _transfer(path.sublist(0, path.length - 1), 'RETR ${path.last}', start: start),
      end == null ? null : end - start,
    );
  }

  @override
  Future<void> close() async {}
}
