import 'dart:math';
import 'package:flutter_application_1/api.dart';
import 'package:flutter_application_1/services/queue_manager.dart';
import 'package:flutter_test/flutter_test.dart';

Song _song(String id) => Song(sid: id, name: 'Track $id');

void main() {
  group('QueueManager', () {
    test('replaceQueue clamps index, resets shuffle, and returns direction', () {
      final q = QueueManager();
      final list = [_song('a'), _song('b'), _song('c')];

      expect(q.replaceQueue(list, 10), 1);
      expect(q.index, 2);
      expect(q.currentSong?.sid, 'c');

      expect(q.replaceQueue(list, 0), -1);
      expect(q.index, 0);
      expect(q.shuffled, isFalse);
    });

    test('playNext inserts after active track and deduplicates other copies', () {
      final q = QueueManager();
      expect(q.playNext(_song('a')), isFalse);

      q.replaceQueue([_song('a'), _song('b'), _song('c')], 0);
      expect(q.playNext(_song('c')), isTrue);
      expect(q.songs.map((s) => s.sid).toList(), ['a', 'c', 'b']);
      expect(q.index, 0);
    });

    test('add appends unique tracks and ignores duplicates', () {
      final q = QueueManager();
      expect(q.add(_song('a')), isFalse);

      q.replaceQueue([_song('a'), _song('b')], 0);
      expect(q.add(_song('b')), isTrue);
      expect(q.length, 2);

      expect(q.add(_song('c')), isTrue);
      expect(q.songs.map((s) => s.sid).toList(), ['a', 'b', 'c']);
    });

    test('removeAt adjusts active index and protects current/only track', () {
      final q = QueueManager();
      q.replaceQueue([_song('a'), _song('b'), _song('c')], 2);

      expect(q.removeAt(2), isFalse);
      expect(q.removeAt(0), isTrue);
      expect(q.songs.map((s) => s.sid).toList(), ['b', 'c']);
      expect(q.index, 1);

      expect(q.removeAt(0), isTrue);
      expect(q.length, 1);
      expect(q.removeAt(0), isFalse);
    });

    test('reorder keeps active song index aligned', () {
      final q = QueueManager();
      q.replaceQueue([_song('a'), _song('b'), _song('c')], 1);

      expect(q.reorder(1, 2), isTrue);
      expect(q.songs.map((s) => s.sid).toList(), ['a', 'c', 'b']);
      expect(q.index, 2);
      expect(q.currentSong?.sid, 'b');
    });

    test('advance and previous respect repeatAll and auto flags', () {
      final q = QueueManager();
      q.replaceQueue([_song('a'), _song('b')], 0);

      expect(q.advance(auto: true, repeatAll: false), isTrue);
      expect(q.index, 1);
      expect(q.advance(auto: true, repeatAll: false), isFalse);
      expect(q.index, 1);

      expect(q.advance(auto: true, repeatAll: true), isTrue);
      expect(q.index, 0);

      expect(q.previous(), 1);
      expect(q.index, 1);
      expect(q.peekNextIndex(repeatAll: false), -1);
      expect(q.peekNextIndex(repeatAll: true), 0);
    });

    test('setShuffle keeps active song at index 0 and restores order', () {
      final q = QueueManager();
      final original = [_song('a'), _song('b'), _song('c'), _song('d')];
      q.replaceQueue(original, 2);

      expect(q.setShuffle(true, random: Random(7)), isTrue);
      expect(q.shuffled, isTrue);
      expect(q.index, 0);
      expect(q.currentSong?.sid, 'c');
      expect(q.songs.map((s) => s.sid).toSet(), {'a', 'b', 'c', 'd'});

      expect(q.setShuffle(false), isTrue);
      expect(q.shuffled, isFalse);
      expect(q.songs.map((s) => s.sid).toList(), ['a', 'b', 'c', 'd']);
      expect(q.index, 2);
    });
  });
}
