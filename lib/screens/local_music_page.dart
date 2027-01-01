import 'dart:io';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import '../api.dart';
import '../main.dart';
import '../services/local_music_service.dart';
import '../widgets/song_tile.dart';
import 'player_page.dart';

class LocalMusicPage extends StatefulWidget {
  const LocalMusicPage({super.key});

  @override
  State<LocalMusicPage> createState() => _LocalMusicPageState();
}

class _LocalMusicPageState extends State<LocalMusicPage> {
  final _filterCtrl = TextEditingController();
  bool _scanning = false;
  bool _hasPerm = false;
  String _query = '';
  int _subTab = 0; // 0: On Device, 1: Downloads, 2: Folders

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final perm = await LocalMusicService.hasPermission();
    if (!mounted) return;
    setState(() => _hasPerm = perm);
    if (perm && LocalMusicService.deviceSongs.value.isEmpty) {
      await _rescan(askPermission: false);
    }
  }

  Future<void> _rescan({bool askPermission = true}) async {
    setState(() => _scanning = true);
    await LocalMusicService.scanDeviceSongs(askPermission: askPermission);
    final perm = await LocalMusicService.hasPermission();
    if (!mounted) return;
    setState(() {
      _hasPerm = perm;
      _scanning = false;
    });
  }

  Future<void> _openFolderPicker() async {
    final folders = LocalMusicService.availableFolders;
    if (folders.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Scan device music first to see folders'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final temp = Set<String>.from(
      LocalMusicService.selectedFolders.value.isEmpty
          ? folders
          : LocalMusicService.selectedFolders.value,
    );

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0A0A0E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.62,
            child: Column(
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
                  padding: const EdgeInsets.fromLTRB(20, 14, 14, 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Choose Music Folders',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => setModalState(() {
                          if (temp.length == folders.length) {
                            temp.clear();
                          } else {
                            temp.addAll(folders);
                          }
                        }),
                        child: Text(
                          temp.length == folders.length
                              ? 'Clear All'
                              : 'Select All',
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(color: Colors.white10, height: 1),
                Expanded(
                  child: ListView.builder(
                    itemCount: folders.length,
                    itemBuilder: (_, i) {
                      final f = folders[i];
                      final count = LocalMusicService.deviceSongs.value
                          .where((s) => s.folder == f)
                          .length;
                      return CheckboxListTile(
                        value: temp.contains(f),
                        activeColor: Colors.white,
                        checkColor: Colors.black,
                        title: Text(
                          f,
                          style: const TextStyle(color: Colors.white),
                        ),
                        subtitle: Text(
                          '$count ${count == 1 ? 'track' : 'tracks'}',
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 12,
                          ),
                        ),
                        onChanged: (v) => setModalState(() {
                          if (v == true) {
                            temp.add(f);
                          } else {
                            temp.remove(f);
                          }
                        }),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: SizedBox(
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
                      onPressed: () async {
                        // Empty or all selected -> treat all as active if user checked all
                        final save = temp.length == folders.length
                            ? <String>{}
                            : temp;
                        await LocalMusicService.setSelectedFolders(save);
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) setState(() {});
                      },
                      child: const Text(
                        'Apply Folder Filter',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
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

  List<Song> _filtered(List<Song> list) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return list;
    return list
        .where(
          (s) =>
              s.name.toLowerCase().contains(q) ||
              (s.artist ?? '').toLowerCase().contains(q) ||
              (s.album ?? '').toLowerCase().contains(q) ||
              (s.folder ?? '').toLowerCase().contains(q),
        )
        .toList();
  }

  void _shuffleAndPlay(List<Song> songs) {
    if (songs.isEmpty) return;
    final shuffled = List<Song>.from(songs)..shuffle();
    Navigator.push(
      context,
      powerampPlayerRoute(
        PlayerPage(
          sid: shuffled.first.sid,
          name: shuffled.first.name,
          pictureBytes: shuffled.first.pictureBytes,
          queue: shuffled,
          queueIndex: 0,
        ),
      ),
    );
    audio.setShuffleMode(AudioServiceShuffleMode.none);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'OFFLINE & DEVICE',
                        style: TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                          letterSpacing: 2.2,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Local Music Player',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Select Music Folders',
                  onPressed: _openFolderPicker,
                  icon: const Icon(
                    Icons.folder_copy_outlined,
                    color: Colors.white,
                  ),
                ),
                IconButton(
                  tooltip: 'Scan Device Storage',
                  onPressed: _scanning ? null : () => _rescan(),
                  icon: _scanning
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        )
                      : const Icon(Icons.refresh_rounded, color: Colors.white),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _filterCtrl,
              autofocus: false,
              onChanged: (v) => setState(() => _query = v),
              style: const TextStyle(color: Colors.white, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Filter local songs, folders, artists...',
                prefixIcon:
                    const Icon(Icons.search_rounded, color: Colors.white54),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(
                          Icons.close_rounded,
                          color: Colors.white54,
                        ),
                        onPressed: () {
                          _filterCtrl.clear();
                          setState(() => _query = '');
                        },
                      )
                    : null,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    child: Row(
                      children: [
                        for (final (idx, label) in [
                          (0, 'On Device'),
                          (1, 'Downloads'),
                          (2, 'Folders'),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(label),
                              selected: _subTab == idx,
                              selectedColor: Colors.white,
                              backgroundColor: const Color(0xFF101014),
                              labelStyle: TextStyle(
                                color: _subTab == idx
                                    ? Colors.black
                                    : Colors.white70,
                                fontWeight: FontWeight.w600,
                                fontSize: 12.5,
                              ),
                              side: BorderSide(
                                color: Colors.white.withValues(alpha: 0.08),
                              ),
                              onSelected: (_) => setState(() => _subTab = idx),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                ValueListenableBuilder<List<Song>>(
                  valueListenable: LocalMusicService.deviceSongs,
                  builder: (_, _, _) => ValueListenableBuilder<List<Song>>(
                    valueListenable: LocalMusicService.downloadedSongs,
                    builder: (_, dl, _) => ValueListenableBuilder<String>(
                      valueListenable: LocalMusicService.selectedFormat,
                      builder: (_, fmt, _) {
                        final baseList = _subTab == 1
                            ? dl
                            : LocalMusicService.filteredDeviceSongs;
                        final activeList = _subTab == 1
                            ? baseList
                                .where((s) => LocalMusicService.matchesFormat(s, fmt))
                                .toList()
                            : baseList;
                        return IconButton(
                          tooltip: 'Shuffle All',
                          onPressed: activeList.isEmpty
                              ? null
                              : () => _shuffleAndPlay(activeList),
                          icon: const Icon(
                            Icons.shuffle_rounded,
                            color: Colors.white,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Codec / Format Filter Chips (ALL, FLAC, WAV, PCM, MP3, ...)
          ValueListenableBuilder<List<Song>>(
            valueListenable: LocalMusicService.deviceSongs,
            builder: (_, _, _) => ValueListenableBuilder<Set<String>>(
              valueListenable: LocalMusicService.selectedFolders,
              builder: (_, sel, _) => ValueListenableBuilder<List<Song>>(
                valueListenable: LocalMusicService.downloadedSongs,
                builder: (_, dl, _) => ValueListenableBuilder<String>(
                  valueListenable: LocalMusicService.selectedFormat,
                  builder: (_, activeFmt, _) {
                    final pool = _subTab == 1
                        ? dl
                        : LocalMusicService.folderFilteredDeviceSongs;
                    final formats = LocalMusicService.availableFormatsFor(pool);
                    final showFolderBadge = _subTab != 1 && sel.isNotEmpty;
                    if (formats.length <= 1 && !showFolderBadge) {
                      return const SizedBox.shrink();
                    }
                    return SizedBox(
                      height: 36,
                      child: Row(
                        children: [
                          if (formats.length > 1)
                            Expanded(
                              child: ListView(
                                scrollDirection: Axis.horizontal,
                                physics: const BouncingScrollPhysics(),
                                padding: EdgeInsets.only(
                                  left: 16,
                                  right: showFolderBadge ? 8 : 16,
                                ),
                                children: [
                                  for (final fmt in formats)
                                    (() {
                                      final count = fmt == 'ALL'
                                          ? pool.length
                                          : pool
                                              .where((s) => LocalMusicService.matchesFormat(s, fmt))
                                              .length;
                                      final selected = activeFmt == fmt;
                                      return Padding(
                                        padding: const EdgeInsets.only(right: 8),
                                        child: ChoiceChip(
                                          label: Text('$fmt ($count)'),
                                          selected: selected,
                                          selectedColor: Colors.amberAccent,
                                          backgroundColor: const Color(0xFF0E0E13),
                                          labelStyle: TextStyle(
                                            color: selected
                                                ? Colors.black
                                                : Colors.white70,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 11.5,
                                          ),
                                          side: BorderSide(
                                            color: selected
                                                ? Colors.amberAccent
                                                : Colors.white.withValues(alpha: 0.08),
                                          ),
                                          onSelected: (_) {
                                            LocalMusicService.setSelectedFormat(fmt);
                                          },
                                        ),
                                      );
                                    })(),
                                ],
                              ),
                            )
                          else
                            const Spacer(),
                          if (showFolderBadge)
                            Padding(
                              padding: const EdgeInsets.only(right: 16),
                              child: GestureDetector(
                                onTap: _openFolderPicker,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.09),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: Colors.white.withValues(alpha: 0.12),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.folder_outlined,
                                        size: 13,
                                        color: Colors.white70,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        '${sel.length} ${sel.length == 1 ? 'folder' : 'folders'}',
                                        style: const TextStyle(
                                          color: Colors.white70,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _subTab == 1
                ? _buildDownloadsTab()
                : _subTab == 2
                    ? _buildFoldersTab()
                    : _buildDeviceTab(),
          ),
        ],
      ),
    );
  }

  Widget _buildDeviceTab() {
    if (!Platform.isAndroid) {
      return const Center(
        child: Text(
          'On-device MediaStore scanning runs on Android.',
          style: TextStyle(color: Colors.white54),
        ),
      );
    }
    if (!_hasPerm) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.folder_open_rounded,
                size: 56,
                color: Colors.white24,
              ),
              const SizedBox(height: 14),
              const Text(
                'Play music stored on your phone',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Grant audio storage access to scan downloaded MP3, FLAC, WAV, and M4A tracks.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54, fontSize: 13),
              ),
              const SizedBox(height: 18),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 14,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
                onPressed: () => _rescan(askPermission: true),
                icon: const Icon(Icons.library_music_rounded),
                label: const Text(
                  'Scan Phone Music',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ValueListenableBuilder<List<Song>>(
      valueListenable: LocalMusicService.deviceSongs,
      builder: (context, all, _) => ValueListenableBuilder<Set<String>>(
        valueListenable: LocalMusicService.selectedFolders,
        builder: (context, _, _) => ValueListenableBuilder<String>(
          valueListenable: LocalMusicService.selectedFormat,
          builder: (context, fmt, _) {
            final visible = LocalMusicService.filteredDeviceSongs;
            final songs = _filtered(visible);
            if (_scanning && all.isEmpty) {
              return const Center(
                child: CircularProgressIndicator(color: Colors.white),
              );
            }
            if (songs.isEmpty) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.music_off_rounded,
                      size: 48,
                      color: Colors.white24,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      all.isEmpty
                          ? 'No audio files found on device'
                          : (fmt != 'ALL'
                              ? 'No $fmt tracks in selected folders'
                              : 'No tracks in selected folders'),
                      style: const TextStyle(color: Colors.white54),
                    ),
                    if (all.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        children: [
                          if (fmt != 'ALL')
                            OutlinedButton(
                              onPressed: () =>
                                  LocalMusicService.setSelectedFormat('ALL'),
                              child: const Text('Show All Formats'),
                            ),
                          OutlinedButton(
                            onPressed: _openFolderPicker,
                            child: const Text('Change Selected Folders'),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              );
            }
            return RefreshIndicator(
              onRefresh: () => _rescan(askPermission: false),
              color: Colors.white,
              backgroundColor: const Color(0xFF101014),
              child: ListView.builder(
                scrollCacheExtent: const ScrollCacheExtent.pixels(560),
                addAutomaticKeepAlives: false,
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
                itemCount: songs.length,
                itemBuilder: (context, i) =>
                    SongTile(song: songs[i], queue: songs, index: i),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildDownloadsTab() {
    return ValueListenableBuilder<List<Song>>(
      valueListenable: LocalMusicService.downloadedSongs,
      builder: (context, all, _) => ValueListenableBuilder<String>(
        valueListenable: LocalMusicService.selectedFormat,
        builder: (context, fmt, _) {
          final songs = _filtered(
            all
                .where((s) => LocalMusicService.matchesFormat(s, fmt))
                .toList(),
          );
          if (songs.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.offline_pin_outlined,
                      size: 50,
                      color: Colors.white24,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      all.isEmpty
                          ? 'No offline downloads yet'
                          : 'No $fmt downloads matching filter',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Tap Download inside the player or track menu to pick a quality preset and save tracks offline.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white54, fontSize: 13),
                    ),
                  ],
                ),
              ),
            );
          }
          return ListView.builder(
            scrollCacheExtent: const ScrollCacheExtent.pixels(560),
            addAutomaticKeepAlives: false,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
            itemCount: songs.length,
            itemBuilder: (context, i) =>
                SongTile(song: songs[i], queue: songs, index: i),
          );
        },
      ),
    );
  }

  Widget _buildFoldersTab() {
    return ValueListenableBuilder<List<Song>>(
      valueListenable: LocalMusicService.deviceSongs,
      builder: (context, all, _) => ValueListenableBuilder<String>(
        valueListenable: LocalMusicService.selectedFormat,
        builder: (context, fmt, _) {
          if (!_hasPerm) return _buildDeviceTab();
          final grouped = <String, List<Song>>{};
          for (final s in _filtered(all)) {
            if (!LocalMusicService.matchesFormat(s, fmt)) continue;
            final folder = s.folder ?? 'Device Storage';
            grouped.putIfAbsent(folder, () => []).add(s);
          }
          final keys = grouped.keys.toList()..sort();
          if (keys.isEmpty) {
            return Center(
              child: Text(
                fmt == 'ALL'
                    ? 'No music folders found'
                    : 'No $fmt tracks in folders',
                style: const TextStyle(color: Colors.white54),
              ),
            );
          }
          return ListView.builder(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
            itemCount: keys.length,
            itemBuilder: (context, i) {
              final folder = keys[i];
              final tracks = grouped[folder]!;
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF0C0C0F),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.06),
                  ),
                ),
                child: ListTile(
                  leading: Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.folder_rounded, color: Colors.white70),
                  ),
                  title: Text(
                    folder,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    '${tracks.length} ${tracks.length == 1 ? 'track' : 'tracks'}',
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  trailing: const Icon(
                    Icons.chevron_right_rounded,
                    color: Colors.white38,
                  ),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => _FolderTracksPage(
                        folderName: folder,
                        tracks: tracks,
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _FolderTracksPage extends StatelessWidget {
  final String folderName;
  final List<Song> tracks;
  const _FolderTracksPage({required this.folderName, required this.tracks});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(title: Text(folderName)),
      body: ListView.builder(
        scrollCacheExtent: const ScrollCacheExtent.pixels(560),
        addAutomaticKeepAlives: false,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        itemCount: tracks.length,
        itemBuilder: (context, i) =>
            SongTile(song: tracks[i], queue: tracks, index: i),
      ),
    );
  }
}
