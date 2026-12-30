import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import '../media/ids.dart';
import '../media/media_item.dart';
import '../media/media_kind.dart';
import '../media/series_matcher.dart';
import '../providers/multi_server_provider.dart';
import '../utils/app_logger.dart';
import '../utils/platform_detector.dart';
import '../utils/video_player_navigation.dart';
import 'deep_links/deep_link.dart';
import 'deep_links/deep_link_launcher.dart';
import 'fullscreen_state_manager.dart';
import 'media_list_playback_launcher.dart';

/// Active profile session attached to [CliIpcService].
class CliIpcSession {
  const CliIpcSession({required this.handle});

  final Future<Map<String, Object?>> Function(Map<String, Object?> request) handle;
}

/// Local Unix-domain socket server allowing the `plezy` CLI to query shows
/// with fuzzy matching and start playback inside the running GUI window.
///
/// Protocol: one newline-terminated JSON object per connection; the server
/// replies with a single newline-terminated JSON object and closes the socket.
/// Bound to `<appSupportDir>/cli.sock` with mode `0600` (current user only).
class CliIpcService {
  CliIpcService._();

  static final CliIpcService instance = CliIpcService._();

  /// Socket file name inside the platform application support directory.
  static const socketFileName = 'cli.sock';

  /// Default socket wait timeout when servers are still connecting after launch.
  static const serverWaitTimeout = Duration(seconds: 20);

  ServerSocket? _server;
  String? _socketPath;
  CliIpcSession? _session;
  Future<void>? _starting;
  bool _disposed = false;

  String? get socketPath => _socketPath;

  /// Attaches [session] and ensures the local socket is listening on desktop.
  void attach(CliIpcSession session) {
    if (!(Platform.isMacOS || Platform.isLinux)) return;
    _disposed = false;
    _session = session;
    unawaited(_ensureStarted());
  }

  /// Detaches [session] and closes the socket when no session remains.
  void detach(CliIpcSession session) {
    if (!identical(_session, session)) return;
    _session = null;
    unawaited(stop());
  }

  /// Resolves the socket path used by both GUI and CLI.
  static Future<String> resolveSocketPath() async {
    final dir = await getApplicationSupportDirectory();
    return p.join(dir.path, socketFileName);
  }

  Future<void> _ensureStarted() {
    if (_server != null) return Future.value();
    return _starting ??= _start().whenComplete(() => _starting = null);
  }

  Future<void> _start() async {
    if (_disposed) return;
    try {
      final path = await resolveSocketPath();
      final dir = Directory(p.dirname(path));
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }

      // macOS limits AF_UNIX sun_path to 104 bytes (Linux ~108).
      if (utf8.encode(path).length >= 100) {
        appLogger.w('CLI IPC socket path too long ($path); skipping bind');
        return;
      }

      final file = File(path);
      if (file.existsSync()) {
        try {
          file.deleteSync();
        } catch (e) {
          appLogger.w('CLI IPC could not remove stale socket $path', error: e);
        }
      }

      final address = InternetAddress(path, type: InternetAddressType.unix);
      final server = await ServerSocket.bind(address, 0, shared: false);
      if (_disposed || _session == null) {
        await server.close();
        try {
          if (File(path).existsSync()) File(path).deleteSync();
        } catch (_) {}
        return;
      }

      try {
        await Process.run('chmod', ['600', path]);
      } catch (e) {
        appLogger.w('CLI IPC chmod 600 failed for $path', error: e);
      }

      _server = server;
      _socketPath = path;
      server.listen(
        _handleClient,
        onError: (Object error, StackTrace stackTrace) {
          appLogger.w('CLI IPC server error', error: error, stackTrace: stackTrace);
        },
        cancelOnError: false,
      );
      appLogger.i('CLI IPC listening on $path');
    } catch (e, stackTrace) {
      appLogger.w('CLI IPC failed to start', error: e, stackTrace: stackTrace);
    }
  }

  Future<void> stop() async {
    _disposed = true;
    final server = _server;
    final path = _socketPath;
    _server = null;
    _socketPath = null;
    if (server != null) {
      try {
        await server.close();
      } catch (_) {}
    }
    if (path != null) {
      try {
        final file = File(path);
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
    }
  }

  Future<void> _handleClient(Socket socket) async {
    try {
      final line = await utf8.decoder
          .bind(socket)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 10));

      final decoded = jsonDecode(line);
      if (decoded is! Map<String, dynamic>) {
        await _send(socket, {'ok': false, 'error': 'invalid_request', 'message': 'Expected a JSON object.'});
        return;
      }

      final request = Map<String, Object?>.from(decoded);
      final command = request['command'];
      if (command == 'ping') {
        await _send(socket, {'ok': true, 'action': 'ping', 'ready': _session != null});
        return;
      }

      final session = _session;
      if (session == null) {
        await _send(socket, {'ok': false, 'error': 'not_ready', 'message': 'Plezy profile session is not ready yet.'});
        return;
      }

      final response = await session.handle(request);
      await _send(socket, response);
    } catch (e, stackTrace) {
      appLogger.w('CLI IPC request failed', error: e, stackTrace: stackTrace);
      try {
        await _send(socket, {'ok': false, 'error': 'internal_error', 'message': e.toString()});
      } catch (_) {}
    } finally {
      try {
        await socket.close();
      } catch (_) {}
    }
  }

  Future<void> _send(Socket socket, Map<String, Object?> payload) async {
    socket.write('${jsonEncode(payload)}\n');
    await socket.flush();
  }
}

