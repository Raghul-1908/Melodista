import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import '../../api.dart';
import '../../main.dart';
import '../../services/dsp_service.dart';
import '../../services/local_music_service.dart';
import '../../widgets/poweramp_waveform.dart';

String? buildCompactAudioChipLabel({
  required AudioOutputInfo? info,
  required Song? song,
  required String? fallbackQuality,
}) {
  final bpActive = info?.bitPerfectActive ?? AppSettings.bitPerfect;
  final route = (info?.usbDacConnected == true)
      ? 'USB DAC'
      : (info != null && info.btCodecLabel.isNotEmpty
          ? info.btCodecLabel.split(' • ').first.trim()
          : '');
  final bitrate = song?.bitrate;
  final sr = song?.sampleRate ?? info?.activeSampleRate;
  final fmt = (song?.format ?? '').trim().toUpperCase();

  String ratePart = '';
  if (bitrate != null && bitrate > 0) {
    ratePart = '$bitrate kbps';
  } else if (sr != null && sr > 0) {
    final khz = sr / 1000.0;
    ratePart = '${khz.toStringAsFixed(sr % 1000 == 0 ? 0 : 1)} kHz';
  }

  if (route.isNotEmpty && ratePart.isNotEmpty) return '$route · $ratePart';
  if (route.isNotEmpty && fmt.isNotEmpty) return '$route · $fmt';
  if (fmt.isNotEmpty && ratePart.isNotEmpty) return '$fmt · $ratePart';
  if (bpActive && ratePart.isNotEmpty) return 'Direct · $ratePart';
  if (fallbackQuality != null && fallbackQuality.isNotEmpty) {
    final tokens = fallbackQuality
        .replaceAll('OFFLINE • ', '')
        .replaceAll('LOCAL • ', '')
        .split(RegExp(r'\s*[•·]\s*'))
        .where((t) => t.trim().isNotEmpty)
        .toList();
    if (tokens.length >= 2) {
      final fmtToken = tokens.last;
      final rateToken = tokens.firstWhere(
        (t) => t.toUpperCase().contains('KBPS'),
        orElse: () => tokens.first,
      );
      final cleanRate = rateToken
          .replaceAll('KHZ', 'kHz')
          .replaceAll('KBPS', 'kbps');
      return fmtToken == rateToken ? cleanRate : '$fmtToken · $cleanRate';
    }
    return fallbackQuality
        .replaceAll(' • ', ' · ')
        .replaceAll('KHZ', 'kHz')
        .replaceAll('KBPS', 'kbps');
  }
  return bpActive ? 'Direct' : null;
}

class PlayerTopHeader extends StatelessWidget {
  const PlayerTopHeader({
    super.key,
    required this.albumLabel,
    required this.onClose,
    required this.onOpenQueue,
    this.compact = false,
  });

