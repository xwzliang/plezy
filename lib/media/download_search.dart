import '../utils/search_relevance.dart';
import 'media_item.dart';
import 'media_kind.dart';

/// A route-local index. Reuse normalized fields across keystrokes and keep
/// the provider's ordering for ties within each relevance group.
class DownloadSearchIndex {
  DownloadSearchIndex(List<MediaItem> items) : _entries = items.map(_DownloadEntry.new).toList();

  final List<_DownloadEntry> _entries;
  static final _episodeCode = RegExp(r'^s(\d+)e(\d+)$');

  List<MediaItem> search(String query) {
    final text = normalizeSearchText(query);
    if (text.isEmpty) return const [];
    // Treat S2E3 and S02E03 as the same episode, without also matching E30.
    final terms = <String>[];
    String? episodeCode;
    for (final term in text.split(' ')) {
      final match = _episodeCode.firstMatch(term);
      if (match == null) {
        terms.add(term);
      } else {
        final season = int.tryParse(match[1]!);
        final episode = int.tryParse(match[2]!);
        if (season == null || episode == null) return const [];
        final code = 's${season}e$episode';
        if (episodeCode != null && episodeCode != code) return const [];
        episodeCode = code;
      }
    }
    final exact = <MediaItem>[];
    final prefix = <MediaItem>[];
    final title = <MediaItem>[];
    final related = <MediaItem>[];
    for (final entry in _entries) {
      if (episodeCode != null && entry.episodeCode != episodeCode) continue;
      if (entry.title == text) {
        exact.add(entry.item);
      } else if (entry.title.startsWith(text)) {
        prefix.add(entry.item);
      } else if (terms.every(entry.title.contains)) {
        title.add(entry.item);
      } else if (terms.every(entry.allFields.contains)) {
        related.add(entry.item);
      }
    }
    return [...exact, ...prefix, ...title, ...related];
  }
}

class _DownloadEntry {
  _DownloadEntry(this.item);

  final MediaItem item;
  late final String? episodeCode = item.kind == MediaKind.episode ? 's${item.parentIndex}e${item.index}' : null;
  late final String title = normalizeSearchText(item.title);
  late final String allFields = normalizeSearchText(
    [title, ?item.originalTitle, ?item.grandparentTitle, ?item.parentTitle, ?item.year?.toString()].join(' '),
  );
}
