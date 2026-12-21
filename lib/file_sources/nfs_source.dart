import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'file_source.dart';

// NFSv3 over TCP (RFC 1813). Use the anonymous uid/gid, never root.
// No OS mount, privileged source port or write operations are needed.
class NfsSource extends FileSourceSession {
  final Uri _server;
  final Uint8List _root;
  NfsSource._(this._server, this._root);

  static Future<NfsSource> connect(FileSource source, {int portmapperPort = 111}) async {
    final url = source.endpoint;
    final mapper = await _Rpc.connect(url.host, portmapperPort);
    final int mountPort;
    try {
      final result = await mapper.call(100000, 2, 3, _Xdr()..words([100005, 3, 6, 0]));
      mountPort = result.uint();
      if (mountPort <= 0 || mountPort > 65535) throw const SocketException('MOUNT unavailable');
    } finally {
      mapper.close();
    }
    final mount = await _Rpc.connect(url.host, mountPort);
    try {
      final export = '/${url.pathSegments.where((s) => s.isNotEmpty).join('/')}';
      final reply = await mount.call(100005, 3, 1, _Xdr()..opaque(utf8.encode(export)));
      reply.checkStatus();
      return NfsSource._(url, reply.opaque());
    } finally {
      mount.close();
    }
  }

  Future<_Rpc> _connect() => _Rpc.connect(_server.host, _server.hasPort ? _server.port : 2049);

  Future<(Uint8List, FileEntry?)> _lookup(_Rpc client, Uint8List dir, String name) async {
    if (!validChildName(name)) throw const FormatException();
    final reply = await client.nfs(
      3,
      _Xdr()
        ..opaque(dir)
        ..opaque(utf8.encode(name)),
    );
    final handle = reply.opaque();
    return (handle, reply.attributes(name));
  }

  Future<Uint8List> _resolve(_Rpc client, List<String> path) async {
    var handle = _root;
    for (final part in path) {
      handle = (await _lookup(client, handle, part)).$1;
    }
    return handle;
  }

  @override
  Future<List<FileEntry>> list(List<String> directory) async {
    final client = await _connect();
    try {
      final handle = await _resolve(client, directory);
      final entries = <FileEntry>[];
      var cookie = 0, verifier = 0;
      do {
        final last = cookie;
        final reply = await client.nfs(
          17,
          _Xdr()
            ..opaque(handle)
            ..uint64(cookie)
            ..uint64(verifier)
            ..words([16384, 65536]),
        );
        reply.attributes('');
        verifier = reply.uint64();
        while (reply.uint() != 0) {
          reply.uint64(); // file id
          final name = utf8.decode(reply.opaque(), allowMalformed: true);
          cookie = reply.uint64();
          final hasAttrs = reply.peek() != 0;
          var entry = reply.attributes(name);
          if (reply.uint() != 0) reply.opaque(); // optional handle
          if (!validChildName(name)) continue;
          if (!hasAttrs) entry = (await _lookup(client, handle, name)).$2;
          if (entry != null) entries.add(entry);
        }
        if (reply.uint() != 0) return entries;
        if (last == cookie) throw const FormatException();
      } while (true);
    } finally {
      client.close();
    }
  }

  @override
  Stream<List<int>> read(List<String> path, int start, int? end) async* {
    final client = await _connect();
    try {
      final handle = await _resolve(client, path);
      var offset = start;
      while (end == null || offset < end) {
        final count = end == null ? 65536 : (end - offset).clamp(0, 65536);
        final reply = await client.nfs(
          6,
          _Xdr()
            ..opaque(handle)
            ..uint64(offset)
            ..words([count]),
        );
        reply.attributes('');
        final length = reply.uint();
        final eof = reply.uint() != 0;
        final bytes = reply.opaque();
        if (length != bytes.length || length > count || (length == 0 && !eof)) throw const FormatException();
        if (length > 0) yield bytes;
        if (eof) return;
        offset += length;
      }
    } finally {
      client.close();
    }
  }

  @override
  Future<void> close() async {}
}

