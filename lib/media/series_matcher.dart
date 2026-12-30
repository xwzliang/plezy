import 'dart:math' as math;

import 'episode_collection.dart';
import 'media_item.dart';
import 'media_kind.dart';

/// A TV series matched against a user query.
class SeriesMatch {
  final MediaItem show;

  /// Normalized match score in `[0.0, 1.0]`.
  final double score;

  const SeriesMatch({required this.show, required this.score});
}

/// Normalizes [text] for case- and punctuation-insensitive matching.
String normalizeSeriesText(String text) {
  final lower = text.toLowerCase().trim();
  if (lower.isEmpty) return '';
  final replaced = lower.replaceAll(_separatorPattern, ' ');
  return replaced.replaceAll(_whitespacePattern, ' ').trim();
}

String _stripLeadingArticle(String normalized) {
  for (final article in const ['the ', 'a ', 'an ']) {
    if (normalized.startsWith(article) && normalized.length > article.length) {
      return normalized.substring(article.length);
    }
  }
  return normalized;
}

/// Computes a fuzzy similarity score in `[0.0, 1.0]` between [query] and
/// [candidate], checking exact, article-stripped, prefix, substring, acronym,
/// token-level fuzzy, ordered subsequence, and Levenshtein similarity.
double scoreFuzzyTitle(String query, String candidate) {
  final q = normalizeSeriesText(query);
  final c = normalizeSeriesText(candidate);
  if (q.isEmpty || c.isEmpty) return 0.0;
  if (q == c) return 1.0;

  final qNoArt = _stripLeadingArticle(q);
  final cNoArt = _stripLeadingArticle(c);
  if (qNoArt == cNoArt) return 0.97;

  var best = 0.0;

  // Prefix match (against raw or article-stripped title).
  if (c.startsWith(q)) {
    best = math.max(best, 0.88 + 0.07 * (q.length / c.length));
  } else if (cNoArt.startsWith(qNoArt)) {
    best = math.max(best, 0.86 + 0.07 * (qNoArt.length / cNoArt.length));
  }

  // Substring match (word-boundary bonus when matched at start of a token).
  final subIdx = c.indexOf(q);
  if (subIdx >= 0) {
    final atWordStart = subIdx == 0 || c[subIdx - 1] == ' ';
    final ratio = q.length / c.length;
    final subScore = (atWordStart ? 0.80 : 0.72) + 0.07 * ratio;
    best = math.max(best, subScore);
  }

  final qTokens = qNoArt.split(' ').where((t) => t.isNotEmpty).toList(growable: false);
  final cTokens = cNoArt.split(' ').where((t) => t.isNotEmpty).toList(growable: false);

  // Acronym / initials match (e.g. "bb" -> "Breaking Bad", "aot" -> "Attack on Titan").
  if (q.length >= 2 && cTokens.length >= 2) {
    final acronym = cTokens.map((t) => t[0]).join();
    if (q == acronym || qNoArt == acronym) {
      best = math.max(best, 0.76);
    } else if (acronym.startsWith(q) && q.length >= 2) {
      best = math.max(best, 0.66 + 0.08 * (q.length / acronym.length));
    }
  }

  // Token-level fuzzy match: every query token looks for its best candidate token.
  if (qTokens.isNotEmpty && cTokens.isNotEmpty) {
    var totalTokenScore = 0.0;
    var strongMatches = 0;
    for (final qt in qTokens) {
      var tokenBest = 0.0;
      for (final ct in cTokens) {
        if (qt == ct) {
          tokenBest = 1.0;
          break;
        }
        if (ct.startsWith(qt)) {
          tokenBest = math.max(tokenBest, 0.88 + 0.1 * (qt.length / ct.length));
        } else if (ct.contains(qt) && qt.length >= 2) {
          tokenBest = math.max(tokenBest, 0.75 + 0.1 * (qt.length / ct.length));
        } else {
          final sim = _normalizedSimilarity(qt, ct);
          final sub = _subsequenceScore(qt, ct);
          tokenBest = math.max(tokenBest, math.max(sim, sub * 0.82));
        }
      }
      if (tokenBest >= 0.55) strongMatches++;
      totalTokenScore += tokenBest;
    }
    final avg = totalTokenScore / qTokens.length;
    if (strongMatches == qTokens.length) {
      // Reward matching more of the title's tokens.
      final coverage = math.min(1.0, qTokens.length / cTokens.length);
      best = math.max(best, 0.52 + 0.30 * avg + 0.08 * coverage);
    } else {
      best = math.max(best, avg * 0.65);
    }
  }

  // Full-string similarity (handles typos without spaces or shifted letters).
  final fullSim = _normalizedSimilarity(qNoArt, cNoArt);
  best = math.max(best, fullSim * 0.88);

  // Ordered subsequence score across compact strings (handles "brkngbd" -> "breakingbad").
  final qCompact = qNoArt.replaceAll(' ', '');
  final cCompact = cNoArt.replaceAll(' ', '');
  if (qCompact.length >= 3 && qCompact.length <= cCompact.length) {
    final sub = _subsequenceScore(qCompact, cCompact);
    if (sub > 0) {
      best = math.max(best, 0.42 + 0.36 * sub);
    }
  }

  return best.clamp(0.0, 1.0);
}

/// Scores [show] against [query] across its title, original title, and sort title.
double scoreSeriesQuery(String query, MediaItem show) {
  final candidates = <String>[
    if (show.title case final t? when t.isNotEmpty) t,
    if (show.originalTitle case final t? when t.isNotEmpty) t,
    if (show.titleSort case final t? when t.isNotEmpty) t,
  ];
  var best = 0.0;
  for (final candidate in candidates) {
    best = math.max(best, scoreFuzzyTitle(query, candidate));
  }
  return best;
}

