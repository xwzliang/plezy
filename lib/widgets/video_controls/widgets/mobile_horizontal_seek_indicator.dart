import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../theme/infuse_style.dart';
import '../../../utils/formatters.dart';
import '../../app_icon.dart';

/// Infuse-style centered HUD pill shown while scrubbing horizontally on mobile.
class MobileHorizontalSeekIndicator extends StatelessWidget {
  const MobileHorizontalSeekIndicator({
    super.key,
    required this.targetPosition,
    required this.duration,
    required this.delta,
  });

  final Duration targetPosition;
  final Duration duration;
  final Duration delta;

  String _formatSignedDelta(Duration d) {
    final isNegative = d.isNegative;
    final absSeconds = d.inSeconds.abs();
    final sign = isNegative ? '-' : '+';
    final minutes = absSeconds ~/ 60;
    final seconds = absSeconds % 60;
    if (minutes > 0) {
      return '$sign$minutes:${seconds.toString().padLeft(2, '0')}';
    }
    return '$sign${absSeconds}s';
  }

  @override
  Widget build(BuildContext context) {
    final isForward = !delta.isNegative;
    final icon = isForward ? Symbols.fast_forward_rounded : Symbols.fast_rewind_rounded;
    final accent = InfuseStyle.accentOf(context);
    final totalMs = duration.inMilliseconds;
    final progress = totalMs > 0 ? (targetPosition.inMilliseconds / totalMs).clamp(0.0, 1.0) : 0.0;

    return Center(
      child: Container(
        constraints: const BoxConstraints(minWidth: 184),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.75),
          boxShadow: InfuseStyle.floatingShadow(opacity: 0.4, blur: 18, offsetY: 6),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(icon, fill: 1, color: accent, size: 22),
                const SizedBox(width: 8),
                Text(
                  _formatSignedDelta(delta),
                  style: TextStyle(
                    color: accent,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${formatDurationTimestamp(targetPosition)} / ${formatDurationTimestamp(duration)}',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.92),
                fontSize: 13,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: 152,
              height: 3.5,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: Colors.white.withValues(alpha: 0.2)),
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: progress,
                      child: ColoredBox(color: accent),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
