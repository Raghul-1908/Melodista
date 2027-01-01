import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../api.dart';

class PlayerArtImage extends StatelessWidget {
  const PlayerArtImage({
    super.key,
    required this.sid,
    required this.playId,
    required this.isLocal,
    this.pictureBytes,
    this.fit = BoxFit.cover,
  });

  final String sid;
  final String playId;
  final bool isLocal;
  final Uint8List? pictureBytes;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    if (pictureBytes != null && pictureBytes!.isNotEmpty) {
      return Image.memory(
        pictureBytes!,
        key: ValueKey('mem_${sid}_${pictureBytes.hashCode}_${fit.name}'),
        fit: fit,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _placeholder(),
      );
    }
    if (!isLocal) {
      return Image.network(
        '${Config.baseUrl}/cover/$playId',
        key: ValueKey('net_${sid}_${fit.name}'),
        fit: fit,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _placeholder(),
      );
    }
    return Container(
      key: ValueKey('empty_${sid}_${fit.name}'),
      color: const Color(0xFF0E0E12),
      child: const Icon(
        Icons.music_note_rounded,
        size: 84,
        color: Colors.white24,
      ),
    );
  }

  Widget _placeholder() => Container(
        color: const Color(0xFF0E0E12),
        child: const Icon(
          Icons.music_note_rounded,
          size: 84,
          color: Colors.white24,
        ),
      );
}

class PlayerSeekIndicator extends StatelessWidget {
  const PlayerSeekIndicator({
    super.key,
    required this.visible,
    required this.forward,
    required this.seconds,
    this.pulseKey = 0,
    this.verticalAlignment = 0,
    this.backgroundAlpha = 0.70,
  });