/// Matches and ranks TV shows from [shows] against [query].
/// Deduplicates by [MediaItem.globalKey], keeps matches scoring at least
/// [minScore], and returns up to [limit] results best-first.
List<SeriesMatch> matchSeriesByName(List<MediaItem> shows, String query, {double minScore = 0.45, int limit = 10}) {
  if (query.trim().isEmpty) return const [];
  final bestByKey = <String, SeriesMatch>{};

  for (final show in shows) {
    if (show.kind != MediaKind.show) continue;
    final score = scoreSeriesQuery(query, show);
    if (score < minScore) continue;
    final key = show.globalKey;
    final existing = bestByKey[key];
    if (existing == null || score > existing.score) {
      bestByKey[key] = SeriesMatch(show: show, score: score);
    }
  }

  final normQuery = normalizeSeriesText(query);
  final matches = bestByKey.values.toList();
  matches.sort((a, b) {
    final scoreDiff = b.score - a.score;
    if (scoreDiff.abs() > 1e-4) return scoreDiff > 0 ? 1 : -1;

    // Prefer recently watched series on a tie.
    final viewedDiff = (b.show.lastViewedAt ?? 0).compareTo(a.show.lastViewedAt ?? 0);
    if (viewedDiff != 0) return viewedDiff;

    // Prefer closer title length to the query.
    final aLen = (normalizeSeriesText(a.show.title ?? '').length - normQuery.length).abs();
    final bLen = (normalizeSeriesText(b.show.title ?? '').length - normQuery.length).abs();
    if (aLen != bLen) return aLen.compareTo(bLen);

    return (a.show.title ?? '').toLowerCase().compareTo((b.show.title ?? '').toLowerCase());
  });

  if (limit <= 0 || matches.length <= limit) return matches;
  return matches.sublist(0, limit);
}

/// Selects the episode to play for a series.
///
/// - When [newest] is `false` (default): prefers [onDeckEpisode] (On Deck /
///   Next Up), otherwise the first unwatched or in-progress episode in watch
///   order (specials last), otherwise the first episode.
/// - When [newest] is `true`: picks the highest-numbered / most recently
///   aired unwatched or in-progress episode (specials last), otherwise the
///   last episode.
MediaItem? pickLatestUnwatchedEpisode(List<MediaItem> episodes, {MediaItem? onDeckEpisode, bool newest = false}) {
  final ordered = episodes.where((e) => e.kind == MediaKind.episode).toList()..sort(compareEpisodesSpecialsLast);

  if (newest) {
    final unwatched = ordered.where((e) => e.isUnwatchedOrInProgress).toList();
    final unwatchedRegular = unwatched.where((e) => !isSpecialSeasonNumber(e.parentIndex)).toList();
    if (unwatchedRegular.isNotEmpty) return unwatchedRegular.last;
    if (unwatched.isNotEmpty) return unwatched.last;
    final regular = ordered.where((e) => !isSpecialSeasonNumber(e.parentIndex)).toList();
    return regular.lastOrNull ?? ordered.lastOrNull ?? onDeckEpisode;
  }

  if (onDeckEpisode != null) return onDeckEpisode;
  return firstUnwatchedEpisode(ordered) ?? ordered.firstOrNull;
}

double _normalizedSimilarity(String a, String b) {
  final maxLen = math.max(a.length, b.length);
  if (maxLen == 0) return 1.0;
  final dist = _levenshteinDistance(a, b);
  return 1.0 - (dist / maxLen);
}

int _levenshteinDistance(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;

  var prev = List<int>.generate(b.length + 1, (i) => i);
  var curr = List<int>.filled(b.length + 1, 0);

  for (var i = 0; i < a.length; i++) {
    curr[0] = i + 1;
    final ca = a.codeUnitAt(i);
    for (var j = 0; j < b.length; j++) {
      final cost = ca == b.codeUnitAt(j) ? 0 : 1;
      final del = prev[j + 1] + 1;
      final ins = curr[j] + 1;
      final sub = prev[j] + cost;
      var minVal = del < ins ? del : ins;
      if (sub < minVal) minVal = sub;
      curr[j + 1] = minVal;
    }
    final tmp = prev;
    prev = curr;
    curr = tmp;
  }
  return prev[b.length];
}

/// Returns a score in `(0, 1]` if every character in [needle] appears in order
/// within [haystack], else `0.0`. Tighter spans and earlier matches score higher.
double _subsequenceScore(String needle, String haystack) {
  if (needle.isEmpty || needle.length > haystack.length) return 0.0;
  var ni = 0;
  var firstMatch = -1;
  var lastMatch = -1;
  for (var hi = 0; hi < haystack.length && ni < needle.length; hi++) {
    if (haystack.codeUnitAt(hi) == needle.codeUnitAt(ni)) {
      if (firstMatch == -1) firstMatch = hi;
      lastMatch = hi;
      ni++;
    }
  }
  if (ni != needle.length) return 0.0;
  final span = (lastMatch - firstMatch + 1);
  final compactness = needle.length / span;
  final lengthRatio = needle.length / haystack.length;
  final prefixBonus = firstMatch == 0 ? 0.15 : 0.0;
  return (0.55 * compactness + 0.30 * lengthRatio + prefixBonus).clamp(0.0, 1.0);
}

final _separatorPattern = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
final _whitespacePattern = RegExp(r'\s+');
