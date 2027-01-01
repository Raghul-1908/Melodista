import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../main.dart';
import '../services/local_music_service.dart';
import '../services/local_playlist_service.dart';
import '../widgets/cover_art.dart';
import '../widgets/mini_player.dart';
import '../widgets/queued_art_backdrop.dart';
import 'player_page.dart';

List<Song> _availableOfflineCatalog() {
  final seen = <String>{};
  final out = <Song>[];
  for (final s in [
    ...LocalMusicService.deviceSongs.value,
    ...LocalMusicService.downloadedSongs.value,
    ...LocalMusicService.recentSongs.value,
  ]) {
    final key = s.localPath ?? s.sid;
    if (seen.add(key)) out.add(s);
  }
  return out;
}

String _trackCountLabel(int count) =>
    '$count ${count == 1 ? 'track' : 'tracks'}';

Future<String?> _showPlaylistNameDialog(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  String initialValue = '',
}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => _PlaylistNameDialog(
      title: title,
      confirmLabel: confirmLabel,
      initialValue: initialValue,
    ),
  );
}

class _PlaylistNameDialog extends StatefulWidget {
  const _PlaylistNameDialog({
    required this.title,
    required this.confirmLabel,
    required this.initialValue,
  });

  final String title;
  final String confirmLabel;
  final String initialValue;

  @override
  State<_PlaylistNameDialog> createState() => _PlaylistNameDialogState();
}

class _PlaylistNameDialogState extends State<_PlaylistNameDialog> {
  late final _ctrl = TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF101014),
      title: Text(
        widget.title,
        style: const TextStyle(color: Colors.white),
      ),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        style: const TextStyle(color: Colors.white),
        decoration: const InputDecoration(hintText: 'Playlist name'),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, _ctrl.text),
          child: Text(
            widget.confirmLabel,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

Future<LocalPlaylist?> showCreateLocalPlaylistDialog(
  BuildContext context, {
  List<Song> initialSongs = const [],
}) async {
  final created = await _showPlaylistNameDialog(
    context,
    title: 'New Local Playlist',
    confirmLabel: 'Create',
  );
  if (created == null || created.trim().isEmpty) return null;
  return LocalPlaylistService.createPlaylist(
    created,
    initialSongs: initialSongs,
  );
}

Future<void> showRenameLocalPlaylistDialog(
  BuildContext context,
  LocalPlaylist playlist,
) async {
  final renamed = await _showPlaylistNameDialog(
    context,
    title: 'Rename Playlist',
    confirmLabel: 'Save',
    initialValue: playlist.name,
  );
  if (renamed != null && renamed.trim().isNotEmpty) {
    await LocalPlaylistService.renamePlaylist(playlist.id, renamed);
  }
}

Future<bool> _confirmDeletePlaylist(
  BuildContext context,
  LocalPlaylist playlist,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF101014),
      title: const Text(
        'Delete Playlist?',
        style: TextStyle(color: Colors.white),
      ),
      content: Text(
        'Remove "${playlist.name}" from this device. Your audio files stay untouched.',
        style: const TextStyle(color: Colors.white70),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text(
            'Delete',
            style: TextStyle(
              color: Colors.redAccent,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );
  return ok == true;
}

void _showImportResult(BuildContext context, M3uImportResult result) {
  final matched = result.matchedSongs.length;
  final unmatched = result.unmatchedEntries.length;
  final message = matched == 0
      ? (result.totalEntries == 0
          ? 'No track entries found in M3U'
          : 'No matching local tracks found ($unmatched unmatched)')
      : unmatched == 0
          ? 'Imported "${result.playlistName}" (${_trackCountLabel(matched)})'
          : 'Imported "${result.playlistName}" ($matched matched, $unmatched unmatched)';

  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message),
      behavior: SnackBarBehavior.floating,
      action: unmatched > 0
          ? SnackBarAction(
              label: 'Details',
              onPressed: () => showDialog<void>(
                context: context,
                builder: (ctx) => AlertDialog(
                  backgroundColor: const Color(0xFF101014),
                  title: Text(
                    'Unmatched entries ($unmatched)',
                    style: const TextStyle(color: Colors.white),
                  ),
                  content: SizedBox(
                    width: double.maxFinite,
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: result.unmatchedEntries.length,
                      itemBuilder: (_, i) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          result.unmatchedEntries[i],
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
            )
          : null,
    ),
  );
}

Future<void> showImportM3uSheet(BuildContext context) async {
  final catalog = _availableOfflineCatalog();
  final nameCtrl = TextEditingController();
  final pathCtrl = TextEditingController();
  final textCtrl = TextEditingController();

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF0A0A0E),
    barrierColor: Colors.black.withValues(alpha: 0.85),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (sheetCtx) => _ImportM3uSheetBody(
      catalog: catalog,
      nameCtrl: nameCtrl,
      pathCtrl: pathCtrl,
      textCtrl: textCtrl,
      onImported: (result) {
        Navigator.pop(sheetCtx);
        if (context.mounted) _showImportResult(context, result);
      },
    ),
  );

  nameCtrl.dispose();
  pathCtrl.dispose();
  textCtrl.dispose();
}

