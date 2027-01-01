import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'lyrics_parser.dart';

class LyricsActiveLine extends StatelessWidget {
  const LyricsActiveLine({
    super.key,
    required this.text,
    required this.progress,
    required this.centered,
    required this.fontSize,
    required this.karaokeWordGlow,
    this.isSecondaryOverlap = false,
  });

  final String text;
  final double progress;
  final bool centered;
  final double fontSize;
  final bool karaokeWordGlow;
  final bool isSecondaryOverlap;

  @override
  Widget build(BuildContext context) {
    final effectiveSize = fontSize + (isSecondaryOverlap ? 0 : 2);
    final align = centered ? TextAlign.center : TextAlign.left;

    if (!karaokeWordGlow) {
      return Text(
        text,
        textAlign: align,
        style: TextStyle(
          color: Colors.white.withValues(alpha: isSecondaryOverlap ? 0.92 : 1.0),
          fontSize: effectiveSize,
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
    final tokenRanges = findCharTokenRanges(letters);
    if (tokenRanges.isEmpty) {
      return Text(text, textAlign: align);
    }

    const edgeWidth = 2.1;
    final cursor = progress * (letters.length + edgeWidth);

    return Wrap(
      alignment: centered ? WrapAlignment.center : WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: effectiveSize * 0.24,
      runSpacing: (effectiveSize * 0.14).clamp(4.0, 10.0),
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
                          fontSize: effectiveSize,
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
}

class LyricsInactiveLine extends StatelessWidget {
  const LyricsInactiveLine({
    super.key,
    required this.text,
    required this.distance,
    required this.isPast,
    required this.centered,
    required this.fontSize,
  });

  final String text;
  final int distance;
  final bool isPast;
  final bool centered;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final effectiveSize = fontSize - 1;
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
        fontSize: effectiveSize,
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
}
