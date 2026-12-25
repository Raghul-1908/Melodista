import 'dart:async';
import 'package:flutter/material.dart';
import '../api.dart';

const _minHorizDrag = 64.0, _minHorizVelocity = 500.0, _edgeMargin = 24.0;
const _minVertSwipe = 48.0, _minVertVelocity = 380.0;

/// Deliberate artwork gestures:
/// - Swipe left/right -> next/previous track (requires distance + velocity, ignores edges)
/// - Swipe up on artwork -> open lyrics
/// - Double-tap left/right half -> seek -/+ N seconds
class PlayerGestures extends StatefulWidget {
  const PlayerGestures({
    super.key,
    required this.child,
    required this.onTap,
    required this.onNext,
    required this.onPrevious,
    required this.onSeekBy,
    this.onSwipeUp,
    this.doubleTapEnabled = true,
  });

  final Widget child;
  final VoidCallback onTap, onNext, onPrevious;
  final VoidCallback? onSwipeUp;
  final ValueChanged<Duration> onSeekBy;
  final bool doubleTapEnabled;

  @override
  State<PlayerGestures> createState() => _PlayerGesturesState();
}

class _PlayerGesturesState extends State<PlayerGestures> {
  double _dx = 0;
  double _dy = 0;
  bool _fromEdge = false;
  bool _forward = true;
  bool _visible = false;
  int _seekSeconds = 10;
  Timer? _hide;

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  void _seek() {
    final step = AppSettings.doubleTapSeekSec;
    _seekSeconds = step;
    widget.onSeekBy(Duration(seconds: _forward ? step : -step));
    _hide?.cancel();
    setState(() => _visible = true);
    _hide = Timer(const Duration(milliseconds: 620), () {
      if (mounted) setState(() => _visible = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onDoubleTapDown: widget.doubleTapEnabled
          ? (d) => _forward = d.localPosition.dx > context.size!.width / 2
          : null,
      onDoubleTap: widget.doubleTapEnabled ? _seek : null,
      onHorizontalDragStart: AppSettings.swipeToSkip
          ? (d) {
              final x = d.globalPosition.dx;
              _dx = 0;
              _fromEdge =
                  x < _edgeMargin || x > MediaQuery.sizeOf(context).width - _edgeMargin;
            }
          : null,
      onHorizontalDragUpdate:
          AppSettings.swipeToSkip ? (d) => _dx += d.delta.dx : null,
      onHorizontalDragEnd: AppSettings.swipeToSkip
          ? (d) {
              final velocity = d.primaryVelocity ?? 0;
              if (_fromEdge ||
                  _dx.abs() < _minHorizDrag ||
                  velocity.abs() < _minHorizVelocity ||
                  velocity.sign != _dx.sign) {
                return;
              }
              velocity < 0 ? widget.onNext() : widget.onPrevious();
            }
          : null,
      onVerticalDragStart: widget.onSwipeUp != null && AppSettings.swipeUpLyrics
          ? (_) => _dy = 0
          : null,
      onVerticalDragUpdate: widget.onSwipeUp != null && AppSettings.swipeUpLyrics
          ? (d) => _dy += d.delta.dy
          : null,
      onVerticalDragEnd: widget.onSwipeUp != null && AppSettings.swipeUpLyrics
          ? (d) {
              final v = d.primaryVelocity ?? 0;
              if (_dy < -_minVertSwipe && v < -_minVertVelocity) {
                widget.onSwipeUp?.call();
              }
            }
          : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          IgnorePointer(
            child: AnimatedOpacity(
              opacity: _visible ? 1 : 0,
              duration: const Duration(milliseconds: 180),
              child: Align(
                alignment: Alignment(_forward ? 0.65 : -0.65, 0),
                child: AnimatedScale(
                  scale: _visible ? 1.0 : 0.72,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutBack,
                  child: Container(
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.68),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.24),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.white.withValues(alpha: 0.16),
                          blurRadius: 22,
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          _forward
                              ? Icons.fast_forward_rounded
                              : Icons.fast_rewind_rounded,
                          color: Colors.white,
                          size: 30,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${_seekSeconds}s',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
