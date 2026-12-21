import 'dart:collection';

import 'package:flutter/services.dart';

import 'file_source.dart';
import 'media_bridge.dart';
import 'source_session.dart';
import 'video_frame.dart';

typedef FolderFrameLoader = Future<Uint8List?> Function(FileSourceSession, List<String>, FileEntry);

typedef FrameDecoder = Future<Uint8List?> Function(String location, String extension);

/// One queue per directory or Files tab. The key is the actual directory
/// entry, never just a basename shared between profiles or folders.
class VideoThumbnails<T extends Object> {
  final Future<Uint8List?> Function(T) _load;
  final _frames = LinkedHashMap<T, Uint8List?>.identity();
  Future<void> _tail = Future.value();

  VideoThumbnails(this._load);

  Uint8List? cached(T file) {
    if (!_frames.containsKey(file)) return null;
    final frame = _frames.remove(file);
    _frames[file] = frame;
    return frame;
  }

  /// Serialize probes so opening a big share doesn't flood a single SMB
  /// worker or allocate a decoder per tile. Ignore stale queued requests.
  Future<Uint8List?> request(T file, bool Function() needed) {
    final result = _tail.then<Uint8List?>((_) async {
      if (!needed()) return null;
      if (_frames.containsKey(file)) return cached(file);
      Uint8List? bytes;
      try {
        bytes = await _load(file);
      } catch (_) {
        // Broken media, unavailable codecs and lost permissions are local
        // to a tile. Keep browsing and playback available.
      }
      if (_frames.length >= 96) _frames.remove(_frames.keys.first);
      _frames[file] = bytes;
      return bytes;
    });
    _tail = result.then<void>((_) {});
    return result;
  }
}

Future<Uint8List?> folderVideoFrame(
  FileSourceSession session,
  List<String> directory,
  FileEntry entry, {
  FrameDecoder decode = decodeVideoFrame,
}) async {
  if (!FileEntry.videoExtensions.contains(entry.extension) || entry.size == 0) return null;
  if (session is LocalSource) {
    final location = await session.location([...directory, entry.name]);
    if (!location.startsWith('content://')) return decode(location, entry.extension);
    // Android SAF. Borrow the descriptor with fd:// so it can also be
    // reclaimed if the decoder fails before opening the file.
    const channel = MethodChannel('com.plezy/mpv_player');
    final fd = await channel.invokeMethod<int>('openContentFd', {'uri': location});
    if (fd == null) return null;
    try {
      return await decode('fd://$fd', entry.extension);
    } finally {
      await channel.invokeMethod<void>('closeContentFd', {'fd': fd});
    }
  }

  final bridge = await MediaBridge.open(session, directory, entry, previewByteLimit: 12 * 1024 * 1024);
  try {
    return await decode(bridge.uri.toString(), entry.extension);
  } finally {
    await bridge.close();
  }
}

/// Saved individual files can have user-assigned titles. Resolve the actual
/// filename and retain the iOS security scope until decoding is complete.
Future<Uint8List?> savedVideoFrame(FileSource source) async {
  if (source.kind != FileSourceKind.file) return null;
  final session = await LocalSource.open(source);
  try {
    final entry = (await session.list([])).single;
    return await folderVideoFrame(session, [], entry);
  } finally {
    await session.close();
  }
}
