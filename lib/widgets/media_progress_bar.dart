import 'package:flutter/material.dart';

import '../theme/infuse_style.dart';

/// Reusable media progress bar widget for displaying watch progress
///
/// Shows a sleek pill-shaped linear progress indicator based on viewOffset and
/// duration, styled with Infuse's accent color when colors are not provided.
class MediaProgressBar extends StatelessWidget {
  final int viewOffset; // Progress position in milliseconds
  final int duration; // Total duration in milliseconds
  final Color? backgroundColor;
  final Color? valueColor;
  final double? minHeight;
  final BorderRadius? borderRadius;

  const MediaProgressBar({
    super.key,
    required this.viewOffset,
    required this.duration,
    this.backgroundColor,
    this.valueColor,
    this.minHeight,
    this.borderRadius,
  });

  @override
  Widget build(BuildContext context) {
    final progress = duration > 0 ? viewOffset / duration : 0.0;
    final height = minHeight ?? 4;

    return LinearProgressIndicator(
      value: progress.clamp(0.0, 1.0),
      backgroundColor: backgroundColor ?? Colors.white.withValues(alpha: 0.24),
      valueColor: AlwaysStoppedAnimation<Color>(valueColor ?? InfuseStyle.accentOf(context)),
      minHeight: height,
      borderRadius: borderRadius ?? BorderRadius.circular(height),
    );
  }
}
