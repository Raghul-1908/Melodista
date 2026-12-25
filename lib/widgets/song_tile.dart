import 'package:flutter/material.dart';
import '../api.dart';
import '../main.dart';
import '../screens/player_page.dart';
import '../services/local_music_service.dart';
import 'cover_art.dart';

Future<void> showDownloadQualitySheet(BuildContext context, Song song) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: const Color(0xFF0A0A0E),
    barrierColor: Colors.black.withValues(alpha: 0.85),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Select Download Quality',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              song.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white54, fontSize: 13),
            ),
            const SizedBox(height: 14),
            for (final (key, title, sub, icon) in [
              (
                'original',
                'Original / Lossless',
                'Best quality (${song.format ?? "FLAC/WAV/MP3"} native file)',
                Icons.high_quality_rounded
              ),
              ('320', 'Extreme • 320 kbps MP3', 'Transparent high bitrate', Icons.graphic_eq_rounded),
              ('192', 'Balanced • 192 kbps MP3', 'Great quality, smaller size', Icons.music_note_rounded),
              ('128', 'Data Saver • 128 kbps MP3', 'Compact storage footprint', Icons.sd_storage_rounded),
            ])
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF121218),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
                ),
                child: ListTile(
                  leading: Icon(icon, color: Colors.white),
                  title: Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                  subtitle: Text(
                    sub,
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  onTap: () => Navigator.pop(ctx, key),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  if (choice == null) return;
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Downloading ${song.name} ($choice)...'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
  final ok = await LocalMusicService.downloadSong(song, quality: choice);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok ? 'Saved ${song.name} for offline play' : 'Download failed',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

class SongTile extends StatelessWidget {
  final Song song;
  final List<Song> queue;
  final int index;
  final int? rank;
  final VoidCallback? onTap;

  const SongTile({
    super.key,
    required this.song,
    required this.queue,
    required this.index,
    this.rank,
    this.onTap,
  });

  void _openPlayer(BuildContext context) {
    if (onTap != null) {
      onTap!();
      return;
    }
    Navigator.push(
      context,
      powerampPlayerRoute(
        PlayerPage(
          sid: song.sid,
          name: song.name,
          pictureBytes: song.pictureBytes,
          queue: List.from(queue),
          queueIndex: index,
        ),
      ),
    );
  }

  void _showActions(BuildContext context) {
    final downloaded = LocalMusicService.isDownloaded(song.sid);
    final fav = LocalMusicService.isFavorite(song.sid);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF0A0A0E),
      barrierColor: Colors.black.withValues(alpha: 0.85),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              ListTile(
                leading: CoverArt(song: song, size: 46, radius: 10),
                title: Text(
                  song.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  [
                    song.artist ?? 'Unknown Artist',
                    if (song.album != null) song.album!,
                  ].join(' • '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ),
              const Divider(color: Colors.white10),
              ListTile(
                leading: const Icon(Icons.playlist_play_rounded, color: Colors.white),
                title: const Text('Play Next'),
                onTap: () {
                  audio.playNextInQueue(song);
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('${song.name} will play next'),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.add_to_queue_rounded, color: Colors.white),
                title: const Text('Add to Queue'),
                onTap: () {
                  audio.addToQueue(song);
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Added ${song.name} to queue'),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
              ),
              ListTile(
                leading: Icon(
                  fav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: fav ? Colors.redAccent : Colors.white,
                ),
                title: Text(fav ? 'Remove from Favorites' : 'Add to Favorites'),
                onTap: () async {
                  await LocalMusicService.toggleFavorite(song.sid);
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
              if (!song.isLocal)
                ListTile(
                  leading: Icon(
                    downloaded
                        ? Icons.delete_outline_rounded
                        : Icons.download_rounded,
                    color: Colors.white,
                  ),
                  title: Text(
                    downloaded ? 'Remove Offline Download' : 'Download Offline...',
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    if (downloaded) {
                      await LocalMusicService.removeDownload(song.sid);
                    } else if (context.mounted) {
                      await showDownloadQualitySheet(context, song);
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const rankColors = [Colors.amber, Colors.white70, Color(0xFFCD7F32)];
    final subtitleParts = [
      if (song.artist != null && song.artist!.isNotEmpty) song.artist!,
      if (song.album != null && song.album!.isNotEmpty) song.album!,
    ];
    final subtitle = subtitleParts.isNotEmpty
        ? subtitleParts.join(' • ')
        : (song.isLocal ? 'Local Audio' : 'Melodista');

    return ValueListenableBuilder<Song?>(
      valueListenable: audio.current,
      builder: (context, active, _) {
        final isPlaying = active?.sid == song.sid;
        final fmt = (song.format ?? '').toUpperCase();
        return RepaintBoundary(
          child: Padding(
            padding: EdgeInsets.only(bottom: AppSettings.compactLists ? 6 : 10),
            child: Material(
              color: isPlaying ? const Color(0xFF17171E) : const Color(0xFF0C0C10),
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: Colors.white.withValues(alpha: isPlaying ? 0.22 : 0.06),
                ),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                splashColor: Colors.white.withValues(alpha: 0.07),
                highlightColor: Colors.white.withValues(alpha: 0.04),
                onTap: () => _openPlayer(context),
                onLongPress: () => _showActions(context),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: AppSettings.compactLists ? 7 : 10,
                  ),
                  child: Row(
                    children: [
                      if (rank != null) ...[
                        SizedBox(
                          width: 22,
                          child: Text(
                            '$rank',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: rank! <= rankColors.length
                                  ? rankColors[rank! - 1]
                                  : Colors.white38,
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      CoverArt(song: song, size: 50, radius: 10),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    song.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: isPlaying
                                          ? FontWeight.w700
                                          : FontWeight.w600,
                                      fontSize: 14.5,
                                    ),
                                  ),
                                ),
                                if (AppSettings.showFormatBadges && fmt.isNotEmpty)
                                  Container(
                                    margin: const EdgeInsets.only(left: 6),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: (fmt == 'FLAC' || fmt == 'WAV')
                                          ? Colors.amber.withValues(alpha: 0.16)
                                          : Colors.white.withValues(alpha: 0.07),
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      fmt,
                                      style: TextStyle(
                                        color: (fmt == 'FLAC' || fmt == 'WAV')
                                            ? Colors.amberAccent
                                            : Colors.white54,
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.48),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (isPlaying)
                        const Padding(
                          padding: EdgeInsets.only(left: 6),
                          child: Icon(
                            Icons.equalizer_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                      IconButton(
                        icon: const Icon(
                          Icons.more_vert_rounded,
                          color: Colors.white54,
                          size: 20,
                        ),
                        onPressed: () => _showActions(context),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
