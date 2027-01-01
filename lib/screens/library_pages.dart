import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:shared_preferences/shared_preferences.dart';
import '../api.dart';
import '../equalizer_sheet.dart';
import '../main.dart';
import '../services/local_music_service.dart';
import '../widgets/cover_art.dart';
import '../widgets/mini_player.dart';
import '../widgets/queued_art_backdrop.dart';
import '../widgets/song_tile.dart';
import 'local_playlists_page.dart';
import 'player_page.dart';
import 'settings_page.dart';

const _kAccent = Color(0xFFFFC15E);
const _kMutedText = Color(0xFFBEC3CE);

class LibraryHubPage extends StatefulWidget {
  final bool initialLocalMode;
  const LibraryHubPage({super.key, this.initialLocalMode = false});

  @override
  State<LibraryHubPage> createState() => _LibraryHubPageState();
}

class _LibraryHubPageState extends State<LibraryHubPage> {
  late bool _localMode = widget.initialLocalMode;
  int _tab = 0; // 0: Albums, 1: Artists, 2: Playlists/Folders, 3: Favorites/All Songs
  bool _loadingAlbums = true;
  bool _loadingArtists = true;
  bool _loadingPlaylists = true;
  bool _scanningLocal = false;
  List<AlbumInfo> _albums = [];
  List<ArtistInfo> _artists = [];
  List<Playlist> _playlists = [];

  @override
  void initState() {
    super.initState();
    _loadAll();
    if (_localMode) {
      _ensureLocalScanned(askPerm: false);
    }
  }

  Future<void> _ensureLocalScanned({bool askPerm = false}) async {
    if (LocalMusicService.deviceSongs.value.isNotEmpty && !askPerm) return;
    if (mounted) setState(() => _scanningLocal = true);
    await LocalMusicService.scanDeviceSongs(askPermission: askPerm);
    if (mounted) setState(() => _scanningLocal = false);
  }

  Future<void> _loadAll() async {
    await Future.wait([_loadAlbums(), _loadArtists(), _loadPlaylists()]);
    if (!mounted) return;
    if (!_localMode &&
        _albums.isEmpty &&
        _artists.isEmpty &&
        _playlists.isEmpty) {
      setState(() => _localMode = true);
      await _ensureLocalScanned(askPerm: false);
    }
  }