/// ONC RPC record marking (RFC 5531). A TCP chunk may contain part of a
/// fragment, or several. Limit total response size before allocating buffers.
class _Rpc {
  final Socket socket;
  late final _input = StreamIterator<Uint8List>(socket.timeout(const Duration(seconds: 15)));
  var _pending = Uint8List(0);
  int _id = 0;
  _Rpc(this.socket) {
    socket.setOption(SocketOption.tcpNoDelay, true);
  }
  static Future<_Rpc> connect(String host, int port) async =>
      _Rpc(await Socket.connect(host, port, timeout: const Duration(seconds: 12)));

  Future<Uint8List> _take(int length) async {
    final bytes = Uint8List(length);
    var written = 0;
    while (written < length) {
      if (_pending.isEmpty) {
        if (!await _input.moveNext()) throw const SocketException('Incomplete RPC reply');
        _pending = _input.current;
      }
      final n = (length - written).clamp(0, _pending.length);
      bytes.setRange(written, written + n, _pending);
      written += n;
      _pending = Uint8List.sublistView(_pending, n);
    }
    return bytes;
  }

  Future<_Reply> nfs(int proc, _Xdr args) async {
    final reply = await call(100003, 3, proc, args);
    reply.checkStatus();
    return reply;
  }

  Future<_Reply> call(int program, int version, int proc, _Xdr args) async {
    final auth = _Xdr()
      ..words([0])
      ..opaque(utf8.encode('plezy'))
      ..words([65534, 65534, 0]);
    final body = _Xdr()
      ..words([++_id, 0, 2, program, version, proc, 1])
      ..opaque(auth.bytes.takeBytes())
      ..words([0, 0]);
    body.bytes.add(args.bytes.takeBytes());
    final record = _Xdr()..words([0x80000000 | body.bytes.length]);
    record.bytes.add(body.bytes.takeBytes());
    socket.add(record.bytes.takeBytes());
    final data = BytesBuilder(copy: false);
    for (var i = 0; ; i++) {
      final header = ByteData.sublistView(await _take(4)).getUint32(0);
      final length = header & 0x7fffffff;
      if (i >= 1024 || length + data.length > 8 * 1024 * 1024) throw const FormatException();
      data.add(await _take(length));
      if (header & 0x80000000 != 0) break;
    }
    final reply = _Reply(data.takeBytes());
    if (reply.uint() != _id || reply.uint() != 1 || reply.uint() != 0) throw const FormatException();
    reply.uint();
    reply.opaque();
    reply.checkStatus();
    return reply;
  }

  void close() {
    socket.destroy();
    unawaited(_input.cancel());
  }
}

class _Xdr {
  final bytes = BytesBuilder(copy: false);
  void words(List<int> values) {
    final data = ByteData(values.length * 4);
    for (var i = 0; i < values.length; i++) {
      data.setUint32(i * 4, values[i]);
    }
    bytes.add(data.buffer.asUint8List());
  }

  void uint64(int value) => bytes.add((ByteData(8)..setUint64(0, value)).buffer.asUint8List());
  void opaque(List<int> value) {
    words([value.length]);
    bytes.add(value);
    bytes.add(Uint8List(-value.length & 3));
  }
}

class _Reply {
  final ByteData data;
  int offset = 0;
  _Reply(Uint8List bytes) : data = ByteData.sublistView(bytes);
  int peek() => data.getUint32(offset);
  int uint() {
    offset += 4;
    return data.getUint32(offset - 4);
  }

  int uint64() {
    offset += 8;
    return data.getUint64(offset - 8);
  }

  Uint8List opaque() {
    final size = uint();
    final bytes = Uint8List.sublistView(data, offset, offset + size);
    offset += (size + 3) & ~3;
    return bytes;
  }

  void checkStatus() {
    if (uint() != 0) throw const SocketException('NFS request failed');
  }

  FileEntry? attributes(String name) {
    if (uint() == 0) return null;
    final type = peek();
    final size = data.getUint64(offset + 20);
    offset += 84;
    if (type != 1 && type != 2) return null;
    return FileEntry(name, folder: type == 2, size: size);
  }
}
