import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import '../../api.dart';
import '../../main.dart';
import '../../services/dsp_service.dart';
import '../../services/local_music_service.dart';
import '../../widgets/poweramp_waveform.dart';

class PlayerTopHeader extends StatelessWidget {
  const PlayerTopHeader({
    super.key,
    required this.albumLabel,
    required this.onClose,
    required this.onOpenQueue,
  });

  final String albumLabel;
  final VoidCallback onClose;
  final VoidCallback onOpenQueue;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(
              Icons.keyboard_arrow_down_rounded,
              color: Colors.white70,
              size: 28,
            ),
            onPressed: onClose,
          ),
          Expanded(
            child: Column(
              children: [
                Container(
                  width: 36,
                  height: 3.5,
                  margin: const EdgeInsets.only(bottom: 5),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Text(
                  albumLabel.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white60,
                    fontSize: 10.5,
                    letterSpacing: 1.6,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Queue',
            icon: const Icon(Icons.queue_music_rounded, color: Colors.white70),
            onPressed: onOpenQueue,
          ),
        ],
      ),
    );
  }
}

class PlayerTitleAndActions extends StatelessWidget {
  const PlayerTitleAndActions({
    super.key,
    required this.sid,
    required this.title,
    required this.artist,
    required this.isLocal,
    required this.onFavoriteAdded,
    required this.onDownload,
    required this.onAddToPlaylist,
  });

  final String sid;
  final String title;
  final String artist;
  final bool isLocal;
  final VoidCallback onFavoriteAdded;
  final VoidCallback onDownload;
  final VoidCallback onAddToPlaylist;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: AppSettings.playerTitleSize,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.65),
                  fontSize: (AppSettings.playerTitleSize * 0.62).clamp(12.0, 18.0),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        ValueListenableBuilder<Set<String>>(
          valueListenable: LocalMusicService.favoriteSids,
          builder: (_, favs, _) {
            final fav = favs.contains(sid);
            return IconButton(
              icon: AnimatedScale(
                scale: fav ? 1.15 : 1.0,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutBack,
                child: Icon(
                  fav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: fav ? Colors.redAccent : Colors.white70,
                ),
              ),
              onPressed: () {
                final willFav = !fav;
                LocalMusicService.toggleFavorite(sid);
                if (willFav) onFavoriteAdded();
              },
            );
          },
        ),
        if (!isLocal)
          ValueListenableBuilder<Map<String, double>>(
            valueListenable: LocalMusicService.downloadProgress,
            builder: (_, prog, _) {
              final p = prog[sid];
              if (p != null) {
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(
                      value: p,
                      color: Colors.white,
                      strokeWidth: 2,
                    ),
                  ),
                );
              }
              return ValueListenableBuilder<List<Song>>(
                valueListenable: LocalMusicService.downloadedSongs,
                builder: (_, _, _) {
                  final saved = LocalMusicService.isDownloaded(sid);
                  return IconButton(
                    icon: Icon(
                      saved
                          ? Icons.offline_pin_rounded
                          : Icons.download_rounded,
                      color: saved ? Colors.white : Colors.white70,
                    ),
                    onPressed: onDownload,
                  );
                },
              );
            },
          ),
        if (!isLocal)
          IconButton(
            icon: const Icon(Icons.playlist_add_rounded, color: Colors.white70),
            onPressed: onAddToPlaylist,
          ),
      ],
    );
  }
}

class PlayerWaveformAndTransport extends StatelessWidget {
  const PlayerWaveformAndTransport({
    super.key,
    required this.sid,
    required this.onSeekBy,
  });

