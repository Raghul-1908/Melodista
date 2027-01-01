import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../main.dart';
import 'lyrics_header.dart';
import 'lyrics_line_widgets.dart';
import 'lyrics_parser.dart';

export 'lyrics_parser.dart';

class _LyricState {
  final int activeIndex;
  final Map<int, double> activeProgress;
  const _LyricState(this.activeIndex, this.activeProgress);
}

/// Full-screen lyrics view with blurred album-art backdrop and word-level sweep.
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

  late List<ResolvedLine> _resolved;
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
    _resolved = resolveLines(effectiveLines, audio.duration);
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
    } catch (e) {
      debugPrint('[Lyrics] failed to extract backdrop palette: $e');
    }
  }

  Color _boostSaturation(Color base, double targetSat, double targetLight) {
    final hsl = HSLColor.fromColor(base);
    return hsl
        .withSaturation(math.max(hsl.saturation, targetSat).clamp(0.35, 0.90))
        .withLightness(targetLight.clamp(0.12, 0.34))
        .toColor();
  }

  double _progressForLine(ResolvedLine line, Duration now) {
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
        // Drift across inter-word gaps so the highlight does not freeze.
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
      if (!_wasPlaying || driftMs > 180) {
        _anchorPos = rawPos;
        _anchorClockMs = nowClockMs;
      } else {
        // Blend toward ExoPlayer's reported position to suppress tick jitter.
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
              LyricsHeader(
                songTitle: widget.songTitle,
                artistName: widget.artistName,
                centered: centered,
                offsetMs: AppSettings.lyricsSyncOffsetMs,
                showSyncBar: _showSyncBar,
                pictureBytes: widget.pictureBytes,
                fallbackCoverUrl: widget.fallbackCoverUrl,
                onToggleLayout: _toggleLayout,
                onToggleSyncBar: () => setState(() => _showSyncBar = !_showSyncBar),
                onNudgeOffset: _nudgeOffset,
                onResetOffset: _resetOffset,
                onRefresh: widget.onRefresh,
                onClose: widget.onClose,
              ),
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
                                  sanitizeLyricText(widget.plainText ?? '').isEmpty
                                      ? 'No lyrics available'
                                      : widget.plainText!
                                          .split(RegExp(r'\r?\n'))
                                          .map(sanitizeLyricText)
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
                                                    ? LyricsActiveLine(
                                                        text: _resolved[i]
                                                            .source
                                                            .text,
                                                        progress: st
                                                            .activeProgress[i]!,
                                                        centered: centered,
                                                        fontSize: AppSettings
                                                            .lyricsFontSize,
                                                        karaokeWordGlow:
                                                            AppSettings
                                                                .karaokeWordGlow,
                                                        isSecondaryOverlap: i !=
                                                            st.activeIndex,
                                                      )
                                                    : LyricsInactiveLine(
                                                        text: _resolved[i]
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
                                                        fontSize: AppSettings
                                                            .lyricsFontSize,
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
