import 'dart:convert';

import '../profiles/profile.dart';
import '../services/base_shared_preferences_service.dart';
import '../services/credential_vault.dart';
import '../services/sensitive_prefs.dart';

enum FileSourceKind {
  smb,
  ftp,
  nfs,
  webdav,
  folder,
  file;

  bool get isLocal => this == folder || this == file;
}

/// Addresses have no embedded credentials. Only directory entries returned by
/// the selected source can be appended to its root.
class FileSource {
  final String id;
  final FileSourceKind kind;
  final String name;
  final String address;
  final String username;
  final String password;
  final String? bookmark;

  const FileSource({
    required this.id,
    required this.kind,
    required this.name,
    required this.address,
    this.username = '',
    this.password = '',
    this.bookmark,
  });

  Uri get endpoint => parseAddress(kind, address);

  static Uri parseAddress(FileSourceKind kind, String text) {
    final raw = text.trim();
    final schemes = switch (kind) {
      FileSourceKind.webdav => ['https', 'http'],
      FileSourceKind.folder || FileSourceKind.file => throw ArgumentError('Local source'),
      _ => [kind.name],
    };
    if (raw.isEmpty || raw.startsWith('/') || raw.contains(RegExp(r'[\r\n\\]'))) {
      throw const FormatException();
    }
    final url = Uri.parse(raw.contains('://') ? raw : '${schemes.first}://$raw');
    if (!schemes.contains(url.scheme) ||
        url.host.isEmpty ||
        url.host.contains(RegExp(r'\s|%20')) ||
        url.userInfo.isNotEmpty ||
        url.hasQuery ||
        url.hasFragment ||
        (url.hasPort && (url.port <= 0 || url.port > 65535)) ||
        url.pathSegments.any((s) => s.isNotEmpty && !validChildName(s)) ||
        ((kind == FileSourceKind.smb || kind == FileSourceKind.nfs) &&
            url.pathSegments.where((s) => s.isNotEmpty).isEmpty)) {
      throw const FormatException();
    }
    return url;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.name,
    'name': name,
    'address': address,
    'username': username,
    'password': password,
    'bookmark': bookmark,
  };

  factory FileSource.fromJson(Map<String, dynamic> data) => FileSource(
    id: data['id'] as String,
    kind: FileSourceKind.values.byName(data['kind'] as String),
    name: data['name'] as String,
    address: data['address'] as String,
    username: data['username'] as String,
    password: data['password'] as String,
    bookmark: data['bookmark'] as String?,
  );
}

/// The whole list is vault-protected, including file paths and iOS bookmarks.
/// An unreadable list must not be overwritten as if it were empty.
class FileSourceStore {
  final String key;
  FileSourceStore(String profileId) : key = profileScopedPrefsKey(profileId, fileSourcesBaseKey);

  Future<List<FileSource>> load() async {
    final prefs = await BaseSharedPreferencesService.sharedCache();
    final value = prefs.getString(key);
    if (value == null) return [];
    final clear = await CredentialVault.reveal(value);
    if (clear == null) throw const FormatException();
    return (jsonDecode(clear) as List).cast<Map<String, dynamic>>().map(FileSource.fromJson).toList();
  }

  Future<void> save(List<FileSource> sources) async {
    final prefs = await BaseSharedPreferencesService.sharedCache();
    if (sources.isEmpty) return prefs.remove(key);
    await prefs.setString(key, await CredentialVault.protect(jsonEncode(sources)));
  }
}

bool validChildName(String value) =>
    value.isNotEmpty && value != '.' && value != '..' && !value.contains(RegExp(r'[/\\\x00\r\n]'));

class FileEntry {
  final String name;
  final bool folder;
  final int? size;
  const FileEntry(this.name, {this.folder = false, this.size});

  static const videoExtensions = <String>{
    'mp4',
    'mkv',
    'm4v',
    'webm',
    'avi',
    'mov',
    'mpg',
    'mpeg',
    'ogm',
    'ogv',
    'ts',
    'mts',
    'm2ts',
    'vob',
    'wmv',
    'flv',
    '3gp',
    'asf',
    'divx',
    'rmvb',
    'mxf',
  };
  static const audioExtensions = <String>{'mp3', 'aac', 'm4a', 'flac', 'wav', 'ogg', 'opus', 'aiff', 'alac', 'm4b'};
  static const extensions = {...videoExtensions, ...audioExtensions};

  String get extension {
    final dot = name.lastIndexOf('.');
    return folder || dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  bool get playable => extensions.contains(extension);
  bool get isAudio => audioExtensions.contains(extension);
}

abstract class FileSourceSession {
  Future<List<FileEntry>> list(List<String> directory);

  /// [end] is exclusive. Sessions can serve concurrent range requests when
  /// the player seeks before its previous read has finished.
  Stream<List<int>> read(List<String> path, int start, int? end);

  /// A thumbnail seeks after reading the header. Sources with large playback
  /// buffers can use smaller reads without affecting the player.
  Stream<List<int>> readPreview(List<String> path, int start, int end) => read(path, start, end);

  Future<void> close();
}

Stream<List<int>> limitedBytes(Stream<List<int>> stream, int? count) async* {
  await for (final chunk in stream) {
    if (count != null && chunk.length >= count) {
      yield chunk.length == count ? chunk : chunk.sublist(0, count);
      return;
    }
    yield chunk;
    if (count != null) count -= chunk.length;
  }
}
