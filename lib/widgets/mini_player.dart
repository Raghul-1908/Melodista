import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import '../api.dart';
import '../main.dart';
import '../screens/player_page.dart';
import 'cover_art.dart';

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

  @override
  Widget build(BuildContext context) {
    final song = widget.song;
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;

    return GestureDetector(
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
      child: ColoredBox(
        color: Colors.black,
        child: RepaintBoundary(
          child: Container(
            width: double.infinity,
            height: isLandscape ? 58 : 66,
            margin: isLandscape
                ? EdgeInsets.zero
                : const EdgeInsets.fromLTRB(10, 4, 10, 6),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: const Color(0xFF121216),
              borderRadius: isLandscape
                  ? BorderRadius.zero
                  : BorderRadius.circular(18),
              border: isLandscape
                  ? Border(
                      top: BorderSide(
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                    )
                  : Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Column(
            children: [
              Expanded(
                child: SafeArea(
                  top: false,
                  bottom: false,
                  left: isLandscape,
                  right: isLandscape,
                  child: Row(
                    children: [
                      const SizedBox(width: 10),
                      Hero(
                        tag: 'hero_art_${song.sid}',
                        child: CoverArt(
                          song: song,
                          size: isLandscape ? 42 : 48,
                          radius: 10,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              song.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              song.artist ??
                                  (song.isLocal ? 'On Device' : 'Melodista'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.55),
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (isLandscape)
                        IconButton(
                          icon: const Icon(
                            Icons.skip_previous_rounded,
                            color: Colors.white70,
                            size: 24,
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
                                    color: Colors.white,
                                    strokeWidth: 2,
                                  ),
                                ),
                              ),
                            );
                          }
                          return _MiniPlayPauseMorph(
                            playing: playing,
                            onPressed: () =>
                                playing ? audio.pause() : audio.play(),
                          );
                        },
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.skip_next_rounded,
                          color: Colors.white70,
                          size: 25,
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
                  final frac = dur > 0 ? (pos / dur).clamp(0.0, 1.0) : 0.0;
                  return LinearProgressIndicator(
                    value: frac,
                    minHeight: 2,
                    backgroundColor: Colors.white10,
                    valueColor:
                        const AlwaysStoppedAnimation<Color>(Colors.white70),
                  );
                },
              ),
            ],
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
      icon: AnimatedIcon(
        icon: AnimatedIcons.play_pause,
        progress: _ctrl,
        color: Colors.white,
        size: 27,
      ),
      onPressed: widget.onPressed,
    );
  }
}
