import 'dart:math' as math;
import 'package:flutter/material.dart';

class _VisualRow {
  const _VisualRow({
    required this.text,
    required this.gStart,
    required this.gLen,
  });

  final String text;
  final int gStart;
  final int gLen;
}

class LyricsActiveLine extends StatefulWidget {
  const LyricsActiveLine({
    super.key,
    required this.text,
    required this.progress,
    this.heldGlow = 0.0,
    required this.centered,
    required this.fontSize,
    required this.karaokeWordGlow,
    this.isSecondaryOverlap = false,
  });

  final String text;
  final double progress;
  final double heldGlow;
  final bool centered;
  final double fontSize;
  final bool karaokeWordGlow;
  final bool isSecondaryOverlap;

  @override
  State<LyricsActiveLine> createState() => _LyricsActiveLineState();
}

class _LyricsActiveLineState extends State<LyricsActiveLine> {
  static const _warmWhite = Color(0xFFFFF8EC);
  static const _goldGlow = Color(0xFFFFD78A);
  static const _goldMid = Color(0xC8EAD5B2);
  static const _coolSilver = Color(0x8CC7CCD6);

  String _cachedKey = '';
  List<_VisualRow> _cachedRows = const [];

  List<_VisualRow> _layoutRows(
    String text,
    TextStyle style,
    double maxWidth,
    TextAlign align,
    TextScaler textScaler,
  ) {
    final key =
        '$text|${maxWidth.round()}|${style.fontSize}|${align.index}|${textScaler.scale(10)}';
    if (key == _cachedKey) return _cachedRows;

    final rows = <_VisualRow>[];
    final safeWidth = maxWidth.isFinite && maxWidth > 16 ? maxWidth : 320.0;
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textAlign: align,
      textScaler: textScaler,
    )..layout(maxWidth: safeWidth);

    var offset = 0;
    var gCursor = 0;
    while (offset < text.length) {
      final range = tp.getLineBoundary(TextPosition(offset: offset));
      final end = range.end <= offset ? text.length : range.end;
      final raw = text.substring(offset, end);
      final trimmed = raw.trimRight();
      final rawGLen = raw.characters.length;
      final visGLen = math.max(1, trimmed.characters.length);
      if (trimmed.isNotEmpty) {
        rows.add(_VisualRow(text: trimmed, gStart: gCursor, gLen: visGLen));
      }
      gCursor += rawGLen;
      offset = end;
    }
    tp.dispose();

