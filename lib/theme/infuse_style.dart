import 'dart:ui';

import 'package:flutter/material.dart';

import 'mono_tokens.dart';

/// Infuse 8 macOS-inspired visual design tokens and frosted glass helpers.
///
/// Built-in monochrome palettes (`light`, `dark`, `oled`) keep
/// `MonoTokens.accent == MonoTokens.text` to preserve theme invariants, while
/// [accentOf] layers Infuse's signature warm orange onto interactive chrome
/// (Play CTA, progress bars, timeline scrubber, active sidebar pill, watched
/// badges). Explicit color presets (`ember`, `glacier`, `forest`, `plum`,
/// `paper`) and custom themes retain their own chosen accent.
abstract final class InfuseStyle {
  /// Signature Infuse 8 warm orange for dark surfaces (contrast >= 7:1 on #111215).
  static const Color orange = Color(0xFFFF8C1A);

  /// Deeper Infuse orange for light surfaces (contrast >= 4.5:1 on white).
  static const Color orangeLight = Color(0xFFD96B00);

  /// Card corner radius matching Infuse 8 macOS artwork tiles.
  static const double cardRadius = 12;

  /// Sidebar destination pill radius (macOS native rounded-rect selection).
  static const double sidebarItemRadius = 10;

  /// Floating player HUD dock radius.
  static const double hudRadius = 22;

  /// Subtle specular rim border width.
  static const double rimWidth = 0.75;

  /// Effective interactive accent color for Infuse-styled controls.
  static Color accentOf(BuildContext context) {
    final t = Theme.of(context).extension<MonoTokens>();
    if (t != null && t.accent != t.text) return t.accent;
    return Theme.of(context).brightness == Brightness.dark ? orange : orangeLight;
  }

  /// Readable foreground drawn on top of [accentOf].
  static Color onAccentOf(BuildContext context) {
    final accent = accentOf(context);
    return ThemeData.estimateBrightnessForColor(accent) == Brightness.light ? const Color(0xFF111215) : Colors.white;
  }

  /// macOS translucent sidebar background color.
  static Color sidebarFill(BuildContext context) {
    final bg = Theme.of(context).extension<MonoTokens>()?.bg ?? Theme.of(context).scaffoldBackgroundColor;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (!isDark) return Color.alphaBlend(Colors.black.withValues(alpha: 0.03), bg);
    return Color.alphaBlend(Colors.white.withValues(alpha: 0.035), bg);
  }

  /// Specular rim border color for artwork cards and glass surfaces.
  static Color rimBorder(BuildContext context, {double alpha = 0.12}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return (isDark ? Colors.white : Colors.black).withValues(alpha: alpha);
  }

  /// Soft elevation shadow for floating HUDs and hovered artwork.
  static List<BoxShadow> floatingShadow({double opacity = 0.42, double blur = 28, double offsetY = 10}) => [
    BoxShadow(
      color: Colors.black.withValues(alpha: opacity),
      blurRadius: blur,
      offset: Offset(0, offsetY),
      spreadRadius: -2,
    ),
  ];
}

/// Frosted translucent glass surface modeled after Infuse 8 on macOS.
class InfuseGlass extends StatelessWidget {
  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final double blurSigma;
  final Color? fillColor;
  final Color? borderColor;
  final double borderWidth;
  final List<BoxShadow>? boxShadow;
  final bool enableBlur;

  const InfuseGlass({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(InfuseStyle.hudRadius)),
    this.padding,
    this.blurSigma = 24,
    this.fillColor,
    this.borderColor,
    this.borderWidth = 0.75,
    this.boxShadow,
    this.enableBlur = true,
  });

  @override
  Widget build(BuildContext context) {
    final fill = fillColor ?? const Color(0xB8181A20);
    final border = borderColor ?? Colors.white.withValues(alpha: 0.15);

    final decorated = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: borderRadius,
        border: Border.all(color: border, width: borderWidth),
      ),
      child: child,
    );

    final surface = ClipRRect(
      borderRadius: borderRadius,
      child: !enableBlur || blurSigma <= 0
          ? decorated
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
              child: decorated,
            ),
    );
    // The blur must be clipped to the dock, but the shadow extends beyond it.
    if (boxShadow == null) return surface;
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: borderRadius, boxShadow: boxShadow),
      child: surface,
    );
  }
}
