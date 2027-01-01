import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
    if (widget.pictureBytes != null && widget.pictureBytes!.isNotEmpty) {
      thumb = Image.memory(
        widget.pictureBytes!,
        width: 42,
        height: 42,
        cacheWidth: 128,
        fit: BoxFit.cover,
        gaplessPlayback: true,
      );
    } else if (widget.fallbackCoverUrl != null) {
      thumb = Image.network(
        widget.fallbackCoverUrl!,
        width: 42,
        height: 42,
        cacheWidth: 128,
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

    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (_) => _dragDown = 0,
      onVerticalDragUpdate: (d) => _dragDown += d.delta.dy,
      onVerticalDragCancel: () => _dragDown = 0,
      onVerticalDragEnd: (d) {
        if (_dragDown > 26 || (d.primaryVelocity ?? 0) > 220) {
          widget.onClose();
        }
        _dragDown = 0;
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 6, 14, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.40),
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
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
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
                          color: Colors.white.withValues(alpha: 0.78),
                          fontWeight: FontWeight.w500,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                _HeaderPill(
                  tooltip: widget.centered
                      ? 'Layout: Centered (tap for Left)'
                      : 'Layout: Left (tap for Centered)',
                  icon: widget.centered
                      ? Icons.format_align_center_rounded
                      : Icons.format_align_left_rounded,
                  active: widget.centered,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    widget.onToggleLayout();
                  },
                ),
                _HeaderPill(
                  tooltip: 'Sync Offset (${offsetMs > 0 ? '+' : ''}${offsetMs}ms)',
                  icon: Icons.timer_outlined,
                  active: widget.showSyncBar || hasOffset,
                  badgeDot: hasOffset,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    widget.onToggleSyncBar();
                  },
                ),
                _HeaderPill(
                  tooltip: 'Refresh Lyrics',
                  icon: Icons.refresh_rounded,
                  enabled: widget.onRefresh != null,
                  onTap: widget.onRefresh == null
                      ? null
                      : () {
                          HapticFeedback.lightImpact();
                          widget.onRefresh!();
                        },
                ),
                _HeaderPill(
                  tooltip: 'Close Lyrics',
                  icon: Icons.keyboard_arrow_down_rounded,
                  iconSize: 21,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    widget.onClose();
                  },
                ),
              ],
            ),
            AnimatedSize(
              duration: disableAnimations
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: widget.showSyncBar
                  ? Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.24),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.16),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _NudgeChip(
                                label: '-100ms',
                                onTap: () {
                                  HapticFeedback.lightImpact();
                                  widget.onNudgeOffset(-100);
                                },
                              ),
                              const SizedBox(width: 6),
                              InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: hasOffset
                                    ? () {
                                        HapticFeedback.lightImpact();
                                        widget.onResetOffset();
                                      }
                                    : null,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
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
                                onTap: () {
                                  HapticFeedback.lightImpact();
                                  widget.onNudgeOffset(100);
                                },
                              ),
                            ],
                          ),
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
    this.enabled = true,
    this.iconSize = 17,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onTap;
  final bool active;
  final bool badgeDot;
  final bool enabled;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled ? onTap : null,
          customBorder: const CircleBorder(),
          child: SizedBox(
            // 36x44 tap target centers 32px circles with a clean 4px uniform gap.
            width: 36,
            height: 44,
            child: Center(
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active
                      ? Colors.white.withValues(alpha: 0.28)
                      : Colors.white.withValues(alpha: 0.16),
                  border: Border.all(
                    color: active
                        ? Colors.white.withValues(alpha: 0.36)
                        : Colors.white.withValues(alpha: 0.15),
                  ),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Icon(
                      icon,
                      color: enabled ? Colors.white : Colors.white38,
                      size: iconSize,
                    ),
                    if (badgeDot)
                      Positioned(
                        top: 5,
                        right: 5,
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
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.18),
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
