import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../api.dart';
import '../services/local_music_service.dart';

/// Fast, LRU-backed cover art widget for smooth scrolling without GC spikes.
/// Automatically lazy-loads downscaled local thumbnails per tile without
/// copying or rebuilding the entire song list.
class CoverArt extends StatefulWidget {
  final Song? song;
  final Uint8List? bytes;
  final String? networkUrl;
  final String? localUri;
  final double size;
  final double radius;
  final IconData fallbackIcon;

  const CoverArt({
    super.key,
    this.song,
    this.bytes,
    this.networkUrl,
    this.localUri,
    this.size = 50,
    this.radius = 10,
    this.fallbackIcon = Icons.music_note_rounded,
  });

  @override
  State<CoverArt> createState() => _CoverArtState();
}

class _CoverArtState extends State<CoverArt> {
  String? _requestedUri;
  Uint8List? _localBytes;

  String? get _effectiveLocalUri =>
      widget.localUri ?? (widget.song?.isLocal == true ? widget.song?.localUri : null);

  Uint8List? get _syncBytes {
    final direct = widget.bytes ?? widget.song?.pictureBytes;
    if (direct != null && direct.isNotEmpty) return direct;
    final uri = _effectiveLocalUri;
    if (uri != null && uri.isNotEmpty) {
      if (_requestedUri == uri && _localBytes != null && _localBytes!.isNotEmpty) {
        return _localBytes;
      }
      return LocalMusicService.getCachedArt(uri);
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _maybeLoadLocalArt();
  }

  @override
  void didUpdateWidget(CoverArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldUri = oldWidget.localUri ??
        (oldWidget.song?.isLocal == true ? oldWidget.song?.localUri : null);
    if (oldUri != _effectiveLocalUri ||
        (oldWidget.bytes != widget.bytes && widget.bytes == null)) {
      _localBytes = null;
      _requestedUri = null;
      _maybeLoadLocalArt();
    }
  }

  void _maybeLoadLocalArt() {
    if (_syncBytes != null) return;
    final uri = _effectiveLocalUri;
    if (uri == null || uri.isEmpty || _requestedUri == uri) return;
    _requestedUri = uri;
    LocalMusicService.loadArtForUri(uri).then((loaded) {
      if (!mounted || _effectiveLocalUri != uri) return;
      if (loaded != null && loaded.isNotEmpty) {
        setState(() => _localBytes = loaded);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final mem = _syncBytes;
    final url = widget.networkUrl ??
        (widget.song != null && !widget.song!.isLocal
            ? widget.song!.thumbUrl
            : null);
    final cachePx = (widget.size * 2.2).round().clamp(96, 384);

    Widget inner;
    if (mem != null && mem.isNotEmpty) {
      inner = Image.memory(
        mem,
        width: widget.size,
        height: widget.size,
        cacheWidth: cachePx,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _fallback(),
      );
    } else if (url != null && url.isNotEmpty) {
      inner = Image.network(
        url,
        width: widget.size,
        height: widget.size,
        cacheWidth: cachePx,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _fallback(),
      );
    } else {
      inner = _fallback();
    }

    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.radius),
        child: inner,
      ),
    );
  }

  Widget _fallback() => Container(
        width: widget.size,
        height: widget.size,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF1F2937),
              Color(0xFF111827),
            ],
          ),
        ),
        child: Icon(
          widget.song?.isLocal == true || widget.localUri != null
              ? Icons.audio_file_rounded
              : widget.fallbackIcon,
          color: Colors.white38,
          size: widget.size * 0.46,
        ),
      );
}
