import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../file_sources/video_thumbnails.dart';

/// Only request images for mounted tiles on the active route/tab. An
/// obsolete result must never appear on a recycled search or list tile.
class VideoThumbnail<T extends Object> extends StatefulWidget {
  final VideoThumbnails<T> thumbnails;
  final T file;
  final Widget fallback;
  final BorderRadius radius;

  const VideoThumbnail({
    super.key,
    required this.thumbnails,
    required this.file,
    required this.fallback,
    required this.radius,
  });

  @override
  State<VideoThumbnail<T>> createState() => _VideoThumbnailState<T>();
}

class _VideoThumbnailState<T extends Object> extends State<VideoThumbnail<T>> {
  Uint8List? _frame;
  Object? _request;
  bool _visible = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled && (ModalRoute.isCurrentOf(context) ?? true);
    if (!_visible) _request = null;
    unawaited(_load());
  }

  @override
  void didUpdateWidget(VideoThumbnail<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(widget.file, oldWidget.file) && widget.thumbnails == oldWidget.thumbnails) return;
    _request = null;
    _frame = null;
    unawaited(_load());
  }

  Future<void> _load() async {
    if (!_visible || _request != null || _frame != null) return;
    _frame = widget.thumbnails.cached(widget.file);
    if (_frame != null) return;
    final ticket = _request = Object();
    bool needed() => mounted && ticket == _request;
    final bytes = await widget.thumbnails.request(widget.file, needed);
    if (needed() && bytes != null) setState(() => _frame = bytes);
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _frame;
    if (bytes == null) return widget.fallback;
    return ClipRRect(
      borderRadius: widget.radius,
      child: Image.memory(
        bytes,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => widget.fallback,
      ),
    );
  }
}
