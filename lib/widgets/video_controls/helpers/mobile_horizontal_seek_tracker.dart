import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

import 'package:flutter/gestures.dart' show kTouchSlop;

import '../widgets/mobile_skip_zones.dart';

enum MobileHorizontalSeekEventType { none, candidate, activated, update, ended, cancelled }

class MobileHorizontalSeekEvent {
  const MobileHorizontalSeekEvent._(this.type, {this.delta = Duration.zero, this.wasActive = false});

  const MobileHorizontalSeekEvent.none() : this._(MobileHorizontalSeekEventType.none);

  const MobileHorizontalSeekEvent.candidate() : this._(MobileHorizontalSeekEventType.candidate);

  const MobileHorizontalSeekEvent.activated(Duration delta)
    : this._(MobileHorizontalSeekEventType.activated, delta: delta);

  const MobileHorizontalSeekEvent.update(Duration delta) : this._(MobileHorizontalSeekEventType.update, delta: delta);

  const MobileHorizontalSeekEvent.ended(Duration delta) : this._(MobileHorizontalSeekEventType.ended, delta: delta);

  const MobileHorizontalSeekEvent.cancelled({bool wasActive = false})
    : this._(MobileHorizontalSeekEventType.cancelled, wasActive: wasActive);

  final MobileHorizontalSeekEventType type;
  final Duration delta;
  final bool wasActive;
}

bool mobileHorizontalSeekZoneContains({required Offset position, required Size size}) {
  final dimensions = mobileSkipZoneDimensions(size);
  return position.dy > dimensions.topExclude && position.dy < (size.height - dimensions.bottomExclude);
}

/// Tracks single-finger horizontal swipe gestures on mobile video playback to
/// scrub backward (right-to-left) and forward (left-to-right).
///
/// Mirrors [MobileEdgeAdjustmentTracker] so horizontal seeks and vertical
/// brightness/volume edge swipes cleanly arbitrate by axis dominance without
/// interfering with multi-touch gestures (pinch zoom, two-finger pause) or
/// top/bottom player chrome.
class MobileHorizontalSeekTracker {
  MobileHorizontalSeekTracker({
    this.horizontalSlop = kTouchSlop,
    this.horizontalDominance = 1.5,
    this.fullWidthSeekSeconds = 90.0,
  });

  final double horizontalSlop;
  final double horizontalDominance;
  final double fullWidthSeekSeconds;

  final Set<int> _activePointers = <int>{};
  int? _trackedPointer;
  Offset? _startPosition;
  Size? _size;
  bool _active = false;
  bool _blockedUntilAllPointersUp = false;

  bool get isActive => _active;

  MobileHorizontalSeekEvent pointerDown(int pointer, Offset position, Size size, {bool enabled = true}) {
    _activePointers.add(pointer);
    if (_blockedUntilAllPointersUp) return const MobileHorizontalSeekEvent.none();
    if (_activePointers.length > 1) return _cancelTracking(clearPointers: false, blockUntilAllPointersUp: true);
    if (_trackedPointer != null) return const MobileHorizontalSeekEvent.none();
    if (!enabled || !mobileHorizontalSeekZoneContains(position: position, size: size)) {
      return const MobileHorizontalSeekEvent.none();
    }

    _trackedPointer = pointer;
    _startPosition = position;
    _size = size;
    _active = false;
    return const MobileHorizontalSeekEvent.candidate();
  }

  MobileHorizontalSeekEvent pointerMove(int pointer, Offset position) {
    if (pointer != _trackedPointer) return const MobileHorizontalSeekEvent.none();
    final start = _startPosition;
    final size = _size;
    if (start == null || size == null) return const MobileHorizontalSeekEvent.none();

    final delta = position - start;
    final absDx = delta.dx.abs();
    final absDy = delta.dy.abs();

    if (!_active) {
      if (absDy >= horizontalSlop && absDy > absDx * horizontalDominance) {
        return _cancelTracking(clearPointers: false, blockUntilAllPointersUp: true);
      }
      if (absDx < horizontalSlop) return const MobileHorizontalSeekEvent.none();
      if (absDx <= absDy * horizontalDominance) {
        return _cancelTracking(clearPointers: false, blockUntilAllPointersUp: true);
      }
      _active = true;
      return MobileHorizontalSeekEvent.activated(_seekDelta(position));
    }

    return MobileHorizontalSeekEvent.update(_seekDelta(position));
  }

  MobileHorizontalSeekEvent pointerUp(int pointer, Offset position) {
    _activePointers.remove(pointer);
    if (_activePointers.isEmpty) _blockedUntilAllPointersUp = false;
    if (pointer != _trackedPointer) return const MobileHorizontalSeekEvent.none();

    final wasActive = _active;
    final delta = wasActive ? _seekDelta(position) : Duration.zero;
    _resetTracking(clearPointers: false);

    if (!wasActive) return const MobileHorizontalSeekEvent.none();
    return MobileHorizontalSeekEvent.ended(delta);
  }

  MobileHorizontalSeekEvent pointerCancel(int pointer) {
    _activePointers.remove(pointer);
    if (_activePointers.isEmpty) _blockedUntilAllPointersUp = false;
    if (pointer != _trackedPointer) return const MobileHorizontalSeekEvent.none();
    return _cancelTracking(clearPointers: false, blockUntilAllPointersUp: _activePointers.isNotEmpty);
  }

  MobileHorizontalSeekEvent cancel() => _cancelTracking(clearPointers: true, blockUntilAllPointersUp: false);

  MobileHorizontalSeekEvent _cancelTracking({required bool clearPointers, required bool blockUntilAllPointersUp}) {
    final hadTracking = _trackedPointer != null;
    final wasActive = _active;
    _resetTracking(clearPointers: clearPointers);
    if (blockUntilAllPointersUp && _activePointers.isNotEmpty) _blockedUntilAllPointersUp = true;
    if (!hadTracking) return const MobileHorizontalSeekEvent.none();
    return MobileHorizontalSeekEvent.cancelled(wasActive: wasActive);
  }

  Duration _seekDelta(Offset position) {
    final start = _startPosition;
    final size = _size;
    if (start == null || size == null) return Duration.zero;

    final width = math.max(1.0, size.width);
    final fraction = (position.dx - start.dx) / width;
    final seconds = (fraction * fullWidthSeekSeconds).round();
    return Duration(seconds: seconds);
  }

  void _resetTracking({required bool clearPointers}) {
    _trackedPointer = null;
    _startPosition = null;
    _size = null;
    _active = false;
    if (clearPointers) {
      _activePointers.clear();
      _blockedUntilAllPointersUp = false;
    }
  }
}
