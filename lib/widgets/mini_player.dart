import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import '../api.dart';
import '../main.dart';
import '../screens/player_page.dart';
import '../services/local_music_service.dart';
import 'cover_art.dart';
import 'queued_art_backdrop.dart';

class MiniPlayer extends StatefulWidget {
  final Song song;
  const MiniPlayer({super.key, required this.song});

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer> {
  double _dragDx = 0;

  void _openPlayer() {
    Navigator.push(
      context,
      powerampPlayerRoute(
        PlayerPage(
          sid: widget.song.sid,
          name: widget.song.name,
          pictureBytes: widget.song.pictureBytes,
          queue: audio.songs,
          queueIndex: audio.index,
        ),
      ),
    );
  }

  Widget _blurredBackdrop(Song song) {
    final bytes = song.pictureBytes ??
        (song.localUri != null
            ? LocalMusicService.getCachedArt(song.localUri!, fullRes: true) ??
                LocalMusicService.getCachedArt(song.localUri!)
            : null);

    Widget art;
    if (bytes != null && bytes.isNotEmpty) {
      art = Image.memory(
        bytes,
        cacheWidth: 64,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
      );
    } else if (!song.isLocal) {
      art = Image.network(
        '${Config.baseUrl}/cover/${song.playId}?thumb=1',
        cacheWidth: 64,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const ColoredBox(color: Color(0xFF121218)),
      );
    } else {
      art = const ColoredBox(color: Color(0xFF121218));
    }

    // Heavy dark veil ensures crisp white text even on bright/white covers.
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF101016)),
        Opacity(
          opacity: 0.42,
          child: FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: 96,
              height: 48,
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(
                  sigmaX: 16,
                  sigmaY: 16,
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
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xA60E0E14),
                Color(0xB80A0A10),
                Color(0xCC09090D),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.song;
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final radius = isLandscape ? BorderRadius.zero : BorderRadius.circular(18);

    return PressBounce(
      pressedScale: 0.985,
      child: GestureDetector(
        onTap: _openPlayer,
        onHorizontalDragStart: (_) => _dragDx = 0,
        onHorizontalDragUpdate: (d) => _dragDx += d.delta.dx,
        onHorizontalDragCancel: () => _dragDx = 0,
        onHorizontalDragEnd: (d) {
          final v = d.primaryVelocity ?? 0;
          if (_dragDx.abs() > 56 && v.abs() > 350) {
            v < 0 ? audio.skipToNext() : audio.skipToPrevious();
          }
          _dragDx = 0;
        },
        child: Padding(
          padding: isLandscape
              ? EdgeInsets.zero
              : const EdgeInsets.fromLTRB(10, 4, 10, 6),
          child: RepaintBoundary(
            child: Container(
              height: isLandscape ? 64 : 74,
              decoration: BoxDecoration(
                borderRadius: radius,
                boxShadow: isLandscape
                    ? null
                    : [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.42),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
              ),
              child: ClipRRect(
                borderRadius: radius,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AnimatedSwitcher(
                      duration: Duration(
                        milliseconds:
                            MediaQuery.disableAnimationsOf(context) ? 0 : 450,
                      ),
                      child: KeyedSubtree(
                        key: ValueKey('mp_bg_${song.sid}'),
                        child: _blurredBackdrop(song),
                      ),
                    ),
                    Column(
                      children: [
                        Expanded(
                          child: SafeArea(
                            top: false,
                            bottom: false,
                            left: isLandscape,
                            right: isLandscape,
                            child: Row(
                              children: [
                                const SizedBox(width: 11),
                                Hero(
                                  tag: 'hero_art_${song.sid}',
                                  child: CoverArt(
                                    song: song,
                                    size: isLandscape ? 46 : 52,
                                    radius: 11,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        song.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 15,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        song.artist ??
                                            (song.isLocal
                                                ? 'On Device'
                                                : 'Melodista'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Color(0xFFD2D6E0),
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (isLandscape)
                                  IconButton(
                                    icon: const Icon(
                                      Icons.skip_previous_rounded,
                                      color: Colors.white,
                                      size: 26,
                                    ),
                                    onPressed: audio.skipToPrevious,
                                  ),
                                StreamBuilder<PlayerState>(
                                  stream: audio.playerStateStream,
                                  builder: (context, snapshot) {
                                    final state = snapshot.data;
                                    final playing = state?.playing ?? false;
                                    final buffering = state?.processingState ==
                                            ProcessingState.loading ||
                                        state?.processingState ==
                                            ProcessingState.buffering;
                                    if (buffering) {
                                      return const SizedBox.square(
                                        dimension: 48,
                                        child: Center(
                                          child: SizedBox.square(
                                            dimension: 22,
                                            child: CircularProgressIndicator(
                                              color: Color(0xFFFFC15E),
                                              strokeWidth: 2.2,
                                            ),
                                          ),
                                        ),
                                      );
                                    }
                                    return _MiniPlayPauseMorph(
                                      playing: playing,
                                      onPressed: () => playing
                                          ? audio.pause()
                                          : audio.play(),
                                    );
                                  },
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.skip_next_rounded,
                                    color: Colors.white,
                                    size: 27,
                                  ),
                                  onPressed: audio.skipToNext,
                                ),
                                const SizedBox(width: 4),
                              ],
                            ),
                          ),
                        ),
                        StreamBuilder<Duration>(
                          stream: audio.positionStream,
                          builder: (context, snapshot) {
                            final pos = snapshot.data?.inMilliseconds ?? 0;
                            final dur = audio.duration?.inMilliseconds ?? 0;
                            final frac =
                                dur > 0 ? (pos / dur).clamp(0.0, 1.0) : 0.0;
                            return Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: isLandscape ? 0 : 12,
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(2),
                                child: LinearProgressIndicator(
                                  value: frac,
                                  minHeight: 2.5,
                                  backgroundColor:
                                      Colors.white.withValues(alpha: 0.14),
                                  valueColor:
                                      const AlwaysStoppedAnimation<Color>(
                                    Color(0xFFFFC15E),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                        if (!isLandscape) const SizedBox(height: 1),
                      ],
                    ),
                    // Crisp inner hairline rim drawn above background & progress bar.
                    if (!isLandscape)
                      IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: radius,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.14),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniPlayPauseMorph extends StatefulWidget {
  const _MiniPlayPauseMorph({
    required this.playing,
    required this.onPressed,
  });

  final bool playing;
  final VoidCallback onPressed;

  @override
  State<_MiniPlayPauseMorph> createState() => _MiniPlayPauseMorphState();
}

class _MiniPlayPauseMorphState extends State<_MiniPlayPauseMorph>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    value: widget.playing ? 1.0 : 0.0,
  );

  @override
  void didUpdateWidget(covariant _MiniPlayPauseMorph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing != widget.playing) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _ctrl.value = widget.playing ? 1.0 : 0.0;
      } else if (widget.playing) {
        _ctrl.forward();
      } else {
        _ctrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      iconSize: 29,
      icon: AnimatedIcon(
        icon: AnimatedIcons.play_pause,
        progress: _ctrl,
        color: Colors.white,
        size: 29,
      ),
      onPressed: widget.onPressed,
    );
  }
}