  Future<void> _loadAlbums() async {
    try {
      final res = await Api.get(Uri.parse('${Config.baseUrl}/albums?limit=250'));
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as List;
        setState(() {
          _albums = data.map((e) => AlbumInfo.fromJson(e)).toList();
          _loadingAlbums = false;
        });
        return;
      }
    } catch (e) {
      debugPrint('[Library] failed to load albums: $e');
    }
    if (mounted) setState(() => _loadingAlbums = false);
  }

  Future<void> _loadArtists() async {
    try {
      final res = await Api.get(Uri.parse('${Config.baseUrl}/artists'));
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as List;
        setState(() {
          _artists = data.map((e) => ArtistInfo.fromJson(e)).toList();
          _loadingArtists = false;
        });
        return;
      }
    } catch (e) {
      debugPrint('[Library] failed to load artists: $e');
    }
    if (mounted) setState(() => _loadingArtists = false);
  }

  Future<void> _loadPlaylists() async {
    try {
      final token = (await SharedPreferences.getInstance()).getString('token');
      if (token == null) {
        if (mounted) setState(() => _loadingPlaylists = false);
        return;
      }
      final res =
          await Api.get(Uri.parse('${Config.baseUrl}/playlists?token=$token'));
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as List;
        setState(() {
          _playlists = data.map((e) => Playlist.fromJson(e)).toList();
          _loadingPlaylists = false;
        });
        return;
      }
    } catch (e) {
      debugPrint('[Library] failed to load playlists: $e');
    }
    if (mounted) setState(() => _loadingPlaylists = false);
  }

  @override
  Widget build(BuildContext context) {
    final tabLabels = _localMode
        ? const [
            (0, 'Albums'),
            (1, 'Artists'),
            (2, 'Playlists'),
            (3, 'Folders'),
            (4, 'All Songs'),
          ]
        : const [
            (0, 'Albums'),
            (1, 'Artists'),
            (2, 'Playlists'),
            (3, 'Favorites'),
          ];

    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Library',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                    ),
                  ),
                ),
                // Online / Local source switcher
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (isLocal, label, icon) in const [
                        (false, 'Online', Icons.cloud_outlined),
                        (true, 'Local', Icons.sd_storage_outlined),
                      ])
                        GestureDetector(
                          onTap: () {
                            if (_localMode == isLocal) return;
                            setState(() => _localMode = isLocal);
                            if (isLocal) _ensureLocalScanned(askPerm: false);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOutCubic,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: _localMode == isLocal
                                  ? _kAccent
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  icon,
                                  size: 13,
                                  color: _localMode == isLocal
                                      ? Colors.black
                                      : Colors.white70,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  label,
                                  style: TextStyle(
                                    color: _localMode == isLocal
                                        ? Colors.black
                                        : Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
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
          ),
          SizedBox(
            height: 42,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final (idx, label) in tabLabels)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(label),
                      selected: _tab == idx,
                      selectedColor: _kAccent,
                      backgroundColor: Colors.white.withValues(alpha: 0.07),
                      labelStyle: TextStyle(
                        color: _tab == idx ? Colors.black : Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                      ),
                      side: BorderSide(
                        color: _tab == idx
                            ? _kAccent
                            : Colors.white.withValues(alpha: 0.08),
                      ),
                      onSelected: (_) => setState(() => _tab = idx),
                    ),
                  ),
              ],
            ),
          ),
          if (_localMode && _tab != 2)
            ValueListenableBuilder<List<Song>>(
              valueListenable: LocalMusicService.deviceSongs,
              builder: (_, _, _) => ValueListenableBuilder<String>(
                valueListenable: LocalMusicService.selectedFormat,
                builder: (_, activeFmt, _) {
                  final pool = LocalMusicService.folderFilteredDeviceSongs;
                  final unique = pool
                      .map(LocalMusicService.normalizedFormat)
                      .toSet();
                  if (unique.length <= 1) return const SizedBox.shrink();
                  final fmts = LocalMusicService.availableFormatsFor(pool);
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: SizedBox(
                      height: 34,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        children: [
                          for (final fmt in fmts)
                            Padding(
                              padding: const EdgeInsets.only(right: 7),
                              child: ChoiceChip(
                                label: Text(fmt),
                                selected: activeFmt == fmt,
                                selectedColor: _kAccent,
                                backgroundColor:
                                    Colors.white.withValues(alpha: 0.07),
                                labelStyle: TextStyle(
                                  color: activeFmt == fmt
                                      ? Colors.black
                                      : Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 11,
                                ),
                                side: BorderSide(
                                  color: activeFmt == fmt
                                      ? _kAccent
                                      : Colors.white.withValues(alpha: 0.08),
                                ),
                                onSelected: (_) =>
                                    LocalMusicService.setSelectedFormat(fmt),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          const SizedBox(height: 10),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => _localMode
                  ? _ensureLocalScanned(askPerm: true)
                  : _loadAll(),
              color: Colors.white,
              backgroundColor: const Color(0xFF101014),
              child: _localMode
                  ? _buildLocalCollection()
                  : switch (_tab) {
                      0 => _buildAlbumsGrid(),
                      1 => _buildArtistsList(),
                      2 => _buildPlaylistsList(),
                      _ => _buildFavoritesList(),
                    },
            ),
          ),
        ],
      ),
    );
  }

  List<Song> _localPool() {
    final seen = <String>{};
    final out = <Song>[];
    for (final s in [
      ...LocalMusicService.filteredDeviceSongs,
      ...LocalMusicService.downloadedSongs.value.where(
        (d) => LocalMusicService.matchesFormat(
          d,
          LocalMusicService.selectedFormat.value,
        ),
      ),
    ]) {
      final key = s.localPath ?? s.sid;
      if (seen.add(key)) out.add(s);
    }
    return out;
  }

  Widget _buildLocalCollection() {
    if (_tab == 2) {
      return const LocalPlaylistsSection();
    }
    return ValueListenableBuilder<List<Song>>(
      valueListenable: LocalMusicService.deviceSongs,
      builder: (_, _, _) => ValueListenableBuilder<List<Song>>(
        valueListenable: LocalMusicService.downloadedSongs,
        builder: (_, _, _) => ValueListenableBuilder<String>(
          valueListenable: LocalMusicService.selectedFormat,
          builder: (_, _, _) {
            final songs = _localPool();
            if (_scanningLocal && songs.isEmpty) {
              return const Center(
                child: CircularProgressIndicator(color: Colors.white),
              );
            }
            if (songs.isEmpty) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(32),
                children: [
                  const SizedBox(height: 48),
                  const Icon(
                    Icons.library_music_outlined,
                    size: 54,
                    color: Colors.white24,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'No local music loaded yet',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Scan device storage to browse Local Albums, Artists, Folders, and Tracks offline.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: _kMutedText, fontSize: 13),
                  ),
                  const SizedBox(height: 18),
                  Center(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                        ),
                      ),
                      onPressed: () => _ensureLocalScanned(askPerm: true),
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text(
                        'Scan Local Music',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              );
            }
            return switch (_tab) {
              0 => _buildLocalAlbumsGrid(songs),
              1 => _buildLocalArtistsList(songs),
              2 => const LocalPlaylistsSection(),
              3 => _buildLocalFoldersList(songs),
              _ => _buildLocalAllSongsList(songs),
            };
          },
        ),
      ),
    );
  }

  Widget _buildLocalAlbumsGrid(List<Song> songs) {
    final byAlbum = <String, List<Song>>{};
    for (final s in songs) {
      final album = (s.album ?? '').trim().isNotEmpty
          ? s.album!.trim()
          : (s.folder ?? 'Unknown Album');
      byAlbum.putIfAbsent(album, () => []).add(s);
    }
    final entries = byAlbum.entries.toList()
      ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));

    return GridView.builder(
      scrollCacheExtent: const ScrollCacheExtent.pixels(560),
      addAutomaticKeepAlives: false,
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 14,
        mainAxisSpacing: 16,
        childAspectRatio: 0.78,
      ),
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final name = entries[i].key;
        final tracks = entries[i].value
          ..sort((a, b) => (a.trackNumber ?? 9999).compareTo(b.trackNumber ?? 9999));
        final firstWithArt = tracks.firstWhere(
          (t) => t.pictureBytes != null ||
              (t.localUri != null &&
                  LocalMusicService.getCachedArt(t.localUri!) != null),
          orElse: () => tracks.first,
        );
        final fmt = LocalMusicService.normalizedFormat(tracks.first);
        final artist = tracks.first.artist ?? 'Local Artist';
        return GestureDetector(
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => LocalAlbumDetailPage(
                albumName: name,
                artistName: artist,
                tracks: tracks,
              ),
            ),
          ),
          child: RepaintBoundary(
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF0C0C0F),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(18),
                      ),
                      child: SizedBox.expand(
                        child: CoverArt(
                          bytes: firstWithArt.pictureBytes,
                          localUri: firstWithArt.localUri,
                          size: 180,
                          radius: 0,
                          fallbackIcon: Icons.album_rounded,
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$fmt • $artist • ${tracks.length} ${tracks.length == 1 ? 'track' : 'tracks'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: _kMutedText,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLocalArtistsList(List<Song> songs) {
    final byArtist = <String, List<Song>>{};
    for (final s in songs) {
      final artist = (s.artist ?? '').trim().isNotEmpty
          ? s.artist!.trim()
          : 'Unknown Artist';
      byArtist.putIfAbsent(artist, () => []).add(s);
    }
    final entries = byArtist.entries.toList()
      ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));

    return ListView.builder(
      scrollCacheExtent: const ScrollCacheExtent.pixels(560),
      addAutomaticKeepAlives: false,
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final name = entries[i].key;
        final tracks = entries[i].value;
        final albumCount =
            tracks.map((t) => t.album ?? t.folder ?? '').toSet().length;
        final withArt = tracks.firstWhere(
          (t) => t.pictureBytes != null ||
              (t.localUri != null &&
                  LocalMusicService.getCachedArt(t.localUri!) != null),
          orElse: () => tracks.first,
        );
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF0C0C0F),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          child: ListTile(
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            leading: CoverArt(
              bytes: withArt.pictureBytes,
              localUri: withArt.localUri,
              size: 52,
              radius: 26,
              fallbackIcon: Icons.person_rounded,
            ),
            title: Text(
              name,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
            subtitle: Text(
              '$albumCount ${albumCount == 1 ? 'album' : 'albums'} • ${tracks.length} ${tracks.length == 1 ? 'track' : 'tracks'}',
              style: const TextStyle(color: _kMutedText, fontSize: 12),
            ),
            trailing:
                const Icon(Icons.chevron_right_rounded, color: Colors.white60),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => LocalAlbumDetailPage(
                  albumName: name,
                  artistName:
                      '$albumCount local ${albumCount == 1 ? 'album' : 'albums'}',
                  tracks: tracks,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLocalFoldersList(List<Song> songs) {
    final byFolder = <String, List<Song>>{};
    for (final s in songs) {
      byFolder.putIfAbsent(s.folder ?? 'Device Storage', () => []).add(s);
    }
    final keys = byFolder.keys.toList()..sort();
    return ListView.builder(
      scrollCacheExtent: const ScrollCacheExtent.pixels(560),
      addAutomaticKeepAlives: false,
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
      itemCount: keys.length,
      itemBuilder: (context, i) {
        final folder = keys[i];
        final tracks = byFolder[folder]!;
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF0C0C0F),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          child: ListTile(
            leading: Container(
              width: 48,
              height: 48,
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
                fontWeight: FontWeight.w700,
              ),
            ),
            subtitle: Text(
              '${tracks.length} ${tracks.length == 1 ? 'track' : 'tracks'} • ${LocalMusicService.normalizedFormat(tracks.first)}',
              style: const TextStyle(color: _kMutedText, fontSize: 12),
            ),
            trailing:
                const Icon(Icons.chevron_right_rounded, color: Colors.white60),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => LocalAlbumDetailPage(
                  albumName: folder,
                  artistName: 'Local Folder',
                  tracks: tracks,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLocalAllSongsList(List<Song> songs) {
    final mixed =
        songs.map(LocalMusicService.normalizedFormat).toSet().length > 1;
    return ListView.builder(
      scrollCacheExtent: const ScrollCacheExtent.pixels(560),
      addAutomaticKeepAlives: false,
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 100),
      itemCount: songs.length,
      itemBuilder: (context, i) => SongTile(
        song: songs[i],
        queue: songs,
        index: i,
        showFormatBadge: mixed,
      ),
    );
  }

  Widget _buildAlbumsGrid() {
    if (_loadingAlbums) {
      return const Center(child: CircularProgressIndicator(color: Colors.white));
    }
    if (_albums.isEmpty) {
      return const Center(
        child: Text(
          'Connect to server to browse albums',
          style: TextStyle(color: _kMutedText),
        ),
      );
    }
    return GridView.builder(
      scrollCacheExtent: const ScrollCacheExtent.pixels(560),
      addAutomaticKeepAlives: false,
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 14,
        mainAxisSpacing: 16,
        childAspectRatio: 0.78,
      ),
      itemCount: _albums.length,
      itemBuilder: (context, i) {
        final album = _albums[i];
        return GestureDetector(
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => AlbumDetailPage(album: album),
            ),
          ),
          child: RepaintBoundary(
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF0C0C0F),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(18),
                      ),
                      child: SizedBox.expand(
                        child: CoverArt(
                          bytes: album.pictureBytes,
                          networkUrl: album.thumbUrl,
                          size: 180,
                          radius: 0,
                          fallbackIcon: Icons.album_rounded,
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          album.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            if (album.format != null) album.format!,
                            if (album.year != null) album.year!,
                            '${album.songCount} ${album.songCount == 1 ? 'track' : 'tracks'}',
                          ].join(' • '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: _kMutedText,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildArtistsList() {
    if (_loadingArtists) {
      return const Center(child: CircularProgressIndicator(color: Colors.white));
    }
    if (_artists.isEmpty) {
      return const Center(
        child: Text(
          'Connect to server to browse artists',
          style: TextStyle(color: Colors.white54),
        ),
      );
    }
    return ListView.builder(
      scrollCacheExtent: const ScrollCacheExtent.pixels(560),
      addAutomaticKeepAlives: false,
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
      itemCount: _artists.length,
      itemBuilder: (context, i) {
        final artist = _artists[i];
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF0C0C0F),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          child: ListTile(
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            leading: CoverArt(
              bytes: artist.pictureBytes,
              networkUrl: artist.thumbUrl,
              size: 52,
              radius: 26,
              fallbackIcon: Icons.person_rounded,
            ),
            title: Text(
              artist.name,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
            subtitle: Text(
              '${artist.albumCount} ${artist.albumCount == 1 ? 'album' : 'albums'} • ${artist.songCount} ${artist.songCount == 1 ? 'song' : 'songs'}',
              style: const TextStyle(color: _kMutedText, fontSize: 12),
            ),
            trailing:
                const Icon(Icons.chevron_right_rounded, color: Colors.white60),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => ArtistDetailPage(artist: artist),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPlaylistsList() {
    if (_loadingPlaylists) {
      return const Center(child: CircularProgressIndicator(color: Colors.white));
    }
    if (_playlists.isEmpty) {
      return const Center(
        child: Text(
          'No playlists yet',
          style: TextStyle(color: _kMutedText, fontSize: 16),
        ),
      );
    }
    return ListView.builder(
      scrollCacheExtent: const ScrollCacheExtent.pixels(560),
      addAutomaticKeepAlives: false,
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
      itemCount: _playlists.length,
      itemBuilder: (context, i) {
        final pl = _playlists[i];
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: const Color(0xFF0C0C0F),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          child: ListTile(
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            leading: CoverArt(
              bytes: pl.coverBytes,
              size: 52,
              radius: 12,
              fallbackIcon: Icons.queue_music_rounded,
            ),
            title: Text(
              pl.name,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
            subtitle: const Text(
              'Playlist',
              style: TextStyle(color: _kMutedText, fontSize: 12),
            ),
            trailing:
                const Icon(Icons.chevron_right_rounded, color: Colors.white60),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => PlaylistPage(playlist: pl),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildFavoritesList() {
    return ValueListenableBuilder<Set<String>>(
      valueListenable: LocalMusicService.favoriteSids,
      builder: (context, favs, _) {
        if (favs.isEmpty) {
          return const Center(
            child: Text(
              'Tap the heart icon while playing to save favorites',
              style: TextStyle(color: _kMutedText),
            ),
          );
        }
        final pool = <String, Song>{};
        for (final s in [
          ...LocalMusicService.recentSongs.value,
          ...LocalMusicService.downloadedSongs.value,
          ...LocalMusicService.deviceSongs.value,
        ]) {
          pool[s.sid] = s;
        }
        final list = favs.map((sid) => pool[sid]).whereType<Song>().toList();
        if (list.isEmpty) {
          return const Center(
            child: Text(
              'Play your liked tracks to populate cache',
              style: TextStyle(color: _kMutedText),
            ),
          );
        }
        return ListView.builder(
          scrollCacheExtent: const ScrollCacheExtent.pixels(560),
          addAutomaticKeepAlives: false,
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
          itemCount: list.length,
          itemBuilder: (context, i) =>
              SongTile(song: list[i], queue: list, index: i),
        );
      },
    );
  }
}

class AlbumDetailPage extends StatefulWidget {
  final AlbumInfo album;
  const AlbumDetailPage({super.key, required this.album});

  @override
  State<AlbumDetailPage> createState() => _AlbumDetailPageState();
}

class _AlbumDetailPageState extends State<AlbumDetailPage> {
  List<Song> _songs = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await Api.get(
        Uri.parse(
          '${Config.baseUrl}/albums/${Uri.encodeComponent(widget.album.name)}/songs',
        ),
      );
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as List;
        setState(() {
          _songs = data.map((e) => Song.fromJson(e)).toList();
          _loading = false;
        });
        return;
      }
    } catch (e) {
      debugPrint('[Library] failed to load album songs: $e');
    }
    if (mounted) setState(() => _loading = false);
  }

  void _play(List<Song> list) {
    if (list.isEmpty) return;
    Navigator.push(
      context,
      powerampPlayerRoute(
        PlayerPage(
          sid: list.first.sid,
          name: list.first.name,
          pictureBytes: list.first.pictureBytes,
          queue: list,
          queueIndex: 0,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return QueuedArtScaffold(
      fallbackSong: _songs.isNotEmpty ? _songs.first : null,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(widget.album.name),
      ),
      bottomNavigationBar: ValueListenableBuilder<Song?>(
        valueListenable: audio.current,
        builder: (_, s, _) =>
            s == null ? const SizedBox.shrink() : MiniPlayer(song: s),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Colors.white))
          : ListView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
              children: [
                Row(
                  children: [
                    CoverArt(
                      bytes: widget.album.pictureBytes,
                      networkUrl: widget.album.thumbUrl,
                      size: 112,
                      radius: 18,
                      fallbackIcon: Icons.album_rounded,
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.album.name,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            widget.album.artist,
                            style: const TextStyle(color: Colors.white70),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            [
                              if (widget.album.format != null)
                                widget.album.format!,
                              if (widget.album.year != null) widget.album.year!,
                              '${_songs.length} ${_songs.length == 1 ? 'track' : 'tracks'}',
                            ].join(' • '),
                            style: const TextStyle(
                              color: _kMutedText,
                              fontSize: 12,
                            ),
                          ),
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
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        onPressed: () => _play(_songs),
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
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        onPressed: () =>
                            _play(List<Song>.from(_songs)..shuffle()),
                        icon: const Icon(Icons.shuffle_rounded),
                        label: const Text(
                          'Shuffle',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                for (var i = 0; i < _songs.length; i++)
                  SongTile(song: _songs[i], queue: _songs, index: i),
              ],
            ),
    );
  }
}

class ArtistDetailPage extends StatefulWidget {
  final ArtistInfo artist;
  const ArtistDetailPage({super.key, required this.artist});

  @override
  State<ArtistDetailPage> createState() => _ArtistDetailPageState();
}

class _ArtistDetailPageState extends State<ArtistDetailPage> {
  List<Song> _songs = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await Api.get(
        Uri.parse(
          '${Config.baseUrl}/artists/${Uri.encodeComponent(widget.artist.name)}/songs',
        ),
      );
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as List;
        setState(() {
          _songs = data.map((e) => Song.fromJson(e)).toList();
          _loading = false;
        });
        return;
      }
    } catch (e) {
      debugPrint('[Library] failed to load artist songs: $e');
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return QueuedArtScaffold(
      fallbackSong: _songs.isNotEmpty ? _songs.first : null,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(widget.artist.name),
      ),
      bottomNavigationBar: ValueListenableBuilder<Song?>(
        valueListenable: audio.current,
        builder: (_, s, _) =>
            s == null ? const SizedBox.shrink() : MiniPlayer(song: s),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Colors.white))
          : ListView.builder(
              scrollCacheExtent: const ScrollCacheExtent.pixels(560),
              addAutomaticKeepAlives: false,
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
              itemCount: _songs.length,
              itemBuilder: (context, i) =>
                  SongTile(song: _songs[i], queue: _songs, index: i),
            ),
    );
  }
}

class LocalAlbumDetailPage extends StatelessWidget {
  final String albumName;
  final String artistName;
  final List<Song> tracks;

  const LocalAlbumDetailPage({
    super.key,
    required this.albumName,
    required this.artistName,
    required this.tracks,
  });

  void _play(BuildContext context, List<Song> list) {
    if (list.isEmpty) return;
    Navigator.push(
      context,
      powerampPlayerRoute(
        PlayerPage(
          sid: list.first.sid,
          name: list.first.name,
          pictureBytes: list.first.pictureBytes,
          queue: list,
          queueIndex: 0,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cover = tracks
        .firstWhere(
          (t) => t.pictureBytes != null,
          orElse: () => tracks.first,
        )
        .pictureBytes;
    final fmt = tracks.isEmpty
        ? 'AUDIO'
        : LocalMusicService.normalizedFormat(tracks.first);
    return QueuedArtScaffold(
      fallbackSong: tracks.isNotEmpty ? tracks.first : null,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(albumName),
      ),
      bottomNavigationBar: ValueListenableBuilder<Song?>(
        valueListenable: audio.current,
        builder: (_, s, _) =>
            s == null ? const SizedBox.shrink() : MiniPlayer(song: s),
      ),
      body: ListView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
        children: [
          Row(
            children: [
              CoverArt(
                bytes: cover,
                localUri: tracks.isNotEmpty ? tracks.first.localUri : null,
                size: 112,
                radius: 18,
                fallbackIcon: Icons.album_rounded,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      albumName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      artistName,
                      style: const TextStyle(color: Colors.white70),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$fmt • ${tracks.length} local ${tracks.length == 1 ? 'track' : 'tracks'}',
                      style: const TextStyle(
                        color: _kMutedText,
                        fontSize: 12,
                      ),
                    ),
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
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: () => _play(context, tracks),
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
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: () =>
                      _play(context, List<Song>.from(tracks)..shuffle()),
                  icon: const Icon(Icons.shuffle_rounded),
                  label: const Text(
                    'Shuffle',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          for (var i = 0; i < tracks.length; i++)
            SongTile(song: tracks[i], queue: tracks, index: i),
        ],
      ),
    );
  }
}