  final String? albumLabel;
  final VoidCallback onClose;
  final VoidCallback onOpenQueue;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final label = (albumLabel ?? '').trim();
    return Padding(
      padding: EdgeInsets.fromLTRB(
        compact ? 8 : 12,
        compact ? 0 : 4,
        compact ? 8 : 12,
        compact ? 0 : 4,
      ),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(
              Icons.keyboard_arrow_down_rounded,
              color: Colors.white,
              size: 28,
            ),
            onPressed: onClose,
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 3.5,
                  margin: EdgeInsets.only(bottom: label.isNotEmpty ? 5 : 0),
                  decoration: BoxDecoration(
                    color: Colors.white54,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                if (label.isNotEmpty)
                  Text(
                    label.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10.5,
                      letterSpacing: 1.6,
                      fontWeight: FontWeight.w800,
                      shadows: [
                        Shadow(
                          color: Colors.black54,
                          blurRadius: 6,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Queue',
            icon: const Icon(Icons.queue_music_rounded, color: Colors.white),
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
        IconButton(
          tooltip: isLocal ? 'Add to Local Playlist' : 'Add to Playlist',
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
    this.compact = false,
  });

  final String sid;
  final ValueChanged<int> onSeekBy;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final playSize = compact ? 54.0 : 66.0;
    final playIconSize = compact ? 30.0 : 36.0;
    final skipSize = compact ? 30.0 : 34.0;
    final seekSize = compact ? 23.0 : 26.0;

    return StreamBuilder<Duration>(
      stream: audio.positionStream,
      builder: (context, snapshot) => StreamBuilder<PlayerState>(
        stream: audio.playerStateStream,
        builder: (context, state) {
          final processing = state.data?.processingState;
          final buffering = processing == ProcessingState.loading ||
              processing == ProcessingState.buffering;
          final playing = state.data?.playing ?? audio.playing;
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
              SizedBox(height: compact ? 4 : 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _PressScale(
                    child: IconButton(
                      icon: Icon(
                        Icons.replay_10_rounded,
                        color: Colors.white70,
                        size: seekSize,
                      ),
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        onSeekBy(-step);
                      },
                    ),
                  ),
                  _PressScale(
                    child: IconButton(
                      icon: Icon(
                        Icons.skip_previous_rounded,
                        color: Colors.white,
                        size: skipSize,
                      ),
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        audio.skipToPrevious();
                      },
                    ),
                  ),
                  _PlayPauseButton(
                    playing: playing,
                    buffering: buffering,
                    playSize: playSize,
                    playIconSize: playIconSize,
                    compact: compact,
                    onTap: () {
                      HapticFeedback.lightImpact();
                      playing ? audio.pause() : audio.play();
                    },
                  ),
                  _PressScale(
                    child: IconButton(
                      icon: Icon(
                        Icons.skip_next_rounded,
                        color: Colors.white,
                        size: skipSize,
                      ),
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        audio.skipToNext();
                      },
                    ),
                  ),
                  _PressScale(
                    child: IconButton(
                      icon: Icon(
                        Icons.forward_10_rounded,
                        color: Colors.white70,
                        size: seekSize,
                      ),
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        onSeekBy(step);
                      },
                    ),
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
    this.song,
    this.compact = false,
    required this.onOpenEqualizer,
    required this.onOpenSleepTimer,
    this.onTapAudioBadge,
    required this.onModeChanged,
  });

  final String? quality;
  final Song? song;
  final bool compact;
  final VoidCallback onOpenEqualizer;
  final VoidCallback onOpenSleepTimer;
  final VoidCallback? onTapAudioBadge;
  final VoidCallback onModeChanged;

  @override
  Widget build(BuildContext context) {
    final repeat = audio.repeat;
    const dockIconConstraints = BoxConstraints.tightFor(width: 44, height: 44);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 6,
        vertical: compact ? 2 : 5,
      ),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.36),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Row(
        children: [
          ValueListenableBuilder<AudioOutputInfo?>(
            valueListenable: audio.dsp.outputInfo,
            builder: (_, info, _) => ValueListenableBuilder<bool>(
              valueListenable: audio.dsp.eqEnabled,
              builder: (_, eqOn, _) {
                final bpActive =
                    info?.bitPerfectActive ?? AppSettings.bitPerfect;
                return IconButton(
                  constraints: dockIconConstraints,
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.graphic_eq_rounded,
                    color: bpActive
                        ? Colors.amberAccent
                        : (eqOn ? Colors.white : Colors.white54),
                    size: 21,
                  ),
                  onPressed: onOpenEqualizer,
                );
              },
            ),
          ),
          ValueListenableBuilder<Duration?>(
            valueListenable: audio.sleepRemaining,
            builder: (_, left, _) => ValueListenableBuilder<bool>(
              valueListenable: audio.sleepAtTrackEnd,
              builder: (_, endTrack, _) {
                final on = endTrack || left != null;
                return IconButton(
                  constraints: dockIconConstraints,
                  padding: EdgeInsets.zero,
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
                final label = buildCompactAudioChipLabel(
                  info: info,
                  song: song,
                  fallbackQuality: quality,
                );
                return Center(
                  child: (AppSettings.showQualityBadge && label != null)
                      ? InkWell(
                          onTap: onTapAudioBadge,
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: bpActive
                                  ? Colors.amber.withValues(alpha: 0.14)
                                  : Colors.white.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: bpActive
                                    ? Colors.amberAccent
                                    : Colors.white70,
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.25,
                              ),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                );
              },
            ),
          ),
          IconButton(
            constraints: dockIconConstraints,
            padding: EdgeInsets.zero,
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
            constraints: dockIconConstraints,
            padding: EdgeInsets.zero,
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

class _PressScale extends StatefulWidget {
  const _PressScale({required this.child});

  final Widget child;

  @override
  State<_PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<_PressScale> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Listener(
      onPointerDown: (_) => setState(() => _down = true),
      onPointerUp: (_) => setState(() => _down = false),
      onPointerCancel: (_) => setState(() => _down = false),
      child: AnimatedScale(
        scale: _down ? 0.90 : 1.0,
        duration: Duration(milliseconds: reduce ? 0 : (_down ? 90 : 200)),
        curve: const Cubic(0.22, 1.0, 0.36, 1.0),
        child: widget.child,
      ),
    );
  }
}

class _PlayPauseButton extends StatefulWidget {
  const _PlayPauseButton({
    required this.playing,
    required this.buffering,
    required this.playSize,
    required this.playIconSize,
    required this.compact,
    required this.onTap,
  });

  final bool playing;
  final bool buffering;
  final double playSize;
  final double playIconSize;
  final bool compact;
  final VoidCallback onTap;

  @override
  State<_PlayPauseButton> createState() => _PlayPauseButtonState();
}

class _PlayPauseButtonState extends State<_PlayPauseButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _morph = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    value: widget.playing ? 1.0 : 0.0,
  );
  bool _down = false;

  @override
  void didUpdateWidget(covariant _PlayPauseButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing != widget.playing) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _morph.value = widget.playing ? 1.0 : 0.0;
      } else if (widget.playing) {
        _morph.forward();
      } else {
        _morph.reverse();
      }
    }
  }

  @override
  void dispose() {
    _morph.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Listener(
      onPointerDown: (_) => setState(() => _down = true),
      onPointerUp: (_) => setState(() => _down = false),
      onPointerCancel: (_) => setState(() => _down = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _down ? 0.92 : 1.0,
          duration: Duration(milliseconds: reduce ? 0 : (_down ? 100 : 240)),
          curve: const Cubic(0.22, 1.0, 0.36, 1.0),
          child: Container(
            width: widget.playSize,
            height: widget.playSize,
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.white.withValues(alpha: widget.playing ? 0.24 : 0.14),
                  blurRadius: widget.playing ? 22 : 14,
                ),
              ],
            ),
            child: widget.buffering
                ? Padding(
                    padding: EdgeInsets.all(widget.compact ? 16 : 20),
                    child: const CircularProgressIndicator(
                      color: Colors.black,
                      strokeWidth: 2.6,
                    ),
                  )
                : Center(
                    child: AnimatedIcon(
                      icon: AnimatedIcons.play_pause,
                      progress: _morph,
                      color: Colors.black,
                      size: widget.playIconSize,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
