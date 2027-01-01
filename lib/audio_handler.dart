import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math' as math;
import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api.dart';
import 'services/dsp_service.dart';
import 'services/local_music_service.dart';
import 'services/queue_manager.dart';

/// Owns queue, unified streaming/local playback, TRUE dual-player equal-power
/// crossfade, Sleep Timer, and native DSP.
class MyAudioHandler extends BaseAudioHandler with SeekHandler {
  late final AndroidEqualizer _eqA = AndroidEqualizer();
  late final AndroidLoudnessEnhancer _loudA = AndroidLoudnessEnhancer();
  late final AndroidEqualizer _eqB = AndroidEqualizer();
  late final AndroidLoudnessEnhancer _loudB = AndroidLoudnessEnhancer();

  AudioLoadConfiguration _buildLoadConfig() => AudioLoadConfiguration(
        androidLoadControl: AndroidLoadControl(
          minBufferDuration: Duration(
            seconds: AppSettings.networkBufferSec.clamp(4, 30),
          ),
          maxBufferDuration: Duration(
            seconds: (AppSettings.networkBufferSec * 3).clamp(15, 90),
          ),
          bufferForPlaybackDuration: Duration(
            milliseconds: AppSettings.quickStart ? 900 : 3000,
          ),
          bufferForPlaybackAfterRebufferDuration: Duration(
            milliseconds: AppSettings.quickStart ? 2000 : 5000,
          ),
        ),
      );

  late final AudioPlayer _playerA = AudioPlayer(
    audioPipeline: AudioPipeline(androidAudioEffects: [_loudA, _eqA]),
    audioLoadConfiguration: _buildLoadConfig(),
    handleAudioSessionActivation: true,
    handleInterruptions: AppSettings.pauseOnHeadsetDisconnect,
  );
  late final AudioPlayer _playerB = AudioPlayer(
    audioPipeline: AudioPipeline(androidAudioEffects: [_loudB, _eqB]),
    audioLoadConfiguration: _buildLoadConfig(),
    handleAudioSessionActivation: false,
    handleInterruptions: false,
  );

  bool _usingA = true;
  AudioPlayer get player => _usingA ? _playerA : _playerB;
  AudioPlayer get _standby => _usingA ? _playerB : _playerA;
  AndroidLoudnessEnhancer get loudness => _usingA ? _loudA : _loudB;
  AndroidEqualizer get equalizer => _usingA ? _eqA : _eqB;

  final dsp = DspService();

  // Stable broadcast streams that survive active-player swaps during crossfade
  final _posCtrl = StreamController<Duration>.broadcast();
  final _stateCtrl = StreamController<PlayerState>.broadcast();
  Stream<Duration> get positionStream => _posCtrl.stream;
  Stream<PlayerState> get playerStateStream => _stateCtrl.stream;
  Duration? get duration => player.duration;
  Duration get position => player.position;
  bool _pauseFading = false;
  bool get playing => !_pauseFading && player.playing;

  StreamSubscription<PlaybackEvent>? _eventSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<Duration?>? _durSub;
  StreamSubscription<ProcessingState>? _procSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<int?>? _sidSub;

  final current = ValueNotifier<Song?>(null);
  final error = ValueNotifier<String?>(null);
  final queueList = ValueNotifier<List<Song>>([]);
  final speed = ValueNotifier<double>(1.0);
  final sleepRemaining = ValueNotifier<Duration?>(null);
  final sleepAtTrackEnd = ValueNotifier<bool>(false);

  /// +1 when skipping forward, -1 when skipping backward (for directional artwork transitions)
  final ValueNotifier<int> navDirection = ValueNotifier(1);

  final _queue = QueueManager();
  int _generation = 0;
  bool _advancing = false;
  bool _stopping = false;
  bool _crossfadeTriggered = false;
  double _targetVolume = 1.0;
  Timer? _fadeTimer;
  Timer? _volFadeTimer;
  int _volFadeSeq = 0;
  Completer<void>? _pendingPauseCompleter;
  Future<void>? _activePauseOp;
  Timer? _sleepTicker;
  DateTime? _sleepDeadline;
  AudioServiceRepeatMode repeat = AudioServiceRepeatMode.none;

  bool get _isDirectMode =>
      dsp.isBitPerfectActive || AppSettings.dspExclusiveMode;

