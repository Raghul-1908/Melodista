import 'package:flutter_application_1/widgets/lyrics_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('sanitizeLyricText', () {
    test('strips HTML tags, entities, and stray delimiter slashes', () {
      expect(
        sanitizeLyricText(r'  / Hello &amp; <i>world</i> \/ it&#39;s me /  '),
        "Hello & world it's me",
      );
      expect(
        sanitizeLyricText(r'Line one // Line two <br/> done'),
        'Line one Line two done',
      );
    });
  });

  group('parseLrc', () {
    test('parses standard LRC and sorts out-of-order entries', () {
      const raw = '''
[ar:Artist]
[ti:Track]
[00:20.50]Second line
[00:10.5]First line
[00:30.125]Third line
''';
      final lines = parseLrc(raw);
      expect(lines.length, 3);
      expect(lines[0].time, const Duration(seconds: 10, milliseconds: 500));
      expect(lines[0].text, 'First line');
      expect(lines[1].time, const Duration(seconds: 20, milliseconds: 500));
      expect(lines[2].time, const Duration(seconds: 30, milliseconds: 125));
    });

    test('expands multi-timestamp lines and attaches empty gap markers', () {
      const raw = '''
[00:10.00][00:40.00]Chorus line
[00:18.00]
[00:25.00]Verse line
''';
      final lines = parseLrc(raw);
      expect(lines.length, 3);
      expect(lines[0].time, const Duration(seconds: 10));
      expect(lines[0].text, 'Chorus line');
      expect(lines[0].endHint, const Duration(seconds: 18));
      expect(lines[1].time, const Duration(seconds: 25));
      expect(lines[2].time, const Duration(seconds: 40));
      expect(lines[2].text, 'Chorus line');
    });

    test('applies positive and clamps negative [offset:ms] headers', () {
      const raw = '''
[offset:500]
[00:00.20]Early line
[00:05.75]Later line
''';
      final lines = parseLrc(raw);
      expect(lines.length, 2);
      expect(lines[0].time, Duration.zero);
      expect(lines[1].time, const Duration(seconds: 5, milliseconds: 250));
    });

    test('parses Enhanced LRC inline word timestamps and trailing end tag', () {
      const raw =
          '[00:05.00]<00:05.00>Hello <00:05.40>world <00:06.10>';
      final lines = parseLrc(raw);
      expect(lines.length, 1);
      final line = lines.single;
      expect(line.text, 'Hello world');
      expect(line.words.length, 2);
      expect(line.words[0].text, 'Hello');
      expect(line.words[0].time, const Duration(seconds: 5));
      expect(line.words[1].text, 'world');
      expect(line.words[1].time, const Duration(seconds: 5, milliseconds: 400));
      expect(line.words[1].end, const Duration(seconds: 6, milliseconds: 100));
      expect(line.endHint, const Duration(seconds: 6, milliseconds: 100));
    });

    test('returns empty list for plain or blank text', () {
      expect(parseLrc(''), isEmpty);
      expect(parseLrc('Just plain lyrics\nwith no timestamps'), isEmpty);
    });
  });

  group('buildLyricLines', () {
    test('attaches matching server word_timestamps to line-level LRC', () {
      const raw = '[00:01.00]Stay with me\n[00:04.00]Tonight';
      final words = parseWordTimestamps([
        {'start': 1.0, 'end': 1.4, 'word': 'Stay'},
        {'start': 1.45, 'end': 1.8, 'word': 'with'},
        {'start': 1.85, 'end': 2.3, 'word': 'me'},
        {'start': 4.05, 'end': 4.9, 'word': 'Tonight'},
        {'start': 6.0, 'end': 5.0, 'word': 'InvalidRange'},
      ]);
      expect(words.length, 4);

      final lines = buildLyricLines(raw, wordTimestamps: words);
      expect(lines.length, 2);
      expect(lines[0].words.map((w) => w.text), ['Stay', 'with', 'me']);
      expect(lines[1].words.map((w) => w.text), ['Tonight']);
    });

    test('groups untimed words by pauses when no LRC tags exist', () {
      final words = [
        const WordTimestamp(start: 1.0, end: 1.3, word: 'One'),
        const WordTimestamp(start: 1.35, end: 1.7, word: 'two'),
        const WordTimestamp(start: 3.0, end: 3.4, word: 'Three'),
      ];
      final lines = buildLyricLines('', wordTimestamps: words);
      expect(lines.length, 2);
      expect(lines[0].text, 'One two');
      expect(lines[1].text, 'Three');
    });
  });
}
