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
  bool get playing => player.playing;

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

  List<Song> _songs = [];
  List<Song>? _unshuffled;
  int _index = 0;
  int _generation = 0;
  bool _advancing = false;
  bool _crossfadeTriggered = false;
  double _targetVolume = 1.0;
  Timer? _fadeTimer;
  Timer? _sleepTicker;
  DateTime? _sleepDeadline;
  AudioServiceRepeatMode repeat = AudioServiceRepeatMode.none;

  List<Song> get songs => List.unmodifiable(_songs);
  int get index => _index;
  bool get shuffled => _unshuffled != null;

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
    _playingSub = p.playingStream.listen((_) => _publish());
    _durSub = p.durationStream.listen((d) {
      final item = mediaItem.value;
      if (item != null && d != null) mediaItem.add(item.copyWith(duration: d));
    });
    _procSub = p.processingStateStream.listen((s) {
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
      if (!_stateCtrl.isClosed) _stateCtrl.add(st);
    });
    _posSub = p.positionStream.listen((pos) {
      if (!_posCtrl.isClosed) _posCtrl.add(pos);
      final d = p.duration;
      final cf = AppSettings.crossfadeSeconds;
      if (cf > 0 &&
          !_crossfadeTriggered &&
          p.playing &&
          d != null &&
          d > Duration(seconds: cf + 2) &&
          repeat != AudioServiceRepeatMode.one &&
          (_index + 1 < _songs.length || repeat == AudioServiceRepeatMode.all) &&
          d - pos <= Duration(seconds: cf)) {
        final bpActive = dsp.isBitPerfectActive;
        final unityLocked = bpActive &&
            (AppSettings.dspExclusiveMode || AppSettings.hardwareVolumeLock);
        if (!unityLocked) {
          _crossfadeTriggered = true;
          unawaited(_performCrossfade(cf));
        }
      }
    });
    _sidSub = p.androidAudioSessionIdStream.listen((sid) {
      if (sid != null && sid > 0) {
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
    navDirection.value = clamped >= _index ? 1 : -1;
    _songs = List.of(list);
    _index = clamped;
    _unshuffled = null;
    queueList.value = List.unmodifiable(_songs);
    if (same) return;
    await _load();
  }

  void playNextInQueue(Song song) {
    if (_songs.isEmpty) {
      playQueue([song], 0);
      return;
    }
    _songs.removeWhere((s) => s.sid == song.sid && s.sid != current.value?.sid);
    _index = _songs
        .indexWhere((s) => s.sid == current.value?.sid)
        .clamp(0, _songs.length - 1);
    final insertAt = (_index + 1).clamp(0, _songs.length);
    _songs.insert(insertAt, song);
    queueList.value = List.unmodifiable(_songs);
  }

  void addToQueue(Song song) {
    if (_songs.isEmpty) {
      playQueue([song], 0);
      return;
    }
    if (_songs.any((s) => s.sid == song.sid)) return;
    _songs.add(song);
    queueList.value = List.unmodifiable(_songs);
  }

  void removeFromQueue(int idx) {
    if (idx < 0 || idx >= _songs.length || _songs.length <= 1) return;
    if (idx == _index) return;
    _songs.removeAt(idx);
    if (idx < _index) _index--;
    queueList.value = List.unmodifiable(_songs);
  }

  void reorderQueue(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _songs.length) return;
    if (newIndex < 0 || newIndex >= _songs.length) return;
    final activeSid = current.value?.sid;
    final item = _songs.removeAt(oldIndex);
    _songs.insert(newIndex, item);
    if (activeSid != null) {
      final found = _songs.indexWhere((s) => s.sid == activeSid);
      if (found >= 0) _index = found;
    }
    queueList.value = List.unmodifiable(_songs);
  }

  Future<void> jumpToIndex(int i) async {
    if (i < 0 || i >= _songs.length) return;
    navDirection.value = i >= _index ? 1 : -1;
    _index = i;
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
    if (_songs.isNotEmpty) await _load();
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

  void _emitSongMeta(Song song) {
    current.value = song;
    queueList.value = List.unmodifiable(_songs);
    mediaItem.add(
      MediaItem(
        id: song.sid,
        title: song.name,
        artist: song.artist ?? 'Unknown Artist',
        album: song.album,
        duration:
            song.duration != null ? Duration(seconds: song.duration!) : null,
        artUri: song.isLocal
            ? null
            : Uri.parse('${Config.baseUrl}/cover/${song.playId}'),
      ),
    );
  }

  void _enrichLocalAsync(Song song, int generation, int songIdx) {
    if (!song.isLocal || song.localUri == null) return;
    if (song.sampleRate == null) {
      LocalMusicService.loadTechInfo(song).then((enriched) {
        if (generation != _generation) return;
        if (songIdx < _songs.length && _songs[songIdx].sid == song.sid) {
          _songs[songIdx] = enriched;
          if (current.value?.sid == song.sid) {
            current.value = enriched;
          }
        }
      });
    }
  }

  Future<void> _load() async {
    _fadeTimer?.cancel();
    _crossfadeTriggered = false;
    final generation = ++_generation;
    final songIdx = _index;
    final song = _songs[songIdx];
    error.value = null;

    // Immediately stop any lingering crossfade tail on the standby player
    unawaited(_standby.stop());

    // Emit song metadata immediately so opening a track feels instant (no stall!)
    _emitSongMeta(song);
    _enrichLocalAsync(song, generation, songIdx);

    Uri? remoteUri;
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');
      if (generation != _generation) return;

      remoteUri = await _prepareSource(player, song, token);
      if (generation != _generation) return;

      final bpActive = dsp.isBitPerfectActive;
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
        if (generation != _generation) return;
      }

      // Start audio immediately, then apply DSP layer asynchronously (no blocking lag!)
      unawaited(player.play());
      unawaited(
        dsp.applyBitPerfectLayer(sampleRate: song.sampleRate ?? 44100),
      );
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
      if (generation == _generation) {
        await player.stop();
        final reason =
            remoteUri == null ? _describe(e) : await _diagnose(remoteUri, e);
        if (generation == _generation) {
          error.value = 'Could not play ${song.name}: $reason';
        }
      }
    }
  }

  /// True overlapping equal-power dual-player crossfade!
  Future<void> _performCrossfade(int seconds) async {
    if (_songs.isEmpty) return;
    final nextIdx = _index + 1 < _songs.length
        ? _index + 1
        : (repeat == AudioServiceRepeatMode.all ? 0 : -1);
    if (nextIdx < 0) return;

    final outgoing = player;
    final incoming = _standby;
    final nextSong = _songs[nextIdx];
    final generation = ++_generation;

    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');
      if (generation != _generation) return;

      await _prepareSource(incoming, nextSong, token);
      if (generation != _generation) return;

      await incoming.setVolume(0.0);
      await incoming.setSpeed(speed.value);
      unawaited(incoming.play());

      // Swap active player immediately so UI & controls track the incoming song
      _usingA = !_usingA;
      _index = nextIdx;
      _crossfadeTriggered = false;
      navDirection.value = 1;
      _bindActiveStreams();
      _emitSongMeta(nextSong);
      _enrichLocalAsync(nextSong, generation, nextIdx);
      unawaited(LocalMusicService.recordRecent(nextSong));
      unawaited(dsp.attachSessionId(incoming.androidAudioSessionId ?? 0));

      final outStartVol = _targetVolume;
      final inTargetVol = _targetVolume;
      const steps = 24;
      final stepMs = (seconds * 1000 / steps).round().clamp(40, 400);
      var step = 0;

      _fadeTimer?.cancel();
      _fadeTimer = Timer.periodic(Duration(milliseconds: stepMs), (timer) {
        step++;
        if (generation != _generation) {
          timer.cancel();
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
      await _advance(auto: true);
    }
  }

  Future<void> _advance({bool auto = false}) async {
    if (_advancing || _songs.isEmpty) return;
    _advancing = true;
    try {
      navDirection.value = 1;
      if (_index + 1 < _songs.length) {
        _index++;
      } else if (!auto || repeat == AudioServiceRepeatMode.all) {
        _index = 0;
      } else {
        await player.pause();
        await player.seek(Duration.zero);
        return;
      }
      unawaited(_load());
    } finally {
      _advancing = false;
    }
  }

  void _publish() {
    final p = player;
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          p.playing ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {MediaAction.seek},
        androidCompactActionIndices: const [0, 1, 2],
        processingState:
            AudioProcessingState.values.byName(p.processingState.name),
        playing: p.playing,
        updatePosition: p.position,
        bufferedPosition: p.bufferedPosition,
        speed: p.speed,
        queueIndex: _index,
        repeatMode: repeat,
        shuffleMode: shuffled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
      ),
    );
  }

  @override
  Future<void> play() => player.play();
  @override
  Future<void> pause() {
    _fadeTimer?.cancel();
    unawaited(_standby.pause());
    return player.pause();
  }

  @override
  Future<void> seek(Duration position) => player.seek(position);
  @override
  Future<void> skipToNext() => _advance();

  @override
  Future<void> skipToPrevious() async {
    if (_songs.isEmpty) return;
    final thresh = AppSettings.skipPrevThresholdSec;
    if (thresh > 0 && player.position.inSeconds > thresh) {
      return player.seek(Duration.zero);
    }
    navDirection.value = -1;
    _index = (_index - 1 + _songs.length) % _songs.length;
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
    if (_songs.isEmpty || on == shuffled) return;
    final playingSong = _songs[_index];
    if (on) {
      _unshuffled = List.of(_songs);
      final rest = List.of(_songs)..removeAt(_index);
      _songs = [playingSong, ...rest..shuffle()];
      _index = 0;
    } else {
      _songs = _unshuffled!;
      _unshuffled = null;
      _index = _songs
          .indexWhere((s) => s.sid == playingSong.sid)
          .clamp(0, _songs.length - 1);
    }
    queueList.value = List.unmodifiable(_songs);
    _publish();
  }

  @override
  Future<void> onTaskRemoved() async {
    await stop();
  }

  @override
  Future<void> stop() async {
    _fadeTimer?.cancel();
    _crossfadeTriggered = false;
    setSleepTimer(null);
    await Future.wait([_playerA.stop(), _playerB.stop()]);
    current.value = null;
    _songs = [];
    queueList.value = const [];
    mediaItem.add(null);
    playbackState.add(
      PlaybackState(
        controls: const [],
        processingState: AudioProcessingState.idle,
        playing: false,
      ),
    );
    return super.stop();
  }
}
