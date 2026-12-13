import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/media/media_source_info.dart';
import 'package:plezy/widgets/video_controls/helpers/mobile_horizontal_seek_tracker.dart';
import 'package:plezy/widgets/video_controls/video_controls.dart';
import 'package:plezy/widgets/video_controls/widgets/mobile_horizontal_seek_indicator.dart';

void main() {
  const size = Size(900, 600);

  group('MobileHorizontalSeekTracker', () {
    test('respects top and bottom exclusion bands', () {
      expect(mobileHorizontalSeekZoneContains(position: const Offset(450, 300), size: size), isTrue);
      expect(mobileHorizontalSeekZoneContains(position: const Offset(450, 20), size: size), isFalse);
      expect(mobileHorizontalSeekZoneContains(position: const Offset(450, 580), size: size), isFalse);
    });

    test('left-to-right swipe seeks forward and right-to-left seeks backward', () {
      final tracker = MobileHorizontalSeekTracker(
        horizontalSlop: 10,
        horizontalDominance: 1.5,
        fullWidthSeekSeconds: 90.0,
      );

      expect(tracker.pointerDown(1, const Offset(450, 300), size).type, MobileHorizontalSeekEventType.candidate);
      expect(tracker.pointerMove(1, const Offset(455, 301)).type, MobileHorizontalSeekEventType.none);

      // Drag 100px right on 900px width -> +10s
      final forward = tracker.pointerMove(1, const Offset(550, 302));
      expect(forward.type, MobileHorizontalSeekEventType.activated);
      expect(forward.delta, const Duration(seconds: 10));

      // Drag to 200px left of start -> -20s
      final backward = tracker.pointerMove(1, const Offset(250, 302));
      expect(backward.type, MobileHorizontalSeekEventType.update);
      expect(backward.delta, const Duration(seconds: -20));

      final ended = tracker.pointerUp(1, const Offset(250, 302));
      expect(ended.type, MobileHorizontalSeekEventType.ended);
      expect(ended.delta, const Duration(seconds: -20));
    });

    test('cancels on vertically dominant movement so brightness/volume swipes take over', () {
      final tracker = MobileHorizontalSeekTracker(horizontalSlop: 10, horizontalDominance: 1.5);
      tracker.pointerDown(1, const Offset(100, 300), size);

      final event = tracker.pointerMove(1, const Offset(103, 270));
      expect(event.type, MobileHorizontalSeekEventType.cancelled);
      expect(event.wasActive, isFalse);
      expect(tracker.isActive, isFalse);
    });

    test('cancels on second pointer and stays blocked until all pointers lift', () {
      final tracker = MobileHorizontalSeekTracker(horizontalSlop: 10, horizontalDominance: 1.5);
      tracker.pointerDown(1, const Offset(450, 300), size);
      expect(tracker.pointerMove(1, const Offset(520, 300)).type, MobileHorizontalSeekEventType.activated);

      final cancelled = tracker.pointerDown(2, const Offset(600, 300), size);
      expect(cancelled.type, MobileHorizontalSeekEventType.cancelled);
      expect(cancelled.wasActive, isTrue);

      expect(tracker.pointerUp(1, const Offset(520, 300)).type, MobileHorizontalSeekEventType.none);
      expect(tracker.pointerDown(3, const Offset(450, 300), size).type, MobileHorizontalSeekEventType.none);
      expect(tracker.pointerUp(2, const Offset(600, 300)).type, MobileHorizontalSeekEventType.none);
      expect(tracker.pointerUp(3, const Offset(450, 300)).type, MobileHorizontalSeekEventType.none);

      expect(tracker.pointerDown(4, const Offset(450, 300), size).type, MobileHorizontalSeekEventType.candidate);
    });
  });

  testWidgets('MobileHorizontalSeekIndicator renders forward and backward readouts', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MobileHorizontalSeekIndicator(
            targetPosition: Duration(minutes: 12, seconds: 34),
            duration: Duration(minutes: 45),
            delta: Duration(seconds: 15),
          ),
        ),
      ),
    );
    expect(find.text('+15s'), findsOneWidget);
    expect(find.text('12:34 / 45:00'), findsOneWidget);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MobileHorizontalSeekIndicator(
            targetPosition: Duration(minutes: 11, seconds: 19),
            duration: Duration(minutes: 45),
            delta: Duration(minutes: -1, seconds: -15),
          ),
        ),
      ),
    );
    expect(find.text('-1:15'), findsOneWidget);
    expect(find.text('11:19 / 45:00'), findsOneWidget);
  });

  group('fallbackNextEpisodeMarkerFor', () {
    test('returns a credits marker covering the final 8% (21:51 on a 23:45 episode)', () {
      final marker = fallbackNextEpisodeMarkerFor(
        duration: const Duration(minutes: 23, seconds: 45),
        isEpisode: true,
        hasNextEpisode: true,
        isLive: false,
        markers: const [],
      );
      expect(marker, isNotNull);
      expect(marker!.id, fallbackNextEpisodeMarkerId);
      expect(marker.isCredits, isTrue);
      expect(marker.endTime, const Duration(minutes: 23, seconds: 45));
      expect(marker.startTime, const Duration(minutes: 21, seconds: 51));
      expect(marker.containsPosition(const Duration(minutes: 21, seconds: 50)), isFalse);
      expect(marker.containsPosition(const Duration(minutes: 21, seconds: 51)), isTrue);
    });

    test('returns null when a real credits marker already exists, or for movies / last episode / live', () {
      final existingCredits = MediaMarker(id: 1, type: 'credits', startTimeOffset: 1200000, endTimeOffset: 1320000);
      expect(
        fallbackNextEpisodeMarkerFor(
          duration: const Duration(minutes: 22),
          isEpisode: true,
          hasNextEpisode: true,
          isLive: false,
          markers: [existingCredits],
        ),
        isNull,
      );
      expect(
        fallbackNextEpisodeMarkerFor(
          duration: const Duration(minutes: 22),
          isEpisode: false,
          hasNextEpisode: true,
          isLive: false,
          markers: const [],
        ),
        isNull,
      );
      expect(
        fallbackNextEpisodeMarkerFor(
          duration: const Duration(minutes: 22),
          isEpisode: true,
          hasNextEpisode: false,
          isLive: false,
          markers: const [],
        ),
        isNull,
      );
      expect(
        fallbackNextEpisodeMarkerFor(
          duration: const Duration(minutes: 22),
          isEpisode: true,
          hasNextEpisode: true,
          isLive: true,
          markers: const [],
        ),
        isNull,
      );
      expect(
        fallbackNextEpisodeMarkerFor(
          duration: const Duration(seconds: 90),
          isEpisode: true,
          hasNextEpisode: true,
          isLive: false,
          markers: const [],
        ),
        isNull,
      );
    });

    test('shouldShowSkipMarkerButton hides Next Episode when controls are hidden', () {
      expect(
        shouldShowSkipMarkerButton(
          hasFirstFrame: true,
          hasMarker: true,
          hasPlayNextPrompt: false,
          skipButtonDismissed: false,
          controlsVisible: false,
          requiresControlsVisible: true,
        ),
        isFalse,
      );
      expect(
        shouldShowSkipMarkerButton(
          hasFirstFrame: true,
          hasMarker: true,
          hasPlayNextPrompt: false,
          skipButtonDismissed: false,
          controlsVisible: true,
          requiresControlsVisible: true,
        ),
        isTrue,
      );
    });
  });
}
