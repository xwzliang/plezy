import 'dart:async';
import 'dart:collection';
import 'dart:io' show File, FileMode, Platform;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../mpv/mpv.dart';
import '../mpv/player/player_native.dart';
import '../utils/app_logger.dart';
import '../utils/log_redaction_manager.dart';

/// Snapshot of mpv + Apple display-layer state at a single point in time.
class SeekDiagSample {
  final String phase;
  final int wallMs;
  final double? posSec;
  final double? audioPtsSec;
  final double? avsyncSec;
  final double? totalAvsyncChangeSec;
  final int? frameDropCount;
  final int? decoderDropCount;
  final int? voDelayedCount;
  final int? mistimedCount;
  final double? estimatedFps;
  final double? cacheDurationSec;
  final bool? pausedForCache;
  final bool? seeking;
  final bool? paused;
  final double? speed;
  final double? measuredRate;
  final String? vo;
  final String? ao;
  final String? hwdec;
  final String? audioDevice;
  final Map<String, dynamic> displayLayer;

  const SeekDiagSample({
    required this.phase,
    required this.wallMs,
    this.posSec,
    this.audioPtsSec,
    this.avsyncSec,
    this.totalAvsyncChangeSec,
    this.frameDropCount,
    this.decoderDropCount,
    this.voDelayedCount,
    this.mistimedCount,
    this.estimatedFps,
    this.cacheDurationSec,
    this.pausedForCache,
    this.seeking,
    this.paused,
    this.speed,
    this.measuredRate,
    this.vo,
    this.ao,
    this.hwdec,
    this.audioDevice,
    this.displayLayer = const {},
  });

  String formatLine() {
    String fmtNum(double? v, [int digits = 3]) => v == null ? '-' : v.toStringAsFixed(digits);
    String fmtInt(int? v) => v == null ? '-' : '$v';
    String fmtBool(bool? v) => v == null ? '-' : (v ? '1' : '0');
    final avGap = (posSec != null && audioPtsSec != null) ? (posSec! - audioPtsSec!) : null;
    final layerStr = _formatLayer(displayLayer);
    return '$phase +${wallMs}ms pos=${fmtNum(posSec)} apts=${fmtNum(audioPtsSec)} avGap=${fmtNum(avGap)} '
        'rate=${measuredRate == null ? '-' : '${measuredRate!.toStringAsFixed(2)}x'} '
        'avsync=${fmtNum(avsyncSec, 4)} totAv=${fmtNum(totalAvsyncChangeSec, 4)} '
        'drops=${fmtInt(frameDropCount)}/${fmtInt(decoderDropCount)}/${fmtInt(voDelayedCount)}/${fmtInt(mistimedCount)} '
        'fps=${fmtNum(estimatedFps, 2)} cache=${fmtNum(cacheDurationSec, 1)}s '
        'buf=${fmtBool(pausedForCache)} seek=${fmtBool(seeking)} pause=${fmtBool(paused)} '
        'spd=${fmtNum(speed, 2)}$layerStr';
  }

  static String _formatLayer(Map<String, dynamic> layer) {
    if (layer.isEmpty || layer['present'] != true) return '';
    final status = layer['status'] ?? '-';
    final reqFlush = layer['requiresFlush'] == true ? '1' : '0';
    final ready = layer['ready'] == true ? '1' : '0';
    final hidden = layer['layerHidden'] == true ? '1' : '0';
    final tbRate = layer['timebaseRate'];
    final tbDrift = layer['timebaseDriftMs'];
    final err = layer['error'];
    final rateStr = tbRate is num ? tbRate.toDouble().toStringAsFixed(3) : '-';
    final driftStr = tbDrift is num ? '${tbDrift.toDouble().toStringAsFixed(1)}ms' : '-';
    final errStr = err is String && err.isNotEmpty ? ' err=$err' : '';
    return ' layer[st=$status flush=$reqFlush rdy=$ready hid=$hidden tbRate=$rateStr tbDrift=$driftStr$errStr]';
  }
}