    _cachedKey = key;
    _cachedRows = rows.isEmpty
        ? [_VisualRow(text: text, gStart: 0, gLen: math.max(1, text.characters.length))]
        : rows;
    return _cachedRows;
  }

  Widget _buildSweepRow(
    _VisualRow row,
    int totalChars,
    TextStyle baseStyle,
    double heldGlow,
  ) {
    final charCursor = widget.progress * math.max(1, totalChars);
    final rowProg = ((charCursor - row.gStart) / row.gLen).clamp(0.0, 1.0);
    final feather = (1.5 / row.gLen).clamp(0.06, 0.30);

    final Widget glowLayer = Text(
      row.text,
      maxLines: 1,
      softWrap: false,
      style: baseStyle.copyWith(
        color: Colors.transparent,
        shadows: [
          Shadow(
            color: Colors.black.withValues(alpha: 0.36),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
          if (rowProg > 0.02 && rowProg < 1.0)
            Shadow(
              color: _goldGlow.withValues(alpha: 0.20 + 0.34 * heldGlow),
              blurRadius: 11 + 14 * heldGlow,
            )
          else if (rowProg >= 1.0 && heldGlow > 0.02)
            Shadow(
              color: _goldGlow.withValues(alpha: 0.32 * heldGlow),
              blurRadius: 12 + 12 * heldGlow,
            ),
        ],
      ),
    );

    final Widget filledText;
    if (rowProg <= 0.001) {
      filledText = Text(
        row.text,
        maxLines: 1,
        softWrap: false,
        style: baseStyle.copyWith(color: _coolSilver),
      );
    } else if (rowProg >= 0.999) {
      filledText = Text(
        row.text,
        maxLines: 1,
        softWrap: false,
        style: baseStyle.copyWith(
          color: heldGlow > 0.05
              ? Color.lerp(_warmWhite, _goldGlow, heldGlow * 0.24)
              : _warmWhite,
        ),
      );
    } else {
      final lead = rowProg * (1.0 + feather) - feather * 0.5;
      final s0 = (lead - feather).clamp(0.0, 1.0);
      final s1 = (lead - feather * 0.22).clamp(0.0, 1.0);
      final s2 = (lead + feather * 0.35).clamp(0.0, 1.0);
      final s3 = (lead + feather).clamp(0.0, 1.0);

      filledText = ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (bounds) => LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          stops: [0.0, s0, s1, s2, s3, 1.0],
          colors: const [
            _warmWhite,
            _warmWhite,
            _goldGlow,
            _goldMid,
            _coolSilver,
            _coolSilver,
          ],
        ).createShader(bounds),
        child: Text(
          row.text,
          maxLines: 1,
          softWrap: false,
          style: baseStyle.copyWith(color: Colors.white),
        ),
      );
    }

    return Stack(
      children: [
        glowLayer,
        filledText,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final effectiveSize =
        widget.fontSize + (widget.isSecondaryOverlap ? 0 : 2);
    final align = widget.centered ? TextAlign.center : TextAlign.left;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final hold = widget.karaokeWordGlow && !reduce
        ? widget.heldGlow.clamp(0.0, 1.0)
        : 0.0;

    final baseStyle = TextStyle(
      fontSize: effectiveSize,
      height: 1.32,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.25,
    );

    final content = !widget.karaokeWordGlow
        ? Text(
            widget.text,
            textAlign: align,
            style: baseStyle.copyWith(
              color: _warmWhite.withValues(
                alpha: widget.isSecondaryOverlap ? 0.88 : 1.0,
              ),
              shadows: [
                Shadow(
                  color: _goldGlow.withValues(alpha: 0.22),
                  blurRadius: 12,
                ),
                Shadow(
                  color: Colors.black.withValues(alpha: 0.36),
                  blurRadius: 8,
                ),
              ],
            ),
          )
        : LayoutBuilder(
            builder: (context, constraints) {
              final rows = _layoutRows(
                widget.text,
                baseStyle,
                constraints.maxWidth,
                align,
                MediaQuery.textScalerOf(context),
              );
              final totalChars = math.max(1, widget.text.characters.length);
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: widget.centered
                    ? CrossAxisAlignment.center
                    : CrossAxisAlignment.start,
                children: [
                  for (final row in rows)
                    _buildSweepRow(row, totalChars, baseStyle, hold),
                ],
              );
            },
          );

    return RepaintBoundary(
      child: Opacity(
        opacity: widget.isSecondaryOverlap ? 0.88 : 1.0,
        child: Transform.translate(
          offset: Offset(0, -2.0 * hold),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.96, end: 1.0),
            duration: Duration(milliseconds: reduce ? 0 : 460),
            curve: const Cubic(0.22, 1.0, 0.36, 1.0),
            builder: (_, scale, child) => Transform.scale(
              alignment:
                  widget.centered ? Alignment.center : Alignment.centerLeft,
              scale: scale,
              child: child,
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}

/// Cool silver-grey inactive line with depth opacity and gentle scaling
/// (no per-line GPU blur passes so opening stays instantaneous).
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
      alpha = switch (distance) {
        0 || 1 => 0.28,
        2 => 0.22,
        3 => 0.16,
        _ => 0.12,
      };
    } else {
      alpha = switch (distance) {
        0 || 1 => 0.38,
        2 => 0.30,
        3 => 0.23,
        _ => 0.17,
      };
    }
    final scale = (0.96 - (distance - 1).clamp(0, 4) * 0.011);

    return Transform.scale(
      alignment: centered ? Alignment.center : Alignment.centerLeft,
      scale: scale,
      child: Text(
        text,
        textAlign: align,
        style: TextStyle(
          color: const Color(0xFFC7CCD6).withValues(alpha: alpha),
          fontSize: effectiveSize,
          height: 1.34,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
          shadows: [
            Shadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: 6,
            ),
          ],
        ),
      ),
    );
  }
}
