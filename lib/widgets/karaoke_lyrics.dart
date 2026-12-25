import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../main.dart';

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

String _sanitizeLyricText(String s) {
  var out = s
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll(r'\/', '')
      .replaceAll(r'\\', ' ')
      .replaceAll(r'\', '')
      // Remove stray standalone slashes used as line/ruby delimiters
      .replaceAll(RegExp(r'\s+/+\s+'), ' ')
      .replaceAll(RegExp(r'^/+\s*|\s*/+$'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return out;
}

/// Parses standard LRC, multi-timestamp LRC (`[00:10.00][01:02.00]line`),
/// `[offset:ms]` headers, and Enhanced LRC (`<mm:ss.xx>word`) into sorted lines.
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
      final clean = _sanitizeLyricText(body);
      if (clean.isNotEmpty) {
        result.add(LyricLine(time: lineTime, text: clean));
      }
      continue;
    }

    final words = <LyricWord>[];
    final buf = StringBuffer();
    Duration? explicitEnd;

    // Preserve any text appearing before the first `<mm:ss.xx>` tag.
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
        // Trailing `<mm:ss.xx>` tag with empty text marks end of the previous word.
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

    final cleanText = _sanitizeLyricText(buf.toString());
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

    // Try exact/fuzzy token-sequence match near this line's start time.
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

    // Fallback: collect word timestamps inside `[lineStart - 0.35s, nextStart - 0.08s)`.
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
      .map(_sanitizeLyricText)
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

  // Group word_timestamps automatically by natural pauses (> 0.72s) or 7 words.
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

class _TimedWordSpan {
  final int startChar;
  final int endChar;
  final Duration start;
  final Duration end;
  const _TimedWordSpan({
    required this.startChar,
    required this.endChar,
    required this.start,
    required this.end,
  });
}

class _ResolvedLine {
  final LyricLine source;
  final Duration start;
  final Duration effectiveEnd;
  final int charCount;
  final List<_TimedWordSpan> spans;
  const _ResolvedLine({
    required this.source,
    required this.start,
    required this.effectiveEnd,
    required this.charCount,
    required this.spans,
  });
}

List<_ResolvedLine> _resolveLines(
  List<LyricLine> lines,
  Duration? trackDuration,
) {
  if (lines.isEmpty) return const [];

  final resolved = <_ResolvedLine>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final chars = line.text.characters.toList();
    final charCount = math.max(1, chars.length);

    final nextLineStart = i + 1 < lines.length
        ? lines[i + 1].time
        : (trackDuration != null && trackDuration > line.time
            ? trackDuration
            : line.time + const Duration(seconds: 5));
    // Detect overlapping lines (same timestamp, parenthetical backing/chorus cue, or tight overlap)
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

    // Attempt exact word-to-character mapping if word timestamps exist.
    List<_TimedWordSpan>? wordSpans;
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
        _ResolvedLine(
          source: line,
          start: lineStart,
          effectiveEnd: wordSpans.last.end,
          charCount: charCount,
          spans: wordSpans,
        ),
      );
      continue;
    }

    // Line-only LRC: compute realistic bounded singing duration + syllable-weighted spans.
    final tokenRanges = _findCharTokenRanges(chars);
    if (tokenRanges.isEmpty) {
      final fallbackEnd = lineStart +
          Duration(milliseconds: math.min(rawGapMs, 1600));
      resolved.add(
        _ResolvedLine(
          source: line,
          start: lineStart,
          effectiveEnd: fallbackEnd,
          charCount: charCount,
          spans: [
            _TimedWordSpan(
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
    final spans = <_TimedWordSpan>[];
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
        _TimedWordSpan(
          startChar: r.start,
          endChar: r.end,
          start: lineStart + Duration(milliseconds: sMs),
          end: lineStart + Duration(milliseconds: eMs),
        ),
      );
    }

    resolved.add(
      _ResolvedLine(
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

List<({int start, int end})> _findCharTokenRanges(List<String> chars) {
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

List<_TimedWordSpan>? _mapTimedWordsToChars({
  required List<LyricWord> words,
  required List<String> chars,
  required Duration lineStart,
  required Duration gapBound,
  required bool hasNextLine,
}) {
  final tokenRanges = _findCharTokenRanges(chars);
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

    // Fallback: match next available token range if normalized text matches.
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

  final spans = <_TimedWordSpan>[];
  for (var k = 0; k < words.length; k++) {
    final w = words[k];
    final m = matchedIndices[k];
    var wStart = w.time < lineStart ? lineStart : w.time;
    if (spans.isNotEmpty && wStart < spans.last.end) {
      // Allow tiny overlap only by advancing monotonically past previous end if needed.
      if (wStart < spans.last.start) wStart = spans.last.start;
    }

    Duration wEnd;
    if (w.end != null && w.end! > wStart) {
      // Explicit server timing: respect it while bounding cleanly before next line.
      wEnd = w.end! > maxLineEnd ? maxLineEnd : w.end!;
      if (wEnd <= wStart) {
        wEnd = wStart + const Duration(milliseconds: 80);
      }
    } else {
      // Enhanced LRC has only word starts: never stretch > ~1.1s across pauses.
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
      _TimedWordSpan(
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
      // Absorb immediately attached trailing punctuation if followed by space/end.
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

class _LyricState {
  final int activeIndex;
  final Map<int, double> activeProgress;
  const _LyricState(this.activeIndex, this.activeProgress);
}

/// Full-screen immersive lyrics view:
/// - Rich saturated blurred album-art atmospheric backdrop
/// - Clean header with layout toggle, inline sync nudge, refresh & close
/// - Top & bottom ShaderMask edge fades + floating bold typography
/// - Exact word-to-character sweep with subtle logarithmic per-letter bob
class FullScreenLyricsView extends StatefulWidget {
  const FullScreenLyricsView({
    super.key,
    required this.songTitle,
    required this.artistName,
    required this.lines,
    required this.loading,
    this.wordTimestamps = const [],
    this.plainText,
    this.pictureBytes,
    this.fallbackCoverUrl,
    this.onRefresh,
    required this.onClose,
  });

  final String songTitle;
  final String artistName;
  final List<LyricLine> lines;
  final List<WordTimestamp> wordTimestamps;
  final bool loading;
  final String? plainText;
  final Uint8List? pictureBytes;
  final String? fallbackCoverUrl;
  final VoidCallback? onRefresh;
  final VoidCallback onClose;

  @override
  State<FullScreenLyricsView> createState() => _FullScreenLyricsViewState();
}

class _FullScreenLyricsViewState extends State<FullScreenLyricsView>
    with TickerProviderStateMixin {
  static final int _visualLeadMs = Platform.isAndroid ? 75 : 30;

  late final Ticker _ticker;
  late final AnimationController _ambientCtrl;
  final _activeKey = GlobalKey();
  final _scrollCtrl = ScrollController();
  final _lyricState = ValueNotifier<_LyricState>(const _LyricState(-1, {}));
  final _clock = Stopwatch()..start();
  Duration _anchorPos = Duration.zero;
  int _anchorClockMs = 0;
  bool _wasPlaying = false;

  late List<_ResolvedLine> _resolved;
  int _lastActive = -1;
  double _dragDown = 0;
  bool _showSyncBar = false;
  bool _userScrolling = false;
  Timer? _scrollResumeTimer;

  Color _tintA = const Color(0xFF4A1818);
  Color _tintB = const Color(0xFF1A2234);

  @override
  void initState() {
    super.initState();
    _rebuildResolved();
    _extractPalette();
    _ambientCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 14),
    )..repeat(reverse: true);
    _ticker = createTicker((_) => _tick())..start();
    AppSettings.revision.addListener(_onSettingsChanged);
  }

  @override
  void didUpdateWidget(covariant FullScreenLyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.lines, widget.lines) ||
        !identical(oldWidget.wordTimestamps, widget.wordTimestamps)) {
      _rebuildResolved();
      _lastActive = -1;
      _tick(forceEmit: true);
    }
    if (oldWidget.pictureBytes != widget.pictureBytes ||
        oldWidget.fallbackCoverUrl != widget.fallbackCoverUrl) {
      _extractPalette();
    }
  }

  void _onSettingsChanged() {
    if (mounted) {
      _tick(forceEmit: true);
      setState(() {});
    }
  }

  void _rebuildResolved() {
    final effectiveLines = widget.wordTimestamps.isNotEmpty &&
            widget.lines.every((l) => l.words.isEmpty)
        ? _mergeWordsIntoExistingLines(widget.lines, widget.wordTimestamps)
        : widget.lines;
    _resolved = _resolveLines(effectiveLines, audio.duration);
  }

  List<LyricLine> _mergeWordsIntoExistingLines(
    List<LyricLine> lines,
    List<WordTimestamp> wordTimestamps,
  ) {
    if (lines.isEmpty) {
      return buildLyricLines(widget.plainText ?? '', wordTimestamps: wordTimestamps);
    }
    final buf = StringBuffer();
    for (final l in lines) {
      final mm = l.time.inMinutes.toString().padLeft(2, '0');
      final ss = (l.time.inSeconds % 60).toString().padLeft(2, '0');
      final ms = (l.time.inMilliseconds % 1000).toString().padLeft(3, '0');
      buf.writeln('[$mm:$ss.$ms]${l.text}');
    }
    return buildLyricLines(buf.toString(), wordTimestamps: wordTimestamps);
  }

  Future<void> _extractPalette() async {
    ImageProvider? provider;
    if (widget.pictureBytes != null) {
      provider = ResizeImage(MemoryImage(widget.pictureBytes!), width: 32, height: 32);
    } else if (widget.fallbackCoverUrl != null) {
      provider = ResizeImage(NetworkImage(widget.fallbackCoverUrl!), width: 32, height: 32);
    }
    if (provider == null) return;

    try {
      final scheme = await ColorScheme.fromImageProvider(
        provider: provider,
        brightness: Brightness.dark,
      );
      if (!mounted) return;
      setState(() {
        _tintA = _boostSaturation(scheme.primary, 0.72, 0.24);
        _tintB = _boostSaturation(scheme.tertiary, 0.65, 0.16);
      });
    } catch (_) {}
  }

  Color _boostSaturation(Color base, double targetSat, double targetLight) {
    final hsl = HSLColor.fromColor(base);
    return hsl
        .withSaturation(math.max(hsl.saturation, targetSat).clamp(0.35, 0.90))
        .withLightness(targetLight.clamp(0.12, 0.34))
        .toColor();
  }

  double _progressForLine(_ResolvedLine line, Duration now) {
    if (now >= line.effectiveEnd) return 1.0;
    if (now <= line.start) return 0.0;
    if (line.spans.isNotEmpty) {
      final wIdx = line.spans.lastIndexWhere((s) => s.start <= now);
      if (wIdx >= 0) {
        final span = line.spans[wIdx];
        final spanMs = (span.end - span.start).inMilliseconds;
        if (now <= span.end) {
          final wFrac = spanMs > 0
              ? ((now - span.start).inMilliseconds / spanMs).clamp(0.0, 1.0)
              : 1.0;
          final exactChar =
              span.startChar + wFrac * (span.endChar - span.startChar);
          return (exactChar / line.charCount).clamp(0.0, 1.0);
        }
        // Smooth gentle drift across gaps between words so highlight never freezes hard
        if (wIdx + 1 < line.spans.length) {
          final nextSpan = line.spans[wIdx + 1];
          final gapMs = (nextSpan.start - span.end).inMilliseconds;
          if (gapMs > 0) {
            final gapFrac = Curves.easeInOut.transform(
              ((now - span.end).inMilliseconds / gapMs).clamp(0.0, 1.0),
            );
            final driftChar =
                span.endChar + gapFrac * (nextSpan.startChar - span.endChar);
            return (driftChar / line.charCount).clamp(0.0, 1.0);
          }
        }
        return (span.endChar / line.charCount).clamp(0.0, 1.0);
      }
    }
    final spanMs = (line.effectiveEnd - line.start).inMilliseconds;
    if (spanMs > 0) {
      return ((now - line.start).inMilliseconds / spanMs).clamp(0.0, 1.0);
    }
    return 0.0;
  }

  bool _mapsEqual(Map<int, double> a, Map<int, double> b) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      final bv = b[e.key];
      if (bv == null || (bv - e.value).abs() >= 0.0015) return false;
    }
    return true;
  }

  Duration _smoothPosition() {
    final rawPos = audio.position;
    final playing = audio.playing;
    final nowClockMs = _clock.elapsedMilliseconds;

    if (!playing) {
      _anchorPos = rawPos;
      _anchorClockMs = nowClockMs;
      _wasPlaying = false;
      return rawPos;
    }

    if (!_wasPlaying || rawPos != _anchorPos) {
      final predicted = _anchorPos + Duration(milliseconds: nowClockMs - _anchorClockMs);
      final driftMs = (rawPos - predicted).inMilliseconds.abs();
      // Re-anchor smoothly when ExoPlayer reports a new position or jumps/seeks
      if (!_wasPlaying || driftMs > 180) {
        _anchorPos = rawPos;
        _anchorClockMs = nowClockMs;
      } else {
        // Gentle blend toward reported position eliminates jitter while staying accurate
        final blendedMs = (predicted.inMilliseconds * 0.6 + rawPos.inMilliseconds * 0.4).round();
        _anchorPos = Duration(milliseconds: blendedMs);
        _anchorClockMs = nowClockMs;
      }
      _wasPlaying = true;
    }

    final elapsedMs = (nowClockMs - _anchorClockMs).clamp(0, 600);
    return _anchorPos + Duration(milliseconds: (elapsedMs * audio.speed.value).round());
  }

  void _tick({bool forceEmit = false}) {
    if (_resolved.isEmpty) return;
    final rawPos = _smoothPosition();
    final totalOffsetMs = _visualLeadMs + AppSettings.lyricsSyncOffsetMs;
    final nowRaw = rawPos + Duration(milliseconds: totalOffsetMs);
    final now = nowRaw.isNegative ? Duration.zero : nowRaw;

    final primary = _resolved.lastIndexWhere((l) => l.start <= now);
    final nextProgress = <int, double>{};
    for (var k = 0; k < _resolved.length; k++) {
      final line = _resolved[k];
      if (line.start > now) break;
      // Keep overlapping lines active together until each line's effectiveEnd finishes,
      // and keep primaryIndex highlighted cleanly if a pause follows before next line.
      if (now <= line.effectiveEnd || k == primary) {
        nextProgress[k] = _progressForLine(line, now);
      }
    }

    final prev = _lyricState.value;
    if (!forceEmit &&
        primary == prev.activeIndex &&
        _mapsEqual(nextProgress, prev.activeProgress)) {
      return;
    }

    final moved = primary != _lastActive;
    _lastActive = primary;
    _lyricState.value = _LyricState(primary, nextProgress);

    if (moved && !_userScrolling) {
      _scrollToActiveLine();
    }
  }

  void _scrollToActiveLine() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _activeKey.currentContext;
      if (mounted && target != null) {
        Scrollable.ensureVisible(
          target,
          alignment: 0.28,
          duration: const Duration(milliseconds: 420),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  void _nudgeOffset(int deltaMs) {
    final next = (AppSettings.lyricsSyncOffsetMs + deltaMs).clamp(-500, 500);
    AppSettings.setInt(
      's_lyrics_sync_ms',
      next,
      (x) => AppSettings.lyricsSyncOffsetMs = x,
    );
  }

  void _resetOffset() {
    AppSettings.setInt(
      's_lyrics_sync_ms',
      0,
      (x) => AppSettings.lyricsSyncOffsetMs = x,
    );
  }

  void _toggleLayout() {
    AppSettings.setBool(
      's_lyrics_centered',
      !AppSettings.lyricsCentered,
      (x) => AppSettings.lyricsCentered = x,
    );
  }

  @override
  void dispose() {
    AppSettings.revision.removeListener(_onSettingsChanged);
    _scrollResumeTimer?.cancel();
    _ticker.dispose();
    _ambientCtrl.dispose();
    _scrollCtrl.dispose();
    _lyricState.dispose();
    super.dispose();
  }

  Widget _buildActiveLine(
    String text,
    double progress,
    bool centered, {
    bool isSecondaryOverlap = false,
  }) {
    final fontSize = AppSettings.lyricsFontSize + (isSecondaryOverlap ? 0 : 2);
    final align = centered ? TextAlign.center : TextAlign.left;

    if (!AppSettings.karaokeWordGlow) {
      return Text(
        text,
        textAlign: align,
        style: TextStyle(
          color: Colors.white.withValues(alpha: isSecondaryOverlap ? 0.92 : 1.0),
          fontSize: fontSize,
          height: 1.32,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.2,
          shadows: [
            Shadow(color: Colors.white.withValues(alpha: 0.28), blurRadius: 12),
            Shadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 8),
          ],
        ),
      );
    }

    final letters = text.characters.toList();
    final tokenRanges = _findCharTokenRanges(letters);
    if (tokenRanges.isEmpty) {
      return Text(text, textAlign: align);
    }

    const edgeWidth = 2.1;
    final cursor = progress * (letters.length + edgeWidth);

    return Wrap(
      alignment: centered ? WrapAlignment.center : WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: fontSize * 0.24,
      runSpacing: (fontSize * 0.14).clamp(4.0, 10.0),
      children: [
        for (final range in tokenRanges)
          (() {
            final wordLetters = letters.sublist(range.start, range.end);

            return Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                for (var k = 0; k < wordLetters.length; k++)
                  (() {
                    final globalIdx = range.start + k;
                    final raw =
                        ((cursor - globalIdx) / edgeWidth).clamp(0.0, 1.0);
                    final f = Curves.easeOut.transform(raw);
                    final normDist = ((cursor - globalIdx).abs() / 2.2)
                        .clamp(0.0, 1.0);
                    final bob = math
                        .log(1 + (1 - normDist) * (math.e - 1))
                        .clamp(0.0, 1.0);
                    final letterLiftY = -4.5 * bob;

                    return Transform.translate(
                      offset: Offset(0, letterLiftY),
                      child: Text(
                        wordLetters[k],
                        style: TextStyle(
                          fontSize: fontSize,
                          height: 1.30,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                          color: Color.lerp(
                            Colors.white.withValues(alpha: 0.38),
                            Colors.white.withValues(
                              alpha: isSecondaryOverlap ? 0.95 : 1.0,
                            ),
                            f,
                          ),
                          shadows: f > 0.15
                              ? [
                                  Shadow(
                                    color: Colors.white.withValues(
                                      alpha: (0.42 + 0.24 * bob) * f,
                                    ),
                                    blurRadius: 12 * f,
                                  ),
                                  Shadow(
                                    color: Colors.black.withValues(alpha: 0.28),
                                    blurRadius: 6,
                                  ),
                                ]
                              : [
                                  Shadow(
                                    color: Colors.black.withValues(alpha: 0.22),
                                    blurRadius: 6,
                                  ),
                                ],
                        ),
                      ),
                    );
                  })(),
              ],
            );
          })(),
      ],
    );
  }

  Widget _buildInactiveLine(
    String text, {
    required int distance,
    required bool isPast,
    required bool centered,
  }) {
    final fontSize = AppSettings.lyricsFontSize - 1;
    final align = centered ? TextAlign.center : TextAlign.left;
    final double alpha;
    if (isPast) {
      alpha = distance <= 1 ? 0.30 : (distance == 2 ? 0.22 : 0.16);
    } else {
      alpha = distance <= 1 ? 0.46 : (distance == 2 ? 0.38 : 0.28);
    }

    final textWidget = Text(
      text,
      textAlign: align,
      style: TextStyle(
        color: Colors.white.withValues(alpha: alpha),
        fontSize: fontSize,
        height: 1.34,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.15,
        shadows: [
          Shadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 6,
          ),
        ],
      ),
    );

    if (distance >= 3) {
      final sigma = ((distance - 2) * 0.55).clamp(0.0, 1.65);
      if (sigma >= 0.35) {
        return ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          child: textWidget,
        );
      }
    }
    return textWidget;
  }

  Widget _buildBackground() {
    Widget art;
    if (widget.pictureBytes != null) {
      art = Image.memory(
        widget.pictureBytes!,
        cacheWidth: 96,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
      );
    } else if (widget.fallbackCoverUrl != null) {
      art = Image.network(
        widget.fallbackCoverUrl!,
        cacheWidth: 96,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => ColoredBox(color: _tintA),
      );
    } else {
      art = ColoredBox(color: _tintA);
    }

    // Saturation boost matrix (1.38x) for vibrant atmospheric backdrop
    const sat = 1.38;
    const inv = 1.0 - sat;
    const rW = 0.2126 * inv;
    const gW = 0.7152 * inv;
    const bW = 0.0722 * inv;
    const satMatrix = ColorFilter.matrix(<double>[
      rW + sat, gW, bW, 0, 0,
      rW, gW + sat, bW, 0, 0,
      rW, gW, bW + sat, 0, 0,
      0, 0, 0, 1, 0,
    ]);

    final blurSigma = (AppSettings.lyricsBlurSigma * 1.35).clamp(18.0, 56.0);
    final scrimAlpha = (AppSettings.lyricsGlassOpacity * 0.62).clamp(0.14, 0.52);

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: Color.lerp(_tintA, _tintB, 0.45) ?? const Color(0xFF1A1216),
          ),
          ColorFiltered(
            colorFilter: satMatrix,
            child: FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: 96,
                height: 180,
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(
                    sigmaX: (blurSigma * 0.28).clamp(6.0, 16.0),
                    sigmaY: (blurSigma * 0.28).clamp(6.0, 16.0),
                    tileMode: TileMode.mirror,
                  ),
                  child: art,
                ),
              ),
            ),
          ),
          AnimatedBuilder(
            animation: _ambientCtrl,
            builder: (context, _) {
              final t = Curves.easeInOut.transform(_ambientCtrl.value);
              return DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(-0.55 + 1.1 * t, -0.45 + 0.5 * t),
                    radius: 1.15,
                    colors: [
                      _tintA.withValues(alpha: 0.55),
                      _tintB.withValues(alpha: 0.35),
                      Colors.black.withValues(alpha: scrimAlpha + 0.14),
                    ],
                  ),
                ),
              );
            },
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: scrimAlpha * 0.85),
                  Colors.black.withValues(alpha: scrimAlpha * 0.45),
                  Colors.black.withValues(alpha: scrimAlpha),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(bool centered) {
    final offsetMs = AppSettings.lyricsSyncOffsetMs;
    final hasOffset = offsetMs != 0;

    Widget thumb;
    if (widget.pictureBytes != null) {
      thumb = Image.memory(
        widget.pictureBytes!,
        width: 42,
        height: 42,
        fit: BoxFit.cover,
        gaplessPlayback: true,
      );
    } else if (widget.fallbackCoverUrl != null) {
      thumb = Image.network(
        widget.fallbackCoverUrl!,
        width: 42,
        height: 42,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => Container(
          width: 42,
          height: 42,
          color: Colors.white12,
          child: const Icon(Icons.music_note_rounded, color: Colors.white54),
        ),
      );
    } else {
      thumb = Container(
        width: 42,
        height: 42,
        color: Colors.white12,
        child: const Icon(Icons.music_note_rounded, color: Colors.white54),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (_) => _dragDown = 0,
      onVerticalDragUpdate: (d) => _dragDown += d.delta.dy,
      onVerticalDragEnd: (d) {
        if (_dragDown > 26 || (d.primaryVelocity ?? 0) > 220) {
          widget.onClose();
        }
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.35),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: thumb,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.songTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 15.5,
                          letterSpacing: -0.1,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        widget.artistName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.72),
                          fontWeight: FontWeight.w500,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _HeaderPill(
                  tooltip: centered
                      ? 'Layout: Centered (tap for Left)'
                      : 'Layout: Left (tap for Centered)',
                  icon: centered
                      ? Icons.format_align_center_rounded
                      : Icons.format_align_left_rounded,
                  active: centered,
                  onTap: _toggleLayout,
                ),
                const SizedBox(width: 6),
                _HeaderPill(
                  tooltip: 'Sync Offset (${offsetMs > 0 ? '+' : ''}${offsetMs}ms)',
                  icon: Icons.timer_outlined,
                  active: _showSyncBar || hasOffset,
                  badgeDot: hasOffset,
                  onTap: () => setState(() => _showSyncBar = !_showSyncBar),
                ),
                const SizedBox(width: 6),
                _HeaderPill(
                  tooltip: 'Refresh Lyrics',
                  icon: Icons.refresh_rounded,
                  onTap: widget.onRefresh,
                ),
                const SizedBox(width: 6),
                _HeaderPill(
                  tooltip: 'Close Lyrics',
                  icon: Icons.keyboard_arrow_down_rounded,
                  iconSize: 22,
                  onTap: widget.onClose,
                ),
              ],
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: _showSyncBar
                  ? Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.14),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _NudgeChip(
                              label: '-100ms',
                              onTap: () => _nudgeOffset(-100),
                            ),
                            const SizedBox(width: 6),
                            GestureDetector(
                              onTap: hasOffset ? _resetOffset : null,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                child: Text(
                                  'Sync ${offsetMs > 0 ? '+' : ''}${offsetMs}ms',
                                  style: TextStyle(
                                    color: hasOffset
                                        ? Colors.white
                                        : Colors.white70,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            _NudgeChip(
                              label: '+100ms',
                              onTap: () => _nudgeOffset(100),
                            ),
                          ],
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final centered = AppSettings.lyricsCentered;
    final bottomPad = MediaQuery.sizeOf(context).height * 0.52;

    return Stack(
      fit: StackFit.expand,
      children: [
        _buildBackground(),
        SafeArea(
          child: Column(
            children: [
              _buildHeader(centered),
              Expanded(
                child: widget.loading
                    ? const Center(
                        child: CircularProgressIndicator(color: Colors.white),
                      )
                    : _resolved.isEmpty
                        ? ShaderMask(
                            shaderCallback: (rect) => const LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: [0.0, 0.06, 0.88, 1.0],
                              colors: [
                                Colors.transparent,
                                Colors.white,
                                Colors.white,
                                Colors.transparent,
                              ],
                            ).createShader(rect),
                            blendMode: BlendMode.dstIn,
                            child: Center(
                              child: SingleChildScrollView(
                                physics: const BouncingScrollPhysics(),
                                padding:
                                    const EdgeInsets.fromLTRB(26, 36, 26, 80),
                                child: Text(
                                  _sanitizeLyricText(widget.plainText ?? '').isEmpty
                                      ? 'No lyrics available'
                                      : widget.plainText!
                                          .split(RegExp(r'\r?\n'))
                                          .map(_sanitizeLyricText)
                                          .where((l) => l.isNotEmpty)
                                          .join('\n'),
                                  textAlign:
                                      centered ? TextAlign.center : TextAlign.left,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.90),
                                    fontSize: AppSettings.lyricsFontSize - 2,
                                    height: 1.65,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          )
                        : ShaderMask(
                            shaderCallback: (rect) => const LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: [0.0, 0.07, 0.85, 1.0],
                              colors: [
                                Colors.transparent,
                                Colors.white,
                                Colors.white,
                                Colors.transparent,
                              ],
                            ).createShader(rect),
                            blendMode: BlendMode.dstIn,
                            child: NotificationListener<ScrollNotification>(
                              onNotification: (n) {
                                if (n is UserScrollNotification) {
                                  _userScrolling = true;
                                  _scrollResumeTimer?.cancel();
                                  _scrollResumeTimer = Timer(
                                    const Duration(milliseconds: 3400),
                                    () {
                                      if (mounted) _userScrolling = false;
                                    },
                                  );
                                } else if (n is OverscrollNotification &&
                                    n.overscroll < -26 &&
                                    n.metrics.pixels <= 2) {
                                  widget.onClose();
                                } else if (n is ScrollUpdateNotification &&
                                    n.metrics.pixels < -42 &&
                                    (n.dragDetails?.delta.dy ?? 0) > 0) {
                                  widget.onClose();
                                }
                                return false;
                              },
                              child: RepaintBoundary(
                                child: ValueListenableBuilder<_LyricState>(
                                  valueListenable: _lyricState,
                                  builder: (context, st, _) {
                                    return SingleChildScrollView(
                                      controller: _scrollCtrl,
                                      physics: const BouncingScrollPhysics(),
                                      padding: EdgeInsets.fromLTRB(
                                        centered ? 22 : 26,
                                        64,
                                        centered ? 22 : 26,
                                        bottomPad,
                                      ),
                                      child: Column(
                                        crossAxisAlignment: centered
                                            ? CrossAxisAlignment.center
                                            : CrossAxisAlignment.stretch,
                                        children: [
                                          for (var i = 0;
                                              i < _resolved.length;
                                              i++)
                                            GestureDetector(
                                              key: i == st.activeIndex
                                                  ? _activeKey
                                                  : null,
                                              behavior:
                                                  HitTestBehavior.translucent,
                                              onTap: () {
                                                _userScrolling = false;
                                                _scrollResumeTimer?.cancel();
                                                audio.seek(
                                                  _resolved[i].source.time,
                                                );
                                              },
                                              onLongPress: () {
                                                Clipboard.setData(
                                                  ClipboardData(
                                                    text: _resolved[i]
                                                        .source
                                                        .text,
                                                  ),
                                                );
                                                ScaffoldMessenger.of(context)
                                                    .showSnackBar(
                                                  const SnackBar(
                                                    content: Text('Lyric copied'),
                                                    duration:
                                                        Duration(seconds: 1),
                                                    behavior: SnackBarBehavior
                                                        .floating,
                                                  ),
                                                );
                                              },
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  vertical: 11,
                                                ),
                                                child: st.activeProgress
                                                        .containsKey(i)
                                                    ? _buildActiveLine(
                                                        _resolved[i]
                                                            .source
                                                            .text,
                                                        st.activeProgress[i]!,
                                                        centered,
                                                        isSecondaryOverlap: i !=
                                                            st.activeIndex,
                                                      )
                                                    : _buildInactiveLine(
                                                        _resolved[i]
                                                            .source
                                                            .text,
                                                        distance:
                                                            st.activeIndex < 0
                                                                ? i + 1
                                                                : (i -
                                                                        st
                                                                            .activeIndex)
                                                                    .abs(),
                                                        isPast:
                                                            st.activeIndex >= 0 &&
                                                                i <
                                                                    st
                                                                        .activeIndex,
                                                        centered: centered,
                                                      ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
              ),
              // Minimal unobtrusive swipe-down / close pill (main playback dock stays hidden)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onClose,
                onVerticalDragStart: (_) => _dragDown = 0,
                onVerticalDragUpdate: (d) => _dragDown += d.delta.dy,
                onVerticalDragEnd: (d) {
                  if (_dragDown > 28 || (d.primaryVelocity ?? 0) > 260) {
                    widget.onClose();
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 10),
                  child: Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.28),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _HeaderPill extends StatelessWidget {
  const _HeaderPill({
    required this.tooltip,
    required this.icon,
    this.onTap,
    this.active = false,
    this.badgeDot = false,
    this.iconSize = 18,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onTap;
  final bool active;
  final bool badgeDot;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: active
                  ? Colors.white.withValues(alpha: 0.24)
                  : Colors.white.withValues(alpha: 0.13),
              border: Border.all(
                color: active
                    ? Colors.white.withValues(alpha: 0.30)
                    : Colors.white.withValues(alpha: 0.10),
              ),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(icon, color: Colors.white, size: iconSize),
                if (badgeDot)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      width: 5.5,
                      height: 5.5,
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NudgeChip extends StatelessWidget {
  const _NudgeChip({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