/// Captures comprehensive pre- and post-seek telemetry (mpv clocks, drops,
/// demuxer cache, CoreAudio/AVFoundation logs, and Apple
/// `AVSampleBufferDisplayLayer` + `CMTimebase` health) on every seek.
///
/// Designed for zero overhead during normal playback: property reads and
/// native layer snapshots run only around an actual seek, and logs are written
/// both to [appLogger] and (on macOS) to a capped rolling file at
/// `~/Library/Logs/Plezy/seek-diagnostics.log`.
class SeekDiagnosticsLogger {
  static const List<int> _sampleOffsetsMs = [250, 650, 1100, 1700, 2500, 3500];
  static const int _maxRecentLogs = 40;
  static const int _maxFileBytes = 2 * 1024 * 1024;
  static const int _keepTailBytes = 1 * 1024 * 1024;

  static const Set<String> _capturedPrefixes = {
    'vo/avfoundation',
    'ao/coreaudio',
    'ao/avfoundation',
    'cplayer',
    'vd',
    'ad',
    'lavf',
    'mkv',
    'seek-diag',
  };

  final Stopwatch _sessionSw = Stopwatch()..start();
  final ListQueue<String> _recentLogs = ListQueue<String>();
  final String? logFilePathOverride;
  final bool _enableFileLogging;

  String _itemSummary = 'unknown';
  int _seekCounter = 0;
  _ActiveSeekTrace? _activeTrace;
  Future<void> _fileWriteTail = Future<void>.value();
  bool _disposed = false;

  SeekDiagnosticsLogger({this.logFilePathOverride, bool? enableFileLogging})
    : _enableFileLogging = enableFileLogging ?? Platform.isMacOS;

