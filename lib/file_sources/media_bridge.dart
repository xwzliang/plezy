import 'dart:async';
import 'dart:io';

import 'package:uuid/uuid.dart';

import 'file_source.dart';

/// Give the native player access to exactly one file, without putting
/// share credentials in a player URL, native logs or playback history.
class MediaBridge {
  final HttpServer _server;
  final FileSourceSession _session;
  final List<String> _path;
  final int? _size;
  int? _previewBytesLeft;
  final String _token = const Uuid().v4();

  MediaBridge._(this._server, this._session, this._path, this._size, this._previewBytesLeft) {
    _server.listen((request) => unawaited(_serve(request)));
  }

  static Future<MediaBridge> open(
    FileSourceSession session,
    List<String> directory,
    FileEntry entry, {
    int? previewByteLimit,
  }) async {
    if (!entry.playable || !validChildName(entry.name) || !directory.every(validChildName)) {
      throw const FormatException();
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return MediaBridge._(server, session, [...directory, entry.name], entry.size, previewByteLimit);
  }

  Uri get uri => Uri.http('127.0.0.1:${_server.port}', '/$_token.${_path.last.split('.').last}');

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    try {
      if (request.uri.path != uri.path || !['GET', 'HEAD'].contains(request.method)) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      if (_previewBytesLeft == 0) {
        response.statusCode = HttpStatus.forbidden;
        return;
      }
      final length = _size;
      final range = request.headers.value(HttpHeaders.rangeHeader);
      var start = 0;
      int? end = length;
      if (length != null) {
        response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        if (range != null) {
          final bounds = _range(range, length);
          if (bounds == null) {
            response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
            response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$length');
            return;
          }
          start = bounds.$1;
          end = bounds.$2;
          response.statusCode = HttpStatus.partialContent;
          response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-${end - 1}/$length');
        }
        response.contentLength = end! - start;
      }
      response.headers.contentType = ContentType.binary;
      if (request.method == 'GET' && end != 0) {
        await response.addStream(_previewBytesLeft == null ? _session.read(_path, start, end) : _preview(start, end));
      }
    } catch (_) {
      // A seek cancels a previous request. Do not expose transport errors.
      try {
        response.statusCode = HttpStatus.badGateway;
        response.contentLength = 0;
      } catch (_) {}
    } finally {
      try {
        await response.close();
      } catch (_) {}
    }
  }

  // Charge bytes as they arrive, not the requested size. Video probes
  // commonly request the entire file then disconnect and seek to its index.
  Stream<List<int>> _preview(int start, int? end) async* {
    final limit = start + _previewBytesLeft!;
    await for (final chunk in _session.readPreview(_path, start, end == null || limit < end ? limit : end)) {
      final remaining = _previewBytesLeft!;
      if (remaining == 0) break;
      final count = chunk.length.clamp(0, remaining);
      _previewBytesLeft = remaining - count;
      yield count == chunk.length ? chunk : chunk.sublist(0, count);
      if (_previewBytesLeft == 0) break;
    }
  }

  static (int, int)? _range(String header, int size) {
    final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(header);
    if (match == null || size <= 0) return null;
    final a = int.tryParse(match[1]!);
    final b = int.tryParse(match[2]!);
    if (match[1]!.isEmpty) {
      if (b == null || b == 0) return null;
      return ((size - b).clamp(0, size), size);
    }
    if (a == null || a >= size || (match[2]!.isNotEmpty && (b == null || b < a))) return null;
    return (a, b == null || b >= size ? size : b + 1);
  }

  Future<void> close() async {
    await _server.close(force: true);
  }
}