class _ImportM3uSheetBody extends StatefulWidget {
  const _ImportM3uSheetBody({
    required this.catalog,
    required this.nameCtrl,
    required this.pathCtrl,
    required this.textCtrl,
    required this.onImported,
  });

  final List<Song> catalog;
  final TextEditingController nameCtrl;
  final TextEditingController pathCtrl;
  final TextEditingController textCtrl;
  final ValueChanged<M3uImportResult> onImported;

  @override
  State<_ImportM3uSheetBody> createState() => _ImportM3uSheetBodyState();
}

class _ImportM3uSheetBodyState extends State<_ImportM3uSheetBody> {
  List<File> _discovered = const [];
  bool _scanning = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    final files = await LocalPlaylistService.discoverM3uFiles(widget.catalog);
    if (!mounted) return;
    setState(() {
      _discovered = files;
      _scanning = false;
    });
  }

  Future<void> _importFile(File file) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await LocalPlaylistService.importM3uFile(
        file,
        catalog: widget.catalog,
        nameOverride: widget.nameCtrl.text,
      );
      if (mounted) widget.onImported(result);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not read M3U file: $e';
        });
      }
    }
  }

  Future<void> _importPath() async {
    final raw = widget.pathCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = 'Enter a path to an .m3u or .m3u8 file');
      return;
    }
    final file = File(raw);
    if (!file.existsSync()) {
      setState(() => _error = 'File not found at that path');
      return;
    }
    await _importFile(file);
  }

  Future<void> _importPastedText() async {
    final text = widget.textCtrl.text.trim();
    if (text.isEmpty) {
      setState(() => _error = 'Paste M3U playlist contents first');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final name = widget.nameCtrl.text.trim().isEmpty
        ? 'Imported Playlist'
        : widget.nameCtrl.text.trim();
    final result = await LocalPlaylistService.importM3uText(
      name: name,
      content: text,
      catalog: widget.catalog,
    );
    if (mounted) widget.onImported(result);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.86,
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, 14, 20, 20 + bottomInset),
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
              const SizedBox(height: 14),
              const Text(
                'Import M3U Playlist',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Matches entries against ${widget.catalog.length} offline ${widget.catalog.length == 1 ? 'track' : 'tracks'}.',
                style: const TextStyle(color: Colors.white54, fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: widget.nameCtrl,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                decoration: const InputDecoration(
                  hintText: 'Playlist name (optional for files)',
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'FOUND ON DEVICE',
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: 11,
                  letterSpacing: 1.6,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              if (_scanning)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Center(
                    child: SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2,
                      ),
                    ),
                  ),
                )
              else if (_discovered.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    'No .m3u or .m3u8 files found in your scanned music folders.',
                    style: TextStyle(color: Colors.white38, fontSize: 12.5),
                  ),
                )
              else
                for (final file in _discovered)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF121218),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                    child: ListTile(
                      dense: true,
                      leading: const Icon(
                        Icons.playlist_add_rounded,
                        color: Colors.white70,
                      ),
                      title: Text(
                        file.uri.pathSegments.isNotEmpty
                            ? file.uri.pathSegments.last
                            : file.path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        file.parent.path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white38,
                          fontSize: 11,
                        ),
                      ),
                      trailing: const Text(
                        'Import',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                        ),
                      ),
                      onTap: _busy ? null : () => _importFile(file),
                    ),
                  ),
              const SizedBox(height: 12),
              const Text(
                'FROM FILE PATH',
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: 11,
                  letterSpacing: 1.6,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: widget.pathCtrl,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: const InputDecoration(
                        hintText: '/storage/emulated/0/Music/list.m3u8',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.16),
                      ),
                      minimumSize: const Size(0, 48),
                    ),
                    onPressed: _busy ? null : _importPath,
                    child: const Text('Load'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Text(
                'OR PASTE M3U CONTENT',
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: 11,
                  letterSpacing: 1.6,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: widget.textCtrl,
                minLines: 3,
                maxLines: 6,
                style: const TextStyle(color: Colors.white, fontSize: 12.5),
                decoration: const InputDecoration(
                  hintText: '#EXTM3U\n#EXTINF:240,Artist - Title\nMusic/song.flac',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: const TextStyle(
                    color: Colors.redAccent,
                    fontSize: 12.5,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: _busy ? null : _importPastedText,
                  child: _busy
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(
                            color: Colors.black,
                            strokeWidth: 2,
                          ),
                        )
                      : const Text(
                          'Import Pasted M3U',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showAddToLocalPlaylistSheet(
  BuildContext context,
  Song song,
) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF0A0A0E),
    barrierColor: Colors.black.withValues(alpha: 0.85),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (sheetCtx) => ValueListenableBuilder<List<LocalPlaylist>>(
      valueListenable: LocalPlaylistService.playlists,
      builder: (_, list, _) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Add to Local Playlist',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 14),
              if (list.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'No local playlists yet',
                    style: TextStyle(color: Colors.white54),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.42,
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final pl = list[i];
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: ListTile(
                          leading: const Icon(
                            Icons.queue_music_rounded,
                            color: Colors.white,
                          ),
                          title: Text(
                            pl.name,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            _trackCountLabel(pl.songs.length),
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 12,
                            ),
                          ),
                          onTap: () async {
                            final added =
                                await LocalPlaylistService.addSong(pl.id, song);
                            if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    added
                                        ? 'Added to ${pl.name}'
                                        : 'Already in ${pl.name}',
                                  ),
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            }
                          },
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: () async {
                    final created = await showCreateLocalPlaylistDialog(
                      sheetCtx,
                      initialSongs: [song],
                    );
                    if (created != null && sheetCtx.mounted) {
                      Navigator.pop(sheetCtx);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Created "${created.name}"'),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    }
                  },
                  icon: const Icon(Icons.add_rounded),
                  label: const Text(
                    'New Local Playlist',
                    style: TextStyle(fontWeight: FontWeight.w700),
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

Future<void> showExportM3uSheet(
  BuildContext context,
  LocalPlaylist playlist,
) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: const Color(0xFF0A0A0E),
    barrierColor: Colors.black.withValues(alpha: 0.85),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            Text(
              'Export "${playlist.name}"',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            ListTile(
              leading: const Icon(Icons.save_alt_rounded, color: Colors.white),
              title: const Text('Save .m3u8 File'),
              subtitle: const Text(
                'Writes to Music/Playlists (or Download fallback)',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
              onTap: () => Navigator.pop(ctx, 'file'),
            ),
            ListTile(
              leading: const Icon(Icons.copy_rounded, color: Colors.white),
              title: const Text('Copy M3U Text'),
              subtitle: const Text(
                'Copies standard #EXTM3U contents to clipboard',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
              onTap: () => Navigator.pop(ctx, 'copy'),
            ),
          ],
        ),
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice == 'copy') {
    await Clipboard.setData(
      ClipboardData(text: LocalPlaylistService.exportM3uText(playlist)),
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Copied M3U playlist to clipboard'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    return;
  }
  try {
    final file = await LocalPlaylistService.exportM3uFile(playlist);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Exported to ${file.path}'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Export failed: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }
}

class LocalPlaylistsSection extends StatelessWidget {
  const LocalPlaylistsSection({super.key});

  void _openPlaylist(BuildContext context, LocalPlaylist pl) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => LocalPlaylistDetailPage(playlistId: pl.id),
      ),
    );
  }

  void _play(BuildContext context, List<Song> songs, {bool shuffle = false}) {
    if (songs.isEmpty) return;
    final queue = shuffle ? (List<Song>.from(songs)..shuffle()) : songs;
    Navigator.push(
      context,
      powerampPlayerRoute(
        PlayerPage(
          sid: queue.first.sid,
          name: queue.first.name,
          pictureBytes: queue.first.pictureBytes,
          queue: queue,
          queueIndex: 0,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<LocalPlaylist>>(
      valueListenable: LocalPlaylistService.playlists,
      builder: (context, list, _) {
        return ListView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
          children: [
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    onPressed: () => showCreateLocalPlaylistDialog(context),
                    icon: const Icon(Icons.add_rounded, size: 20),
                    label: const Text(
                      'New Playlist',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.16),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    onPressed: () => showImportM3uSheet(context),
                    icon: const Icon(Icons.file_open_outlined, size: 19),
                    label: const Text(
                      'Import M3U',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (list.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 52, horizontal: 20),
                child: Column(
                  children: [
                    Icon(
                      Icons.queue_music_rounded,
                      size: 52,
                      color: Colors.white24,
                    ),
                    SizedBox(height: 12),
                    Text(
                      'No local playlists yet',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Create a playlist offline or import an .m3u / .m3u8 file.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white54, fontSize: 13),
                    ),
                  ],
                ),
              )
            else
              for (final pl in list)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0C0C0F),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.06),
                    ),
                  ),
                  child: ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    leading: CoverArt(
                      bytes: pl.songs.isNotEmpty
                          ? pl.songs.first.pictureBytes
                          : null,
                      localUri:
                          pl.songs.isNotEmpty ? pl.songs.first.localUri : null,
                      size: 52,
                      radius: 12,
                      fallbackIcon: Icons.queue_music_rounded,
                    ),
                    title: Text(
                      pl.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      _trackCountLabel(pl.songs.length),
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                    trailing: PopupMenuButton<String>(
                      color: const Color(0xFF14141A),
                      icon: const Icon(
                        Icons.more_vert_rounded,
                        color: Colors.white54,
                      ),
                      onSelected: (v) async {
                        if (v == 'play') {
                          _play(context, pl.songs);
                        } else if (v == 'shuffle') {
                          _play(context, pl.songs, shuffle: true);
                        } else if (v == 'export') {
                          await showExportM3uSheet(context, pl);
                        } else if (v == 'rename') {
                          await showRenameLocalPlaylistDialog(context, pl);
                        } else if (v == 'delete') {
                          if (await _confirmDeletePlaylist(context, pl)) {
                            await LocalPlaylistService.deletePlaylist(pl.id);
                          }
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'play', child: Text('Play')),
                        PopupMenuItem(value: 'shuffle', child: Text('Shuffle')),
                        PopupMenuItem(value: 'export', child: Text('Export M3U')),
                        PopupMenuItem(value: 'rename', child: Text('Rename')),
                        PopupMenuItem(
                          value: 'delete',
                          child: Text(
                            'Delete',
                            style: TextStyle(color: Colors.redAccent),
                          ),
                        ),
                      ],
                    ),
                    onTap: () => _openPlaylist(context, pl),
                  ),
                ),
          ],
        );
      },
    );
  }
}

