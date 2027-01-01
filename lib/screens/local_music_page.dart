import 'dart:io';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import '../api.dart';
import '../equalizer_sheet.dart';
import '../main.dart';
import '../services/local_music_service.dart';
import '../widgets/cover_art.dart';
import '../widgets/queued_art_backdrop.dart';
import '../widgets/song_tile.dart';
import 'player_page.dart';
import 'settings_page.dart';

const _kAccent = Color(0xFFFFC15E);
const _kMutedText = Color(0xFFD0D5E0);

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
                        activeColor: _kAccent,
                        checkColor: Colors.black,
                        title: Text(
                          f,
                          style: const TextStyle(color: Colors.white),
                        ),
                        subtitle: Text(
                          '$count ${count == 1 ? 'track' : 'tracks'}',
                          style: const TextStyle(
                            color: _kMutedText,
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
                        backgroundColor: _kAccent,
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed: () async {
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

  void _playAll(List<Song> songs, {bool shuffle = false}) {
    if (songs.isEmpty) return;
    final queue = shuffle
        ? (List<Song>.from(songs)..shuffle())
        : List<Song>.from(songs);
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
    if (shuffle) {
      audio.setShuffleMode(AudioServiceShuffleMode.none);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: ValueListenableBuilder<List<Song>>(
        valueListenable: LocalMusicService.deviceSongs,
        builder: (_, deviceAll, _) => ValueListenableBuilder<Set<String>>(
          valueListenable: LocalMusicService.selectedFolders,
          builder: (_, selFolders, _) => ValueListenableBuilder<List<Song>>(
            valueListenable: LocalMusicService.downloadedSongs,
            builder: (_, dlAll, _) => ValueListenableBuilder<String>(
              valueListenable: LocalMusicService.selectedFormat,
              builder: (_, activeFmt, _) {
                final pool = _subTab == 1
                    ? dlAll
                    : LocalMusicService.folderFilteredDeviceSongs;
                final formats = LocalMusicService.availableFormatsFor(pool);
                final effectiveFmt =
                    formats.contains(activeFmt) ? activeFmt : 'ALL';
                final visibleSongs = _filtered(
                  pool
                      .where(
                        (s) => LocalMusicService.matchesFormat(s, effectiveFmt),
                      )
                      .toList(),
                );
                final showFolderBadge = _subTab != 1 && selFolders.isNotEmpty;

                return RefreshIndicator(
                  onRefresh: () => _rescan(askPermission: false),
                  color: _kAccent,
                  backgroundColor: const Color(0xFF101014),
                  child: CustomScrollView(
                    scrollCacheExtent: const ScrollCacheExtent.pixels(560),
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                    slivers: [
                      // Collapsing compact header: single "Local" title + actions + search
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Expanded(
                                    child: Text(
                                      'Local',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 26,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.4,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Select Music Folders',
                                    onPressed: _openFolderPicker,
                                    icon: Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        const Icon(
                                          Icons.folder_copy_outlined,
                                          color: Colors.white,
                                          size: 21,
                                        ),
                                        if (showFolderBadge)
                                          Positioned(
                                            right: -6,
                                            top: -5,
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 4,
                                                vertical: 1,
                                              ),
                                              decoration: BoxDecoration(
                                                color: _kAccent,
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                              ),
                                              child: Text(
                                                '${selFolders.length}',
                                                style: const TextStyle(
                                                  color: Colors.black,
                                                  fontSize: 9.5,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Scan Device Storage',
                                    onPressed:
                                        _scanning ? null : () => _rescan(),
                                    icon: _scanning
                                        ? const SizedBox.square(
                                            dimension: 18,
                                            child: CircularProgressIndicator(
                                              color: _kAccent,
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.refresh_rounded,
                                            color: Colors.white,
                                            size: 22,
                                          ),
                                  ),
                                  IconButton(
                                    tooltip: 'Equalizer / DSP',
                                    icon: const Icon(
                                      Icons.graphic_eq_rounded,
                                      color: Colors.white70,
                                      size: 21,
                                    ),
                                    onPressed: () => showModalBottomSheet<void>(
                                      context: context,
                                      isScrollControlled: true,
                                      backgroundColor: Colors.transparent,
                                      builder: (_) => const EqualizerSheet(),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Settings',
                                    icon: const Icon(
                                      Icons.settings_outlined,
                                      color: Colors.white70,
                                      size: 21,
                                    ),
                                    onPressed: () => Navigator.push(
                                      context,
                                      MaterialPageRoute<void>(
                                        builder: (_) => const SettingsPage(),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: SizedBox(
                                  height: 42,
                                  child: TextField(
                                    controller: _filterCtrl,
                                    autofocus: false,
                                    onChanged: (v) =>
                                        setState(() => _query = v),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13.5,
                                    ),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                        vertical: 10,
                                      ),
                                      hintText: 'Filter songs, artists, folders',
                                      hintStyle: const TextStyle(
                                        color: _kMutedText,
                                        fontSize: 13.5,
                                      ),
                                      prefixIcon: const Icon(
                                        Icons.search_rounded,
                                        color: Colors.white70,
                                        size: 20,
                                      ),
                                      suffixIcon: _query.isNotEmpty
                                          ? IconButton(
                                              icon: const Icon(
                                                Icons.close_rounded,
                                                color: Colors.white70,
                                                size: 18,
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
                              ),
                            ],
                          ),
                        ),
                      ),
                      // Transparent pinned tab bar so blurred album art flows cleanly behind it.
                      SliverPersistentHeader(
                        pinned: true,
                        delegate: _PinnedLocalTabsDelegate(
                          height: 44,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            alignment: Alignment.centerLeft,
                            color: Colors.transparent,
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              physics: const BouncingScrollPhysics(),
                              child: Row(
                                children: [
                                  for (final (idx, label) in const [
                                    (0, 'On Device'),
                                    (1, 'Downloads'),
                                    (2, 'Folders'),
                                  ])
                                    Padding(
                                      padding: const EdgeInsets.only(right: 8),
                                      child: ChoiceChip(
                                        showCheckmark: false,
                                        visualDensity: VisualDensity.compact,
                                        label: Text(label),
                                        selected: _subTab == idx,
                                        selectedColor: _kAccent,
                                        backgroundColor: Colors.black
                                            .withValues(alpha: 0.34),
                                        labelStyle: TextStyle(
                                          color: _subTab == idx
                                              ? Colors.black
                                              : Colors.white,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 12.5,
                                        ),
                                        side: BorderSide(
                                          color: _subTab == idx
                                              ? _kAccent
                                              : Colors.white
                                                  .withValues(alpha: 0.14),
                                        ),
                                        onSelected: (_) =>
                                            setState(() => _subTab = idx),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      ..._buildTabSlivers(
                        deviceAll: deviceAll,
                        dlAll: dlAll,
                        pool: pool,
                        formats: formats,
                        songs: visibleSongs,
                        activeFmt: effectiveFmt,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPlayShuffleBar(
    List<Song> songs, {
    required List<Song> pool,
    required List<String> formats,
    required String activeFmt,
  }) {
    final dropdownFormats = formats.isEmpty ? const ['ALL'] : formats;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
      child: Row(
        children: [
          PressBounce(
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: _kAccent,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
                minimumSize: const Size(0, 38),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
              onPressed: () => _playAll(songs),
              icon: const Icon(Icons.play_arrow_rounded, size: 19),
              label: const Text(
                'Play all',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              ),
            ),
          ),
          const SizedBox(width: 8),
          PressBounce(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                minimumSize: const Size(0, 38),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
              onPressed: () => _playAll(songs, shuffle: true),
              icon: const Icon(Icons.shuffle_rounded, size: 17),
              label: const Text(
                'Shuffle',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              ),
            ),
          ),
          const Spacer(),
          PopupMenuButton<String>(
            tooltip: 'Filter by audio format',
            color: const Color(0xFF14141C),
            initialValue: activeFmt,
            onSelected: LocalMusicService.setSelectedFormat,
            itemBuilder: (_) => [
              for (final fmt in dropdownFormats)
                PopupMenuItem<String>(
                  value: fmt,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        fmt == 'ALL' ? 'All formats' : fmt,
                        style: TextStyle(
                          color: fmt == activeFmt ? _kAccent : Colors.white,
                          fontWeight: fmt == activeFmt
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '(${fmt == 'ALL' ? pool.length : pool.where((s) => LocalMusicService.matchesFormat(s, fmt)).length})',
                        style: const TextStyle(color: _kMutedText, fontSize: 12),
                      ),
                    ],
                  ),
                ),
            ],
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.34),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: activeFmt == 'ALL'
                      ? Colors.white.withValues(alpha: 0.18)
                      : _kAccent.withValues(alpha: 0.55),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$activeFmt (${songs.length})',
                    style: TextStyle(
                      color: activeFmt == 'ALL' ? Colors.white : _kAccent,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.arrow_drop_down_rounded,
                    size: 18,
                    color: activeFmt == 'ALL' ? Colors.white : _kAccent,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildTabSlivers({
    required List<Song> deviceAll,
    required List<Song> dlAll,
    required List<Song> pool,
    required List<String> formats,
    required List<Song> songs,
    required String activeFmt,
  }) {
    if (_subTab == 1) {
      if (songs.isEmpty) {
        return [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.offline_pin_outlined,
                    size: 48,
                    color: Colors.white54,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    dlAll.isEmpty
                        ? 'No offline downloads yet'
                        : 'No $activeFmt downloads matching filter',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Tap Download inside the player or track menu to save tracks offline.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: _kMutedText, fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
        ];
      }
      return [
        SliverToBoxAdapter(
          child: _buildPlayShuffleBar(
            songs,
            pool: pool,
            formats: formats,
            activeFmt: activeFmt,
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 100),
          sliver: SliverList.builder(
            addAutomaticKeepAlives: false,
            itemCount: songs.length,
            itemBuilder: (_, i) => SlideFadeIn(
              index: i,
              child: SongTile(
                song: songs[i],
                queue: songs,
                index: i,
                showFormatBadge: true,
              ),
            ),
          ),
        ),
      ];
    }

    if (!Platform.isAndroid) {
      return const [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Text(
              'On-device MediaStore scanning runs on Android.',
              style: TextStyle(color: _kMutedText),
            ),
          ),
        ),
      ];
    }

    if (!_hasPerm) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.folder_open_rounded,
                  size: 52,
                  color: Colors.white54,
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
                  style: TextStyle(color: _kMutedText, fontSize: 13),
                ),
                const SizedBox(height: 18),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kAccent,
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
        ),
      ];
    }

    if (_subTab == 2) {
      final grouped = <String, List<Song>>{};
      for (final s in _filtered(deviceAll)) {
        if (!LocalMusicService.matchesFormat(s, activeFmt)) continue;
        final folder = s.folder ?? 'Device Storage';
        grouped.putIfAbsent(folder, () => []).add(s);
      }
      final keys = grouped.keys.toList()..sort();
      if (keys.isEmpty) {
        return [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text(
                activeFmt == 'ALL'
                    ? 'No music folders found'
                    : 'No $activeFmt tracks in folders',
                style: const TextStyle(color: _kMutedText),
              ),
            ),
          ),
        ];
      }
      return [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 100),
          sliver: SliverList.builder(
            itemCount: keys.length,
            itemBuilder: (context, i) {
              final folder = keys[i];
              final tracks = grouped[folder]!;
              final coverSong = tracks.firstWhere(
                (t) =>
                    t.pictureBytes != null ||
                    (t.localUri != null &&
                        LocalMusicService.getCachedArt(t.localUri!) != null),
                orElse: () => tracks.first,
              );
              final fmtSet = tracks
                  .map(LocalMusicService.normalizedFormat)
                  .toSet();
              final fmtSummary = fmtSet.length == 1
                  ? fmtSet.first
                  : '${fmtSet.length} formats';
              final totalSec = tracks.fold<int>(
                0,
                (sum, t) => sum + (t.duration ?? 0),
              );
              final durLabel = totalSec > 0
                  ? (totalSec >= 3600
                      ? '${totalSec ~/ 3600}h ${(totalSec % 3600) ~/ 60}m'
                      : '${totalSec ~/ 60}m')
                  : null;
              return SlideFadeIn(
                index: i,
                child: PressBounce(
                  pressedScale: 0.97,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      splashColor: _kAccent.withValues(alpha: 0.14),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => _FolderTracksPage(
                            folderName: folder,
                            tracks: tracks,
                          ),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.35),
                                    blurRadius: 10,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: CoverArt(
                                bytes: coverSong.pictureBytes,
                                localUri: coverSong.localUri,
                                size: 68,
                                radius: 14,
                                fallbackIcon: Icons.folder_rounded,
                              ),
                            ),
                            const SizedBox(width: 15),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    folder,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 16.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    [
                                      '${tracks.length} ${tracks.length == 1 ? 'track' : 'tracks'}',
                                      fmtSummary,
                                      ?durLabel,
                                    ].join(' • '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: _kMutedText,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(
                              Icons.chevron_right_rounded,
                              color: Colors.white70,
                              size: 26,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ];
    }

    if (_scanning && deviceAll.isEmpty) {
      return const [
        SliverFillRemaining(
          child: Center(child: CircularProgressIndicator(color: _kAccent)),
        ),
      ];
    }

    if (songs.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.music_off_rounded,
                size: 46,
                color: Colors.white54,
              ),
              const SizedBox(height: 10),
              Text(
                deviceAll.isEmpty
                    ? 'No audio files found on device'
                    : (activeFmt != 'ALL'
                        ? 'No $activeFmt tracks in selected folders'
                        : 'No tracks match your filter'),
                style: const TextStyle(color: _kMutedText),
              ),
              if (deviceAll.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    if (activeFmt != 'ALL')
                      OutlinedButton(
                        onPressed: () =>
                            LocalMusicService.setSelectedFormat('ALL'),
                        child: const Text('Show All Formats'),
                      ),
                    OutlinedButton(
                      onPressed: _openFolderPicker,
                      child: const Text('Change Folders'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ];
    }

    return [
      SliverToBoxAdapter(
        child: _buildPlayShuffleBar(
          songs,
          pool: pool,
          formats: formats,
          activeFmt: activeFmt,
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(8, 2, 8, 100),
        sliver: SliverList.builder(
          addAutomaticKeepAlives: false,
          itemCount: songs.length,
          itemBuilder: (context, i) => SlideFadeIn(
            index: i,
            child: SongTile(
              song: songs[i],
              queue: songs,
              index: i,
              showFormatBadge: true,
            ),
          ),
        ),
      ),
    ];
  }
}

class _PinnedLocalTabsDelegate extends SliverPersistentHeaderDelegate {
  _PinnedLocalTabsDelegate({required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) =>
      child;

  @override
  bool shouldRebuild(covariant _PinnedLocalTabsDelegate oldDelegate) =>
      oldDelegate.height != height || oldDelegate.child != child;
}

class _FolderTracksPage extends StatelessWidget {
  final String folderName;
  final List<Song> tracks;
  const _FolderTracksPage({
    required this.folderName,
    required this.tracks,
  });

  @override
  Widget build(BuildContext context) {
    return QueuedArtScaffold(
      fallbackSong: tracks.isNotEmpty ? tracks.first : null,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(folderName),
      ),
      body: ListView.builder(
        scrollCacheExtent: const ScrollCacheExtent.pixels(560),
        addAutomaticKeepAlives: false,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 100),
        itemCount: tracks.length,
        itemBuilder: (context, i) => SlideFadeIn(
          index: i,
          child: SongTile(
            song: tracks[i],
            queue: tracks,
            index: i,
            showFormatBadge: true,
          ),
        ),
      ),
    );
  }
}
