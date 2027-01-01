import 'dart:math' as math;
import 'package:flutter/widgets.dart';

class LyricWord {
  final Duration time;
  final Duration? end;
  final String text;
  const LyricWord({
    required this.time,
    this.end,
    required this.text,
  });

  LyricWord copyWith({Duration? time, Duration? end, String? text}) =>
      LyricWord(
        time: time ?? this.time,
        end: end ?? this.end,
        text: text ?? this.text,
      );
}

class LyricLine {
  final Duration time;
  final String text;
  final List<LyricWord> words;
  final Duration? endHint;
  const LyricLine({
    required this.time,
    required this.text,
    this.words = const [],
    this.endHint,
  });

  LyricLine copyWith({
    Duration? time,
    String? text,
    List<LyricWord>? words,
    Duration? endHint,
  }) =>
      LyricLine(
        time: time ?? this.time,
        text: text ?? this.text,
        words: words ?? this.words,
        endHint: endHint ?? this.endHint,
      );
}

class WordTimestamp {
  final double start;
  final double end;
  final String word;
  const WordTimestamp({
    required this.start,
    required this.end,
    required this.word,
  });

  factory WordTimestamp.fromJson(Map<String, dynamic> j) => WordTimestamp(
        start: (j['start'] as num?)?.toDouble() ?? 0.0,
        end: (j['end'] as num?)?.toDouble() ?? 0.0,
        word: '${j['word'] ?? ''}',
      );
}

List<WordTimestamp> parseWordTimestamps(dynamic raw) {
  if (raw is! List) return const [];
  final out = <WordTimestamp>[];
  for (final item in raw) {
    if (item is Map) {
      final map = Map<String, dynamic>.from(item);
      final wt = WordTimestamp.fromJson(map);
      if (wt.word.trim().isNotEmpty && wt.end >= wt.start) {
        out.add(wt);
      }
    }
  }
  out.sort((a, b) => a.start.compareTo(b.start));
  return out;
}

Duration _parseLrcTimestamp(String minStr, String secStr, String? fracStr) {
  final minutes = int.parse(minStr);
  final seconds = int.parse(secStr);
  var millis = 0;
  if (fracStr != null && fracStr.isNotEmpty) {
    if (fracStr.length == 1) {
      millis = int.parse(fracStr) * 100;
    } else if (fracStr.length == 2) {
      millis = int.parse(fracStr) * 10;
    } else {
      millis = int.parse(fracStr.substring(0, 3));
    }
  }
  return Duration(minutes: minutes, seconds: seconds, milliseconds: millis);
}

Duration _applyOffset(Duration d, int offsetMs) {
  if (offsetMs == 0) return d;
  final shifted = d - Duration(milliseconds: offsetMs);
  return shifted.isNegative ? Duration.zero : shifted;
}