class LocalPlaylistDetailPage extends StatelessWidget {
  final String playlistId;
  const LocalPlaylistDetailPage({super.key, required this.playlistId});

  void _play(
    BuildContext context,
    List<Song> songs, {
    int index = 0,
    bool shuffle = false,
  }) {
    if (songs.isEmpty) return;
    final queue = shuffle ? (List<Song>.from(songs)..shuffle()) : List<Song>.from(songs);
    final startIdx = shuffle ? 0 : index.clamp(0, queue.length - 1);
    Navigator.push(
      context,
      powerampPlayerRoute(
        PlayerPage(
          sid: queue[startIdx].sid,
          name: queue[startIdx].name,
          pictureBytes: queue[startIdx].pictureBytes,
          queue: queue,
          queueIndex: startIdx,
        ),
      ),
    );
  }

  Future<void> _showAddTracksSheet(
    BuildContext context,
    LocalPlaylist pl,
  ) async {
    final catalog = _availableOfflineCatalog();
    final existing = pl.songs.map((s) => s.localPath ?? s.sid).toSet();
    final available =
        catalog.where((s) => !existing.contains(s.localPath ?? s.sid)).toList();

    if (available.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No additional offline tracks available to add'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0A0A0E),
      barrierColor: Colors.black.withValues(alpha: 0.85),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.72,
          child: _AddTracksSheet(
            playlistId: pl.id,
            available: available,
            onDone: () => Navigator.pop(ctx),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<LocalPlaylist>>(
      valueListenable: LocalPlaylistService.playlists,
      builder: (context, _, _) {
        final pl = LocalPlaylistService.byId(playlistId);
        if (pl == null) {
          return Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(title: const Text('Playlist')),
            body: const Center(
              child: Text(
                'Playlist removed',
                style: TextStyle(color: Colors.white54),
              ),
            ),
          );
        }
        final songs = pl.songs;
        final coverSong = songs.isNotEmpty
            ? songs.firstWhere(
                (t) =>
                    t.pictureBytes != null ||
                    (t.localUri != null &&
                        LocalMusicService.getCachedArt(t.localUri!) != null),
                orElse: () => songs.first,
              )
            : null;

        return QueuedArtScaffold(
          fallbackSong: songs.isNotEmpty ? songs.first : null,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            title: Text(pl.name),
            actions: [
              IconButton(
                tooltip: 'Add Tracks',
                icon: const Icon(Icons.playlist_add_rounded),
                onPressed: () => _showAddTracksSheet(context, pl),
              ),
              PopupMenuButton<String>(
                color: const Color(0xFF14141A),
                onSelected: (v) async {
                  if (v == 'export') {
                    await showExportM3uSheet(context, pl);
                  } else if (v == 'rename') {
                    await showRenameLocalPlaylistDialog(context, pl);
                  } else if (v == 'delete') {
                    if (await _confirmDeletePlaylist(context, pl)) {
                      await LocalPlaylistService.deletePlaylist(pl.id);
                      if (context.mounted) Navigator.pop(context);
                    }
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'export', child: Text('Export M3U')),
                  PopupMenuItem(value: 'rename', child: Text('Rename')),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(
                      'Delete',
                      style: TextStyle(color: Colors.redAccent),
                    ),
                  ),
                ],
              ),
            ],
          ),
          bottomNavigationBar: ValueListenableBuilder<Song?>(
            valueListenable: audio.current,
            builder: (_, s, _) =>
                s == null ? const SizedBox.shrink() : MiniPlayer(song: s),
          ),
          body: CustomScrollView(
            physics: const BouncingScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    children: [
                      Row(
                        children: [
                          CoverArt(
                            bytes: coverSong?.pictureBytes,
                            localUri: coverSong?.localUri,
                            size: 100,
                            radius: 16,
                            fallbackIcon: Icons.queue_music_rounded,
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  pl.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 19,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Local Playlist • ${_trackCountLabel(songs.length)}',
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 12.5,
                                  ),
                                ),
                                if (songs.length > 1) ...[
                                  const SizedBox(height: 4),
                                  const Text(
                                    'Drag the handle to reorder tracks',
                                    style: TextStyle(
                                      color: Colors.white38,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: Colors.black,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              onPressed: songs.isEmpty
                                  ? null
                                  : () => _play(context, songs),
                              icon: const Icon(Icons.play_arrow_rounded),
                              label: const Text(
                                'Play All',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                                side: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.16),
                                ),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              onPressed: songs.isEmpty
                                  ? null
                                  : () => _play(context, songs, shuffle: true),
                              icon: const Icon(Icons.shuffle_rounded),
                              label: const Text(
                                'Shuffle',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (songs.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: TextButton.icon(
                      onPressed: () => _showAddTracksSheet(context, pl),
                      icon: const Icon(Icons.add_rounded, color: Colors.white),
                      label: const Text(
                        'Add Tracks',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
                  sliver: SliverReorderableList(
                    itemCount: songs.length,
                    onReorderItem: (oldIndex, newIndex) =>
                        LocalPlaylistService.reorderSongs(
                      pl.id,
                      oldIndex,
                      newIndex,
                      adjustNewIndex: false,
                    ),
                    proxyDecorator: (child, _, _) => Material(
                      color: const Color(0xFF1A1A22),
                      borderRadius: BorderRadius.circular(14),
                      elevation: 8,
                      child: child,
                    ),
                    itemBuilder: (context, i) {
                      final song = songs[i];
                      return ReorderableDelayedDragStartListener(
                        key: ValueKey('${pl.id}_${song.sid}'),
                        index: i,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 4),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.03),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: ListTile(
                            contentPadding:
                                const EdgeInsets.fromLTRB(10, 2, 2, 2),
                            leading: CoverArt(song: song, size: 44, radius: 9),
                            title: Text(
                              song.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                            subtitle: Text(
                              song.artist ?? 'Local Audio',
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
                                IconButton(
                                  tooltip: 'Remove from playlist',
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    color: Color(0xFF9EA4B2),
                                    size: 19,
                                  ),
                                  onPressed: () =>
                                      LocalPlaylistService.removeSongAt(pl.id, i),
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
                            onTap: () => _play(context, songs, index: i),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _AddTracksSheet extends StatefulWidget {
  const _AddTracksSheet({
    required this.playlistId,
    required this.available,
    required this.onDone,
  });

  final String playlistId;
  final List<Song> available;
  final VoidCallback onDone;

  @override
  State<_AddTracksSheet> createState() => _AddTracksSheetState();
}

class _AddTracksSheetState extends State<_AddTracksSheet> {
  final _picked = <String>{};
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.available
        : widget.available
            .where(
              (s) =>
                  s.name.toLowerCase().contains(q) ||
                  (s.artist ?? '').toLowerCase().contains(q),
            )
            .toList();

    return Column(
      children: [
        const SizedBox(height: 12),
        Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: Colors.white24,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 16, 8),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'Add Tracks',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton(
                onPressed: _picked.isEmpty
                    ? null
                    : () async {
                        final songs = widget.available
                            .where((s) => _picked.contains(s.localPath ?? s.sid))
                            .toList();
                        await LocalPlaylistService.addSongs(
                          widget.playlistId,
                          songs,
                        );
                        widget.onDone();
                      },
                child: Text(
                  _picked.isEmpty ? 'Add' : 'Add (${_picked.length})',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            style: const TextStyle(color: Colors.white, fontSize: 14),
            decoration: const InputDecoration(
              hintText: 'Filter tracks...',
              prefixIcon: Icon(Icons.search_rounded, color: Colors.white54),
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: ListView.builder(
            itemCount: filtered.length,
            itemBuilder: (_, i) {
              final s = filtered[i];
              final key = s.localPath ?? s.sid;
              final checked = _picked.contains(key);
              return CheckboxListTile(
                value: checked,
                activeColor: Colors.white,
                checkColor: Colors.black,
                title: Text(
                  s.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  s.artist ?? 'Local Audio',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
                onChanged: (v) => setState(() {
                  if (v == true) {
                    _picked.add(key);
                  } else {
                    _picked.remove(key);
                  }
                }),
              );
            },
          ),
        ),
      ],
    );
  }
}