  /// Resolved path of the rolling macOS seek diagnostic log file, or null when
  /// file logging is disabled or `$HOME` is unavailable.
  String? get logFilePath {
    if (!_enableFileLogging) return null;
    if (logFilePathOverride != null) return logFilePathOverride;
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) return null;
    return '$home/Library/Logs/Plezy/seek-diagnostics.log';
  }

  void setSessionContext({
    required String title,
    String? container,
    String? videoCodec,
    String? audioCodec,
    String? resolution,
  }) {
    final parts = <String>[
      title,
      if (container != null && container.isNotEmpty) 'ctr=$container',
      if (videoCodec != null && videoCodec.isNotEmpty) 'v=$videoCodec',
      if (audioCodec != null && audioCodec.isNotEmpty) 'a=$audioCodec',
      if (resolution != null && resolution.isNotEmpty) 'res=$resolution',
    ];
    _itemSummary = parts.join(' ');
  }

  void recordPlayerLog(PlayerLog log) {
    if (_disposed) return;
    final isSevere =
        log.level == PlayerLogLevel.fatal || log.level == PlayerLogLevel.error || log.level == PlayerLogLevel.warn;
    if (!isSevere && !_capturedPrefixes.contains(log.prefix)) return;
    final text = log.text.trim();
    if (text.isEmpty) return;
    final line = '+${_sessionSw.elapsedMilliseconds}ms [${log.level.name}][${log.prefix}] $text';
    _recentLogs.add(line);
    while (_recentLogs.length > _maxRecentLogs) {
      _recentLogs.removeFirst();
    }
    _activeTrace?.mpvLogs.add(line);
  }

  void onPlaybackRestart() {
    final trace = _activeTrace;
    if (trace == null || trace.restartMs != null) return;
    trace.restartMs = trace.sw.elapsedMilliseconds;
  }

  /// Starts tracking a seek synchronously so it never delays dispatching
  /// `player.seek()`. Captures immediate state plus an async mpv/layer
  /// snapshot, and returns a token for [onSeekDispatched].
  int beginSeek({
    required Player player,
    required Duration fromPosition,
    required Duration targetPosition,
    required Duration duration,
    required bool isFullscreen,
  }) {
    if (_disposed) return -1;

    // Finalize any still-sampling predecessor before starting the new trace.
    final previous = _activeTrace;
    if (previous != null) {
      previous.cancel();
      _flushTrace(previous, superseded: true);
    }

    final seekId = ++_seekCounter;
    final trace = _ActiveSeekTrace(
      seekId: seekId,
      sessionAgeSec: _sessionSw.elapsedMilliseconds / 1000.0,
      itemSummary: _itemSummary,
      fromPosition: fromPosition,
      targetPosition: targetPosition,
      duration: duration,
      isFullscreen: isFullscreen,
      recentLogsAtStart: _recentLogs.length <= 12
          ? _recentLogs.toList()
          : _recentLogs.toList().sublist(_recentLogs.length - 12),
    );
    _activeTrace = trace;

    // Capture a lightweight pre-seek baseline asynchronously (never delays seek).
    unawaited(() async {
      try {
        final sample = await _captureSample(
          player,
          phase: 'PRE',
          wallMs: 0,
          includeStaticInfo: true,
        );
        if (!_disposed && !trace.cancelled) {
          trace.preSample = sample;
        }
      } catch (_) {
        // Never affect playback on diagnostic errors.
      }
    }());
    return seekId;
  }

  /// Called immediately after `player.seek()` completes (or throws).
  void onSeekDispatched({
    required int seekId,
    required Player player,
    Object? error,
  }) {
    if (_disposed) return;
    final trace = _activeTrace;
    if (trace == null || trace.seekId != seekId) return;
    trace.seekCommandMs = trace.sw.elapsedMilliseconds;
    if (error != null) {
      trace.seekError = error.toString();
      _flushTrace(trace);
      if (identical(_activeTrace, trace)) _activeTrace = null;
      return;
    }
    _scheduleNextPostSeekSample(trace, player, index: 0, prevOffsetMs: 0, prevPosSec: null, prevWallMs: null);
  }

  void _scheduleNextPostSeekSample(
    _ActiveSeekTrace trace,
    Player player, {
    required int index,
    required int prevOffsetMs,
    required double? prevPosSec,
    required int? prevWallMs,
  }) {
    if (_disposed || trace.cancelled || _isPlayerDisposed(player)) return;
    if (index >= _sampleOffsetsMs.length) {
      _flushTrace(trace);
      if (identical(_activeTrace, trace)) _activeTrace = null;
      return;
    }
    final offsetMs = _sampleOffsetsMs[index];
    final waitMs = offsetMs - prevOffsetMs;
    trace.pendingTimer = Timer(Duration(milliseconds: waitMs > 0 ? waitMs : 0), () async {
      trace.pendingTimer = null;
      if (_disposed || trace.cancelled || _isPlayerDisposed(player)) return;
      final wallMs = trace.sw.elapsedMilliseconds;
      var nextPrevPos = prevPosSec;
      var nextPrevWall = prevWallMs;
      try {
        final sample = await _captureSample(
          player,
          phase: 'POST',
          wallMs: wallMs,
          prevPosSec: prevPosSec,
          prevWallMs: prevWallMs,
        );
        if (_disposed || trace.cancelled) return;
        trace.postSamples.add(sample);
        nextPrevPos = sample.posSec;
        nextPrevWall = wallMs;
      } catch (_) {
        // Ignore transient read errors and keep sampling.
      }
      _scheduleNextPostSeekSample(
        trace,
        player,
        index: index + 1,
        prevOffsetMs: offsetMs,
        prevPosSec: nextPrevPos,
        prevWallMs: nextPrevWall,
      );
    });
  }

  Future<SeekDiagSample> _captureSample(
    Player player, {
    required String phase,
    required int wallMs,
    bool includeStaticInfo = false,
    double? prevPosSec,
    int? prevWallMs,
  }) async {
    final futures = <Future<String?>>[
      _safeGetProp(player, 'time-pos'),
      _safeGetProp(player, 'audio-pts'),
      _safeGetProp(player, 'avsync'),
      _safeGetProp(player, 'total-avsync-change'),
      _safeGetProp(player, 'frame-drop-count'),
      _safeGetProp(player, 'decoder-frame-drop-count'),
      _safeGetProp(player, 'vo-delayed-frame-count'),
      _safeGetProp(player, 'mistimed-frame-count'),
      _safeGetProp(player, 'estimated-vf-fps'),
      _safeGetProp(player, 'demuxer-cache-duration'),
      _safeGetProp(player, 'paused-for-cache'),
      _safeGetProp(player, 'seeking'),
      _safeGetProp(player, 'pause'),
      _safeGetProp(player, 'speed'),
      if (includeStaticInfo) ...[
        _safeGetProp(player, 'current-vo'),
        _safeGetProp(player, 'current-ao'),
        _safeGetProp(player, 'hwdec-current'),
        _safeGetProp(player, 'audio-device'),
      ],
    ];
    final layerFuture = player is PlayerNative ? player.getDisplayLayerDiagnostics() : Future.value(const <String, dynamic>{});
    final values = await Future.wait(futures);
    final layer = await layerFuture;

    final pos = _parseDouble(values[0]);
    double? rate;
    if (pos != null && prevPosSec != null && prevWallMs != null && wallMs > prevWallMs) {
      rate = (pos - prevPosSec) / ((wallMs - prevWallMs) / 1000.0);
    }

    return SeekDiagSample(
      phase: phase,
      wallMs: wallMs,
      posSec: pos,
      audioPtsSec: _parseDouble(values[1]),
      avsyncSec: _parseDouble(values[2]),
      totalAvsyncChangeSec: _parseDouble(values[3]),
      frameDropCount: _parseInt(values[4]),
      decoderDropCount: _parseInt(values[5]),
      voDelayedCount: _parseInt(values[6]),
      mistimedCount: _parseInt(values[7]),
      estimatedFps: _parseDouble(values[8]),
      cacheDurationSec: _parseDouble(values[9]),
      pausedForCache: _parseBool(values[10]),
      seeking: _parseBool(values[11]),
      paused: _parseBool(values[12]),
      speed: _parseDouble(values[13]),
      measuredRate: rate,
      vo: includeStaticInfo ? values[14] : null,
      ao: includeStaticInfo ? values[15] : null,
      hwdec: includeStaticInfo ? values[16] : null,
      audioDevice: includeStaticInfo ? values[17] : null,
      displayLayer: layer,
    );
  }

  static bool _isPlayerDisposed(Player player) {
    try {
      return player.disposed;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> _safeGetProp(Player player, String name) async {
    try {
      return await player.getProperty(name);
    } catch (_) {
      return null;
    }
  }

  static double? _parseDouble(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final v = double.tryParse(raw);
    return (v != null && v.isFinite) ? v : null;
  }

  static int? _parseInt(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    return int.tryParse(raw) ?? double.tryParse(raw)?.round();
  }

  static bool? _parseBool(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    return switch (raw.toLowerCase()) {
      'yes' || 'true' || '1' => true,
      'no' || 'false' || '0' => false,
      _ => null,
    };
  }

  /// Pure anomaly detector for post-seek telemetry.
  @visibleForTesting
  static List<String> detectSeekAnomalies({
    required Duration targetPosition,
    required Duration duration,
    required SeekDiagSample? preSample,
    required List<SeekDiagSample> postSamples,
    required int? restartMs,
    bool superseded = false,
  }) {
    final anomalies = <String>[];
    if (postSamples.isEmpty) return anomalies;

    final anyPlaying = postSamples.any((s) => s.paused == false);
    if (!superseded && anyPlaying && restartMs == null) {
      anomalies.add('RESTART_MISSING');
    }

    // Target miss check on first non-seeking post sample (ignore near-EOF targets).
    final firstSettled = postSamples.where((s) => s.seeking != true && s.posSec != null).firstOrNull;
    if (firstSettled != null && firstSettled.posSec != null) {
      final targetSec = targetPosition.inMilliseconds / 1000.0;
      final durationSec = duration.inMilliseconds / 1000.0;
      final nearEof = durationSec > 0 && (durationSec - targetSec) < 5.0;
      if (!nearEof) {
        final expectedElapsed = firstSettled.paused == true ? 0.0 : (firstSettled.wallMs / 1000.0);
        final landingError = (firstSettled.posSec! - (targetSec + expectedElapsed)).abs();
        if (landingError > 2.5) {
          anomalies.add('TARGET_MISS(${landingError.toStringAsFixed(1)}s)');
        }
      }
    }

    var stuckFlagged = false;
    var fastFlagged = false;
    var slowFlagged = false;
    var desyncFlagged = false;
    var layerFlagged = false;

    for (var i = 0; i < postSamples.length; i++) {
      final s = postSamples[i];
      final activePlayback = s.paused == false && s.pausedForCache != true && s.seeking != true;
      final speed = s.speed ?? 1.0;

      // Visual stuck: position barely moves across >= 500ms while actively playing.
      if (!stuckFlagged && i > 0 && activePlayback) {
        final prev = postSamples[i - 1];
        if (prev.paused == false &&
            prev.pausedForCache != true &&
            prev.seeking != true &&
            prev.posSec != null &&
            s.posSec != null &&
            (s.wallMs - prev.wallMs) >= 450 &&
            (s.posSec! - prev.posSec!).abs() < 0.05) {
          stuckFlagged = true;
          anomalies.add('STUCK_VISUAL(+${s.wallMs}ms)');
        }
      }

      // Fast burst or slow stutter after initial settle.
      if (activePlayback && s.wallMs >= 650 && s.measuredRate != null && (speed - 1.0).abs() < 0.05) {
        if (!fastFlagged && s.measuredRate! > 1.50) {
          fastFlagged = true;
          anomalies.add('FAST_BURST(${s.measuredRate!.toStringAsFixed(2)}x@+${s.wallMs}ms)');
        } else if (!slowFlagged && s.measuredRate! < 0.50 && s.measuredRate! >= 0.0) {
          slowFlagged = true;
          anomalies.add('SLOW_STUTTER(${s.measuredRate!.toStringAsFixed(2)}x@+${s.wallMs}ms)');
        }
      }

      // A/V desync persisting past 1s post-seek.
      if (!desyncFlagged && activePlayback && s.wallMs >= 1000) {
        if (s.avsyncSec != null && s.avsyncSec!.abs() > 0.15) {
          desyncFlagged = true;
          anomalies.add('AV_DESYNC(avsync=${s.avsyncSec!.toStringAsFixed(3)}s@+${s.wallMs}ms)');
        }
      }

      // Native Apple AVSampleBufferDisplayLayer / CMTimebase health.
      if (!layerFlagged && s.displayLayer['present'] == true) {
        final st = s.displayLayer['status'];
        final reqFlush = s.displayLayer['requiresFlush'] == true;
        final ready = s.displayLayer['ready'];
        final hidden = s.displayLayer['layerHidden'] == true;
        final tbRate = s.displayLayer['timebaseRate'];
        final tbDrift = s.displayLayer['timebaseDriftMs'];

        if (st == 'failed' || reqFlush) {
          layerFlagged = true;
          anomalies.add('LAYER_FAILED(st=$st,flush=$reqFlush)');
        } else if (!hidden && ready == false && activePlayback && s.wallMs >= 600) {
          layerFlagged = true;
          anomalies.add('LAYER_NOT_READY(@+${s.wallMs}ms)');
        } else if (activePlayback && tbRate is num && tbRate.toDouble() == 0.0) {
          layerFlagged = true;
          anomalies.add('TIMEBASE_STOPPED(@+${s.wallMs}ms)');
        } else if (tbDrift is num && tbDrift.toDouble().abs() > 25.0) {
          layerFlagged = true;
          anomalies.add('TIMEBASE_DRIFT(${tbDrift.toDouble().toStringAsFixed(1)}ms)');
        }
      }
    }

    // Frame drops accumulated after the seek.
    final baseline = preSample ?? postSamples.first;
    final last = postSamples.last;
    final dDrops = (last.frameDropCount ?? 0) - (baseline.frameDropCount ?? 0);
    final dDecDrops = (last.decoderDropCount ?? 0) - (baseline.decoderDropCount ?? 0);
    final dVoDrops = (last.voDelayedCount ?? 0) - (baseline.voDelayedCount ?? 0);
    if (dDrops > 5 || dDecDrops > 5 || dVoDrops > 5) {
      anomalies.add('FRAME_DROPS(d=$dDrops,dec=$dDecDrops,vo=$dVoDrops)');
    }

    if (!desyncFlagged && baseline.totalAvsyncChangeSec != null && last.totalAvsyncChangeSec != null) {
      final dTotAv = (last.totalAvsyncChangeSec! - baseline.totalAvsyncChangeSec!).abs();
      if (dTotAv > 0.25) {
        anomalies.add('AVSYNC_JUMP(dTotAv=${dTotAv.toStringAsFixed(3)}s)');
      }
    }

    return anomalies;
  }

  void _flushTrace(_ActiveSeekTrace trace, {bool superseded = false}) {
    final anomalies = detectSeekAnomalies(
      targetPosition: trace.targetPosition,
      duration: trace.duration,
      preSample: trace.preSample,
      postSamples: trace.postSamples,
      restartMs: trace.restartMs,
      superseded: superseded,
    );

    final deltaMs = trace.targetPosition.inMilliseconds - trace.fromPosition.inMilliseconds;
    final dir = deltaMs >= 0 ? 'fwd' : 'bwd';
    final pre = trace.preSample;
    final staticMeta = pre == null
        ? ''
        : ' vo=${pre.vo ?? '-'} ao=${pre.ao ?? '-'} hw=${pre.hwdec ?? '-'} dev=${pre.audioDevice ?? '-'}';
    final header =
        '[SeekDiag] #${trace.seekId} age=${trace.sessionAgeSec.toStringAsFixed(1)}s '
        'dir=$dir ${trace.fromPosition.inMilliseconds}ms->${trace.targetPosition.inMilliseconds}ms '
        '(${deltaMs >= 0 ? '+' : ''}${deltaMs}ms) fs=${trace.isFullscreen ? 1 : 0} '
        'cmd=${trace.seekCommandMs ?? -1}ms restart=${trace.restartMs ?? -1}ms'
        '${superseded ? ' superseded=1' : ''}'
        '${trace.seekError != null ? ' err=${trace.seekError}' : ''}'
        '${anomalies.isNotEmpty ? ' ANOMALIES=${anomalies.join(',')}' : (trace.seekError == null ? ' ok=1' : '')}'
        '$staticMeta | ${trace.itemSummary}';

    if (anomalies.isNotEmpty || trace.seekError != null) {
      appLogger.w(header);
      if (pre != null) appLogger.w('[SeekDiag]   ${pre.formatLine()}');
      for (final s in trace.postSamples) {
        appLogger.w('[SeekDiag]   ${s.formatLine()}');
      }
    } else {
      appLogger.i(header);
    }

    // Always append full details (including mpv/VO/AO logs) to the persistent
    // rolling log file on macOS so intermittent long-session issues have full context.
    final buf = StringBuffer()
      ..writeln('${DateTime.now().toIso8601String()} $header');
    if (pre != null) buf.writeln('  ${pre.formatLine()}');
    for (final s in trace.postSamples) {
      buf.writeln('  ${s.formatLine()}');
    }
    final combinedLogs = <String>[...trace.recentLogsAtStart, ...trace.mpvLogs];
    if (combinedLogs.isNotEmpty) {
      buf.writeln('  -- mpv/vo/ao logs (${combinedLogs.length}) --');
      for (final line in combinedLogs) {
        buf.writeln('  $line');
      }
    }
    _appendToRollingFile(buf.toString());
  }

  void _appendToRollingFile(String text) {
    final path = logFilePath;
    if (path == null) return;
    final redacted = LogRedactionManager.redact(text);
    _fileWriteTail = _fileWriteTail.then((_) async {
      try {
        final file = File(path);
        final parent = file.parent;
        if (!await parent.exists()) {
          await parent.create(recursive: true);
        }
        if (await file.exists()) {
          final len = await file.length();
          if (len > _maxFileBytes) {
            final bytes = await file.readAsBytes();
            final start = bytes.length > _keepTailBytes ? bytes.length - _keepTailBytes : 0;
            await file.writeAsBytes(bytes.sublist(start), flush: true);
          }
        }
        await file.writeAsString(redacted, mode: FileMode.append, flush: true);
      } catch (_) {
        // Diagnostic file I/O must never affect playback.
      }
    });
  }

  /// Wait for any queued log file writes to finish (for tests).
  @visibleForTesting
  Future<void> flushPendingFileWrites() => _fileWriteTail;

  void dispose() {
    _disposed = true;
    final trace = _activeTrace;
    if (trace != null) {
      trace.cancel();
      _activeTrace = null;
    }
  }
}

class _ActiveSeekTrace {
  final int seekId;
  final double sessionAgeSec;
  final String itemSummary;
  final Duration fromPosition;
  final Duration targetPosition;
  final Duration duration;
  final bool isFullscreen;
  final List<String> recentLogsAtStart;
  final Stopwatch sw = Stopwatch()..start();
  final List<SeekDiagSample> postSamples = [];
  final List<String> mpvLogs = [];

  SeekDiagSample? preSample;
  int? seekCommandMs;
  int? restartMs;
  String? seekError;
  Timer? pendingTimer;
  bool cancelled = false;

  void cancel() {
    cancelled = true;
    pendingTimer?.cancel();
    pendingTimer = null;
  }

  _ActiveSeekTrace({
    required this.seekId,
    required this.sessionAgeSec,
    required this.itemSummary,
    required this.fromPosition,
    required this.targetPosition,
    required this.duration,
    required this.isFullscreen,
    required this.recentLogsAtStart,
  });
}
