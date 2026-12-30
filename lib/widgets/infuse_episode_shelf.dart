import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../focus/focusable_wrapper.dart';
import '../media/media_item.dart';
import '../media/media_item_types.dart';
import '../media/media_server_client.dart';
import '../mixins/context_menu_tap_mixin.dart';
import '../models/download_models.dart';
import '../providers/download_provider.dart';
import '../providers/watch_state_store.dart';
import '../services/settings_service.dart';
import '../theme/infuse_style.dart';
import '../theme/mono_tokens.dart';
import '../utils/formatters.dart';
import '../utils/media_quality_labels.dart';
import 'app_icon.dart';
import 'download_status_icon.dart';
import 'horizontal_scroll_with_arrows.dart';
import 'media_context_menu.dart';
import 'optimized_media_image.dart';
import 'placeholder_container.dart';
import 'settings_builder.dart';
import 'watched_indicator.dart';

/// Infuse 8-style horizontal episode carousel for desktop Show/Season detail.
///
/// Automatically scrolls on first load and on season switches so that the
/// first unwatched (or in-progress / on-deck) episode is centered in the
/// viewport, making it immediately obvious which episode to watch next.
class InfuseEpisodeShelf extends StatefulWidget {
  static const double cardWidth = 284;
  static const double cardGap = 16;
  static const double shelfHeight = 266;

  final List<MediaItem> episodes;
  final MediaServerClient? client;
  final bool isOffline;
  final String? onDeckItemId;
  final String? Function(MediaItem episode)? localPosterPathFor;
  final FocusNode? Function(MediaItem episode, int index)? focusNodeFor;
  final VoidCallback? onNavigateUpFromFirst;
  final ValueChanged<MediaItem> onEpisodeTap;
  final Future<void> Function(MediaItem source)? onRefresh;
  final Future<void> Function()? onListRefresh;
  final VoidCallback? onReachEnd;
  final Widget? tail;
  final bool isSelectionMode;
  final Set<String> selectedEpisodeKeys;

  const InfuseEpisodeShelf({
    super.key,
    required this.episodes,
    required this.client,
    required this.isOffline,
    this.onDeckItemId,
    this.localPosterPathFor,
    this.focusNodeFor,
    this.onNavigateUpFromFirst,
    required this.onEpisodeTap,
    this.onRefresh,
    this.onListRefresh,
    this.onReachEnd,
    this.tail,
    this.isSelectionMode = false,
    this.selectedEpisodeKeys = const {},
  });

  /// Picks the episode to highlight and center:
  /// 1. Explicit [onDeckItemId] if present in [episodes].
  /// 2. First in-progress episode (`hasActiveProgress`).
  /// 3. First unwatched episode (`!isWatched`).
  /// 4. Fallback to index 0 when all episodes are watched.
  static int targetEpisodeIndex(List<MediaItem> episodes, {String? onDeckItemId}) {
    if (episodes.isEmpty) return 0;
    if (onDeckItemId != null) {
      final onDeckIdx = episodes.indexWhere((ep) => ep.id == onDeckItemId);
      if (onDeckIdx != -1) return onDeckIdx;
    }
    final inProgressIdx = episodes.indexWhere((ep) => ep.hasActiveProgress);
    if (inProgressIdx != -1) return inProgressIdx;
    final unwatchedIdx = episodes.indexWhere((ep) => !ep.isWatched);
    if (unwatchedIdx != -1) return unwatchedIdx;
    return 0;
  }

  /// Computes the horizontal scroll offset that centers [index] inside a
  /// viewport of [viewportWidth], clamped to `[minScrollExtent, maxScrollExtent]`.
  static double centeredOffsetFor({
    required int index,
    required double viewportWidth,
    required double minScrollExtent,
    required double maxScrollExtent,
  }) {
    const itemExtent = cardWidth + cardGap;
    final itemCenter = index * itemExtent + (cardWidth / 2);
    return (itemCenter - viewportWidth / 2).clamp(minScrollExtent, maxScrollExtent);
  }

  @override
  State<InfuseEpisodeShelf> createState() => _InfuseEpisodeShelfState();
}

