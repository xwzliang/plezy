import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Use the same bundled codecs as playback, but never touch the active
/// player's playlist, audio session, window or playback history.
Future<Uint8List?> decodeVideoFrame(String location, String extension) =>
    Isolate.run(() => extractVideoFrame(_mpv(), location, extension));

DynamicLibrary _mpv() {
  if (Platform.isWindows) return DynamicLibrary.open('libmpv-2.dll');
  if (Platform.isLinux) return DynamicLibrary.open('libmpv.so.2');
  if (Platform.isAndroid) return DynamicLibrary.open('libmpv.so');
  // Apple builds statically link libmpv into the runner.
  return DynamicLibrary.process();
}

// Force a media demuxer rather than allowing a disguised playlist or script
// to cause automatic requests for other files while browsing a directory.
String? _container(String extension) => switch (extension) {
  'mp4' || 'mov' || 'm4v' || '3gp' => 'mov',
  'mkv' || 'webm' => 'matroska',
  'avi' || 'divx' => 'avi',
  'ts' || 'mts' || 'm2ts' => 'mpegts',
  'mpeg' || 'mpg' || 'vob' => 'mpeg',
  'ogm' || 'ogv' => 'ogg',
  'wmv' || 'asf' => 'asf',
  'flv' => 'flv',
  'rmvb' => 'rm',
  'mxf' => 'mxf',
  _ => null,
};

typedef _Handle = Pointer<Void>;
typedef _String = Pointer<Utf8>;

/// Synchronous libmpv client API. Only call this on a worker isolate.
Uint8List? extractVideoFrame(DynamicLibrary lib, String location, String extension) {
  final format = _container(extension);
  if (format == null) return null;
  final create = lib.lookupFunction<_Handle Function(), _Handle Function()>('mpv_create');
  final option = lib.lookupFunction<Int32 Function(_Handle, _String, _String), int Function(_Handle, _String, _String)>(
    'mpv_set_option_string',
  );
  final initialize = lib.lookupFunction<Int32 Function(_Handle), int Function(_Handle)>('mpv_initialize');
  final command = lib
      .lookupFunction<Int32 Function(_Handle, Pointer<_String>), int Function(_Handle, Pointer<_String>)>(
        'mpv_command',
      );
  // Only the first field of mpv_event (event_id) is used.
  final wait = lib.lookupFunction<Pointer<Int32> Function(_Handle, Double), Pointer<Int32> Function(_Handle, double)>(
    'mpv_wait_event',
  );
  final destroy = lib.lookupFunction<Void Function(_Handle), void Function(_Handle)>('mpv_terminate_destroy');

  final output = Directory.systemTemp.createTempSync('plezy-frame-');
  try {
    return using((arena) {
      final handle = create();
      if (handle == nullptr) return null;
      _String utf8(String value) => value.toNativeUtf8(allocator: arena);
      try {
        final options = {
          'config': 'no',
          'load-scripts': 'no',
          'access-references': 'no',
          'sub-auto': 'no',
          'audio-file-auto': 'no',
          'audio': 'no',
          'sub': 'no',
          'hwdec': 'no',
          'vd-lavc-threads': '1',
          'network-timeout': '4',
          'cache': 'no',
          'demuxer-readahead-secs': '0',
          'demuxer-lavf-probesize': '524288',
          'demuxer-lavf-analyzeduration': '1',
          'demuxer': 'lavf',
          'demuxer-lavf-format': format,
          'vo': 'image',
          'vo-image-outdir': output.path,
          'vo-image-format': 'jpg',
          'vo-image-jpeg-quality': '82',
          'vf': 'scale=384:216:force_original_aspect_ratio=decrease',
          'frames': '1',
          'start': '10%',
          'hr-seek': 'no',
        };
        for (final entry in options.entries) {
          if (option(handle, utf8(entry.key), utf8(entry.value)) < 0) return null;
        }
        if (initialize(handle) < 0) return null;
        final args = arena<_String>(3);
        args[0] = utf8('loadfile');
        args[1] = utf8(location);
        args[2] = nullptr;
        if (command(handle, args) < 0) return null;
        final timer = Stopwatch()..start();
        while (timer.elapsed < const Duration(seconds: 8)) {
          final event = wait(handle, .2).value;
          if (event == 7 || event == 1) break; // END_FILE or SHUTDOWN
        }
      } finally {
        destroy(handle);
      }
      final frame = output.listSync().whereType<File>().firstOrNull;
      return frame?.readAsBytesSync();
    });
  } finally {
    output.deleteSync(recursive: true);
  }
}
