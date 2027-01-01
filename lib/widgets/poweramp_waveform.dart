import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../api.dart';

String _fmt(Duration d) {
  final m = d.inMinutes;
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

String _fmtSigned(int deltaMs) {
  final sign = deltaMs >= 0 ? '+' : '-';
  final abs = Duration(milliseconds: deltaMs.abs());
  return '$sign${_fmt(abs)}';
}

/// Center-anchored moving waveform scrubber with animated seek glide,
/// Gaussian bar magnification during drag, glowing needle pulse, and
/// a floating time-delta pill.
class MelodistaMovingWave extends StatefulWidget {
  const MelodistaMovingWave({
    super.key,
    required this.seed,
    required this.position,
    required this.duration,
    required this.isPlaying,
    required this.onSeek,
  });

  final String seed;
  final Duration position, duration;
  final bool isPlaying;
  final ValueChanged<Duration> onSeek;

  @override
  State<MelodistaMovingWave> createState() => _MelodistaMovingWaveState();
}

class _MelodistaMovingWaveState extends State<MelodistaMovingWave>
    with TickerProviderStateMixin {
  late final Ticker _ticker;
  late final AnimationController _scrubCtrl;
  late final AnimationController _seekGlowCtrl;

  double _smoothMs = 0;
  DateTime _lastAnchor = DateTime.now();
  double? _scrubMs;
  double _scrubOriginMs = 0;
  double? _pendingSeekMs;
  DateTime _pendingSeekAt = DateTime.now();
  int _lastHapticBucket = -1;

  double _glideFromMs = 0;
  double _glideToMs = 0;
  bool _gliding = false;
  DateTime _glideStartedAt = DateTime.now();
  static const int _glideDurationMs = 360;

  late List<double> _bars;
  String _lastSeed = '';
  int _lastDurSec = 0;
  int _lastDensity = 0;

  @override
  void initState() {
    super.initState();
    _smoothMs = widget.position.inMilliseconds.toDouble();
    _scrubCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 340),
    );
    _seekGlowCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 140),
      reverseDuration: const Duration(milliseconds: 460),
    );
    _rebuildBars();
    _ticker = createTicker((_) => _onTick())..start();
  }

  void _startGlide(double targetMs) {
    final reduce = mounted && MediaQuery.disableAnimationsOf(context);
    if (reduce || (targetMs - _smoothMs).abs() < 120) {
      _gliding = false;
      _smoothMs = targetMs;
      return;
    }
    _glideFromMs = _smoothMs;
    _glideToMs = targetMs;
    _glideStartedAt = DateTime.now();
    _gliding = true;
    _seekGlowCtrl.forward(from: 0).then((_) {
      if (mounted && _scrubMs == null) _seekGlowCtrl.reverse();
    });
  }

  void _onTick() {
    if (_scrubMs != null) return;
    final total = widget.duration.inMilliseconds.toDouble();
    final maxMs = total > 0 ? total : double.infinity;

    if (_gliding) {
      final elapsed =
          DateTime.now().difference(_glideStartedAt).inMilliseconds;
      final t = (elapsed / _glideDurationMs).clamp(0.0, 1.0);
      final eased = const Cubic(0.22, 1.0, 0.36, 1.0).transform(t);
      final target = widget.isPlaying
          ? (_glideToMs + elapsed).clamp(0.0, maxMs).toDouble()
          : _glideToMs.clamp(0.0, maxMs).toDouble();
      final next = _glideFromMs + (target - _glideFromMs) * eased;
      setState(() => _smoothMs = next);
      if (t >= 1.0) {
        _gliding = false;
        _lastAnchor = DateTime.now();
      }
      return;
    }

    if (!widget.isPlaying) return;
    double anchorMs;
    DateTime anchorTime;
    if (_pendingSeekMs != null) {
      if (DateTime.now().difference(_pendingSeekAt).inMilliseconds > 700) {
        _pendingSeekMs = null;
        anchorMs = widget.position.inMilliseconds.toDouble();
        anchorTime = _lastAnchor;
      } else {
        anchorMs = _pendingSeekMs!;
        anchorTime = _pendingSeekAt;
      }
    } else {
      anchorMs = widget.position.inMilliseconds.toDouble();
      anchorTime = _lastAnchor;
    }
    final elapsed = DateTime.now().difference(anchorTime).inMilliseconds;
    final next = (anchorMs + elapsed).clamp(0.0, maxMs).toDouble();
    if ((next - _smoothMs).abs() > 7) {
      setState(() => _smoothMs = next);
    }
  }

  @override
  void didUpdateWidget(MelodistaMovingWave oldWidget) {
    super.didUpdateWidget(oldWidget);
    final seedChanged = oldWidget.seed != widget.seed;
    if (seedChanged ||
        oldWidget.duration.inSeconds != widget.duration.inSeconds ||
        _lastDensity != AppSettings.waveBarDensity) {
      _rebuildBars();
    }
    if (seedChanged) {
      _pendingSeekMs = null;
      _scrubMs = null;
      _gliding = false;
      _scrubCtrl.value = 0;
      _seekGlowCtrl.value = 0;
      _lastAnchor = DateTime.now();
      _smoothMs = widget.position.inMilliseconds.toDouble();
      return;
    }
    if (oldWidget.position != widget.position ||
        oldWidget.isPlaying != widget.isPlaying) {
      final posMs = widget.position.inMilliseconds.toDouble();
      _lastAnchor = DateTime.now();
      if (_pendingSeekMs != null) {
        final caughtUp = (posMs - _pendingSeekMs!).abs() < 1500;
        final timedOut =
            DateTime.now().difference(_pendingSeekAt).inMilliseconds > 700;
        if (caughtUp || timedOut) {
          _pendingSeekMs = null;
        }
      }
      if (_scrubMs == null && _pendingSeekMs == null) {
        // Glide smoothly on external seeks (e.g. +/-10s buttons or lyric line tap).
        final jumpMs = (posMs - _smoothMs).abs();
        if (jumpMs > 1200) {
          _startGlide(posMs);
        } else if (!_gliding) {
          _smoothMs = posMs;
        }
      }
    }
  }

  void _rebuildBars() {
    final density = AppSettings.waveBarDensity;
    if (_lastSeed == widget.seed &&
        _lastDurSec == widget.duration.inSeconds &&
        _lastDensity == density &&
        _lastDurSec > 0) {
      return;
    }
    _lastSeed = widget.seed;
    _lastDurSec = widget.duration.inSeconds;
    _lastDensity = density;
    final secs = max(30, _lastDurSec);
    final count = (secs * density).clamp(90, 2400);
    final rng = Random(widget.seed.hashCode);
    var prev = 0.5;
    _bars = List.generate(count, (_) {
      final raw = 0.14 + 0.86 * rng.nextDouble();
      final val = prev * 0.28 + raw * 0.72;
      prev = val;
      return val;
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    _scrubCtrl.dispose();
    _seekGlowCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final totalMs = max(1, widget.duration.inMilliseconds);
    final activeMs = (_scrubMs ?? _smoothMs).clamp(0.0, totalMs.toDouble());
    final windowMs = AppSettings.waveWindowSec * 1000.0;
    final scrubbing = _scrubMs != null;
    final deltaMs = scrubbing ? (_scrubMs! - _scrubOriginMs).round() : 0;
    final reduce = MediaQuery.disableAnimationsOf(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 70,
          child: LayoutBuilder(
            builder: (context, box) {
              final width = max(1.0, box.maxWidth);
              return Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (d) {
                      if (widget.duration.inMilliseconds <= 0) return;
                      final offsetFromCenter = d.localPosition.dx - width / 2;
                      final delta = (offsetFromCenter / width) * windowMs;
                      final target =
                          (activeMs + delta).clamp(0.0, totalMs.toDouble());
                      final now = DateTime.now();
                      HapticFeedback.selectionClick();
                      setState(() {
                        _pendingSeekMs = target;
                        _pendingSeekAt = now;
                        _lastAnchor = now;
                        _startGlide(target);
                      });
                      widget.onSeek(Duration(milliseconds: target.round()));
                    },
                    onHorizontalDragStart: (_) {
                      if (widget.duration.inMilliseconds <= 0) return;
                      _gliding = false;
                      _scrubOriginMs = activeMs;
                      _lastHapticBucket = (activeMs / 10000).floor();
                      _scrubCtrl.forward();
                      _seekGlowCtrl.forward();
                      setState(() => _scrubMs = activeMs);
                    },
                    onHorizontalDragUpdate: (d) {
                      if (widget.duration.inMilliseconds <= 0) return;
                      final delta = -(d.delta.dx / width) * windowMs;
                      final next = ((_scrubMs ?? activeMs) + delta)
                          .clamp(0.0, totalMs.toDouble());
                      final bucket = (next / 10000).floor();
                      if (bucket != _lastHapticBucket) {
                        _lastHapticBucket = bucket;
                        HapticFeedback.selectionClick();
                      }
                      setState(() => _scrubMs = next);
                    },
                    onHorizontalDragEnd: (_) {
                      if (_scrubMs != null) {
                        final commit = _scrubMs!.round();
                        final now = DateTime.now();
                        HapticFeedback.lightImpact();
                        setState(() {
                          _smoothMs = commit.toDouble();
                          _pendingSeekMs = commit.toDouble();
                          _pendingSeekAt = now;
                          _lastAnchor = now;
                          _scrubMs = null;
                        });
                        _scrubCtrl.reverse();
                        _seekGlowCtrl.reverse();
                        widget.onSeek(Duration(milliseconds: commit));
                      }
                    },
                    onHorizontalDragCancel: () {
                      if (_scrubMs != null) {
                        _scrubCtrl.reverse();
                        _seekGlowCtrl.reverse();
                        setState(() => _scrubMs = null);
                      }
                    },
                    onVerticalDragUpdate: (_) {},
                    child: RepaintBoundary(
                      child: AnimatedBuilder(
                        animation: Listenable.merge([_scrubCtrl, _seekGlowCtrl]),
                        builder: (_, _) => ClipRect(
                          child: CustomPaint(
                            size: Size(width, 70),
                            painter: _MovingWavePainter(
                              bars: _bars,
                              currentMs: activeMs,
                              totalMs: totalMs.toDouble(),
                              windowMs: windowMs,
                              scrubStrength:
                                  Curves.easeOutCubic.transform(_scrubCtrl.value),
                              glowStrength: Curves.easeOutCubic
                                  .transform(_seekGlowCtrl.value),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: -26,
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        opacity: scrubbing ? 1.0 : 0.0,
                        duration: Duration(milliseconds: reduce ? 0 : 180),
                        curve: Curves.easeOutCubic,
                        child: AnimatedScale(
                          scale: scrubbing ? 1.0 : 0.86,
                          duration: Duration(milliseconds: reduce ? 0 : 220),
                          curve: const Cubic(0.22, 1.0, 0.36, 1.0),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xE816161C),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: const Color(0xFFFFD78A)
                                    .withValues(alpha: 0.34),
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _fmt(Duration(milliseconds: activeMs.round())),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                                if (deltaMs.abs() >= 1000) ...[
                                  const SizedBox(width: 6),
                                  Text(
                                    _fmtSigned(deltaMs),
                                    style: const TextStyle(
                                      color: Color(0xFFFFD78A),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _fmt(Duration(milliseconds: activeMs.round())),
                style: TextStyle(
                  color: scrubbing ? const Color(0xFFFFEBC2) : Colors.white70,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                '-${_fmt(Duration(milliseconds: max(0, totalMs - activeMs.round())))}',
                style: const TextStyle(
                  color: Colors.white38,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MovingWavePainter extends CustomPainter {
  _MovingWavePainter({
    required this.bars,
    required this.currentMs,
    required this.totalMs,
    required this.windowMs,
    required this.scrubStrength,
    required this.glowStrength,
  });

  final List<double> bars;
  final double currentMs;
  final double totalMs;
  final double windowMs;
  final double scrubStrength;
  final double glowStrength;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty || totalMs <= 0) return;

    final centerX = size.width / 2;
    final centerY = size.height / 2;
    final pxPerMs = size.width / windowMs;
    final halfMax = size.height / 2 - 9;

    final msPerBar = totalMs / bars.length;
    final barWidth = max(2.2, min(4.0, msPerBar * pxPerMs * 0.60));

    final paint = Paint()
      ..strokeWidth = barWidth
      ..strokeCap = StrokeCap.round;

    final leftMs = currentMs - windowMs / 2;
    final rightMs = currentMs + windowMs / 2;
    final startIdx = max(0, (leftMs / msPerBar).floor() - 1);
    final endIdx = min(bars.length - 1, (rightMs / msPerBar).ceil() + 1);

    for (var i = startIdx; i <= endIdx; i++) {
      final barMs = (i + 0.5) * msPerBar;
      final x = centerX + (barMs - currentMs) * pxPerMs;
      if (x < -barWidth || x > size.width + barWidth) continue;

      final distPx = (x - centerX).abs();
      final lens = scrubStrength > 0.001
          ? exp(-(distPx * distPx) / (2 * 48.0 * 48.0)) * scrubStrength
          : 0.0;
      final half = min(size.height / 2 - 2.0, bars[i] * halfMax * (1.0 + 0.34 * lens));

      final past = barMs <= currentMs;
      if (past) {
        final col = Color.lerp(
          Colors.white.withValues(alpha: 0.90),
          const Color(0xFFFFE5AE),
          lens * 0.72,
        )!;
        paint.color = col;
      } else {
        paint.color = Colors.white.withValues(alpha: 0.14 + 0.28 * lens);
      }

      canvas.drawLine(
        Offset(x, centerY - half),
        Offset(x, centerY + half),
        paint,
      );
    }

    // Soft halo behind the center needle while scrubbing or seek-gliding.
    if (glowStrength > 0.01) {
      canvas.drawLine(
        Offset(centerX, 3),
        Offset(centerX, size.height - 3),
        Paint()
          ..color = const Color(0xFFFFD78A).withValues(alpha: 0.42 * glowStrength)
          ..strokeWidth = 6.0 + 4.0 * glowStrength
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
    }

    canvas.drawLine(
      Offset(centerX, 2),
      Offset(centerX, size.height - 2),
      Paint()
        ..color = Color.lerp(
          Colors.white,
          const Color(0xFFFFF3D4),
          glowStrength * 0.75,
        )!
        ..strokeWidth = 2.2 + 1.1 * glowStrength
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_MovingWavePainter old) =>
      old.currentMs != currentMs ||
      old.totalMs != totalMs ||
      old.windowMs != windowMs ||
      old.bars != bars ||
      old.scrubStrength != scrubStrength ||
      old.glowStrength != glowStrength;
}
