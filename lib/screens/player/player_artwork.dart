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
  });

  final String sid;
  final String playId;
  final bool isLocal;
  final Uint8List? pictureBytes;

  @override
  Widget build(BuildContext context) {
    if (pictureBytes != null && pictureBytes!.isNotEmpty) {
      return Image.memory(
        pictureBytes!,
        key: ValueKey('mem_${sid}_${pictureBytes.hashCode}'),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _placeholder(),
      );
    }
    if (!isLocal) {
      return Image.network(
        '${Config.baseUrl}/cover/$playId',
        key: ValueKey('net_$sid'),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _placeholder(),
      );
    }
    return Container(
      key: ValueKey('empty_$sid'),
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
    this.verticalAlignment = 0,
    this.backgroundAlpha = 0.70,
  });

  final bool visible;
  final bool forward;
  final int seconds;
  final double verticalAlignment;
  final double backgroundAlpha;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 160),
        child: Align(
          alignment: Alignment(forward ? 0.65 : -0.65, verticalAlignment),
          child: AnimatedScale(
            scale: visible ? 1.0 : 0.72,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutBack,
            child: Container(
              width: 92,
              height: 92,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: backgroundAlpha),
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    forward
                        ? Icons.fast_forward_rounded
                        : Icons.fast_rewind_rounded,
                    color: Colors.white,
                    size: 28,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${seconds}s',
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
    required this.artImage,
    required this.onDoubleTapDown,
    required this.onDoubleTap,
    required this.onHorizontalDragStart,
    required this.onHorizontalDragUpdate,
    required this.onHorizontalDragEnd,
    required this.onVerticalDragStart,
    required this.onVerticalDragUpdate,
    required this.onVerticalDragEnd,
    required this.onOpenLyrics,
  });

  final double cardWidth;
  final String sid;
  final double artDragDx;
  final bool swipeToSkip;
  final bool seekIndicatorVisible;
  final bool seekForward;
  final int doubleTapSeekSec;
  final Widget artImage;
  final GestureTapDownCallback onDoubleTapDown;
  final VoidCallback onDoubleTap;
  final GestureDragStartCallback onHorizontalDragStart;
  final GestureDragUpdateCallback onHorizontalDragUpdate;
  final GestureDragEndCallback onHorizontalDragEnd;
  final GestureDragStartCallback onVerticalDragStart;
  final GestureDragUpdateCallback onVerticalDragUpdate;
  final GestureDragEndCallback onVerticalDragEnd;
  final VoidCallback onOpenLyrics;

  @override
  Widget build(BuildContext context) {
    final norm = (artDragDx / max(1.0, cardWidth)).clamp(-1.0, 1.0);
    final tilt = norm * 0.06;
    final scale = 1.0 - (norm.abs() * 0.08);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTapDown: onDoubleTapDown,
      onDoubleTap: onDoubleTap,
      onHorizontalDragStart: swipeToSkip ? onHorizontalDragStart : null,
      onHorizontalDragUpdate: swipeToSkip ? onHorizontalDragUpdate : null,
      onHorizontalDragEnd: swipeToSkip ? onHorizontalDragEnd : null,
      onVerticalDragStart: onVerticalDragStart,
      onVerticalDragUpdate: onVerticalDragUpdate,
      onVerticalDragEnd: onVerticalDragEnd,
      child: Transform.translate(
        offset: Offset(artDragDx, 0),
        child: Transform.rotate(
          angle: tilt,
          child: Transform.scale(
            scale: scale,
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
                      ),
                    ],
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
    required this.artDragDx,
    required this.swipeToSkip,
    required this.artImage,
    required this.onDoubleTapDown,
    required this.onDoubleTap,
    required this.onHorizontalDragStart,
    required this.onHorizontalDragUpdate,
    required this.onHorizontalDragEnd,
    required this.onVerticalDragStart,
    required this.onVerticalDragUpdate,
    required this.onVerticalDragEnd,
  });

  final double width;
  final double height;
  final double artDragDx;
  final bool swipeToSkip;
  final Widget artImage;
  final GestureTapDownCallback onDoubleTapDown;
  final VoidCallback onDoubleTap;
  final GestureDragStartCallback onHorizontalDragStart;
  final GestureDragUpdateCallback onHorizontalDragUpdate;
  final GestureDragEndCallback onHorizontalDragEnd;
  final GestureDragStartCallback onVerticalDragStart;
  final GestureDragUpdateCallback onVerticalDragUpdate;
  final GestureDragEndCallback onVerticalDragEnd;

  @override
  Widget build(BuildContext context) {
    final norm = (artDragDx / max(1.0, width)).clamp(-1.0, 1.0);
    final tilt = norm * 0.04;
    final scale = 1.0 - (norm.abs() * 0.05);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTapDown: onDoubleTapDown,
      onDoubleTap: onDoubleTap,
      onHorizontalDragStart: swipeToSkip ? onHorizontalDragStart : null,
      onHorizontalDragUpdate: swipeToSkip ? onHorizontalDragUpdate : null,
      onHorizontalDragEnd: swipeToSkip ? onHorizontalDragEnd : null,
      onVerticalDragStart: onVerticalDragStart,
      onVerticalDragUpdate: onVerticalDragUpdate,
      onVerticalDragEnd: onVerticalDragEnd,
      child: Transform.translate(
        offset: Offset(artDragDx, 0),
        child: Transform.rotate(
          angle: tilt,
          child: Transform.scale(
            scale: scale,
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
    );
  }
}