  final String sid;
  final ValueChanged<int> onSeekBy;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Duration>(
      stream: audio.positionStream,
      builder: (context, snapshot) => StreamBuilder<PlayerState>(
        stream: audio.playerStateStream,
        builder: (context, state) {
          final processing = state.data?.processingState;
          final buffering = processing == ProcessingState.loading ||
              processing == ProcessingState.buffering;
          final playing = audio.playing;
          final step = AppSettings.doubleTapSeekSec;

          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MelodistaMovingWave(
                seed: sid,
                position: snapshot.data ?? Duration.zero,
                duration: audio.duration ?? Duration.zero,
                isPlaying: playing,
                onSeek: audio.seek,
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    icon: const Icon(
                      Icons.replay_10_rounded,
                      color: Colors.white70,
                      size: 26,
                    ),
                    onPressed: () => onSeekBy(-step),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.skip_previous_rounded,
                      color: Colors.white,
                      size: 34,
                    ),
                    onPressed: audio.skipToPrevious,
                  ),
                  GestureDetector(
                    onTap: () => playing ? audio.pause() : audio.play(),
                    child: Container(
                      width: 66,
                      height: 66,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.white.withValues(alpha: 0.18),
                            blurRadius: 18,
                          ),
                        ],
                      ),
                      child: buffering
                          ? const Padding(
                              padding: EdgeInsets.all(20),
                              child: CircularProgressIndicator(
                                color: Colors.black,
                                strokeWidth: 2.6,
                              ),
                            )
                          : AnimatedSwitcher(
                              duration: const Duration(milliseconds: 180),
                              transitionBuilder: (child, anim) =>
                                  ScaleTransition(scale: anim, child: child),
                              child: Icon(
                                playing
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                key: ValueKey<bool>(playing),
                                color: Colors.black,
                                size: 36,
                              ),
                            ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.skip_next_rounded,
                      color: Colors.white,
                      size: 34,
                    ),
                    onPressed: audio.skipToNext,
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.forward_10_rounded,
                      color: Colors.white70,
                      size: 26,
                    ),
                    onPressed: () => onSeekBy(step),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class PlayerUtilityDock extends StatelessWidget {
  const PlayerUtilityDock({
    super.key,
    required this.quality,
    required this.onOpenEqualizer,
    required this.onOpenSleepTimer,
    required this.onModeChanged,
  });

  final String? quality;
  final VoidCallback onOpenEqualizer;
  final VoidCallback onOpenSleepTimer;
  final VoidCallback onModeChanged;

  @override
  Widget build(BuildContext context) {
    final repeat = audio.repeat;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.36),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Row(
        children: [
          ValueListenableBuilder<bool>(
            valueListenable: audio.dsp.eqEnabled,
            builder: (_, eqOn, _) => IconButton(
              icon: Icon(
                Icons.graphic_eq_rounded,
                color: AppSettings.bitPerfect
                    ? Colors.amberAccent
                    : (eqOn ? Colors.white : Colors.white54),
                size: 21,
              ),
              onPressed: onOpenEqualizer,
            ),
          ),
          ValueListenableBuilder<Duration?>(
            valueListenable: audio.sleepRemaining,
            builder: (_, left, _) => ValueListenableBuilder<bool>(
              valueListenable: audio.sleepAtTrackEnd,
              builder: (_, endTrack, _) {
                final on = endTrack || left != null;
                return IconButton(
                  icon: Icon(
                    Icons.timer_outlined,
                    color: on ? Colors.white : Colors.white54,
                    size: 21,
                  ),
                  onPressed: onOpenSleepTimer,
                );
              },
            ),
          ),
          Expanded(
            child: ValueListenableBuilder<AudioOutputInfo?>(
              valueListenable: audio.dsp.outputInfo,
              builder: (_, info, _) {
                final bpActive =
                    info?.bitPerfectActive ?? AppSettings.bitPerfect;
                final routeTag = (info?.usbDacConnected == true)
                    ? 'USB DAC • '
                    : (info != null && info.btCodecLabel.isNotEmpty
                        ? '${info.btCodecLabel.split(" • ").first} • '
                        : '');
                return Center(
                  child: (AppSettings.showQualityBadge &&
                          (quality != null || bpActive))
                      ? Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: bpActive
                                ? Colors.amber.withValues(alpha: 0.14)
                                : Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            bpActive
                                ? 'BIT-PERFECT • $routeTag${quality ?? "${(info?.activeSampleRate ?? 44100) ~/ 1000}kHz"}'
                                : '$routeTag${quality ?? ""}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: bpActive
                                  ? Colors.amberAccent
                                  : Colors.white70,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.5,
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                );
              },
            ),
          ),
          IconButton(
            icon: Icon(
              repeat == AudioServiceRepeatMode.one
                  ? Icons.repeat_one_rounded
                  : Icons.repeat_rounded,
              color: repeat != AudioServiceRepeatMode.none
                  ? Colors.white
                  : Colors.white54,
              size: 21,
            ),
            onPressed: () async {
              const modes = [
                AudioServiceRepeatMode.none,
                AudioServiceRepeatMode.all,
                AudioServiceRepeatMode.one,
              ];
              await audio.setRepeatMode(modes[(modes.indexOf(repeat) + 1) % 3]);
              onModeChanged();
            },
          ),
          IconButton(
            icon: Icon(
              Icons.shuffle_rounded,
              color: audio.shuffled ? Colors.white : Colors.white54,
              size: 21,
            ),
            onPressed: () async {
              await audio.setShuffleMode(
                audio.shuffled
                    ? AudioServiceShuffleMode.none
                    : AudioServiceShuffleMode.all,
              );
              onModeChanged();
            },
          ),
        ],
      ),
    );
  }
}

class PlayerLyricsPill extends StatelessWidget {
  const PlayerLyricsPill({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.32),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.16),
          ),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.keyboard_arrow_up_rounded,
              color: Colors.white,
              size: 16,
            ),
            SizedBox(width: 4),
            Text(
              'LYRICS',
              style: TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
