import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/mpv/mpv.dart';
import 'package:plezy/services/seek_diagnostics_logger.dart';

void main() {
  group('SeekDiagnosticsLogger.detectSeekAnomalies', () {
    test('returns empty list for clean post-seek playback', () {
      const pre = SeekDiagSample(
        phase: 'PRE',
        wallMs: 0,
        posSec: 10.0,
        audioPtsSec: 9.98,
        avsyncSec: 0.001,
        totalAvsyncChangeSec: 0.0,
        frameDropCount: 0,
        decoderDropCount: 0,
        voDelayedCount: 0,
        paused: false,
        pausedForCache: false,
        seeking: false,
        speed: 1.0,
        displayLayer: {'present': true, 'status': 'rendering', 'requiresFlush': false, 'ready': true, 'timebaseRate': 1.0, 'timebaseDriftMs': 0.2},
      );
      const post = [
        SeekDiagSample(
          phase: 'POST',
          wallMs: 250,
          posSec: 20.25,
          audioPtsSec: 20.20,
          avsyncSec: -0.01,
          totalAvsyncChangeSec: -0.01,
          frameDropCount: 0,
          decoderDropCount: 0,
          voDelayedCount: 0,
          paused: false,
          pausedForCache: false,
          seeking: false,
          speed: 1.0,
          displayLayer: {'present': true, 'status': 'rendering', 'requiresFlush': false, 'ready': true, 'timebaseRate': 1.0, 'timebaseDriftMs': 0.3},
        ),
        SeekDiagSample(
          phase: 'POST',
          wallMs: 850,
          posSec: 20.85,
          audioPtsSec: 20.80,
          avsyncSec: -0.002,
          totalAvsyncChangeSec: -0.012,
          frameDropCount: 0,
          decoderDropCount: 0,
          voDelayedCount: 0,
          paused: false,
          pausedForCache: false,
          seeking: false,
          speed: 1.0,
          measuredRate: 1.0,
          displayLayer: {'present': true, 'status': 'rendering', 'requiresFlush': false, 'ready': true, 'timebaseRate': 1.0, 'timebaseDriftMs': 0.3},
        ),
        SeekDiagSample(
          phase: 'POST',
          wallMs: 1500,
          posSec: 21.50,
          audioPtsSec: 21.45,
          avsyncSec: 0.000,
          totalAvsyncChangeSec: -0.012,
          frameDropCount: 0,
          decoderDropCount: 0,
          voDelayedCount: 0,
          paused: false,
          pausedForCache: false,
          seeking: false,
          speed: 1.0,
          measuredRate: 1.0,
          displayLayer: {'present': true, 'status': 'rendering', 'requiresFlush': false, 'ready': true, 'timebaseRate': 1.0, 'timebaseDriftMs': 0.3},
        ),
      ];

      final anomalies = SeekDiagnosticsLogger.detectSeekAnomalies(
        targetPosition: const Duration(seconds: 20),
        duration: const Duration(minutes: 20),
        preSample: pre,
        postSamples: post,
        restartMs: 45,
      );
      expect(anomalies, isEmpty);
    });

    test('detects stuck visual, fast burst, av desync, drops, and unhealthy layer', () {
      const pre = SeekDiagSample(
        phase: 'PRE',
        wallMs: 0,
        posSec: 100.0,
        totalAvsyncChangeSec: 0.0,
        frameDropCount: 0,
        decoderDropCount: 0,
        voDelayedCount: 0,
      );
      const post = [
        SeekDiagSample(
          phase: 'POST',
          wallMs: 250,
          posSec: 110.0,
          avsyncSec: 0.40,
          totalAvsyncChangeSec: 0.0,
          frameDropCount: 2,
          decoderDropCount: 0,
          voDelayedCount: 1,
          paused: false,
          pausedForCache: false,
          seeking: false,
          speed: 1.0,
          displayLayer: {'present': true, 'status': 'rendering', 'requiresFlush': false, 'ready': true, 'timebaseRate': 1.0},
        ),
        SeekDiagSample(
          phase: 'POST',
          wallMs: 900,
          posSec: 110.01,
          avsyncSec: 0.45,
          totalAvsyncChangeSec: 0.10,
          frameDropCount: 8,
          decoderDropCount: 0,
          voDelayedCount: 4,
          paused: false,
          pausedForCache: false,
          seeking: false,
          speed: 1.0,
          measuredRate: 0.02,
          displayLayer: {'present': true, 'status': 'rendering', 'requiresFlush': false, 'ready': false, 'layerHidden': false, 'timebaseRate': 1.0},
        ),
        SeekDiagSample(
          phase: 'POST',
          wallMs: 1600,
          posSec: 112.40,
          avsyncSec: 0.35,
          totalAvsyncChangeSec: 0.40,
          frameDropCount: 12,
          decoderDropCount: 0,
          voDelayedCount: 9,
          paused: false,
          pausedForCache: false,
          seeking: false,
          speed: 1.0,
          measuredRate: 3.41,
          displayLayer: {'present': true, 'status': 'rendering', 'requiresFlush': false, 'ready': true, 'timebaseRate': 1.0},
        ),
      ];

      final anomalies = SeekDiagnosticsLogger.detectSeekAnomalies(
        targetPosition: const Duration(seconds: 110),
        duration: const Duration(minutes: 20),
        preSample: pre,
        postSamples: post,
        restartMs: null,
      );

      expect(anomalies, contains('RESTART_MISSING'));
      expect(anomalies.any((a) => a.startsWith('STUCK_VISUAL')), isTrue);
      expect(anomalies.any((a) => a.startsWith('SLOW_STUTTER')), isTrue);
      expect(anomalies.any((a) => a.startsWith('FAST_BURST')), isTrue);
      expect(anomalies.any((a) => a.startsWith('AV_DESYNC')), isTrue);
      expect(anomalies.any((a) => a.startsWith('LAYER_NOT_READY')), isTrue);
      expect(anomalies.any((a) => a.startsWith('FRAME_DROPS')), isTrue);
    });

    test('detects target miss and timebase drift', () {
      const post = [
        SeekDiagSample(
          phase: 'POST',
          wallMs: 300,
          posSec: 102.0,
          paused: false,
          pausedForCache: false,
          seeking: false,
          speed: 1.0,
          displayLayer: {'present': true, 'status': 'rendering', 'requiresFlush': false, 'ready': true, 'timebaseRate': 1.0, 'timebaseDriftMs': 42.5},
        ),
      ];
      final anomalies = SeekDiagnosticsLogger.detectSeekAnomalies(
        targetPosition: const Duration(seconds: 110),
        duration: const Duration(minutes: 20),
        preSample: null,
        postSamples: post,
        restartMs: 40,
      );
      expect(anomalies.any((a) => a.startsWith('TARGET_MISS')), isTrue);
      expect(anomalies.any((a) => a.startsWith('TIMEBASE_DRIFT')), isTrue);
    });
  });

  group('SeekDiagnosticsLogger file output', () {
    test('writes redacted seek trace and mpv logs to rolling file', () async {
      final dir = await Directory.systemTemp.createTemp('seek_diag_test_');
      try {
        final logPath = '${dir.path}/seek-diagnostics.log';
        final logger = SeekDiagnosticsLogger(logFilePathOverride: logPath, enableFileLogging: true);
        logger.setSessionContext(
          title: 'Brooklyn Nine-Nine S01E14',
          container: 'mkv',
          videoCodec: 'hevc',
          audioCodec: 'eac3',
          resolution: '1080p',
        );
        logger.recordPlayerLog(
          const PlayerLog(
            level: PlayerLogLevel.verbose,
            prefix: 'vo/avfoundation',
            text: 'Presentation pacing over 5.0s: 0 deadline drops, drift peak 0.00 ms',
          ),
        );

        final fakePlayer = _MinimalSeekPlayer();
        final id = logger.beginSeek(
          player: fakePlayer,
          fromPosition: const Duration(seconds: 10),
          targetPosition: const Duration(seconds: 20),
          duration: const Duration(minutes: 21),
          isFullscreen: true,
        );
        await Future<void>.delayed(Duration.zero);
        logger.onPlaybackRestart();
        logger.onSeekDispatched(seekId: id, player: fakePlayer, error: StateError('synthetic test'));
        await logger.flushPendingFileWrites();
        logger.dispose();

        final content = await File(logPath).readAsString();
        expect(content, contains('[SeekDiag] #1'));
        expect(content, contains('dir=fwd 10000ms->20000ms (+10000ms) fs=1'));
        expect(content, contains('Brooklyn Nine-Nine S01E14 ctr=mkv v=hevc a=eac3 res=1080p'));
        expect(content, contains('Presentation pacing over 5.0s'));
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });
}

class _MinimalSeekPlayer implements Player {
  @override
  bool get disposed => false;

  @override
  Future<String?> getProperty(String name) async => switch (name) {
    'time-pos' => '10.000',
    'audio-pts' => '9.990',
    'avsync' => '0.001',
    'total-avsync-change' => '0.000',
    'frame-drop-count' => '0',
    'decoder-frame-drop-count' => '0',
    'vo-delayed-frame-count' => '0',
    'mistimed-frame-count' => '0',
    'estimated-vf-fps' => '23.976',
    'demuxer-cache-duration' => '45.0',
    'paused-for-cache' => 'no',
    'seeking' => 'no',
    'pause' => 'no',
    'speed' => '1.0',
    'current-vo' => 'avfoundation',
    'current-ao' => 'coreaudio',
    'hwdec-current' => 'videotoolbox',
    'audio-device' => 'coreaudio/test',
    _ => null,
  };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