/// Handles a parsed CLI IPC JSON command against the active [BuildContext].
Future<Map<String, Object?>> handleCliIpcCommand(
  BuildContext context,
  Map<String, Object?> request, {
  required bool isOffline,
}) async {
  final command = (request['command'] as String? ?? 'play').trim().toLowerCase();
  if (command == 'ping') {
    return {'ok': true, 'action': 'ping', 'ready': true};
  }
  if (command != 'play' && command != 'search') {
    return {'ok': false, 'error': 'unknown_command', 'message': 'Unknown command "$command".'};
  }

  final query = (request['query'] as String? ?? '').trim();
  if (query.isEmpty) {
    return {'ok': false, 'error': 'missing_query', 'message': 'A series name is required.'};
  }

  final serverRaw = (request['server'] as String?)?.trim();
  final serverId = (serverRaw == null || serverRaw.isEmpty) ? null : ServerId(serverRaw);
  final modeRaw = (request['mode'] as String? ?? 'next').trim().toLowerCase();
  final mode = switch (modeRaw) {
    'next' => PlayMode.next,
    'newest' || 'latest' => PlayMode.newest,
    'shuffle' => PlayMode.shuffle,
    _ => null,
  };
  if (mode == null) {
    return {'ok': false, 'error': 'invalid_mode', 'message': 'Invalid mode "$modeRaw" (use next, newest, or shuffle).'};
  }
  final dryRun = request['dryRun'] == true;
  final fullscreen = request['fullscreen'] != false;
  final limit = (request['limit'] is int && (request['limit'] as int) > 0) ? (request['limit'] as int) : 5;

  if (isOffline) {
    return {'ok': false, 'error': 'offline', 'message': 'Plezy is currently in offline mode.'};
  }

  final multiServer = context.read<MultiServerProvider>();
  bool serversReady() => serverId == null
      ? multiServer.hasConnectedServers
      : multiServer.isServerOnline(serverId) && multiServer.getClientForServer(serverId) != null;

  final ready = await waitForServers(multiServer, serversReady, timeout: CliIpcService.serverWaitTimeout);
  if (!ready || !context.mounted) {
    return {
      'ok': false,
      'error': 'server_unavailable',
      'message': serverId == null ? 'No media servers are connected yet.' : 'Server "$serverId" is not connected.',
    };
  }

  final candidates = await collectFuzzySeriesCandidates(
    multiServer,
    query,
    serverId: serverId,
    forceFullScan: command == 'search',
  );
  final matches = matchSeriesByName(candidates, query, limit: limit);
  final serializedMatches = [for (final m in matches) _serializeShowMatch(m)];

  if (command == 'search') {
    return {'ok': true, 'action': 'search', 'query': query, 'matches': serializedMatches};
  }

  if (matches.isEmpty) {
    return {'ok': false, 'error': 'not_found', 'message': 'No series matched "$query".', 'matches': const []};
  }

  final bestMatch = matches.first;
  final show = bestMatch.show;
  final showServerId = serverIdOrNull(show.serverId);
  final client = showServerId == null ? null : multiServer.getClientForServer(showServerId);
  if (client == null || showServerId == null) {
    return {
      'ok': false,
      'error': 'server_unavailable',
      'message': 'Server for "${show.title ?? show.id}" is unavailable.',
      'matches': serializedMatches,
    };
  }

  if (mode == PlayMode.shuffle) {
    if (!dryRun) {
      await _bringWindowToFront();
      if (context.mounted) {
        unawaited(MediaListPlaybackLauncher.forItem(context, show).launchShuffledShow(metadata: show));
        if (fullscreen) _scheduleEnterFullscreen();
      }
    }
    return {
      'ok': true,
      'action': 'play',
      'mode': mode.name,
      'dryRun': dryRun,
      'fullscreen': fullscreen,
      'show': _serializeShowMatch(bestMatch),
      'matches': serializedMatches,
    };
  }

  MediaItem? onDeckEpisode;
  if (mode == PlayMode.next) {
    try {
      final result = await client.fetchItemWithOnDeck(show.id);
      onDeckEpisode = result.onDeckEpisode;
    } catch (e, stackTrace) {
      appLogger.w('CLI IPC on-deck lookup failed for ${show.id}', error: e, stackTrace: stackTrace);
    }
  }

  MediaItem? episode;
  if (mode == PlayMode.next && onDeckEpisode != null) {
    episode = onDeckEpisode.serverId == null ? onDeckEpisode.copyWith(serverId: showServerId) : onDeckEpisode;
  } else {
    try {
      final descendants = await client.fetchPlayableDescendants(show.id);
      final picked = pickLatestUnwatchedEpisode(
        descendants,
        onDeckEpisode: mode == PlayMode.next ? onDeckEpisode : null,
        newest: mode == PlayMode.newest,
      );
      episode = picked == null ? null : (picked.serverId == null ? picked.copyWith(serverId: showServerId) : picked);
    } catch (e, stackTrace) {
      appLogger.w('CLI IPC fetching episodes failed for ${show.id}', error: e, stackTrace: stackTrace);
      return {
        'ok': false,
        'error': 'episodes_unavailable',
        'message': 'Could not fetch episodes for "${show.title ?? show.id}".',
        'show': _serializeShowMatch(bestMatch),
        'matches': serializedMatches,
      };
    }
  }

  if (episode == null || episode.kind != MediaKind.episode) {
    return {
      'ok': false,
      'error': 'no_episodes',
      'message': 'No playable episodes found for "${show.title ?? show.id}".',
      'show': _serializeShowMatch(bestMatch),
      'matches': serializedMatches,
    };
  }

  if (!dryRun) {
    await _bringWindowToFront();
    if (context.mounted) {
      unawaited(navigateToVideoPlayer(context, metadata: episode, isOffline: false));
      if (fullscreen) _scheduleEnterFullscreen();
    }
  }

  return {
    'ok': true,
    'action': 'play',
    'mode': mode.name,
    'dryRun': dryRun,
    'fullscreen': fullscreen,
    'show': _serializeShowMatch(bestMatch),
    'episode': _serializeEpisode(episode),
    'matches': serializedMatches,
  };
}

Map<String, Object?> _serializeShowMatch(SeriesMatch match) {
  final show = match.show;
  return {
    'id': show.id,
    'title': show.title ?? show.id,
    'year': show.year,
    'serverId': show.serverId,
    'serverName': show.serverName,
    'score': double.parse(match.score.toStringAsFixed(3)),
  };
}

Map<String, Object?> _serializeEpisode(MediaItem episode) {
  final season = episode.parentIndex;
  final number = episode.index;
  final code = (season != null && number != null)
      ? 'S${season.toString().padLeft(2, '0')}E${number.toString().padLeft(2, '0')}'
      : null;
  return {
    'id': episode.id,
    'title': episode.title ?? episode.id,
    'season': season,
    'episode': number,
    'code': code,
    'watched': episode.isWatched,
    'inProgress': episode.hasActiveProgress,
  };
}

Future<void> _bringWindowToFront() async {
  if (!PlatformDetector.isDesktopOS()) return;
  try {
    await windowManager.show();
    await windowManager.focus();
  } catch (e) {
    appLogger.d('CLI IPC could not focus window: $e');
  }
}

void _scheduleEnterFullscreen() {
  if (!PlatformDetector.isDesktopOS()) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(FullscreenStateManager().enterFullscreen());
  });
}
