import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../main.dart';
import '../services/local_music_service.dart';

/// Full-screen heavily blurred artwork behind the active queued song (playing or paused).
class QueuedArtBackdrop extends StatelessWidget {
  const QueuedArtBackdrop({super.key, this.songOverride});

  final Song? songOverride;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (songOverride != null) {
      return _SingleArtBlur(song: songOverride!);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Colors.black),
        ValueListenableBuilder<Song?>(
          valueListenable: audio.current,
          builder: (_, activeSong, _) => AnimatedSwitcher(
            duration: Duration(milliseconds: reduce ? 0 : 700),
            child: activeSong == null
                ? const SizedBox.shrink(key: ValueKey('no_bg'))
                : _SingleArtBlur(
                    key: ValueKey('bg_${activeSong.sid}'),
                    song: activeSong,
                  ),
          ),
        ),
      ],
    );
  }
}

class _SingleArtBlur extends StatelessWidget {
  const _SingleArtBlur({super.key, required this.song});

  final Song song;

  @override
  Widget build(BuildContext context) {
    final bytes = song.pictureBytes ??
        (song.localUri != null
            ? LocalMusicService.getCachedArt(song.localUri!, fullRes: true) ??
                LocalMusicService.getCachedArt(song.localUri!)
            : null);

    Widget art;
    if (bytes != null && bytes.isNotEmpty) {
      art = Image.memory(
        bytes,
        cacheWidth: 96,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
      );
    } else if (!song.isLocal) {
      art = Image.network(
        '${Config.baseUrl}/cover/${song.playId}?thumb=1',
        cacheWidth: 96,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black),
      );
    } else {
      art = const ColoredBox(color: Colors.black);
    }

    const sat = 1.40;
    const inv = 1.0 - sat;
    const rW = 0.2126 * inv;
    const gW = 0.7152 * inv;
    const bW = 0.0722 * inv;
    const satMatrix = ColorFilter.matrix(<double>[
      rW + sat, gW, bW, 0, 0,
      rW, gW + sat, bW, 0, 0,
      rW, gW, bW + sat, 0, 0,
      0, 0, 0, 1, 0,
    ]);

    return IgnorePointer(
      child: RepaintBoundary(
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColorFiltered(
              colorFilter: satMatrix,
              child: FittedBox(
                fit: BoxFit.cover,
                clipBehavior: Clip.hardEdge,
                child: SizedBox(
                  width: 96,
                  height: 180,
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(
                      sigmaX: 20,
                      sigmaY: 20,
                      tileMode: TileMode.mirror,
                    ),
                    child: art,
                  ),
                ),
              ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.0, 0.36, 0.76, 1.0],
                  colors: [
                    Color(0x80000000),
                    Color(0x9E000000),
                    Color(0xC2000000),
                    Color(0xDC000000),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Convenience wrapper so pushed album/artist/folder/playlist pages inherit the
/// blurred queued-song artwork behind their app bar and scroll views.
class QueuedArtScaffold extends StatelessWidget {
  const QueuedArtScaffold({
    super.key,
    this.appBar,
    required this.body,
    this.bottomNavigationBar,
    this.fallbackSong,
  });

  final PreferredSizeWidget? appBar;
  final Widget body;
  final Widget? bottomNavigationBar;
  final Song? fallbackSong;

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ValueListenableBuilder<Song?>(
            valueListenable: audio.current,
            builder: (_, active, _) =>
                QueuedArtBackdrop(songOverride: active ?? fallbackSong),
          ),
          Scaffold(
            backgroundColor: Colors.transparent,
            appBar: appBar,
            body: body,
            bottomNavigationBar: bottomNavigationBar,
          ),
        ],
      ),
    );
  }
}

/// Lightweight GPU-only tactile press scale.
class PressBounce extends StatefulWidget {
  const PressBounce({
    super.key,
    required this.child,
    this.pressedScale = 0.96,
  });

  final Widget child;
  final double pressedScale;

  @override
  State<PressBounce> createState() => _PressBounceState();
}

class _PressBounceState extends State<PressBounce> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Listener(
      onPointerDown: (_) => setState(() => _down = true),
      onPointerUp: (_) => setState(() => _down = false),
      onPointerCancel: (_) => setState(() => _down = false),
      child: AnimatedScale(
        scale: _down ? widget.pressedScale : 1.0,
        duration: Duration(milliseconds: reduce ? 0 : (_down ? 90 : 240)),
        curve: const Cubic(0.22, 1.0, 0.36, 1.0),
        child: widget.child,
      ),
    );
  }
}

/// Lightweight staggered entrance animation for list rows and folder cards.
class SlideFadeIn extends StatelessWidget {
  const SlideFadeIn({
    super.key,
    required this.index,
    required this.child,
  });

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final delayMs = (index.clamp(0, 10) * 28);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: 340 + delayMs),
      curve: const Cubic(0.22, 1.0, 0.36, 1.0),
      builder: (_, t, c) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (1.0 - t) * 18.0),
          child: c,
        ),
      ),
      child: child,
    );
  }
}
