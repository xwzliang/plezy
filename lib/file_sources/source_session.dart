import 'dart:io';

import 'package:dart_smb2/dart_smb2.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:saf_util/saf_util.dart';
import 'package:uuid/uuid.dart';

import '../services/file_picker_service.dart';
import '../services/saf_storage_service.dart';
import 'file_source.dart';
import 'ftp_source.dart';
import 'nfs_source.dart';
import 'webdav_source.dart';

Future<FileSourceSession> openFileSource(FileSource source) async => switch (source.kind) {
  FileSourceKind.smb => await _SmbSource.connect(source),
  FileSourceKind.ftp => FtpSource(source),
  FileSourceKind.nfs => await NfsSource.connect(source),
  FileSourceKind.webdav => WebDavSource(source),
  FileSourceKind.folder || FileSourceKind.file => await LocalSource.open(source),
};

class _SmbSource extends FileSourceSession {
  final Smb2Pool _pool;
  final List<String> _root;
  _SmbSource(this._pool, this._root);

  static Future<_SmbSource> connect(FileSource source) async {
    final url = source.endpoint;
    final segments = url.pathSegments.where((part) => part.isNotEmpty).toList();
    final user = source.username.split(r'\');
    final pool = await Smb2Pool.connect(
      host: url.authority,
      share: segments.first,
      user: user.last.isEmpty ? null : user.last,
      domain: user.length == 2 ? user.first : null,
      password: user.last.isEmpty ? null : source.password,
      workers: 1,
      connectTimeout: const Duration(seconds: 12),
    );
    return _SmbSource(pool, segments.skip(1).toList());
  }

  String _path(List<String> path) {
    if (!path.every(validChildName)) throw const FormatException();
    return [..._root, ...path].join('/');
  }

  @override
  Future<List<FileEntry>> list(List<String> directory) async => [
    for (final entry in await _pool.listDirectory(_path(directory)))
      if (validChildName(entry.name) && (entry.isDirectory || entry.isFile))
        FileEntry(entry.name, folder: entry.isDirectory, size: entry.size),
  ];

  @override
  Stream<List<int>> read(List<String> path, int start, int? end) =>
      _pool.streamFile(_path(path), start: start, end: end);

  @override
  Stream<List<int>> readPreview(List<String> path, int start, int end) =>
      _pool.streamFile(_path(path), start: start, end: end, chunkSize: 128 * 1024);

  @override
  Future<void> close() => _pool.disconnect();
}

class LocalSource extends FileSourceSession {
  static const _channel = MethodChannel('com.plezy/file_sources');
  final String _root;
  final String? _token;
  final bool _single;
  final String _name;
  bool get _saf => _root.startsWith('content://');
  LocalSource._(this._root, this._token, this._single, this._name);

  static Future<FileSource?> pick(FileSourceKind kind) async {
    final folder = kind == FileSourceKind.folder;
    String? address, bookmark, name;
    if (Platform.isIOS) {
      final picked = await _channel.invokeMapMethod<String, String>('pick', folder);
      address = picked?['address'];
      bookmark = picked?['bookmark'];
    } else if (Platform.isAndroid) {
      final util = SafUtil();
      final picked = folder
          ? await util.pickDirectory(writePermission: false, persistablePermission: true)
          : await util.pickFile(
              persistablePermission: true,
              mimeTypes: ['video/*', 'audio/*', 'application/octet-stream'],
            );
      address = picked?.uri;
      name = picked?.name;
      bookmark = name; // Preserve the display name even for opaque content URIs.
    } else {
      final picker = FilePickerService.instance;
      address = folder ? await picker.getDirectoryPath() : (await picker.pickFiles())?.files.single.path;
    }
    if (address == null) return null;
    name ??= p.basename(address);
    if (!folder && !FileEntry(name).playable) throw const FormatException();
    return FileSource(id: const Uuid().v4(), kind: kind, name: name, address: address, bookmark: bookmark);
  }

  static Future<LocalSource> open(FileSource source) async {
    String? token;
    var path = source.address;
    if (Platform.isIOS) {
      token = const Uuid().v4();
      path = (await _channel.invokeMethod<String>('open', {'token': token, 'bookmark': source.bookmark}))!;
    }
    return LocalSource._(
      path,
      token,
      source.kind == FileSourceKind.file,
      Platform.isAndroid ? source.bookmark! : p.basename(path),
    );
  }

  Future<String> location(List<String> path) async {
    if (!path.every(validChildName)) throw const FormatException();
    if (_single) {
      if (path.length != 1 || path.single != _name) throw const FormatException();
      return _root;
    }
    if (path.isEmpty) return _root;
    if (_saf) {
      final item = await SafStorageService.ops.getChild(_root, path);
      if (item == null) throw const FileSystemException();
      return item.uri;
    }
    return p.joinAll([_root, ...path]);
  }

  @override
  Future<List<FileEntry>> list(List<String> directory) async {
    if (_single) {
      if (!_saf && !await File(_root).exists()) throw const FileSystemException();
      return [FileEntry(_name)];
    }
    final path = await location(directory);
    if (_saf) {
      final children = await SafStorageService.ops.list(path);
      if (children == null) throw const FileSystemException();
      return [
        for (final entry in children)
          if (validChildName(entry.name)) FileEntry(entry.name, folder: entry.isDir, size: entry.length),
      ];
    }
    final files = <FileEntry>[];
    await for (final entry in Directory(path).list(followLinks: false)) {
      final name = p.basename(entry.path);
      if (entry is Link || !validChildName(name) || name.startsWith('.')) continue;
      files.add(FileEntry(name, folder: entry is Directory));
    }
    return files;
  }

  @override
  Stream<List<int>> read(List<String> path, int start, int? end) async* {
    yield* File(await location(path)).openRead(start, end);
  }

  @override
  Future<void> close() async {
    if (_token != null) await _channel.invokeMethod<void>('close', _token);
  }
}