  final bool visible;
  final bool forward;
  final int seconds;
  final int pulseKey;
  final double verticalAlignment;
  final double backgroundAlpha;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: Duration(milliseconds: reduce ? 0 : 260),
        curve: Curves.easeOutCubic,
        child: Align(
          alignment: Alignment(forward ? 0.62 : -0.62, verticalAlignment),
          child: TweenAnimationBuilder<double>(
            key: ValueKey('seek_pulse_$pulseKey'),
            tween: Tween(begin: 0.0, end: visible ? 1.0 : 0.0),
            duration: Duration(milliseconds: reduce ? 0 : 420),
            curve: const Cubic(0.22, 1.0, 0.36, 1.0),
            builder: (context, t, _) {
              final scale = visible ? (0.86 + 0.14 * t) : 0.78;
              final driftX = (forward ? 1.0 : -1.0) * (1.0 - t) * -10.0;
              final ringScale = 0.92 + 0.52 * t;
              final ringAlpha = (1.0 - t).clamp(0.0, 1.0) * (visible ? 0.42 : 0.0);
              return Stack(
                alignment: Alignment.center,
                children: [
                  Transform.scale(
                    scale: ringScale,
                    child: Container(
                      width: 96,
                      height: 96,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: const Color(0xFFFFD78A)
                              .withValues(alpha: ringAlpha),
                          width: 2.0,
                        ),
                      ),
                    ),
                  ),
                  Transform.scale(
                    scale: scale,
                    child: Container(
                      width: 94,
                      height: 94,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: backgroundAlpha),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.24),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.35),
                            blurRadius: 18,
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Transform.translate(
                            offset: Offset(driftX, 0),
                            child: Icon(
                              forward
                                  ? Icons.fast_forward_rounded
                                  : Icons.fast_rewind_rounded,
                              color: Colors.white,
                              size: 28,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${forward ? '+' : '-'}${seconds}s',
                            style: const TextStyle(
                              color: Color(0xFFFFF4DC),
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class PlayerArtworkCard extends StatelessWidget {
  const PlayerArtworkCard({
    super.key,
    required this.cardWidth,
    required this.sid,
    required this.artDragDx,
    required this.swipeToSkip,
    required this.seekIndicatorVisible,
    required this.seekForward,
    required this.doubleTapSeekSec,
    this.seekPulseKey = 0,
    this.isPlaying = true,
    required this.artImage,
    this.backdropImage,
    required this.onDoubleTapDown,
    required this.onDoubleTap,
    required this.onHorizontalDragStart,
    required this.onHorizontalDragUpdate,
    required this.onHorizontalDragEnd,
    this.onHorizontalDragCancel,
    required this.onVerticalDragStart,
    required this.onVerticalDragUpdate,
    required this.onVerticalDragEnd,
    this.onVerticalDragCancel,
    required this.onOpenLyrics,
  });

  final double cardWidth;
  final String sid;
  final double artDragDx;
  final bool swipeToSkip;
  final bool seekIndicatorVisible;
  final bool seekForward;
  final int doubleTapSeekSec;
  final int seekPulseKey;
  final bool isPlaying;
  final Widget artImage;
  final Widget? backdropImage;
  final GestureTapDownCallback onDoubleTapDown;
  final VoidCallback onDoubleTap;
  final GestureDragStartCallback onHorizontalDragStart;
  final GestureDragUpdateCallback onHorizontalDragUpdate;
  final GestureDragEndCallback onHorizontalDragEnd;
  final VoidCallback? onHorizontalDragCancel;
  final GestureDragStartCallback onVerticalDragStart;
  final GestureDragUpdateCallback onVerticalDragUpdate;
  final GestureDragEndCallback onVerticalDragEnd;
  final VoidCallback? onVerticalDragCancel;
  final VoidCallback onOpenLyrics;

  @override
  Widget build(BuildContext context) {
    final norm = (artDragDx / max(1.0, cardWidth)).clamp(-1.0, 1.0);
    final tilt = norm * 0.06;
    final dragScale = 1.0 - (norm.abs() * 0.08);
    final reduce = MediaQuery.disableAnimationsOf(context);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTapDown: onDoubleTapDown,
      onDoubleTap: onDoubleTap,
      onHorizontalDragStart: swipeToSkip ? onHorizontalDragStart : null,
      onHorizontalDragUpdate: swipeToSkip ? onHorizontalDragUpdate : null,
      onHorizontalDragEnd: swipeToSkip ? onHorizontalDragEnd : null,
      onHorizontalDragCancel: swipeToSkip ? onHorizontalDragCancel : null,
      onVerticalDragStart: onVerticalDragStart,
      onVerticalDragUpdate: onVerticalDragUpdate,
      onVerticalDragEnd: onVerticalDragEnd,
      onVerticalDragCancel: onVerticalDragCancel,
      child: Transform.translate(
        offset: Offset(artDragDx, 0),
        child: Transform.rotate(
          angle: tilt,
          child: AnimatedScale(
            scale: isPlaying ? 1.0 : 0.955,
            duration: Duration(milliseconds: reduce ? 0 : 480),
            curve: const Cubic(0.22, 1.0, 0.36, 1.0),
            child: Transform.scale(
              scale: dragScale,
              child: Hero(
                tag: 'hero_art_$sid',
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(26),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xFF0A0A0E),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.10),
                      ),
                      borderRadius: BorderRadius.circular(26),
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        artImage,
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          height: 68,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Colors.transparent,
                                  Colors.black.withValues(alpha: 0.65),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: 10,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: GestureDetector(
                              onTap: onOpenLyrics,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.55),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.14),
                                  ),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.keyboard_arrow_up_rounded,
                                      color: Colors.white70,
                                      size: 16,
                                    ),
                                    SizedBox(width: 4),
                                    Text(
                                      'LYRICS',
                                      style: TextStyle(
                                        color: Colors.white70,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 1.4,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        PlayerSeekIndicator(
                          visible: seekIndicatorVisible,
                          forward: seekForward,
                          seconds: doubleTapSeekSec,
                          pulseKey: seekPulseKey,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class PlayerWaterfallArtwork extends StatelessWidget {
  const PlayerWaterfallArtwork({
    super.key,
    required this.width,
    required this.height,
    this.topInset = 0,
    required this.artDragDx,
    required this.swipeToSkip,
    this.isPlaying = true,
    required this.artImage,
    required this.onDoubleTapDown,
    required this.onDoubleTap,
    required this.onHorizontalDragStart,
    required this.onHorizontalDragUpdate,
    required this.onHorizontalDragEnd,
    this.onHorizontalDragCancel,
    required this.onVerticalDragStart,
    required this.onVerticalDragUpdate,
    required this.onVerticalDragEnd,
    this.onVerticalDragCancel,
  });

  final double width;
  final double height;
  final double topInset;
  final double artDragDx;
  final bool swipeToSkip;
  final bool isPlaying;
  final Widget artImage;
  final GestureTapDownCallback onDoubleTapDown;
  final VoidCallback onDoubleTap;
  final GestureDragStartCallback onHorizontalDragStart;
  final GestureDragUpdateCallback onHorizontalDragUpdate;
  final GestureDragEndCallback onHorizontalDragEnd;
  final VoidCallback? onHorizontalDragCancel;
  final GestureDragStartCallback onVerticalDragStart;
  final GestureDragUpdateCallback onVerticalDragUpdate;
  final GestureDragEndCallback onVerticalDragEnd;
  final VoidCallback? onVerticalDragCancel;

  @override
  Widget build(BuildContext context) {
    final norm = (artDragDx / max(1.0, width)).clamp(-1.0, 1.0);
    final tilt = norm * 0.04;
    final dragScale = 1.0 - (norm.abs() * 0.05);
    final reduce = MediaQuery.disableAnimationsOf(context);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTapDown: onDoubleTapDown,
      onDoubleTap: onDoubleTap,
      onHorizontalDragStart: swipeToSkip ? onHorizontalDragStart : null,
      onHorizontalDragUpdate: swipeToSkip ? onHorizontalDragUpdate : null,
      onHorizontalDragEnd: swipeToSkip ? onHorizontalDragEnd : null,
      onHorizontalDragCancel: swipeToSkip ? onHorizontalDragCancel : null,
      onVerticalDragStart: onVerticalDragStart,
      onVerticalDragUpdate: onVerticalDragUpdate,
      onVerticalDragEnd: onVerticalDragEnd,
      onVerticalDragCancel: onVerticalDragCancel,
      child: Transform.translate(
        offset: Offset(artDragDx, 0),
        child: Transform.rotate(
          angle: tilt,
          child: Transform.scale(
            scale: dragScale,
            child: RepaintBoundary(
              child: ShaderMask(
                shaderCallback: (rect) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.0, 0.48, 0.78, 1.0],
                  colors: [
                    Colors.white,
                    Colors.white,
                    Color(0x88FFFFFF),
                    Colors.transparent,
                  ],
                ).createShader(rect),
                blendMode: BlendMode.dstIn,
                child: ClipRect(
                  child: AnimatedScale(
                    // Scale slightly above 1.0 when playing so pause breath never reveals edges.
                    scale: isPlaying ? 1.03 : 1.0,
                    duration: Duration(milliseconds: reduce ? 0 : 560),
                    curve: const Cubic(0.22, 1.0, 0.36, 1.0),
                    child: SizedBox(
                      width: width,
                      height: height,
                      child: artImage,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
