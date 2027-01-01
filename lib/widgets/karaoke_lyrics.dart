import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../main.dart';
import 'lyrics_header.dart';
import 'lyrics_line_widgets.dart';
import 'lyrics_parser.dart';

export 'lyrics_parser.dart';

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
  GlobalKey _activeKey = GlobalKey();
  final _scrollCtrl = ScrollController();
  final _activeIndex = ValueNotifier<int>(-1);
  final _progressMap = ValueNotifier<Map<int, ({double p, double h})>>(const {});
  final _clock = Stopwatch()..start();
  Duration _anchorPos = Duration.zero;
  int _anchorClockMs = 0;
  bool _wasPlaying = false;

  late List<ResolvedLine> _resolved;
  int _lastActive = -1;
  bool _didInitialScroll = false;
  bool _disableAnimations = false;
  double _dragDown = 0;
  bool _showSyncBar = false;
  bool _userScrolling = false;
  Timer? _scrollResumeTimer;
  Timer? _paletteTimer;

  Color _tintA = const Color(0xFF4A1818);
  Color _tintB = const Color(0xFF1A2234);

  @override
  void initState() {
    super.initState();
    _rebuildResolved();
    _ambientCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 22),
    );
    _ticker = createTicker((_) => _tick())..start();
    AppSettings.revision.addListener(_onSettingsChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _tick(forceEmit: true);
      // Defer palette decoding until after the slide transition completes.
      _paletteTimer = Timer(const Duration(milliseconds: 460), () {
        if (mounted) _extractPalette();
      });
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (reduce != _disableAnimations ||
        (!reduce && !_ambientCtrl.isAnimating)) {
      _disableAnimations = reduce;
      if (_disableAnimations) {
        _ambientCtrl.stop();
        _ambientCtrl.value = 0.5;
      } else if (!_ambientCtrl.isAnimating) {
        _ambientCtrl.repeat(reverse: true);
      }
    }
  }

  @override
  void didUpdateWidget(covariant FullScreenLyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.lines, widget.lines) ||
        !identical(oldWidget.wordTimestamps, widget.wordTimestamps)) {
      _rebuildResolved();
      _lastActive = -1;
      _didInitialScroll = false;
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

  ({double p, double h}) _stateForLine(ResolvedLine line, Duration now) {
    if (now >= line.effectiveEnd) return (p: 1.0, h: 0.0);
    if (now <= line.start) return (p: 0.0, h: 0.0);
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
          final hold = spanMs >= 650
              ? math.sin(math.pi * wFrac) *
                  ((spanMs - 550) / 500.0).clamp(0.0, 1.0)
              : 0.0;
          return (p: (exactChar / line.charCount).clamp(0.0, 1.0), h: hold);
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
            return (p: (driftChar / line.charCount).clamp(0.0, 1.0), h: 0.0);
          }
        }
        return (p: (span.endChar / line.charCount).clamp(0.0, 1.0), h: 0.0);
      }
    }
    final spanMs = (line.effectiveEnd - line.start).inMilliseconds;
    if (spanMs > 0) {
      return (p: ((now - line.start).inMilliseconds / spanMs).clamp(0.0, 1.0), h: 0.0);
    }
    return (p: 0.0, h: 0.0);
  }

  bool _mapsEqual(
    Map<int, ({double p, double h})> a,
    Map<int, ({double p, double h})> b,
  ) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      final bv = b[e.key];
      if (bv == null ||
          (bv.p - e.value.p).abs() >= 0.0015 ||
          (bv.h - e.value.h).abs() >= 0.015) {
        return false;
      }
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
    final nextProgress = <int, ({double p, double h})>{};
    for (var k = 0; k < _resolved.length; k++) {
      final line = _resolved[k];
      if (line.start > now) break;
      if (now <= line.effectiveEnd || k == primary) {
        nextProgress[k] = _stateForLine(line, now);
      }
    }

    final prevIdx = _activeIndex.value;
    final prevMap = _progressMap.value;
    if (!forceEmit && primary == prevIdx && _mapsEqual(nextProgress, prevMap)) {
      return;
    }

    final moved = primary != _lastActive;
    _lastActive = primary;
    if (moved) {
      _activeKey = GlobalKey();
    }
    if (primary != prevIdx) _activeIndex.value = primary;
    _progressMap.value = nextProgress;

    if ((moved || !_didInitialScroll) && !_userScrolling && primary >= 0) {
      _scrollToActiveLine(primary, instant: !_didInitialScroll);
    }
  }

  void _scrollToActiveLine(
    int index, {
    bool instant = false,
    int retries = 2,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || index != _lastActive || _userScrolling) return;
      final useInstant = instant || _disableAnimations;
      final target = _activeKey.currentContext;
      if (target != null) {
        _didInitialScroll = true;
        Scrollable.ensureVisible(
          target,
          alignment: 0.31,
          duration:
              useInstant ? Duration.zero : const Duration(milliseconds: 580),
          curve: const Cubic(0.22, 1.0, 0.36, 1.0),
        );
        return;
      }
      if (_scrollCtrl.hasClients && _resolved.isNotEmpty) {
        final pos = _scrollCtrl.position;
        final totalItems = _resolved.length;
        // Use measured average extent when available so seeks/skips land accurately.
        final avgExtent = (pos.maxScrollExtent + pos.viewportDimension * 0.45) /
            math.max(1, totalItems);
        final desired = (index * avgExtent - pos.viewportDimension * 0.28)
            .clamp(0.0, pos.maxScrollExtent);
        _didInitialScroll = true;
        _scrollCtrl.jumpTo(desired);
        // After jumping near the unmounted line, retry once it builds to lock precisely on it.
        if (retries > 0) {
          _scrollToActiveLine(index, instant: instant, retries: retries - 1);
        }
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
    _paletteTimer?.cancel();
    _ticker.dispose();
    _ambientCtrl.dispose();
    _scrollCtrl.dispose();
    _activeIndex.dispose();
    _progressMap.dispose();
    super.dispose();
  }

  Widget _buildBackground() {
    Widget art;
    if (widget.pictureBytes != null && widget.pictureBytes!.isNotEmpty) {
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

    const sat = 1.42;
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

    final blurSigma = (AppSettings.lyricsBlurSigma * 1.45).clamp(20.0, 60.0);
    // Darker balanced veil keeps blurred art alive while giving silver/gold strong contrast.
    final scrimAlpha = (AppSettings.lyricsGlassOpacity * 1.32).clamp(0.50, 0.70);

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(
                  color: Color.lerp(_tintA, _tintB, 0.45) ??
                      const Color(0xFF1A1216),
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
              ],
            ),
          ),
          if (_disableAnimations)
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0.0, -0.20),
                  radius: 1.15,
                  colors: [
                    _tintA.withValues(alpha: 0.48),
                    _tintB.withValues(alpha: 0.30),
                    Colors.black.withValues(alpha: scrimAlpha),
                  ],
                ),
              ),
            )
          else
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
                        _tintA.withValues(alpha: 0.52),
                        _tintB.withValues(alpha: 0.32),
                        Colors.black.withValues(alpha: scrimAlpha),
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
                stops: const [0.0, 0.26, 0.62, 1.0],
                colors: [
                  Colors.black.withValues(
                    alpha: (scrimAlpha + 0.08).clamp(0.54, 0.66),
                  ),
                  Colors.black.withValues(
                    alpha: (scrimAlpha * 0.48).clamp(0.20, 0.32),
                  ),
                  Colors.black.withValues(
                    alpha: (scrimAlpha * 0.72).clamp(0.30, 0.46),
                  ),
                  Colors.black.withValues(
                    alpha: (scrimAlpha * 0.88).clamp(0.40, 0.56),
                  ),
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
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height;
    final topPad = isLandscape ? 28.0 : 60.0;
    final bottomPad = size.height * (isLandscape ? 0.48 : 0.52);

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
                                    const Duration(milliseconds: 3000),
                                    () {
                                      if (!mounted) return;
                                      _userScrolling = false;
                                      if (_lastActive >= 0) {
                                        _scrollToActiveLine(_lastActive);
                                      }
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
                              child: ValueListenableBuilder<int>(
                                valueListenable: _activeIndex,
                                builder: (context, activeIdx, _) {
                                  return ListView.builder(
                                    controller: _scrollCtrl,
                                    scrollCacheExtent:
                                        const ScrollCacheExtent.pixels(260),
                                    addAutomaticKeepAlives: false,
                                    physics: const BouncingScrollPhysics(),
                                    padding: EdgeInsets.fromLTRB(
                                      centered ? 22 : 26,
                                      topPad,
                                      centered ? 22 : 26,
                                      bottomPad,
                                    ),
                                    itemCount: _resolved.length,
                                    itemBuilder: (context, i) {
                                      final line = _resolved[i];
                                      return RepaintBoundary(
                                        child: GestureDetector(
                                          key: i == activeIdx ? _activeKey : null,
                                          behavior: HitTestBehavior.translucent,
                                          onTap: () {
                                            _userScrolling = false;
                                            _scrollResumeTimer?.cancel();
                                            audio.seek(line.source.time);
                                            _lastActive = i;
                                            _activeKey = GlobalKey();
                                            _activeIndex.value = i;
                                            _scrollToActiveLine(i);
                                          },
                                          onLongPress: () {
                                            Clipboard.setData(
                                              ClipboardData(
                                                text: line.source.text,
                                              ),
                                            );
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              const SnackBar(
                                                content: Text('Lyric copied'),
                                                duration: Duration(seconds: 1),
                                                behavior:
                                                    SnackBarBehavior.floating,
                                              ),
                                            );
                                          },
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 11,
                                            ),
                                            child: ValueListenableBuilder<
                                                Map<int, ({double p, double h})>>(
                                              valueListenable: _progressMap,
                                              builder: (_, progMap, _) {
                                                final st = progMap[i];
                                                if (st != null) {
                                                  return LyricsActiveLine(
                                                    text: line.source.text,
                                                    progress: st.p,
                                                    heldGlow: st.h,
                                                    centered: centered,
                                                    fontSize: AppSettings
                                                        .lyricsFontSize,
                                                    karaokeWordGlow: AppSettings
                                                        .karaokeWordGlow,
                                                    isSecondaryOverlap:
                                                        i != activeIdx,
                                                  );
                                                }
                                                return LyricsInactiveLine(
                                                  text: line.source.text,
                                                  distance: activeIdx < 0
                                                      ? i + 1
                                                      : (i - activeIdx).abs(),
                                                  isPast: activeIdx >= 0 &&
                                                      i < activeIdx,
                                                  centered: centered,
                                                  fontSize: AppSettings
                                                      .lyricsFontSize,
                                                );
                                              },
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  );
                                },
                              ),
                            ),
                          ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onClose,
                onVerticalDragStart: (_) => _dragDown = 0,
                onVerticalDragUpdate: (d) => _dragDown += d.delta.dy,
                onVerticalDragCancel: () => _dragDown = 0,
                onVerticalDragEnd: (d) {
                  if (_dragDown > 28 || (d.primaryVelocity ?? 0) > 260) {
                    widget.onClose();
                  }
                  _dragDown = 0;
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