String sanitizeLyricText(String s) {
  final out = s
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll(r'\/', '')
      .replaceAll(r'\\', ' ')
      .replaceAll(r'\', '')
      // Remove stray standalone slashes used as line/ruby delimiters.
      .replaceAll(RegExp(r'\s+/+\s+'), ' ')
      .replaceAll(RegExp(r'^/+\s*|\s*/+$'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return out;
}

/// Parses standard LRC, multi-timestamp LRC, `[offset:ms]` headers, and Enhanced LRC.
List<LyricLine> parseLrc(String rawLyrics) {
  if (rawLyrics.trim().isEmpty) return const [];

  final rawEntries = <({Duration time, String body})>[];
  final gapMarkers = <Duration>[];

  final offsetRegex =
      RegExp(r'^\[offset\s*:\s*([+-]?\d+)\s*\]$', caseSensitive: false);
  final leadTagRegex = RegExp(r'^\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]');
  final metaTagRegex = RegExp(r'^\[[a-zA-Z]{1,12}\s*:[^\]]*\]$');
  final inlineWordTagRegex = RegExp(r'<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>');

  var headerOffsetMs = 0;

  for (final rawLine in rawLyrics.split(RegExp(r'\r?\n'))) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty) continue;

    final offsetMatch = offsetRegex.firstMatch(trimmed);
    if (offsetMatch != null) {
      headerOffsetMs = int.tryParse(offsetMatch.group(1) ?? '') ?? 0;
      continue;
    }

    var cursor = trimmed;
    final lineTimestamps = <Duration>[];
    while (true) {
      final m = leadTagRegex.firstMatch(cursor);
      if (m == null) break;
      lineTimestamps.add(_parseLrcTimestamp(m.group(1)!, m.group(2)!, m.group(3)));
      cursor = cursor.substring(m.end).trimLeft();
    }

    if (lineTimestamps.isEmpty) {
      if (metaTagRegex.hasMatch(trimmed)) continue;
      continue;
    }

    if (cursor.trim().isEmpty) {
      for (final ts in lineTimestamps) {
        gapMarkers.add(ts);
      }
      continue;
    }

    for (final ts in lineTimestamps) {
      rawEntries.add((time: ts, body: cursor.trim()));
    }
  }

  if (rawEntries.isEmpty) return const [];

  final adjustedGaps =
      gapMarkers.map((g) => _applyOffset(g, headerOffsetMs)).toList()..sort();

  final result = <LyricLine>[];
  for (final entry in rawEntries) {
    final lineTime = _applyOffset(entry.time, headerOffsetMs);
    final body = entry.body;
    final tagMatches = inlineWordTagRegex.allMatches(body).toList();

    if (tagMatches.isEmpty) {
      final clean = sanitizeLyricText(body);
      if (clean.isNotEmpty) {
        result.add(LyricLine(time: lineTime, text: clean));
      }
      continue;
    }

    final words = <LyricWord>[];
    final buf = StringBuffer();
    Duration? explicitEnd;

    // Preserve any text appearing before the first inline word tag.
    if (tagMatches.first.start > 0) {
      final leadChunk = body.substring(0, tagMatches.first.start);
      buf.write(leadChunk);
      _appendWeightedChunkWords(
        target: words,
        chunk: leadChunk,
        chunkStart: lineTime,
        chunkEnd: _applyOffset(
          _parseLrcTimestamp(
            tagMatches.first.group(1)!,
            tagMatches.first.group(2)!,
            tagMatches.first.group(3),
          ),
          headerOffsetMs,
        ),
      );
    }

    for (var k = 0; k < tagMatches.length; k++) {
      final tm = tagMatches[k];
      final wTime = _applyOffset(
        _parseLrcTimestamp(tm.group(1)!, tm.group(2)!, tm.group(3)),
        headerOffsetMs,
      );
      final textStart = tm.end;
      final textEnd =
          k + 1 < tagMatches.length ? tagMatches[k + 1].start : body.length;
      final chunk = body.substring(textStart, textEnd);
      buf.write(chunk);

      if (chunk.trim().isEmpty) {
        // Trailing timestamp with empty text marks the end of the previous word.
        if (k == tagMatches.length - 1 && words.isNotEmpty) {
          explicitEnd = wTime;
          words[words.length - 1] = words.last.copyWith(end: wTime);
        }
        continue;
      }

      Duration? nextTagTime;
      if (k + 1 < tagMatches.length) {
        final nextMatch = tagMatches[k + 1];
        nextTagTime = _applyOffset(
          _parseLrcTimestamp(
            nextMatch.group(1)!,
            nextMatch.group(2)!,
            nextMatch.group(3),
          ),
          headerOffsetMs,
        );
      }

      _appendWeightedChunkWords(
        target: words,
        chunk: chunk,
        chunkStart: wTime,
        chunkEnd: nextTagTime,
      );
    }

    final cleanText = sanitizeLyricText(buf.toString());
    if (cleanText.isNotEmpty) {
      result.add(
        LyricLine(
          time: lineTime,
          text: cleanText,
          words: words,
          endHint: explicitEnd,
        ),
      );
    }
  }

  result.sort((a, b) => a.time.compareTo(b.time));

  // Attach instrumental gap markers strictly between consecutive lines.
  if (adjustedGaps.isNotEmpty && result.isNotEmpty) {
    for (var i = 0; i < result.length; i++) {
      final start = result[i].time;
      final next = i + 1 < result.length ? result[i + 1].time : null;
      for (final g in adjustedGaps) {
        if (g > start && (next == null || g < next)) {
          final currentHint = result[i].endHint;
          if (currentHint == null || g < currentHint) {
            result[i] = result[i].copyWith(endHint: g);
          }
          break;
        }
      }
    }
  }

  return result;
}

void _appendWeightedChunkWords({
  required List<LyricWord> target,
  required String chunk,
  required Duration chunkStart,
  required Duration? chunkEnd,
}) {
  final tokens = RegExp(r'\S+').allMatches(chunk).map((m) => m.group(0)!).toList();
  if (tokens.isEmpty) return;

  if (tokens.length == 1) {
    target.add(LyricWord(time: chunkStart, text: tokens.first));
    return;
  }

  final rawSpanMs = chunkEnd != null
      ? (chunkEnd - chunkStart).inMilliseconds
      : tokens.fold<int>(0, (sum, t) => sum + _estimateWordDurationMs(t));
  final spanMs = rawSpanMs.clamp(tokens.length * 140, tokens.length * 950);
  final weights = tokens.map((t) => _estimateWordDurationMs(t).toDouble()).toList();
  final totalWeight = weights.fold<double>(0, (a, b) => a + b);

  var acc = 0.0;
  for (var i = 0; i < tokens.length; i++) {
    final wStartMs = totalWeight > 0 ? (spanMs * (acc / totalWeight)).round() : 0;
    acc += weights[i];
    final wEndMs = totalWeight > 0 ? (spanMs * (acc / totalWeight)).round() : spanMs;
    target.add(
      LyricWord(
        time: chunkStart + Duration(milliseconds: wStartMs),
        end: chunkEnd != null && i == tokens.length - 1
            ? chunkEnd
            : chunkStart + Duration(milliseconds: math.max(wStartMs + 80, wEndMs)),
        text: tokens[i],
      ),
    );
  }
}

/// Combines parsed LRC lines (or plain lyrics) with server-provided `word_timestamps`.
List<LyricLine> buildLyricLines(
  String rawLyrics, {
  List<WordTimestamp> wordTimestamps = const [],
}) {
  final lines = parseLrc(rawLyrics);
  if (wordTimestamps.isEmpty) return lines;

  if (lines.isEmpty) {
    return _buildLinesFromWordTimestamps(rawLyrics, wordTimestamps);
  }

  final merged = List<LyricLine>.from(lines);
  var wtCursor = 0;

  for (var i = 0; i < merged.length; i++) {
    final line = merged[i];
    final lineStartSec = line.time.inMilliseconds / 1000.0;
    final nextStartSec = i + 1 < merged.length
        ? merged[i + 1].time.inMilliseconds / 1000.0
        : double.infinity;

    if (line.words.length > 1) {
      while (wtCursor < wordTimestamps.length &&
          wordTimestamps[wtCursor].start < nextStartSec - 0.08) {
        wtCursor++;
      }
      continue;
    }

    final lineTokens = _extractNormTokens(line.text);
    if (lineTokens.isEmpty) continue;

    while (wtCursor < wordTimestamps.length &&
        wordTimestamps[wtCursor].start < lineStartSec - 1.5) {
      wtCursor++;
    }

    final matched = _tryMatchLineTokens(
      lineTokens: lineTokens,
      lineStartSec: lineStartSec,
      nextStartSec: nextStartSec,
      wordTimestamps: wordTimestamps,
      startIdx: wtCursor,
    );

    if (matched != null) {
      final words = matched.slice
          .map(
            (wt) => LyricWord(
              time: Duration(milliseconds: (wt.start * 1000).round()),
              end: Duration(milliseconds: (wt.end * 1000).round()),
              text: wt.word,
            ),
          )
          .toList();
      merged[i] = line.copyWith(words: words);
      wtCursor = matched.nextCursor;
      continue;
    }

    final windowWords = <LyricWord>[];
    var probe = wtCursor;
    while (probe < wordTimestamps.length &&
        wordTimestamps[probe].start < lineStartSec - 0.35) {
      probe++;
    }
    while (probe < wordTimestamps.length &&
        wordTimestamps[probe].start < nextStartSec - 0.08 &&
        windowWords.length < lineTokens.length + 3) {
      final wt = wordTimestamps[probe];
      if (wt.start >= lineStartSec - 0.35) {
        windowWords.add(
          LyricWord(
            time: Duration(milliseconds: (wt.start * 1000).round()),
            end: Duration(milliseconds: (wt.end * 1000).round()),
            text: wt.word,
          ),
        );
      }
      probe++;
    }
    if (windowWords.length >= math.max(1, (lineTokens.length * 0.5).ceil())) {
      merged[i] = line.copyWith(words: windowWords);
      wtCursor = probe;
    }
  }

  return merged;
}

({List<WordTimestamp> slice, int nextCursor})? _tryMatchLineTokens({
  required List<String> lineTokens,
  required double lineStartSec,
  required double nextStartSec,
  required List<WordTimestamp> wordTimestamps,
  required int startIdx,
}) {
  final n = lineTokens.length;
  if (n == 0) return null;

  for (var offset = 0; offset <= 4; offset++) {
    final idx = startIdx + offset;
    if (idx + n > wordTimestamps.length) break;
    final first = wordTimestamps[idx];
    if (first.start > lineStartSec + 2.5) break;
    if (first.start >= nextStartSec - 0.05) break;

    var hits = 0;
    for (var k = 0; k < n; k++) {
      final wtNorm = _normWord(wordTimestamps[idx + k].word);
      if (wtNorm == lineTokens[k] ||
          (wtNorm.isNotEmpty &&
              lineTokens[k].isNotEmpty &&
              (wtNorm.startsWith(lineTokens[k]) ||
                  lineTokens[k].startsWith(wtNorm)))) {
        hits++;
      }
    }

    final threshold = n == 1 ? 1 : (n * 0.7).ceil();
    if (hits >= threshold &&
        wordTimestamps[idx + n - 1].start < nextStartSec + 0.15) {
      return (
        slice: wordTimestamps.sublist(idx, idx + n),
        nextCursor: idx + n,
      );
    }
  }
  return null;
}

List<LyricLine> _buildLinesFromWordTimestamps(
  String rawLyrics,
  List<WordTimestamp> wordTimestamps,
) {
  final plainLines = rawLyrics
      .split(RegExp(r'\r?\n'))
      .map(sanitizeLyricText)
      .where((l) => l.isNotEmpty)
      .toList();

  if (plainLines.isNotEmpty) {
    final out = <LyricLine>[];
    var cursor = 0;
    for (final pl in plainLines) {
      final tokens = _extractNormTokens(pl);
      if (tokens.isEmpty || cursor >= wordTimestamps.length) continue;

      final take = math.min(tokens.length, wordTimestamps.length - cursor);
      var matched = 0;
      for (var k = 0; k < take; k++) {
        if (_normWord(wordTimestamps[cursor + k].word) == tokens[k]) matched++;
      }
      if (matched >= math.max(1, (take * 0.5).ceil())) {
        final slice = wordTimestamps.sublist(cursor, cursor + take);
        out.add(
          LyricLine(
            time: Duration(milliseconds: (slice.first.start * 1000).round()),
            text: pl,
            words: slice
                .map(
                  (wt) => LyricWord(
                    time: Duration(milliseconds: (wt.start * 1000).round()),
                    end: Duration(milliseconds: (wt.end * 1000).round()),
                    text: wt.word,
                  ),
                )
                .toList(),
          ),
        );
        cursor += take;
      }
    }
    if (out.length >= (plainLines.length * 0.5).ceil()) {
      return out;
    }
  }

  // Group untimed words by natural pauses (> 0.72s) or 7-word chunks.
  final grouped = <LyricLine>[];
  final current = <WordTimestamp>[];

  void flush() {
    if (current.isEmpty) return;
    final text = current.map((w) => w.word.trim()).where((s) => s.isNotEmpty).join(' ');
    if (text.isNotEmpty) {
      grouped.add(
        LyricLine(
          time: Duration(milliseconds: (current.first.start * 1000).round()),
          text: text,
          words: current
              .map(
                (wt) => LyricWord(
                  time: Duration(milliseconds: (wt.start * 1000).round()),
                  end: Duration(milliseconds: (wt.end * 1000).round()),
                  text: wt.word,
                ),
              )
              .toList(),
        ),
      );
    }
    current.clear();
  }

  for (final wt in wordTimestamps) {
    if (current.isNotEmpty) {
      final gap = wt.start - current.last.end;
      if (gap > 0.72 || current.length >= 7) {
        flush();
      }
    }
    current.add(wt);
  }
  flush();
  return grouped;
}

String _normWord(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

List<String> _extractNormTokens(String text) => text
    .split(RegExp(r'\s+'))
    .map(_normWord)
    .where((w) => w.isNotEmpty)
    .toList();

int _countSyllables(String word) {
  final cleaned = word.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
  if (cleaned.isEmpty) {
    final hasAnyWordChar =
        RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(word);
    return hasAnyWordChar ? math.max(1, (word.length / 2.5).ceil()) : 1;
  }
  var count = 0;
  var prevVowel = false;
  const vowels = 'aeiouy';
  for (var i = 0; i < cleaned.length; i++) {
    final isVowel = vowels.contains(cleaned[i]);
    if (isVowel && !prevVowel) count++;
    prevVowel = isVowel;
  }
  if (cleaned.endsWith('e') &&
      !cleaned.endsWith('le') &&
      count > 1 &&
      cleaned.length > 2) {
    count--;
  }
  return math.max(1, count);
}

int _punctuationPauseMs(String token) {
  if (RegExp(r'[.!?…]+$').hasMatch(token)) return 180;
  if (RegExp(r'[,;:—–-]+$').hasMatch(token)) return 110;
  return 0;
}

int _estimateWordDurationMs(String token) {
  final cleanLen =
      token.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '').length;
  final syllables = _countSyllables(token);
  final punct = _punctuationPauseMs(token);
  return syllables * 155 + cleanLen * 55 + punct;
}

class TimedWordSpan {
  final int startChar;
  final int endChar;
  final Duration start;
  final Duration end;
  const TimedWordSpan({
    required this.startChar,
    required this.endChar,
    required this.start,
    required this.end,
  });
}

class ResolvedLine {
  final LyricLine source;
  final Duration start;
  final Duration effectiveEnd;
  final int charCount;
  final List<TimedWordSpan> spans;
  const ResolvedLine({
    required this.source,
    required this.start,
    required this.effectiveEnd,
    required this.charCount,
    required this.spans,
  });
}

List<ResolvedLine> resolveLines(
  List<LyricLine> lines,
  Duration? trackDuration,
) {
  if (lines.isEmpty) return const [];

  final resolved = <ResolvedLine>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final chars = line.text.characters.toList();
    final charCount = math.max(1, chars.length);

    final nextLineStart = i + 1 < lines.length
        ? lines[i + 1].time
        : (trackDuration != null && trackDuration > line.time
            ? trackDuration
            : line.time + const Duration(seconds: 5));
    // Detect overlapping lines (same timestamp, parenthetical backing cue, or tight overlap).
    final nextText = i + 1 < lines.length ? lines[i + 1].text.trim() : '';
    final gapToNextMs = (nextLineStart - line.time).inMilliseconds;
    final looksLikeBackingOverlap = i + 1 < lines.length &&
        (gapToNextMs <= 450 ||
            nextText.startsWith('(') ||
            (gapToNextMs < 1750 && line.text.length > 26));
    final boundCandidate = looksLikeBackingOverlap && i + 2 < lines.length
        ? lines[i + 2].time
        : nextLineStart;
    final gapBound = (line.endHint != null &&
            line.endHint! > line.time &&
            line.endHint! < boundCandidate)
        ? line.endHint!
        : boundCandidate;

    var lineStart = line.time;
    if (line.words.isNotEmpty) {
      final firstWt = line.words.first.time;
      final diffMs = (line.time - firstWt).inMilliseconds;
      final prevEnd =
          resolved.isNotEmpty ? resolved.last.effectiveEnd : Duration.zero;
      if (diffMs > 0 && diffMs <= 350 && firstWt >= prevEnd) {
        lineStart = firstWt;
      }
    }

    final rawGapMs = math.max(120, (gapBound - lineStart).inMilliseconds);

    List<TimedWordSpan>? wordSpans;
    if (line.words.isNotEmpty) {
      wordSpans = _mapTimedWordsToChars(
        words: line.words,
        chars: chars,
        lineStart: lineStart,
        gapBound: gapBound,
        hasNextLine: !looksLikeBackingOverlap &&
            (i + 1 < lines.length || line.endHint != null),
      );
    }

    if (wordSpans != null && wordSpans.isNotEmpty) {
      resolved.add(
        ResolvedLine(
          source: line,
          start: lineStart,
          effectiveEnd: wordSpans.last.end,
          charCount: charCount,
          spans: wordSpans,
        ),
      );
      continue;
    }

    final tokenRanges = findCharTokenRanges(chars);
    if (tokenRanges.isEmpty) {
      final fallbackEnd = lineStart +
          Duration(milliseconds: math.min(rawGapMs, 1600));
      resolved.add(
        ResolvedLine(
          source: line,
          start: lineStart,
          effectiveEnd: fallbackEnd,
          charCount: charCount,
          spans: [
            TimedWordSpan(
              startChar: 0,
              endChar: charCount,
              start: lineStart,
              end: fallbackEnd,
            ),
          ],
        ),
      );
      continue;
    }

    final weights = <double>[];
    var estTotalMs = 0;
    for (final r in tokenRanges) {
      final token = chars.sublist(r.start, r.end).join();
      final wMs = _estimateWordDurationMs(token);
      estTotalMs += wMs;
      weights.add(math.max(120, wMs).toDouble());
    }
    estTotalMs = estTotalMs.clamp(550, 6800);

    final hasBoundary =
        !looksLikeBackingOverlap && (i + 1 < lines.length || line.endHint != null);
    final reserveMs = hasBoundary
        ? (rawGapMs > 1800
            ? 250
            : (rawGapMs * 0.14).round().clamp(60, 250))
        : (rawGapMs > 500 ? 160 : 60);
    final maxAllowedMs = math.max(180, rawGapMs - reserveMs);
    final effectiveDurMs = math.min(estTotalMs, maxAllowedMs);

    final totalWeight = weights.fold<double>(0, (a, b) => a + b);
    final spans = <TimedWordSpan>[];
    var acc = 0.0;
    for (var k = 0; k < tokenRanges.length; k++) {
      final r = tokenRanges[k];
      final sMs = (effectiveDurMs * (acc / totalWeight)).round();
      acc += weights[k];
      final eMs = math.max(
        sMs + 50,
        (effectiveDurMs * (acc / totalWeight)).round(),
      );
      spans.add(
        TimedWordSpan(
          startChar: r.start,
          endChar: r.end,
          start: lineStart + Duration(milliseconds: sMs),
          end: lineStart + Duration(milliseconds: eMs),
        ),
      );
    }

    resolved.add(
      ResolvedLine(
        source: line,
        start: lineStart,
        effectiveEnd: spans.last.end,
        charCount: charCount,
        spans: spans,
      ),
    );
  }
  return resolved;
}

