import 'package:flutter/material.dart';

import '../media/media_item.dart';
import '../media/media_item_types.dart';
import '../media/media_kind.dart';
import '../services/settings_service.dart';
import '../theme/infuse_style.dart';
import 'media_progress_bar.dart';
import 'unwatched_count_badge.dart';

/// Size preset for [WatchedIndicator]: [standard] for grid/poster cards,
/// [compact] for dense surfaces (folder tree rows, episode thumbnails).
/// Add a preset here instead of hand-rolling a new overlay variant.
enum WatchedIndicatorSize {
  standard(
    checkInset: 4,
    checkPadding: 4,
    checkIconSize: 16,
    triangleSize: 24,
    badgeSize: 24,
    badgeFontSize: 12,
    barRadius: 8,
    barMinHeight: 4,
  ),
  compact(
    checkInset: 3,
    checkPadding: 2,
    checkIconSize: 12,
    triangleSize: 20,
    badgeSize: 20,
    badgeFontSize: 10,
    barRadius: 6,
    barMinHeight: 3.5,
  );

  const WatchedIndicatorSize({
    required this.checkInset,
    required this.checkPadding,
    required this.checkIconSize,
    required this.triangleSize,
    required this.badgeSize,
    required this.badgeFontSize,
    required this.barRadius,
    required this.barMinHeight,
  });

  final double checkInset;
  final double checkPadding;
  final double checkIconSize;
  final double triangleSize;
  final double badgeSize;
  final double badgeFontSize;
  final double barRadius;
  final double barMinHeight;
}

/// Infuse-style top-right folded corner triangle marking an unwatched movie or
/// episode. Watched items render nothing so unwatched media stands out at a
/// glance.
class UnwatchedCornerTriangle extends StatelessWidget {
  final double size;
  final Color color;

  const UnwatchedCornerTriangle({super.key, required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _UnwatchedCornerTrianglePainter(color)),
    );
  }
}

class _UnwatchedCornerTrianglePainter extends CustomPainter {
  final Color color;

  const _UnwatchedCornerTrianglePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height)
      ..close();

    // Subtle shadow along the diagonal so the corner reads cleanly over bright stills.
    canvas.drawShadow(path, Colors.black.withValues(alpha: 0.55), 3, false);
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_UnwatchedCornerTrianglePainter oldDelegate) => oldDelegate.color != color;
}

/// Watched/progress overlay for media artwork styled after Infuse 8:
/// - Unwatched movies/episodes: crisp orange triangle in the top-right corner.
/// - Watched movies/episodes: nothing (clean artwork).
/// - In-progress movies/episodes: inset pill progress bar at the bottom.
/// - Shows/seasons with unwatched episodes: orange unwatched-count pill.
///
/// Callers that must react to [SettingsService.showWatchedIndicators] or
/// [SettingsService.showUnwatchedCount] flipping wrap themselves in a
/// [SettingsBuilder] on those prefs.
class WatchedIndicator extends StatelessWidget {
  final MediaItem item;
  final WatchedIndicatorSize size;
  final bool edgeProgress;

  /// Overrides the settings read for the unwatched-count pill — pass it when
  /// the caller already watches [SettingsService.showUnwatchedCount] so pill
  /// visibility updates reactively with the caller's rebuilds.
  final bool? showUnwatchedCount;

  const WatchedIndicator({
    super.key,
    required this.item,
    this.size = WatchedIndicatorSize.standard,
    this.showUnwatchedCount,
    this.edgeProgress = false,
  });

  @override
  Widget build(BuildContext context) {
    final bool showCount = showUnwatchedCount ?? SettingsService.instance.read(SettingsService.showUnwatchedCount);
    final bool showWatched = SettingsService.instance.read(SettingsService.showWatchedIndicators);
    final hasActiveProgress = item.hasActiveProgress;
    final unwatched = item.unwatchedCount;
    final accent = InfuseStyle.accentOf(context);
    final barInset = edgeProgress
        ? 0.0
        : size == WatchedIndicatorSize.standard
        ? 8.0
        : 6.0;
    final showUnwatchedTriangle =
        showWatched && !item.isWatched && !hasActiveProgress && (item.isEpisode || item.isMovie);

    return Stack(
      children: [
        // Infuse 8 unwatched corner triangle (top-right); watched items show nothing.
        if (showUnwatchedTriangle)
          Positioned(
            top: 0,
            right: 0,
            child: UnwatchedCornerTriangle(size: size.triangleSize, color: accent),
          ),
        // Unwatched count for shows/seasons
        if (showCount &&
            !item.isWatched &&
            (item.kind == MediaKind.show || item.kind == MediaKind.season) &&
            unwatched != null &&
            unwatched > 0)
          Positioned(
            top: size.checkInset + 2,
            right: size.checkInset + 2,
            child: UnwatchedCountBadge(count: unwatched, size: size.badgeSize, fontSize: size.badgeFontSize),
          ),
        // Progress bar for partially watched content (episodes/movies)
        if (hasActiveProgress)
          Positioned(
            bottom: barInset,
            left: barInset,
            right: barInset,
            child: MediaProgressBar(
              viewOffset: item.viewOffsetMs!,
              duration: item.durationMs!,
              minHeight: edgeProgress ? 6 : size.barMinHeight,
              borderRadius: edgeProgress ? BorderRadius.zero : null,
            ),
          ),
        // Progress bar for seasons (viewed leaves / total leaves).
        if (item.isSeason && item.isPartiallyWatched)
          Positioned(
            bottom: barInset,
            left: barInset,
            right: barInset,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(size.barMinHeight),
              child: LinearProgressIndicator(
                value: item.leafWatchFraction,
                backgroundColor: Colors.white.withValues(alpha: 0.24),
                valueColor: AlwaysStoppedAnimation<Color>(accent),
                minHeight: size.barMinHeight,
                borderRadius: BorderRadius.circular(size.barMinHeight),
              ),
            ),
          ),
      ],
    );
  }
}
