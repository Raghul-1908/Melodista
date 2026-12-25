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

/// Standalone 45-second center-anchored moving waveform scrubber.
/// The center needle remains fixed while waveform fringes glide smoothly past
/// it at up to 120fps, illuminating each bar only before the center line.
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
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  double _smoothMs = 0;
  DateTime _lastAnchor = DateTime.now();
  double? _scrubMs;
  late List<double> _bars;
  String _lastSeed = '';
  int _lastDurSec = 0;
  int _lastDensity = 0;

  @override
  void initState() {
    super.initState();
    _smoothMs = widget.position.inMilliseconds.toDouble();
    _rebuildBars();
    _ticker = createTicker((_) {
      if (!widget.isPlaying || _scrubMs != null) return;
      final elapsed = DateTime.now().difference(_lastAnchor).inMilliseconds;
      final total = widget.duration.inMilliseconds.toDouble();
      final next = (widget.position.inMilliseconds + elapsed)
          .clamp(0.0, total > 0 ? total : double.infinity)
          .toDouble();
      if ((next - _smoothMs).abs() > 7) {
        setState(() => _smoothMs = next);
      }
    })..start();
  }

  @override
  void didUpdateWidget(MelodistaMovingWave oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.seed != widget.seed ||
        oldWidget.duration.inSeconds != widget.duration.inSeconds ||
        _lastDensity != AppSettings.waveBarDensity) {
      _rebuildBars();
    }
    if (oldWidget.position != widget.position ||
        oldWidget.isPlaying != widget.isPlaying) {
      _lastAnchor = DateTime.now();
      if (_scrubMs == null) {
        _smoothMs = widget.position.inMilliseconds.toDouble();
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final totalMs = max(1, widget.duration.inMilliseconds);
    final activeMs = (_scrubMs ?? _smoothMs).clamp(0.0, totalMs.toDouble());
    final windowMs = AppSettings.waveWindowSec * 1000.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 68,
          child: LayoutBuilder(
            builder: (context, box) {
              final width = max(1.0, box.maxWidth);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) {
                  if (widget.duration.inMilliseconds <= 0) return;
                  final offsetFromCenter = d.localPosition.dx - width / 2;
                  final deltaMs = (offsetFromCenter / width) * windowMs;
                  final target =
                      (activeMs + deltaMs).clamp(0.0, totalMs.toDouble());
                  HapticFeedback.selectionClick();
                  setState(() => _smoothMs = target);
                  widget.onSeek(Duration(milliseconds: target.round()));
                },
                onHorizontalDragStart: (_) {
                  setState(() => _scrubMs = activeMs);
                },
                onHorizontalDragUpdate: (d) {
                  if (widget.duration.inMilliseconds <= 0) return;
                  final deltaMs = -(d.delta.dx / width) * windowMs;
                  setState(() {
                    _scrubMs = ((_scrubMs ?? activeMs) + deltaMs)
                        .clamp(0.0, totalMs.toDouble());
                  });
                },
                onHorizontalDragEnd: (_) {
                  if (_scrubMs != null) {
                    final commit = _scrubMs!.round();
                    setState(() {
                      _smoothMs = commit.toDouble();
                      _scrubMs = null;
                    });
                    widget.onSeek(Duration(milliseconds: commit));
                  }
                },
                onVerticalDragUpdate: (_) {},
                child: RepaintBoundary(
                  child: CustomPaint(
                    size: Size(width, 68),
                    painter: _MovingWavePainter(
                      bars: _bars,
                      currentMs: activeMs,
                      totalMs: totalMs.toDouble(),
                      windowMs: windowMs,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _fmt(Duration(milliseconds: activeMs.round())),
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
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
  });

  final List<double> bars;
  final double currentMs;
  final double totalMs;
  final double windowMs;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty || totalMs <= 0) return;

    final centerX = size.width / 2;
    final centerY = size.height / 2;
    final pxPerMs = size.width / windowMs;
    final halfMax = size.height / 2 - 4;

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

      final half = bars[i] * halfMax;
      // Each fringe only lights up before the center needle
      paint.color = barMs <= currentMs
          ? Colors.white.withValues(alpha: 0.90)
          : Colors.white.withValues(alpha: 0.14);

      canvas.drawLine(
        Offset(x, centerY - half),
        Offset(x, centerY + half),
        paint,
      );
    }

    // Crisp center anchor needle
    canvas.drawLine(
      Offset(centerX, 2),
      Offset(centerX, size.height - 2),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_MovingWavePainter old) =>
      old.currentMs != currentMs ||
      old.totalMs != totalMs ||
      old.windowMs != windowMs ||
      old.bars != bars;
}
