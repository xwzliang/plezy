import 'dart:convert';
import 'dart:io';

import 'package:xml/xml.dart';

import 'file_source.dart';

class WebDavSource extends FileSourceSession {
  final FileSource source;
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..autoUncompress = false;
  WebDavSource(this.source);

  Uri _url(List<String> path, {bool directory = false}) {
    if (!path.every(validChildName)) throw const FormatException();
    final root = source.endpoint;
    return root.replace(pathSegments: [...root.pathSegments.where((s) => s.isNotEmpty), ...path, if (directory) '']);
  }

  Future<HttpClientRequest> _request(String method, Uri url) async {
    final request = await _client.openUrl(method, url);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (source.username.isNotEmpty) {
      final token = base64Encode(utf8.encode('${source.username}:${source.password}'));
      request.headers.set(HttpHeaders.authorizationHeader, 'Basic $token');
    }
    return request;
  }

  @override
  Future<List<FileEntry>> list(List<String> directory) async {
    final url = _url(directory, directory: true);
    final request = await _request('PROPFIND', url);
    request.headers.set('Depth', '1');
    request.headers.contentType = ContentType('application', 'xml', charset: 'utf-8');
    request.write('<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontentlength/></d:prop></d:propfind>');
    final response = await request.close().timeout(const Duration(seconds: 15));
    if (response.statusCode != 207) {
      (await response.detachSocket()).destroy();
      throw const HttpException('PROPFIND failed');
    }
    final xml = await utf8.decoder.bind(response.timeout(const Duration(seconds: 15))).join();
    return parseListing(url, xml);
  }

  static List<FileEntry> parseListing(Uri root, String xml) {
    final doc = XmlDocument.parse(xml);
    final entries = <String, FileEntry>{};
    final parent = root.pathSegments.where((s) => s.isNotEmpty).toList();
    for (final row in doc.findAllElements('response', namespaceUri: 'DAV:')) {
      final href = row.getElement('href', namespaceUri: 'DAV:')?.innerText;
      if (href == null) continue;
      final child = root.resolve(href);
      final parts = child.pathSegments.where((s) => s.isNotEmpty).toList();
      if (child.origin != root.origin ||
          parts.length != parent.length + 1 ||
          parts.take(parent.length).join('/') != parent.join('/') ||
          !validChildName(parts.last)) {
        continue;
      }
      final props = row
          .findElements('propstat', namespaceUri: 'DAV:')
          .where((node) => node.getElement('status', namespaceUri: 'DAV:')?.innerText.contains(' 200 ') ?? true);
      final folder = props.any((p) => p.findAllElements('collection', namespaceUri: 'DAV:').isNotEmpty);
      final size = props
          .expand((p) => p.findAllElements('getcontentlength', namespaceUri: 'DAV:'))
          .firstOrNull
          ?.innerText;
      entries[parts.last] = FileEntry(parts.last, folder: folder, size: int.tryParse(size ?? ''));
    }
    return entries.values.toList();
  }

  @override
  Stream<List<int>> read(List<String> path, int start, int? end) async* {
    final request = await _request('GET', _url(path));
    if (start > 0 || end != null) {
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-${end == null ? '' : end - 1}');
    }
    final response = await request.close().timeout(const Duration(seconds: 15));
    final partial =
        response.statusCode == 206 &&
        (response.headers.value(HttpHeaders.contentRangeHeader)?.startsWith('bytes $start-') ?? false);
    if (!partial && (response.statusCode != 200 || start != 0)) {
      final socket = await response.detachSocket();
      socket.destroy();
      throw const HttpException('GET failed');
    }
    yield* limitedBytes(response.timeout(const Duration(seconds: 30)), end == null ? null : end - start);
  }

  @override
  Future<void> close() async => _client.close(force: true);
}
