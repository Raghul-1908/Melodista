import 'package:flutter/material.dart';
import '../api.dart';
import '../main.dart';

class QueueSheet extends StatelessWidget {
  const QueueSheet({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.sizeOf(context).height * 0.65,
      decoration: const BoxDecoration(
        color: Color(0xFF0A0A0D),
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 16, 10),
              child: Row(
                children: [
                  const Icon(Icons.queue_music_rounded, color: Colors.white),
                  const SizedBox(width: 10),
                  const Text(
                    'Up Next Queue',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  ValueListenableBuilder<List<Song>>(
                    valueListenable: audio.queueList,
                    builder: (_, q, _) => Text(
                      '${q.length} tracks',
                      style: const TextStyle(color: Colors.white54, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(color: Colors.white10, height: 1),
            Expanded(
              child: ValueListenableBuilder<List<Song>>(
                valueListenable: audio.queueList,
                builder: (context, queue, _) {
                  if (queue.isEmpty) {
                    return const Center(
                      child: Text(
                        'Queue is empty',
                        style: TextStyle(color: Color(0xFFBEC3CE)),
                      ),
                    );
                  }
                  return ReorderableListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: queue.length,
                    onReorderItem: audio.reorderQueue,
                    proxyDecorator: (child, _, _) => Material(
                      color: const Color(0xFF18181D),
                      elevation: 8,
                      borderRadius: BorderRadius.circular(14),
                      child: child,
                    ),
                    itemBuilder: (context, i) {
                      final song = queue[i];
                      final isCurrent = i == audio.index;
                      return ReorderableDelayedDragStartListener(
                        key: ValueKey(song.sid),
                        index: i,
                        child: Dismissible(
                          direction: isCurrent
                              ? DismissDirection.none
                              : DismissDirection.endToStart,
                          key: ValueKey('dismiss_${song.sid}'),
                          onDismissed: (_) => audio.removeFromQueue(i),
                          background: Container(
                            alignment: Alignment.centerRight,
                            padding: const EdgeInsets.only(right: 20),
                            color: Colors.redAccent.withValues(alpha: 0.2),
                            child: const Icon(
                              Icons.delete_outline,
                              color: Colors.redAccent,
                            ),
                          ),
                          child: ListTile(
                            leading: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: song.pictureBytes != null
                                  ? Image.memory(
                                      song.pictureBytes!,
                                      width: 44,
                                      height: 44,
                                      cacheWidth: 132,
                                      fit: BoxFit.cover,
                                    )
                                  : Container(
                                      width: 44,
                                      height: 44,
                                      color: Colors.white10,
                                      child: const Icon(
                                        Icons.music_note_rounded,
                                        color: Colors.white54,
                                      ),
                                    ),
                            ),
                            title: Text(
                              song.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isCurrent
                                    ? const Color(0xFFFFC15E)
                                    : Colors.white,
                                fontWeight: isCurrent
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                            subtitle: Text(
                              song.artist ?? 'Unknown Artist',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFFBEC3CE),
                                fontSize: 12,
                              ),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (isCurrent)
                                  const Padding(
                                    padding: EdgeInsets.only(right: 4),
                                    child: Icon(
                                      Icons.equalizer_rounded,
                                      color: Color(0xFFFFC15E),
                                      size: 20,
                                    ),
                                  ),
                                ReorderableDragStartListener(
                                  index: i,
                                  child: const SizedBox(
                                    width: 48,
                                    height: 48,
                                    child: Center(
                                      child: Icon(
                                        Icons.drag_handle_rounded,
                                        color: Color(0xFFBEC3CE),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            onTap: () {
                              audio.jumpToIndex(i);
                              Navigator.pop(context);
                            },
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