  List<Song> get songs => _queue.songs;
  int get index => _queue.index;
  bool get shuffled => _queue.shuffled;

  MyAudioHandler() {
    speed.value = AppSettings.defaultSpeed;
    dsp.init(
      equalizer,
      player,
      onBluetoothDisconnect: () {
        if (AppSettings.pauseOnBtDisconnect && player.playing) {
          unawaited(pause());
        }
      },
    );
    _bindActiveStreams();
  }

  void _bindActiveStreams() {
    _eventSub?.cancel();
    _playingSub?.cancel();
    _durSub?.cancel();
    _procSub?.cancel();
    _posSub?.cancel();
    _stateSub?.cancel();
    _sidSub?.cancel();

    final p = player;
    _eventSub = p.playbackEventStream.listen(
      (_) => _publish(),
      onError: (Object e) {
        developer.log('playback error: $e');
        error.value = 'Playback failed: ${_describe(e)}';
      },
    );
    _playingSub = p.playingStream.listen(
      (isPlaying) => _publish(playingOverride: _pauseFading ? false : isPlaying),
    );
    _durSub = p.durationStream.listen((d) {
      if (_stopping) return;
      final item = mediaItem.value;
      if (item != null && d != null) mediaItem.add(item.copyWith(duration: d));
    });
    _procSub = p.processingStateStream.listen((s) {
      if (_stopping) return;
      if (s == ProcessingState.completed) {
        if (sleepAtTrackEnd.value) {
          sleepAtTrackEnd.value = false;
          pause();
          return;
        }
        _advance(auto: true);
      }
    });
    _stateSub = p.playerStateStream.listen((st) {
      if (!_stateCtrl.isClosed) {
        _stateCtrl.add(
          _pauseFading ? PlayerState(false, st.processingState) : st,
        );
      }
    });
    _posSub = p.positionStream.listen((pos) {
      if (!_posCtrl.isClosed) _posCtrl.add(pos);
      if (_stopping) return;
      final d = p.duration;
      final cf = AppSettings.crossfadeSeconds;
      if (cf > 0 &&
          !_crossfadeTriggered &&
          !_isDirectMode &&
          p.playing &&
          d != null &&
          d > Duration(seconds: cf + 2) &&
          repeat != AudioServiceRepeatMode.one &&
          (_queue.peekNextIndex(repeatAll: repeat == AudioServiceRepeatMode.all) >= 0) &&
          d - pos <= Duration(seconds: cf)) {
        _crossfadeTriggered = true;
        unawaited(_performCrossfade(cf));
      }
    });
    _sidSub = p.androidAudioSessionIdStream.listen((sid) {
      if (!_stopping && sid != null && sid > 0) {
        unawaited(dsp.attachSessionId(sid));
      }
    });
  }

  Future<void> playQueue(List<Song> list, int i) async {
    if (list.isEmpty) return;
    final clamped = i.clamp(0, list.length - 1);
    final target = list[clamped];
    final same = current.value?.sid == target.sid &&
        player.processingState != ProcessingState.idle;
    navDirection.value = _queue.replaceQueue(list, clamped);
    queueList.value = _queue.songs;
    if (same) return;
    await _load();
  }

  void playNextInQueue(Song song) {
    if (!_queue.playNext(song, activeSid: current.value?.sid)) {
      playQueue([song], 0);
      return;
    }
    queueList.value = _queue.songs;
  }

  void addToQueue(Song song) {
    if (!_queue.add(song)) {
      playQueue([song], 0);
      return;
    }
    queueList.value = _queue.songs;
  }

  void removeFromQueue(int idx) {
    if (!_queue.removeAt(idx)) return;
    queueList.value = _queue.songs;
  }

  void reorderQueue(int oldIndex, int newIndex) {
    if (!_queue.reorder(oldIndex, newIndex, activeSid: current.value?.sid)) {
      return;
    }
    queueList.value = _queue.songs;
  }

  Future<void> jumpToIndex(int i) async {
    if (i < 0 || i >= _queue.length) return;
    final cf = AppSettings.crossfadeSeconds;
    if (cf > 0 && !_isDirectMode && playing && i != _queue.index) {
      final dir = i >= _queue.index ? 1 : -1;
      await _performCrossfade(cf, targetIndex: i, direction: dir);
      return;
    }
    final dir = _queue.jumpTo(i);
    if (dir == null) return;
    navDirection.value = dir;
    await _load();
  }

