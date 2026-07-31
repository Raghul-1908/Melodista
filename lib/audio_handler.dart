import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';
import 'dart:developer' as developer;

class MyAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {

  final AudioPlayer _player = AudioPlayer();

  late Function onNext;
  late Function onPrev;

  MyAudioHandler() {
    _notifyAudioHandlerAboutPlaybackEvents();

    _player.playerStateStream.listen((state) {
      developer.log(
        '🎧 Player state: '
        'playing=${state.playing}, '
        'processing=${state.processingState}',
      );
    });

    _player.playbackEventStream.listen((event) {
      developer.log(
        '📡 Playback event: '
        'position=${event.updatePosition}',
      );
    });

    _player.processingStateStream.listen((state) {
      developer.log('⚙️ Processing state: $state');
    });
  }

  AudioPlayer get player => _player;

  void _notifyAudioHandlerAboutPlaybackEvents() {
    _player.playbackEventStream.listen((event) {
      playbackState.add(
        PlaybackState(
          controls: [
            MediaControl.skipToPrevious,
            _player.playing
                ? MediaControl.pause
                : MediaControl.play,
            MediaControl.skipToNext,
          ],
          androidCompactActionIndices: const [0, 1, 2],
          processingState: {
            ProcessingState.idle: AudioProcessingState.idle,
            ProcessingState.loading: AudioProcessingState.loading,
            ProcessingState.buffering: AudioProcessingState.buffering,
            ProcessingState.ready: AudioProcessingState.ready,
            ProcessingState.completed: AudioProcessingState.completed,
          }[_player.processingState] ?? AudioProcessingState.idle, // 🔹 FIX: Replaced the '!' with '?? AudioProcessingState.idle'
          playing: _player.playing,
          updatePosition: _player.position,
          bufferedPosition: _player.bufferedPosition,
          speed: _player.speed,
        ),
      );
    });
  }

  Future<void> playSong({
    required String url,
    required String title,
    String? imageUrl,
  }) async {
    try {
      developer.log('🎵 playSong called');
      developer.log('🎵 URL: $url');
      developer.log('🎵 TITLE: $title');

      mediaItem.add(
        MediaItem(
          id: url,
          title: title,
          artUri: imageUrl != null ? Uri.parse(imageUrl) : null,
        ),
      );

      developer.log('🎵 Calling setUrl...');

      await _player.setUrl(url);

      developer.log('✅ setUrl SUCCESS');

      developer.log('🎵 Calling play()...');

      await _player.play();

      developer.log('✅ play SUCCESS');
    } catch (e, stack) {
      developer.log(
        '❌ playSong FAILED: $e',
        stackTrace: stack,
      );

      rethrow;
    }
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> seek(Duration position) =>
      _player.seek(position);

  @override
  Future<void> skipToNext() async {
    onNext();
  }

  @override
  Future<void> skipToPrevious() async {
    onPrev();
  }
}