class _InfuseEpisodeShelfState extends State<InfuseEpisodeShelf> {
  final ScrollController _scrollController = ScrollController();
  String? _centeredListSignature;
  bool _userScrolled = false;

  String? get _listSignature {
    if (widget.episodes.isEmpty) return null;
    final first = widget.episodes.first;
    return '${first.parentId ?? ''}:${first.id}';
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _scheduleCenterTarget(animate: false);
  }

  @override
  void didUpdateWidget(covariant InfuseEpisodeShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_listSignature != _centeredListSignature) {
      _userScrolled = false;
      _scheduleCenterTarget(animate: _centeredListSignature != null);
    } else if (!_userScrolled && oldWidget.onDeckItemId != widget.onDeckItemId && widget.onDeckItemId != null) {
      _scheduleCenterTarget(animate: true);
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    final onReachEnd = widget.onReachEnd;
    if (onReachEnd == null || !_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.maxScrollExtent > 0 && pos.pixels >= pos.maxScrollExtent - 600) {
      onReachEnd();
    }
  }

  void _scheduleCenterTarget({required bool animate}) {
    final signature = _listSignature;
    if (signature == null) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      if (_listSignature != signature) return;
      _centeredListSignature = signature;

      final targetIdx = InfuseEpisodeShelf.targetEpisodeIndex(widget.episodes, onDeckItemId: widget.onDeckItemId);
      final pos = _scrollController.position;
      if (!pos.hasViewportDimension || pos.maxScrollExtent <= 0) return;

      final offset = InfuseEpisodeShelf.centeredOffsetFor(
        index: targetIdx,
        viewportWidth: pos.viewportDimension,
        minScrollExtent: pos.minScrollExtent,
        maxScrollExtent: pos.maxScrollExtent,
      );
      if (animate) {
        _scrollController.animateTo(offset, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
      } else {
        _scrollController.jumpTo(offset);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final targetIdx = InfuseEpisodeShelf.targetEpisodeIndex(widget.episodes, onDeckItemId: widget.onDeckItemId);
    final itemCount = widget.episodes.length + (widget.tail != null ? 1 : 0);

    return SettingValueBuilder<bool>(
      pref: SettingsService.hideSpoilers,
      builder: (context, hideSpoilers, _) => SizedBox(
        height: InfuseEpisodeShelf.shelfHeight,
        child: NotificationListener<UserScrollNotification>(
          onNotification: (notification) {
            if (notification.direction != ScrollDirection.idle) {
              _userScrolled = true;
            }
            return false;
          },
          child: HorizontalScrollWithArrows(
            controller: _scrollController,
            builder: (controller) => ListView.separated(
              controller: controller,
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              itemCount: itemCount,
              separatorBuilder: (_, _) => const SizedBox(width: InfuseEpisodeShelf.cardGap),
              itemBuilder: (context, index) {
                if (index == widget.episodes.length) {
                  return Center(child: widget.tail!);
                }
                final episode = widget.episodes[index];
                return InfuseEpisodeCard(
                  episode: episode,
                  client: widget.client,
                  isOffline: widget.isOffline,
                  isNextUp: index == targetIdx && !episode.isWatched,
                  hideSpoilers: hideSpoilers,
                  localPosterPath: widget.localPosterPathFor?.call(episode),
                  focusNode: widget.focusNodeFor?.call(episode, index),
                  onNavigateUp: index == 0 ? widget.onNavigateUpFromFirst : null,
                  onTap: () => widget.onEpisodeTap(episode),
                  onRefresh: widget.onRefresh,
                  onListRefresh: widget.onListRefresh,
                  isSelectionMode: widget.isSelectionMode,
                  isSelected: widget.selectedEpisodeKeys.contains(episode.globalKey),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class InfuseEpisodeCard extends StatefulWidget {
  final MediaItem episode;
  final MediaServerClient? client;
  final bool isOffline;
  final bool isNextUp;
  final bool hideSpoilers;
  final String? localPosterPath;
  final FocusNode? focusNode;
  final VoidCallback? onNavigateUp;
  final VoidCallback onTap;
  final Future<void> Function(MediaItem source)? onRefresh;
  final Future<void> Function()? onListRefresh;
  final bool isSelectionMode;
  final bool isSelected;

  const InfuseEpisodeCard({
    super.key,
    required this.episode,
    required this.client,
    required this.isOffline,
    required this.isNextUp,
    required this.hideSpoilers,
    this.localPosterPath,
    this.focusNode,
    this.onNavigateUp,
    required this.onTap,
    this.onRefresh,
    this.onListRefresh,
    this.isSelectionMode = false,
    this.isSelected = false,
  });

  @override
  State<InfuseEpisodeCard> createState() => _InfuseEpisodeCardState();
}

class _InfuseEpisodeCardState extends State<InfuseEpisodeCard> with ContextMenuTapMixin<InfuseEpisodeCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final episode = context.withFreshWatchState(widget.episode);
    final shouldBlur = widget.hideSpoilers && episode.shouldHideSpoiler;
    final accent = InfuseStyle.accentOf(context);
    final t = tokens(context);
    final qualityLabels = buildMediaQualityLabels(episode);
    final index = episode.index;
    final titleText = index != null ? '$index. ${episode.title ?? ''}' : (episode.title ?? '');

    final isHighlightedNextUp = !widget.isSelectionMode && widget.isNextUp;
    final borderColor = widget.isSelectionMode
        ? (widget.isSelected
              ? accent
              : (_hovered ? Colors.white.withValues(alpha: 0.4) : InfuseStyle.rimBorder(context, alpha: 0.18)))
        : (isHighlightedNextUp
              ? accent.withValues(alpha: _hovered ? 1.0 : 0.85)
              : (_hovered ? Colors.white.withValues(alpha: 0.34) : InfuseStyle.rimBorder(context, alpha: 0.12)));
    final borderWidth = widget.isSelectionMode
        ? (widget.isSelected ? 2.25 : (_hovered ? 1.25 : 0.75))
        : (isHighlightedNextUp ? 1.75 : (_hovered ? 1.25 : 0.75));

    return SizedBox(
      width: InfuseEpisodeShelf.cardWidth,
      child: MergeSemantics(
        child: FocusableWrapper(
          focusNode: widget.focusNode,
          enableLongPress: !widget.isSelectionMode,
          onNavigateUp: widget.onNavigateUp,
          onSelect: widget.onTap,
          onLongPress: widget.isSelectionMode ? null : showContextMenuFromTap,
          disableScale: true,
          child: MediaContextMenu(
            key: contextMenuKey,
            item: episode,
            onRefresh: widget.onRefresh,
            onListRefresh: widget.onListRefresh,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() => _hovered = false),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onTap,
                onTapDown: widget.isSelectionMode ? null : storeTapPosition,
                onLongPress: widget.isSelectionMode ? null : showContextMenuFromTap,
                onSecondaryTapDown: widget.isSelectionMode ? null : storeTapPosition,
                onSecondaryTap: widget.isSelectionMode ? null : showContextMenuFromTap,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedScale(
                      scale: _hovered ? 1.025 : 1.0,
                      duration: const Duration(milliseconds: 150),
                      curve: Curves.easeOutCubic,
                      child: DecoratedBox(
                        position: DecorationPosition.foreground,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(InfuseStyle.cardRadius),
                          border: Border.all(color: borderColor, width: borderWidth),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(InfuseStyle.cardRadius),
                          child: AspectRatio(
                            aspectRatio: 16 / 9,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                shouldBlur
                                    ? ClipRect(
                                        child: ImageFiltered(
                                          imageFilter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                                          child: _buildThumbnail(episode),
                                        ),
                                      )
                                    : _buildThumbnail(episode),
                                if (widget.isSelectionMode) ...[
                                  if (widget.isSelected) ColoredBox(color: accent.withValues(alpha: 0.18)),
                                  Positioned(
                                    top: 8,
                                    left: 8,
                                    child: _EpisodeSelectionBadge(selected: widget.isSelected, accent: accent),
                                  ),
                                ] else
                                  AnimatedOpacity(
                                    opacity: (_hovered || widget.isNextUp) ? 1.0 : 0.0,
                                    duration: const Duration(milliseconds: 140),
                                    child: Container(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          colors: [Colors.transparent, Colors.black.withValues(alpha: 0.35)],
                                        ),
                                      ),
                                      child: Center(
                                        child: Container(
                                          padding: const EdgeInsets.all(9),
                                          decoration: BoxDecoration(
                                            color: _hovered ? accent : const Color(0xAA111215),
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: Colors.white.withValues(alpha: 0.28),
                                              width: 0.75,
                                            ),
                                            boxShadow: InfuseStyle.floatingShadow(opacity: 0.35, blur: 12, offsetY: 4),
                                          ),
                                          child: AppIcon(
                                            Symbols.play_arrow_rounded,
                                            fill: 1,
                                            color: _hovered ? InfuseStyle.onAccentOf(context) : Colors.white,
                                            size: 22,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                WatchedIndicator(item: episode, size: WatchedIndicatorSize.compact),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Selector<DownloadProvider, ({DownloadStatus? status, bool isQueueing, double? progress})>(
                      selector: (_, p) {
                        final dp = p.getProgress(episode.globalKey);
                        return (
                          status: dp?.status,
                          isQueueing: p.isQueueing(episode.globalKey),
                          progress: dp?.progressPercent,
                        );
                      },
                      builder: (context, slice, _) {
                        Widget? downloadIcon;
                        if (!widget.isOffline && episode.serverId != null) {
                          if (slice.isQueueing) {
                            downloadIcon = DownloadQueueingSpinner(size: 12, color: t.textMuted);
                          } else if (slice.status != null) {
                            downloadIcon = DownloadStatusIcon(
                              status: slice.status!,
                              size: 12,
                              variant: DownloadStatusIconVariant.muted,
                              mutedBase: t.textMuted,
                              progress: slice.progress,
                            );
                          }
                        }
                        return Row(
                          children: [
                            if (downloadIcon != null) ...[downloadIcon, const SizedBox(width: 6)],
                            Expanded(
                              child: Text(
                                titleText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: (widget.isSelectionMode ? widget.isSelected : widget.isNextUp)
                                      ? accent
                                      : t.text,
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        if (episode.durationMs != null)
                          Text(
                            formatDurationTimestamp(Duration(milliseconds: episode.durationMs!)),
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: t.textMuted,
                              fontSize: 11.5,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        for (final label in qualityLabels.take(2))
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: t.text.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: InfuseStyle.rimBorder(context, alpha: 0.12), width: 0.5),
                              ),
                              child: Text(
                                label,
                                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                  color: t.textMuted,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (!shouldBlur && episode.summary != null && episode.summary!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        episode.summary!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: t.textMuted, fontSize: 12, height: 1.32),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildThumbnail(MediaItem episode) {
    if (widget.isOffline && widget.localPosterPath != null) {
      return OptimizedMediaImage.thumb(
        client: null,
        imagePath: null,
        localFilePath: widget.localPosterPath,
        fit: BoxFit.cover,
        errorWidget: (_, _, _) => const PlaceholderContainer(child: AppIcon(Symbols.movie_rounded, fill: 1, size: 32)),
      );
    }
    if (episode.thumbPath != null) {
      return OptimizedMediaImage.thumb(
        client: widget.client,
        imagePath: episode.thumbPath,
        fit: BoxFit.cover,
        placeholder: (_, _) => const PlaceholderContainer(),
        errorWidget: (_, _, _) => const PlaceholderContainer(child: AppIcon(Symbols.movie_rounded, fill: 1, size: 32)),
      );
    }
    return const PlaceholderContainer(child: AppIcon(Symbols.movie_rounded, fill: 1, size: 32));
  }
}

class _EpisodeSelectionBadge extends StatelessWidget {
  final bool selected;
  final Color accent;

  const _EpisodeSelectionBadge({required this.selected, required this.accent});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: selected ? accent : const Color(0x99111215),
        shape: BoxShape.circle,
        border: Border.all(color: selected ? Colors.white : Colors.white.withValues(alpha: 0.85), width: 1.75),
        boxShadow: InfuseStyle.floatingShadow(opacity: 0.3, blur: 6, offsetY: 2),
      ),
      child: selected ? AppIcon(Symbols.check_rounded, size: 15, color: InfuseStyle.onAccentOf(context)) : null,
    );
  }
}