  Future<void> setPlaybackSpeed(double value) async {
    final clamped = value.clamp(0.5, 2.0).toDouble();
    speed.value = clamped;
    await player.setSpeed(clamped);
    _publish();
  }

  void setSleepTimer(Duration? duration, {bool afterTrack = false}) {
    _sleepTicker?.cancel();
    _sleepDeadline = null;
    sleepRemaining.value = null;
    sleepAtTrackEnd.value = afterTrack;

    if (afterTrack || duration == null || duration <= Duration.zero) return;

    _sleepDeadline = DateTime.now().add(duration);
    sleepRemaining.value = duration;
    _sleepTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      final deadline = _sleepDeadline;
      if (deadline == null) return;
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) {
        _sleepTicker?.cancel();
        _sleepDeadline = null;
        sleepRemaining.value = null;
        pause();
      } else {
        sleepRemaining.value = left;
      }
    });
  }

  Future<void> retry() async {
    if (_queue.isNotEmpty) await _load();
  }

  String _describe(Object e) {
    if (e is TimeoutException) return 'server timed out';
    if (e is PlayerException) return '${e.message ?? 'player error'} (${e.code})';
    return '$e';
  }

  Future<String> _diagnose(Uri uri, Object e) async {
    final client = http.Client();
    try {
      final request = http.Request('GET', uri)..headers['Range'] = 'bytes=0-0';
      final res = await client.send(request).timeout(Config.httpTimeout);
      if (res.statusCode >= 400) return 'server returned HTTP ${res.statusCode}';
      return 'server reachable, ${_describe(e)}; possibly an unsupported codec';
    } on TimeoutException {
      return 'server timed out';
    } catch (networkError) {
      return 'network error: $networkError';
    } finally {
      client.close();
    }
  }

  Future<Uri?> _prepareSource(
    AudioPlayer target,
    Song song,
    String? token,
  ) async {
    final offlineCopy =
        song.isLocal ? song : LocalMusicService.findOfflineCopy(song.sid);
    if (offlineCopy?.localPath != null &&
        File(offlineCopy!.localPath!).existsSync()) {
      await target.setFilePath(offlineCopy.localPath!);
      return null;
    }
    if (song.isLocal && song.localUri != null) {
      await target.setAudioSource(AudioSource.uri(Uri.parse(song.localUri!)));
      return null;
    }
    final remoteUri = Uri.parse('${Config.baseUrl}/play/${song.playId}').replace(
      queryParameters: {
        'token': ?token,
        'hifi': '${AppSettings.hifi}',
      },
    );
    await target.setUrl(remoteUri.toString());
    return remoteUri;
  }

  void _cancelVolFade() {
    _volFadeSeq++;
    _pauseFading = false;
    _volFadeTimer?.cancel();
    _volFadeTimer = null;
    final pending = _pendingPauseCompleter;
    _pendingPauseCompleter = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete();
    }
  }

  void _startVolumeFade({
    required AudioPlayer p,
    required int fadeSeq,
    required double fromVol,
    required double toVol,
    required int durationMs,
    required bool useSine,
  }) {
    const steps = 10;
    final stepMs = (durationMs / steps).round().clamp(10, 100);
    var step = 0;
    _volFadeTimer = Timer.periodic(Duration(milliseconds: stepMs), (timer) {
      if (fadeSeq != _volFadeSeq || _stopping || p != player) {
        timer.cancel();
        if (_volFadeTimer == timer) _volFadeTimer = null;
        return;
      }
      step++;
      final t = (step / steps).clamp(0.0, 1.0);
      final eased = useSine
          ? math.sin(t * math.pi / 2)
          : (1.0 - math.cos(t * math.pi / 2));
      final gain = (fromVol + (toVol - fromVol) * eased).clamp(0.0, 1.0);
      unawaited(p.setVolume(gain));
      if (step >= steps) {
        timer.cancel();
        if (_volFadeTimer == timer) _volFadeTimer = null;
      }
    });
  }

  void _emitSongMeta(Song song, {int? generation}) {
    if (_stopping) return;
    current.value = song;
    queueList.value = _queue.songs;
    final initialArtUri = song.isLocal
        ? null
        : Uri.parse('${Config.baseUrl}/cover/${song.playId}');
    mediaItem.add(
      MediaItem(
        id: song.sid,
        title: song.name,
        artist: song.artist ?? 'Unknown Artist',
        album: song.album,
        duration:
            song.duration != null ? Duration(seconds: song.duration!) : null,
        artUri: initialArtUri,
      ),
    );
    final gen = generation ?? _generation;
    if (song.isLocal) {
      unawaited(_refreshNotifArtAsync(song, gen));
    } else {
      final offlineCopy = LocalMusicService.findOfflineCopy(song.sid);
      if (offlineCopy != null) {
        unawaited(_refreshNotifArtAsync(offlineCopy, gen));
      }
    }
  }

  Future<void> _refreshNotifArtAsync(Song song, int generation) async {
    final artUri = await LocalMusicService.writeNotificationArtFile(song);
    if (artUri == null) return;
    if (_stopping || generation != _generation) return;
    if (current.value?.sid != song.sid) return;
    final item = mediaItem.value;
    if (item == null || item.id != song.sid) return;
    if (item.artUri == artUri) return;
    mediaItem.add(item.copyWith(artUri: artUri));
  }

  void _enrichLocalAsync(Song song, int generation, int songIdx) {
    if (!song.isLocal || song.localUri == null) return;
    if (song.sampleRate == null) {
      LocalMusicService.loadTechInfo(song).then((enriched) {
        if (generation != _generation) return;
        _queue.replaceSongAt(songIdx, enriched);
        if (current.value?.sid == song.sid) {
          current.value = enriched;
        }
      });
    }
  }

  Future<void> _load() async {
    _fadeTimer?.cancel();
    _fadeTimer = null;
    _cancelVolFade();
    _crossfadeTriggered = false;
    final generation = ++_generation;
    final songIdx = _queue.index;
    final song = _queue.songs[songIdx];
    error.value = null;

    // Immediately stop any lingering crossfade tail on the standby player
    unawaited(_standby.stop());

    // Emit song metadata immediately so opening a track feels instant (no stall!)
    _emitSongMeta(song, generation: generation);
    _enrichLocalAsync(song, generation, songIdx);

    Uri? remoteUri;
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');
      if (generation != _generation || _stopping) return;

      remoteUri = await _prepareSource(player, song, token);
      if (generation != _generation || _stopping) return;

      final bpActive = _isDirectMode;
      final effectiveSpeed = bpActive ? 1.0 : speed.value;
      if (effectiveSpeed != 1.0 || player.speed != effectiveSpeed) {
        unawaited(player.setSpeed(effectiveSpeed));
      }

      // Unity 0dB digital output in Exclusive/Bit-Perfect mode, or ReplayGain compensation
      final unityLocked = bpActive &&
          (AppSettings.dspExclusiveMode || AppSettings.hardwareVolumeLock);
      if (unityLocked) {
        _targetVolume = 1.0;
        await player.setVolume(1.0);
        unawaited(loudness.setEnabled(false));
      } else if (!bpActive && AppSettings.replayGainMode != 'off') {
        final offset = AppSettings.replayGainOffsetDb;
        if (offset < 0) {
          _targetVolume =
              math.pow(10.0, offset / 20.0).toDouble().clamp(0.1, 1.0);
          await player.setVolume(_targetVolume);
          unawaited(loudness.setEnabled(false));
        } else {
          _targetVolume = 1.0;
          await player.setVolume(1.0);
          unawaited(loudness.setEnabled(offset > 0.1));
          if (offset > 0.1) unawaited(loudness.setTargetGain(offset));
        }
      } else {
        _targetVolume = 1.0;
        await player.setVolume(1.0);
        unawaited(loudness.setEnabled(false));
      }

      if (AppSettings.dacWarmupMs > 0) {
        await Future<void>.delayed(Duration(milliseconds: AppSettings.dacWarmupMs));
        if (generation != _generation || _stopping) return;
      }

      final activePause = _activePauseOp;
      if (activePause != null) {
        await activePause;
        if (generation != _generation || _stopping) return;
      }

      if (bpActive) {
        // Configure the preferred mixer format before ExoPlayer opens its AudioTrack.
        await dsp.applyBitPerfectLayer(sampleRate: song.sampleRate ?? 44100);
        if (generation != _generation || _stopping) return;
        unawaited(
          player.play().catchError((Object e) {
            developer.log('play error: $e');
          }),
        );
      } else {
        // Start audio immediately, then apply DSP layer asynchronously.
        unawaited(
          player.play().catchError((Object e) {
            developer.log('play error: $e');
          }),
        );
        unawaited(
          dsp.applyBitPerfectLayer(sampleRate: song.sampleRate ?? 44100),
        );
      }
      unawaited(LocalMusicService.recordRecent(song));

      if (!song.isLocal && token != null) {
        Api.post(
          Uri.parse('${Config.baseUrl}/record-play').replace(
            queryParameters: {
              'token': token,
              'sid': song.sid,
              'song_name': song.name,
            },
          ),
        ).then((_) {}, onError: (Object e) => developer.log('$e'));
      }
    } on PlayerInterruptedException {
      // A newer song replaced this one.
    } catch (e) {
      developer.log('load failed: $e');
      if (generation == _generation && !_stopping) {
        await player.stop().catchError((Object stopErr) {
          developer.log('stop after load error failed: $stopErr');
        });
        final reason =
            remoteUri == null ? _describe(e) : await _diagnose(remoteUri, e);
        if (generation == _generation && !_stopping) {
          error.value = 'Could not play ${song.name}: $reason';
        }
      }
    }
  }

  /// True overlapping equal-power dual-player crossfade!
  Future<void> _performCrossfade(
    int seconds, {
    int? targetIndex,
    int? direction,
  }) async {
    if (_queue.isEmpty) return;
    final nextIdx = targetIndex ??
        _queue.peekNextIndex(repeatAll: repeat == AudioServiceRepeatMode.all);
    if (nextIdx < 0 || nextIdx >= _queue.length) return;

    _fadeTimer?.cancel();
    _fadeTimer = null;
    _cancelVolFade();

    final outgoing = player;
    final incoming = _standby;
    final nextSong = _queue.songs[nextIdx];
    final generation = ++_generation;
    var swapped = false;

    unawaited(incoming.stop());

    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');
      if (generation != _generation || _stopping) return;

      await _prepareSource(incoming, nextSong, token);
      if (generation != _generation || _stopping) return;

      await incoming.setVolume(0.0);
      await incoming.setSpeed(speed.value);
      unawaited(incoming.play());

      final dir = direction ?? (nextIdx >= _queue.index ? 1 : -1);
      _usingA = !_usingA;
      swapped = true;
      _queue.jumpTo(nextIdx);
      _crossfadeTriggered = false;
      navDirection.value = dir;
      _bindActiveStreams();
      _publish();
      _emitSongMeta(nextSong, generation: generation);
      _enrichLocalAsync(nextSong, generation, nextIdx);
      unawaited(LocalMusicService.recordRecent(nextSong));
      unawaited(dsp.attachSessionId(incoming.androidAudioSessionId ?? 0));

      final outStartVol = outgoing.volume.clamp(0.0, 1.0);
      final inTargetVol = _targetVolume.clamp(0.0, 1.0);
      const steps = 24;
      final stepMs = (seconds * 1000 / steps).round().clamp(40, 400);
      var step = 0;

      _fadeTimer = Timer.periodic(Duration(milliseconds: stepMs), (timer) {
        step++;
        if (generation != _generation || _stopping) {
          timer.cancel();
          if (_fadeTimer == timer) _fadeTimer = null;
          unawaited(outgoing.stop());
          return;
        }
        final t = (step / steps).clamp(0.0, 1.0);
        // Equal-power crossfade curve keeps loudness smooth with zero dip
        final outGain = outStartVol * math.cos(t * math.pi / 2);
        final inGain = inTargetVol * math.sin(t * math.pi / 2);
        unawaited(outgoing.setVolume(outGain));
        unawaited(incoming.setVolume(inGain));
        if (step >= steps) {
          timer.cancel();
          if (_fadeTimer == timer) _fadeTimer = null;
          unawaited(outgoing.pause());
          unawaited(outgoing.stop());
          unawaited(outgoing.setVolume(inTargetVol));
        }
      });

      if (!nextSong.isLocal && token != null) {
        Api.post(
          Uri.parse('${Config.baseUrl}/record-play').replace(
            queryParameters: {
              'token': token,
              'sid': nextSong.sid,
              'song_name': nextSong.name,
            },
          ),
        ).then((_) {}, onError: (Object e) => developer.log('$e'));
      }
    } catch (e) {
      developer.log('crossfade fallback: $e');
      _crossfadeTriggered = false;
      if (generation == _generation && !_stopping && !swapped) {
        final dir = _queue.jumpTo(nextIdx);
        if (dir != null) {
          navDirection.value = direction ?? dir;
          await _load();
        }
      }
    }
  }

  Future<void> _advance({bool auto = false}) async {
    if (_advancing || _queue.isEmpty) return;
    _advancing = true;
    try {
      navDirection.value = 1;
      if (!_queue.advance(
        auto: auto,
        repeatAll: repeat == AudioServiceRepeatMode.all,
      )) {
        await player.pause();
        await player.seek(Duration.zero);
        return;
      }
      unawaited(_load());
    } finally {
      _advancing = false;
    }
  }

  void _publish({bool? playingOverride}) {
    if (_stopping) return;
    final p = player;
    final isPlaying = playingOverride ?? (!_pauseFading && p.playing);
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          isPlaying ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {MediaAction.seek},
        androidCompactActionIndices: const [0, 1, 2],
        processingState:
            AudioProcessingState.values.byName(p.processingState.name),
        playing: isPlaying,
        updatePosition: p.position,
        bufferedPosition: p.bufferedPosition,
        speed: p.speed,
        queueIndex: _queue.index,
        repeatMode: repeat,
        shuffleMode: shuffled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
      ),
    );
  }

  Future<void> _pausePlayerNow(AudioPlayer p) {
    final op = p.pause().catchError((Object e) {
      developer.log('pause error: $e');
    });
    _activePauseOp = op;
    op.whenComplete(() {
      if (identical(_activePauseOp, op)) {
        _activePauseOp = null;
      }
    });
    return op;
  }

  @override
  Future<void> play() async {
    _cancelVolFade();
    final p = player;
    final fadeSeq = _volFadeSeq;
    final activePause = _activePauseOp;
    if (activePause != null) {
      await activePause;
      if (fadeSeq != _volFadeSeq || _stopping || p != player) return;
    }
    if (_isDirectMode) {
      _targetVolume = 1.0;
      await p.setVolume(1.0);
      return p.play();
    }
    final targetVol = _targetVolume.clamp(0.0, 1.0);
    if (p.playing && p.processingState != ProcessingState.idle) {
      if (!_stateCtrl.isClosed) {
        _stateCtrl.add(PlayerState(true, p.processingState));
      }
      _publish(playingOverride: true);
      final startVol = p.volume.clamp(0.0, 1.0);
      if (startVol >= targetVol - 0.01) return;
      _startVolumeFade(
        p: p,
        fadeSeq: fadeSeq,
        fromVol: startVol,
        toVol: targetVol,
        durationMs: 250,
        useSine: true,
      );
      return;
    }
    if (p.processingState == ProcessingState.completed) {
      await p.seek(Duration.zero);
      if (fadeSeq != _volFadeSeq || _stopping || p != player) return;
    }
    await p.setVolume(0.0);
    if (fadeSeq != _volFadeSeq || _stopping || p != player) return;
    unawaited(
      p.play().catchError((Object e) {
        developer.log('play error: $e');
      }),
    );
    _startVolumeFade(
      p: p,
      fadeSeq: fadeSeq,
      fromVol: 0.0,
      toVol: targetVol,
      durationMs: 250,
      useSine: true,
    );
  }

  @override
  Future<void> pause() async {
    _fadeTimer?.cancel();
    _fadeTimer = null;
    _cancelVolFade();
    unawaited(
      _standby.pause().catchError((Object e) {
        developer.log('standby pause error: $e');
      }),
    );
    final p = player;
    if (_isDirectMode || !p.playing) {
      if (_isDirectMode) {
        _targetVolume = 1.0;
        unawaited(p.setVolume(1.0));
      }
      await _pausePlayerNow(p);
      return;
    }
    final startVol = p.volume.clamp(0.0, 1.0);
    if (startVol <= 0.01) {
      await _pausePlayerNow(p);
      if (!_stopping && p == player) {
        unawaited(p.setVolume(_targetVolume.clamp(0.0, 1.0)));
      }
      return;
    }
    final fadeSeq = ++_volFadeSeq;
    final completer = Completer<void>();
    _pendingPauseCompleter = completer;
    _pauseFading = true;
    // Flip play/pause UI and notification immediately while fading out over 3s.
    if (!_stateCtrl.isClosed) {
      _stateCtrl.add(PlayerState(false, p.processingState));
    }
    _publish(playingOverride: false);
    // Immediately cut volume to 50% for instant pause feedback, then fade to 0 over 3s.
    final halfVol = startVol * 0.50;
    unawaited(p.setVolume(halfVol));
    const steps = 60;
    const stepMs = 50;
    var step = 0;
    _volFadeTimer = Timer.periodic(const Duration(milliseconds: stepMs), (timer) {
      if (fadeSeq != _volFadeSeq || _stopping || p != player) {
        timer.cancel();
        if (_volFadeTimer == timer) _volFadeTimer = null;
        if (!completer.isCompleted) completer.complete();
        return;
      }
      step++;
      final t = (step / steps).clamp(0.0, 1.0);
      final gain = halfVol * math.cos(t * math.pi / 2);
      unawaited(p.setVolume(gain));
      if (step >= steps) {
        timer.cancel();
        if (_volFadeTimer == timer) _volFadeTimer = null;
        () async {
          try {
            if (fadeSeq == _volFadeSeq && !_stopping && p == player) {
              await _pausePlayerNow(p);
            }
            if (fadeSeq == _volFadeSeq && !_stopping && p == player) {
              unawaited(p.setVolume(_targetVolume.clamp(0.0, 1.0)));
            }
          } finally {
            if (fadeSeq == _volFadeSeq) _pauseFading = false;
            if (_pendingPauseCompleter == completer) {
              _pendingPauseCompleter = null;
            }
            if (!completer.isCompleted) completer.complete();
          }
        }();
      }
    });
    return completer.future;
  }

  @override
  Future<void> seek(Duration position) => player.seek(position);

  @override
  Future<void> skipToNext() async {
    if (_queue.isEmpty) return;
    final cf = AppSettings.crossfadeSeconds;
    if (cf > 0 && !_isDirectMode && playing) {
      final nextIdx = _queue.peekNextIndex(repeatAll: true);
      if (nextIdx >= 0 && nextIdx != _queue.index) {
        await _performCrossfade(cf, targetIndex: nextIdx, direction: 1);
        return;
      }
    }
    await _advance();
  }

  @override
  Future<void> skipToPrevious() async {
    if (_queue.isEmpty) return;
    final thresh = AppSettings.skipPrevThresholdSec;
    if (thresh > 0 && player.position.inSeconds > thresh) {
      return player.seek(Duration.zero);
    }
    final cf = AppSettings.crossfadeSeconds;
    if (cf > 0 && !_isDirectMode && playing) {
      final prevIdx = (_queue.index - 1 + _queue.length) % _queue.length;
      if (prevIdx != _queue.index) {
        await _performCrossfade(cf, targetIndex: prevIdx, direction: -1);
        return;
      }
    }
    navDirection.value = -1;
    _queue.previous();
    unawaited(_load());
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    repeat = repeatMode;
    await _playerA.setLoopMode(
      repeatMode == AudioServiceRepeatMode.one ? LoopMode.one : LoopMode.off,
    );
    await _playerB.setLoopMode(
      repeatMode == AudioServiceRepeatMode.one ? LoopMode.one : LoopMode.off,
    );
    _publish();
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    final on = shuffleMode != AudioServiceShuffleMode.none;
    if (!_queue.setShuffle(on)) return;
    queueList.value = _queue.songs;
    _publish();
  }

  @override
  Future<void> onTaskRemoved() async {
    if (!playing || _pendingPauseCompleter != null) {
      await stop();
    }
  }

  @override
  Future<void> stop() async {
    if (_stopping) return;
    _stopping = true;
    try {
      _generation++;
      _fadeTimer?.cancel();
      _fadeTimer = null;
      _cancelVolFade();
      _activePauseOp = null;
      _crossfadeTriggered = false;
      setSleepTimer(null);
      await Future.wait([
        _playerA.stop().catchError((Object e) {
          developer.log('playerA.stop failed: $e');
        }),
        _playerB.stop().catchError((Object e) {
          developer.log('playerB.stop failed: $e');
        }),
      ]);
      current.value = null;
      _queue.clear();
      queueList.value = const [];
      mediaItem.add(null);
      playbackState.add(
        PlaybackState(
          controls: const [],
          processingState: AudioProcessingState.idle,
          playing: false,
        ),
      );
      await super.stop();
    } finally {
      _stopping = false;
    }
  }
}
