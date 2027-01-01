import 'dart:math';
import '../api.dart';

/// Holds playback queue ordering, active index, and shuffle/repeat transitions.
class QueueManager {
  List<Song> _songs = [];
  List<Song>? _unshuffled;
  int _index = 0;

  List<Song> get songs => List.unmodifiable(_songs);
  int get index => _index;
  int get length => _songs.length;
  bool get isEmpty => _songs.isEmpty;
  bool get isNotEmpty => _songs.isNotEmpty;
  bool get shuffled => _unshuffled != null;
  Song? get currentSong =>
      (_songs.isNotEmpty && _index >= 0 && _index < _songs.length)
          ? _songs[_index]
          : null;

  /// Replaces the queue and resets shuffle state. Returns the navigation direction.
  int replaceQueue(List<Song> list, int targetIndex) {
    if (list.isEmpty) return 1;
    final clamped = targetIndex.clamp(0, list.length - 1);
    final dir = clamped >= _index ? 1 : -1;
    _songs = List.of(list);
    _index = clamped;
    _unshuffled = null;
    return dir;
  }

  /// Inserts [song] immediately after the active track (deduplicating other copies).
  /// Returns false when the queue is empty and the caller should start playback.
  bool playNext(Song song, {String? activeSid}) {
    if (_songs.isEmpty) return false;
    final anchorSid = activeSid ?? currentSong?.sid;
    _songs.removeWhere((s) => s.sid == song.sid && s.sid != anchorSid);
    _index = _songs
        .indexWhere((s) => s.sid == anchorSid)
        .clamp(0, _songs.length - 1);
    final insertAt = (_index + 1).clamp(0, _songs.length);
    _songs.insert(insertAt, song);
    return true;
  }

  /// Appends [song] if it is not already queued.
  /// Returns false when the queue is empty and the caller should start playback.
  bool add(Song song) {
    if (_songs.isEmpty) return false;
    if (_songs.any((s) => s.sid == song.sid)) return true;
    _songs.add(song);
    return true;
  }

  bool removeAt(int idx) {
    if (idx < 0 || idx >= _songs.length || _songs.length <= 1) return false;
    if (idx == _index) return false;
    _songs.removeAt(idx);
    if (idx < _index) _index--;
    return true;
  }

  bool reorder(int oldIndex, int newIndex, {String? activeSid}) {
    if (oldIndex < 0 || oldIndex >= _songs.length) return false;
    if (newIndex < 0 || newIndex >= _songs.length) return false;
    final anchorSid = activeSid ?? currentSong?.sid;
    final item = _songs.removeAt(oldIndex);
    _songs.insert(newIndex, item);
    if (anchorSid != null) {
      final found = _songs.indexWhere((s) => s.sid == anchorSid);
      if (found >= 0) _index = found;
    }
    return true;
  }

  int? jumpTo(int i) {
    if (i < 0 || i >= _songs.length) return null;
    final dir = i >= _index ? 1 : -1;
    _index = i;
    return dir;
  }

  int peekNextIndex({bool repeatAll = false}) {
    if (_songs.isEmpty) return -1;
    if (_index + 1 < _songs.length) return _index + 1;
    return repeatAll ? 0 : -1;
  }

  /// Advances the index when possible. Returns false when auto-advancing past the end.
  bool advance({bool auto = false, bool repeatAll = false}) {
    if (_songs.isEmpty) return false;
    if (_index + 1 < _songs.length) {
      _index++;
      return true;
    }
    if (!auto || repeatAll) {
      _index = 0;
      return true;
    }
    return false;
  }

  int? previous() {
    if (_songs.isEmpty) return null;
    _index = (_index - 1 + _songs.length) % _songs.length;
    return _index;
  }

  bool setShuffle(bool on, {Random? random}) {
    if (_songs.isEmpty || on == shuffled) return false;
    final playingSong = _songs[_index];
    if (on) {
      _unshuffled = List.of(_songs);
      final rest = List.of(_songs)..removeAt(_index);
      rest.shuffle(random);
      _songs = [playingSong, ...rest];
      _index = 0;
    } else {
      _songs = _unshuffled!;
      _unshuffled = null;
      _index = _songs
          .indexWhere((s) => s.sid == playingSong.sid)
          .clamp(0, _songs.length - 1);
    }
    return true;
  }

  void replaceSongAt(int idx, Song song) {
    if (idx >= 0 && idx < _songs.length && _songs[idx].sid == song.sid) {
      _songs[idx] = song;
    }
  }

  void clear() {
    _songs = [];
    _unshuffled = null;
    _index = 0;
  }
}
