import 'package:flutter/widgets.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../i18n/strings.g.dart';
import '../../media/download_search.dart';
import '../../media/media_item.dart';
import '../../media/media_kind.dart';
import '../../providers/download_provider.dart';
import '../../services/music/music_playback_service.dart';
import '../../services/settings_service.dart';
import '../../utils/focus_utils.dart';
import '../../utils/music_navigation.dart';
import '../../widgets/focusable_media_card.dart';
import '../../widgets/focused_scroll_scaffold.dart';
import '../../widgets/music/mini_player.dart';
import '../../widgets/search_input_field.dart';
import '../libraries/state_messages.dart';

/// Local search stays live as downloads finish or are removed. Progress-only
/// notifications leave the selected list unchanged and retain the index.
class DownloadsSearchScreen extends StatefulWidget {
  const DownloadsSearchScreen({super.key});

  @override
  State<DownloadsSearchScreen> createState() => _DownloadsSearchScreenState();
}

class _DownloadsSearchScreenState extends State<DownloadsSearchScreen> {
  final _controller = TextEditingController();
  final _query = ValueNotifier('');
  final _input = FocusNode(debugLabel: 'DownloadsSearchInput');
  final _first = FocusNode(debugLabel: 'DownloadsSearchFirstResult');

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => _query.value = _controller.text.trim());
    FocusUtils.requestFocusAfterBuild(this, _input);
  }

  @override
  void dispose() {
    _controller.dispose();
    _query.dispose();
    _input.dispose();
    _first.dispose();
    super.dispose();
  }

  void _focusFirstResult() {
    // Submitting can precede the rebuild for the final keystroke. Never
    // queue a focus request on a detached node after an empty search.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _first.parent != null) _first.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Selector<DownloadProvider, List<MediaItem>>(
      selector: (_, provider) => provider.searchableDownloads,
      builder: (context, items, _) {
        final index = DownloadSearchIndex(items);
        final multipleServers = items.map((item) => item.serverId).toSet().length > 1;
        return ValueListenableBuilder(
          valueListenable: _query,
          builder: (context, query, _) {
            final results = index.search(query);
            return FocusedScrollScaffold(
              title: Text(t.explore.searchHint(source: t.downloads.title)),
              slivers: [
                SliverToBoxAdapter(
                  child: SearchInputField(
                    controller: _controller,
                    focusNode: _input,
                    debugLabel: 'DownloadsSearch',
                    hintText: t.search.hint,
                    onNavigateDown: results.isEmpty ? null : _first.requestFocus,
                    onSubmit: _focusFirstResult,
                  ),
                ),
                if (items.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: StateMessageWidget(message: t.downloads.noDownloads, icon: Symbols.download_rounded),
                  )
                else if (query.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: StateMessageWidget(
                      message: t.search.searchYourMedia,
                      subtitle: [t.downloads.movies, t.downloads.tvShows, t.downloads.music].join(' · '),
                      icon: Symbols.search_rounded,
                    ),
                  )
                else if (results.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: StateMessageWidget(
                      message: t.messages.noResultsFound,
                      subtitle: t.search.tryDifferentTerm,
                      icon: Symbols.search_off_rounded,
                    ),
                  )
                else
                  _results(context, results, multipleServers),
              ],
            );
          },
        );
      },
    );
  }

  Widget _results(BuildContext context, List<MediaItem> results, bool multipleServers) {
    final bottomInset = context.watch<MiniPlayerInsetController?>()?.overlayHeight ?? 0;
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset + 16),
      sliver: SliverList.builder(
        itemCount: results.length,
        itemBuilder: (context, index) {
          final item = results[index];
          return FocusableMediaCard(
            key: ValueKey(item.globalKey),
            item: item,
            isOffline: true,
            viewModeOverride: ViewMode.list,
            disableScale: true,
            showServerName: multipleServers,
            focusNode: index == 0 ? _first : null,
            onNavigateUp: index == 0 ? _input.requestFocus : null,
            // The generic track action fetches album siblings from a server.
            // Queue the matching local tracks instead, starting at this row.
            onTap: item.kind == MediaKind.track
                ? () => playTracks(
                    context,
                    tracks: results.where((row) => row.kind == MediaKind.track).toList(),
                    startTrack: item,
                    playContext: MusicPlayContext(title: t.downloads.title, kind: MusicPlayContextKind.tracks),
                    offline: true,
                  )
                : null,
          );
        },
      ),
    );
  }
}
