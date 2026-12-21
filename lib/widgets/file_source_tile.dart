import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../file_sources/file_source.dart';
import '../file_sources/video_thumbnails.dart';
import '../i18n/strings.g.dart';
import '../theme/infuse_style.dart';
import 'app_icon.dart';
import 'app_menu.dart';
import 'focusable_popup_menu_button.dart';
import 'video_thumbnail.dart';

/// A saved server, share or device location. Only servers have a live status.
class FileSourceTile extends StatelessWidget {
  final String name;
  final String type;
  final String? detail;
  final bool? connected;
  final bool list;
  final ({FileSource file, VideoThumbnails<FileSource> thumbnails})? preview;
  final Widget Function(double size, Color color) icon;
  final ValueChanged<BuildContext> onOpen;
  final List<AppMenuEntry<String>> actions;
  final ValueChanged<String> onSelected;

  const FileSourceTile({
    super.key,
    required this.name,
    required this.type,
    required this.detail,
    this.connected,
    this.preview,
    required this.list,
    required this.icon,
    required this.onOpen,
    required this.actions,
    required this.onSelected,
  });

  static double captionHeight(TextScaler scaler) => 18 + scaler.scale(15) * 1.4 + scaler.scale(13) * 1.4;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accent = InfuseStyle.accentOf(context);
    final online = connected;
    final status = online == null
        ? type
        : online
        ? t.watchTogether.connected
        : t.watchTogether.disconnected;
    final caption = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 15, height: 1.4, fontWeight: FontWeight.w600, color: scheme.onSurface),
        ),
        const SizedBox(height: 3),
        Row(
          children: [
            if (online != null) ...[
              DecoratedBox(
                decoration: BoxDecoration(
                  color: online ? const Color(0xFF36BD82) : scheme.onSurface.withValues(alpha: .45),
                  shape: BoxShape.circle,
                ),
                child: const SizedBox.square(dimension: 7),
              ),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                list && detail != null ? '$status  ·  $detail' : status,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(fontSize: 13, height: 1.4),
              ),
            ),
          ],
        ),
      ],
    );
    final menu = FocusablePopupMenuButton<String>(
      tooltip: t.profiles.manage,
      semanticLabel: '${t.profiles.manage} $name',
      anchorAlignment: AppMenuAnchorAlignment.end,
      icon: AppIcon(Symbols.more_horiz_rounded, size: 21, color: scheme.onSurface.withValues(alpha: .75)),
      onSelected: onSelected,
      itemBuilder: (_) => actions,
    );
    final radius = BorderRadius.circular(list ? 12 : 16);
    final placeholder = Ink(
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(scheme.onSurface.withValues(alpha: .09), theme.scaffoldBackgroundColor),
            Color.alphaBlend(scheme.onSurface.withValues(alpha: .045), theme.scaffoldBackgroundColor),
          ],
        ),
        border: Border.all(color: InfuseStyle.rimBorder(context, alpha: .06)),
      ),
      child: Center(child: icon(list ? 27 : 54, accent)),
    );
    final video = preview;
    final art = video == null
        ? placeholder
        : VideoThumbnail(file: video.file, thumbnails: video.thumbnails, radius: radius, fallback: placeholder);
    return Material(
      type: MaterialType.transparency,
      child: Tooltip(
        message: [name, type, if (detail != null) detail].join('\n'),
        excludeFromSemantics: true,
        waitDuration: const Duration(milliseconds: 650),
        child: InkWell(
          borderRadius: radius,
          onTap: () => onOpen(context),
          hoverColor: scheme.onSurface.withValues(alpha: .055),
          focusColor: accent.withValues(alpha: .22),
          child: list
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                  child: Row(
                    children: [
                      SizedBox.square(dimension: 54, child: art),
                      const SizedBox(width: 16),
                      Expanded(child: caption),
                      menu,
                    ],
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          art,
                          PositionedDirectional(
                            top: 2,
                            end: 2,
                            child: video == null
                                ? menu
                                : Material(
                                    color: theme.scaffoldBackgroundColor.withValues(alpha: .75),
                                    shape: const CircleBorder(),
                                    child: menu,
                                  ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      height: captionHeight(MediaQuery.textScalerOf(context)),
                      child: Padding(padding: const EdgeInsetsDirectional.only(top: 10, start: 2), child: caption),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
