import 'package:flutter/material.dart';
import '../../api.dart';
import '../../main.dart';

void showSleepTimerSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.8),
    builder: (_) => Container(
      decoration: const BoxDecoration(
        color: Color(0xFF0A0A0D),
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'Sleep Timer',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              for (final minutes in [0, 15, 30, 45, 60])
                ListTile(
                  leading: Icon(
                    minutes == 0
                        ? Icons.timer_off_outlined
                        : Icons.timer_outlined,
                    color: Colors.white70,
                  ),
                  title: Text(
                    minutes == 0 ? 'Turn off timer' : '$minutes minutes',
                  ),
                  onTap: () {
                    audio.setSleepTimer(
                      minutes == 0 ? null : Duration(minutes: minutes),
                    );
                    Navigator.pop(context);
                  },
                ),
              ListTile(
                leading: const Icon(
                  Icons.skip_next_rounded,
                  color: Colors.white70,
                ),
                title: const Text('Stop after current track'),
                onTap: () {
                  audio.setSleepTimer(null, afterTrack: true);
                  Navigator.pop(context);
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

void showAddToPlaylistSheet({
  required BuildContext context,
  required bool loadingPlaylists,
  required List<Playlist> initialPlaylists,
  required Future<void> Function(int playlistId) onAddSong,
  required Future<List<Playlist>> Function(String name) onCreatePlaylist,
  required bool Function() isMounted,
}) {
  var playlists = initialPlaylists;

  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF0A0A0E),
    barrierColor: Colors.black.withValues(alpha: 0.85),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => StatefulBuilder(
      builder: (modalContext, setModalState) => Padding(
        padding: const EdgeInsets.all(20),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                "Add To Playlist",
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 18),
              if (loadingPlaylists)
                const Padding(
                  padding: EdgeInsets.all(28),
                  child: CircularProgressIndicator(color: Colors.white),
                )
              else if (playlists.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(18),
                  child: Text(
                    "No playlists yet",
                    style: TextStyle(color: Colors.white54),
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: playlists.length,
                    itemBuilder: (_, i) {
                      final p = playlists[i];
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: ListTile(
                          leading: const Icon(
                            Icons.queue_music_rounded,
                            color: Colors.white,
                          ),
                          title: Text(
                            p.name,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onTap: () async {
                            final navigator = Navigator.of(modalContext);
                            await onAddSong(p.id);
                            if (isMounted()) navigator.pop();
                          },
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text(
                    "Create Playlist",
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  onPressed: () async {
                    final controller = TextEditingController();
                    try {
                      await showDialog(
                        context: modalContext,
                        builder: (dialogContext) => AlertDialog(
                          backgroundColor: const Color(0xFF141418),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(22),
                          ),
                          title: const Text(
                            "New Playlist",
                            style: TextStyle(color: Colors.white),
                          ),
                          content: TextField(
                            controller: controller,
                            autofocus: true,
                            style: const TextStyle(color: Colors.white),
                            decoration: const InputDecoration(
                              hintText: "Playlist name",
                            ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(dialogContext),
                              child: const Text(
                                "Cancel",
                                style: TextStyle(color: Colors.white54),
                              ),
                            ),
                            TextButton(
                              onPressed: () async {
                                final name = controller.text.trim();
                                if (name.isNotEmpty) {
                                  final updated = await onCreatePlaylist(name);
                                  if (isMounted()) {
                                    playlists = updated;
                                    setModalState(() {});
                                  }
                                }
                                if (dialogContext.mounted) {
                                  Navigator.pop(dialogContext);
                                }
                              },
                              child: const Text(
                                "Create",
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    } finally {
                      controller.dispose();
                    }
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
