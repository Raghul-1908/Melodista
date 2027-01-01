import 'dart:typed_data';
import 'package:flutter/material.dart';

class LyricsHeader extends StatefulWidget {
  const LyricsHeader({
    super.key,
    required this.songTitle,
    required this.artistName,
    required this.centered,
    required this.offsetMs,
    required this.showSyncBar,
    required this.onToggleLayout,
    required this.onToggleSyncBar,
    required this.onNudgeOffset,
    required this.onResetOffset,
    required this.onClose,
    this.pictureBytes,
    this.fallbackCoverUrl,
    this.onRefresh,
  });

  final String songTitle;
  final String artistName;
  final bool centered;
  final int offsetMs;
  final bool showSyncBar;
  final Uint8List? pictureBytes;
  final String? fallbackCoverUrl;
  final VoidCallback onToggleLayout;
  final VoidCallback onToggleSyncBar;
  final ValueChanged<int> onNudgeOffset;
  final VoidCallback onResetOffset;
  final VoidCallback? onRefresh;
  final VoidCallback onClose;

  @override
  State<LyricsHeader> createState() => _LyricsHeaderState();
}

class _LyricsHeaderState extends State<LyricsHeader> {
  double _dragDown = 0;

  @override
  Widget build(BuildContext context) {
    final offsetMs = widget.offsetMs;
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
                  tooltip: widget.centered
                      ? 'Layout: Centered (tap for Left)'
                      : 'Layout: Left (tap for Centered)',
                  icon: widget.centered
                      ? Icons.format_align_center_rounded
                      : Icons.format_align_left_rounded,
                  active: widget.centered,
                  onTap: widget.onToggleLayout,
                ),
                const SizedBox(width: 6),
                _HeaderPill(
                  tooltip: 'Sync Offset (${offsetMs > 0 ? '+' : ''}${offsetMs}ms)',
                  icon: Icons.timer_outlined,
                  active: widget.showSyncBar || hasOffset,
                  badgeDot: hasOffset,
                  onTap: widget.onToggleSyncBar,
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
              child: widget.showSyncBar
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
                              onTap: () => widget.onNudgeOffset(-100),
                            ),
                            const SizedBox(width: 6),
                            GestureDetector(
                              onTap: hasOffset ? widget.onResetOffset : null,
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
                              onTap: () => widget.onNudgeOffset(100),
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