List<({int start, int end})> findCharTokenRanges(List<String> chars) {
  final ranges = <({int start, int end})>[];
  var i = 0;
  while (i < chars.length) {
    while (i < chars.length && chars[i].trim().isEmpty) {
      i++;
    }
    if (i >= chars.length) break;
    final start = i;
    while (i < chars.length && chars[i].trim().isNotEmpty) {
      i++;
    }
    ranges.add((start: start, end: i));
  }
  return ranges;
}

List<TimedWordSpan>? _mapTimedWordsToChars({
  required List<LyricWord> words,
  required List<String> chars,
  required Duration lineStart,
  required Duration gapBound,
  required bool hasNextLine,
}) {
  final tokenRanges = findCharTokenRanges(chars);
  if (tokenRanges.isEmpty) return null;

  final matchedIndices = <({int startChar, int endChar})>[];
  var charCursor = 0;

  for (final w in words) {
    final needleChars = w.text.trim().characters.toList();
    if (needleChars.isEmpty) continue;

    final found = _findCharsSlice(chars, needleChars, charCursor);
    if (found != null) {
      matchedIndices.add(found);
      charCursor = found.endChar;
      continue;
    }

    final wNorm = _normWord(w.text);
    ({int startChar, int endChar})? tokenHit;
    for (final tr in tokenRanges) {
      if (tr.start < charCursor) continue;
      final tokenStr = chars.sublist(tr.start, tr.end).join();
      final tNorm = _normWord(tokenStr);
      if (tNorm == wNorm ||
          (wNorm.isNotEmpty &&
              tNorm.isNotEmpty &&
              (tNorm.contains(wNorm) || wNorm.contains(tNorm)))) {
        tokenHit = (startChar: tr.start, endChar: tr.end);
        break;
      }
    }
    if (tokenHit != null) {
      matchedIndices.add(tokenHit);
      charCursor = tokenHit.endChar;
    } else {
      return null;
    }
  }

  if (matchedIndices.length != words.length) return null;

  final maxLineEnd = hasNextLine
      ? gapBound -
          Duration(
            milliseconds:
                (gapBound - lineStart).inMilliseconds > 280 ? 120 : 40,
          )
      : gapBound;

  final spans = <TimedWordSpan>[];
  for (var k = 0; k < words.length; k++) {
    final w = words[k];
    final m = matchedIndices[k];
    var wStart = w.time < lineStart ? lineStart : w.time;
    if (spans.isNotEmpty && wStart < spans.last.end) {
      if (wStart < spans.last.start) wStart = spans.last.start;
    }

    Duration wEnd;
    if (w.end != null && w.end! > wStart) {
      wEnd = w.end! > maxLineEnd ? maxLineEnd : w.end!;
      if (wEnd <= wStart) {
        wEnd = wStart + const Duration(milliseconds: 80);
      }
    } else {
      // Enhanced LRC provides only word starts; cap word hold across pauses.
      final estMs = _estimateWordDurationMs(w.text).clamp(240, 1100);
      final nextBoundary =
          k + 1 < words.length ? words[k + 1].time : maxLineEnd;
      final cappedByEst = wStart + Duration(milliseconds: estMs);
      wEnd = nextBoundary < cappedByEst ? nextBoundary : cappedByEst;
      if (wEnd > maxLineEnd) wEnd = maxLineEnd;
      if (wEnd <= wStart) {
        wEnd = wStart + const Duration(milliseconds: 90);
      }
    }

    spans.add(
      TimedWordSpan(
        startChar: m.startChar,
        endChar: m.endChar,
        start: wStart,
        end: wEnd,
      ),
    );
  }

  return spans;
}

({int startChar, int endChar})? _findCharsSlice(
  List<String> haystack,
  List<String> needle,
  int fromIndex,
) {
  if (needle.isEmpty || needle.length > haystack.length - fromIndex) return null;
  for (var i = fromIndex; i <= haystack.length - needle.length; i++) {
    var exact = true;
    var caseInsensitive = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        exact = false;
        if (haystack[i + j].toLowerCase() != needle[j].toLowerCase()) {
          caseInsensitive = false;
          break;
        }
      }
    }
    if (exact || caseInsensitive) {
      var end = i + needle.length;
      while (end < haystack.length &&
          haystack[end].trim().isNotEmpty &&
          RegExp(r'^[,.;:!?…"’\x27)\]]+$').hasMatch(haystack[end])) {
        end++;
      }
      return (startChar: i, endChar: end);
    }
  }
  return null;
}
