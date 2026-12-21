import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../file_sources/file_source.dart';
import '../file_sources/video_thumbnails.dart';
import 'app_icon.dart';
import 'video_thumbnail.dart';

/// Reserve identical space for a frame and its fallback to avoid layout shifts.
class FileEntryArt extends StatelessWidget {
  final FileEntry entry;
  final bool compact;
  final VideoThumbnails<FileEntry> thumbnails;

  const FileEntryArt({super.key, required this.entry, required this.thumbnails, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final width = compact ? 40.0 : 116.0;
    return ExcludeSemantics(
      child: entry.folder
          ? SizedBox(
              width: width,
              height: width * .75,
              child: CustomPaint(
                painter: const _FolderPainter(),
                child: Align(
                  alignment: const Alignment(0, .36),
                  child: AppIcon(
                    _folderSymbol(entry.name),
                    size: width * .29,
                    weight: 500,
                    color: const Color(0x70793A00),
                    shadows: const [Shadow(color: Color(0x50FFF5CE), offset: Offset(0, 1))],
                  ),
                ),
              ),
            )
          : entry.isAudio
          ? _MediaArt(audio: true, compact: compact)
          : SizedBox(
              width: compact ? 80 : 156,
              height: compact ? 45 : 88,
              child: VideoThumbnail(
                thumbnails: thumbnails,
                file: entry,
                radius: BorderRadius.circular(compact ? 8 : 14),
                fallback: _MediaArt(audio: false, compact: compact),
              ),
            ),
    );
  }

  // Only decorate unambiguous folder names. A title that contains "music"
  // or "movie" somewhere in the middle may be an entirely different thing.
  IconData? _folderSymbol(String name) => switch (name.trim().toLowerCase()) {
    'movies' || 'films' || 'movie' || 'videos' || '电影' || '電影' || '视频' || '影片' => Symbols.movie_rounded,
    'tv' || 'shows' || 'tv shows' || 'series' || '电视剧' || '電視劇' => Symbols.live_tv_rounded,
    'music' || 'audio' || '音乐' || '音樂' => Symbols.music_note_rounded,
    'pictures' || 'photos' || 'images' || '照片' || '图片' || '圖片' => Symbols.photo_library_rounded,
    'games' || '游戏' || '遊戲' => Symbols.sports_esports_rounded,
    'downloads' || '下载' || '下載' => Symbols.download_rounded,
    'books' || '图书' || '圖書' => Symbols.menu_book_rounded,
    'shared' || '共享' => Symbols.group_rounded,
    'backup' || 'backups' || '备份' || '備份' => Symbols.history_rounded,
    _ => null,
  };
}

class _FolderPainter extends CustomPainter {
  const _FolderPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 120, size.height / 90);
    final back = Path()
      ..moveTo(3, 14)
      ..quadraticBezierTo(3, 4, 13, 4)
      ..lineTo(42, 4)
      ..cubicTo(49, 4, 50, 13, 58, 13)
      ..lineTo(107, 13)
      ..quadraticBezierTo(117, 13, 117, 23)
      ..lineTo(115, 77)
      ..quadraticBezierTo(115, 86, 106, 86)
      ..lineTo(14, 86)
      ..quadraticBezierTo(5, 86, 5, 77)
      ..close();
    const rear = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xFFFFB835), Color(0xFFD76A0A), Color(0xFFBA5300)],
      stops: [0, .29, 1],
    );
    canvas.drawPath(back, Paint()..shader = rear.createShader(back.getBounds()));
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTRB(9, 19, 111, 63), const Radius.circular(6)),
      Paint()..color = const Color(0xFFFFE7AF),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTRB(7, 22, 113, 65), const Radius.circular(6)),
      Paint()..color = const Color(0xFFFFF7DA),
    );
    final front = Path()
      ..moveTo(1, 35)
      ..quadraticBezierTo(0, 26, 10, 26)
      ..lineTo(110, 26)
      ..quadraticBezierTo(120, 26, 119, 35)
      ..lineTo(115, 77)
      ..quadraticBezierTo(114, 86, 105, 86)
      ..lineTo(15, 86)
      ..quadraticBezierTo(6, 86, 5, 77)
      ..close();
    const face = LinearGradient(
      begin: Alignment(-.32, -1),
      end: Alignment(.32, 1),
      colors: [Color(0xFFFFD86C), Color(0xFFFFB335), Color(0xFFFF9220)],
    );
    final bounds = front.getBounds();
    canvas.drawShadow(front, const Color(0x66000000), 3, false);
    canvas.drawPath(front, Paint()..shader = face.createShader(bounds));
    const edge = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xAAFFFFE0), Color(0x10FFFFFF), Color(0x407C3800)],
    );
    canvas.drawPath(
      front,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..shader = edge.createShader(bounds),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FolderPainter oldDelegate) => false;
}

class _MediaArt extends StatelessWidget {
  final bool audio;
  final bool compact;
  const _MediaArt({required this.audio, required this.compact});

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(compact ? 8 : 14);
    return Container(
      width: compact
          ? 40
          : audio
          ? 86
          : 144,
      height: compact
          ? 36
          : audio
          ? 86
          : 82,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: audio
              ? const [Color(0xFFEB85A1), Color(0xFF9D4EC0), Color(0xFF513077)]
              : const [Color(0xFF689AE8), Color(0xFF415DB3), Color(0xFF272660)],
        ),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: Colors.white.withValues(alpha: .16)),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (!compact)
            for (final r in [100.0, 138.0, 176.0])
              Positioned(
                right: -r * .35,
                bottom: -r * .55,
                child: Container(
                  width: r,
                  height: r,
                  decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0x14FFFFFF)),
                ),
              ),
          AppIcon(
            audio ? Symbols.music_note_rounded : Symbols.play_circle_rounded,
            weight: 500,
            color: Colors.white,
            size: compact ? 22 : 40,
          ),
        ],
      ),
    );
  }
}
