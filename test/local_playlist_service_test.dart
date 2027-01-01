import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_application_1/api.dart';
import 'package:flutter_application_1/services/local_playlist_service.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalPlaylistService.playlists.value = [];
    await LocalPlaylistService.init();
  });

  final catalog = [
    const Song(
      sid: 'local_1',
      name: '7 Years',
      artist: 'Lukas Graham',
      localPath: '/storage/emulated/0/Music/Lukas Graham/01 - 7 Years.flac',
      format: 'FLAC',
    ),
    const Song(
      sid: 'local_2',
      name: 'SNAP',
      artist: 'Rosa Linn',
      localPath: '/storage/emulated/0/Music/Pop/SNAP.flac',
      format: 'FLAC',
    ),
    const Song(
      sid: 'local_3',
      name: 'Alone, Pt. II',
      artist: 'Alan Walker',
      localPath: '/storage/emulated/0/Download/Alone Pt II.mp3',
      format: 'MP3',
    ),
  ];

  test('parseM3uEntries parses EXTINF, comments, CRLF, and paths', () {
    const raw = '\uFEFF#EXTM3U\r\n'
        '#EXTINF:237,Lukas Graham - 7 Years\r\n'
        'Lukas Graham\\01 - 7 Years.flac\r\n'
        '# random comment\r\n'
        'file:///storage/emulated/0/Music/Pop/SNAP.flac\r\n'
        '#EXTINF:180,Unknown - Missing Track\r\n'
        'Missing%20Track.flac\r\n';

    final entries = parseM3uEntries(raw);
    expect(entries.length, 3);
    expect(entries[0].displayArtist, 'Lukas Graham');
    expect(entries[0].displayTitle, '7 Years');
    expect(entries[1].path, 'file:///storage/emulated/0/Music/Pop/SNAP.flac');
    expect(entries[2].displayTitle, 'Missing Track');
  });

  test('matchM3uEntries matches by relative path, URI, stem, and EXTINF', () {
    final entries = parseM3uEntries(
      '#EXTM3U\n'
      'Lukas Graham\\01 - 7 Years.flac\n'
      'file:///storage/emulated/0/Music/Pop/SNAP.flac\n'
      '#EXTINF:180,Alan Walker - Alone, Pt. II\n'
      'totally_different_filename.wav\n'
      'No Such Song.flac\n',
    );

    final result = matchM3uEntries(
      playlistName: 'Roadtrip',
      entries: entries,
      catalog: catalog,
    );

    expect(result.playlistName, 'Roadtrip');
    expect(result.matchedSongs.map((s) => s.sid).toList(), [
      'local_1',
      'local_2',
      'local_3',
    ]);
    expect(result.unmatchedEntries, ['No Such Song.flac']);
  });

  test('LocalPlaylistService creates, deduplicates, reorders, renames, persists', () async {
    final pl = await LocalPlaylistService.createPlaylist('Favorites');
    final added = await LocalPlaylistService.addSongs(pl.id, [
      catalog[0],
      catalog[1],
      catalog[2],
      catalog[0],
    ]);
    expect(added, 3);

    await LocalPlaylistService.reorderSongs(pl.id, 0, 3);
    expect(
      LocalPlaylistService.byId(pl.id)!.songs.map((s) => s.sid).toList(),
      ['local_2', 'local_3', 'local_1'],
    );

    await LocalPlaylistService.reorderSongs(pl.id, 2, 0);
    expect(
      LocalPlaylistService.byId(pl.id)!.songs.map((s) => s.sid).toList(),
      ['local_1', 'local_2', 'local_3'],
    );

    await LocalPlaylistService.reorderSongs(
      pl.id,
      0,
      2,
      adjustNewIndex: false,
    );
    expect(
      LocalPlaylistService.byId(pl.id)!.songs.map((s) => s.sid).toList(),
      ['local_2', 'local_3', 'local_1'],
    );
    await LocalPlaylistService.reorderSongs(
      pl.id,
      2,
      0,
      adjustNewIndex: false,
    );
    expect(
      LocalPlaylistService.byId(pl.id)!.songs.map((s) => s.sid).toList(),
      ['local_1', 'local_2', 'local_3'],
    );

    await LocalPlaylistService.renamePlaylist(pl.id, 'Commute');
    await LocalPlaylistService.removeSongAt(pl.id, 1);

    LocalPlaylistService.playlists.value = [];
    await LocalPlaylistService.init();
    final reloaded = LocalPlaylistService.byId(pl.id);
    expect(reloaded, isNotNull);
    expect(reloaded!.name, 'Commute');
    expect(reloaded.songs.map((s) => s.sid).toList(), ['local_1', 'local_3']);

    await LocalPlaylistService.deletePlaylist(pl.id);
    expect(LocalPlaylistService.playlists.value, isEmpty);
  });

  test('importM3uText creates playlist with matched tracks', () async {
    final res = await LocalPlaylistService.importM3uText(
      name: 'Chill Mix',
      content: '#EXTM3U\nSNAP.flac\nAlone Pt II.mp3\nGhost.flac\n',
      catalog: catalog,
    );
    expect(res.matchedSongs.length, 2);
    expect(res.unmatchedEntries, ['Ghost.flac']);
    expect(LocalPlaylistService.playlists.value.length, 1);
    expect(LocalPlaylistService.playlists.value.first.name, 'Chill Mix');
  });

  test('exportM3uText round-trips back through parse and match', () async {
    final pl = await LocalPlaylistService.createPlaylist(
      'Roundtrip',
      initialSongs: [catalog[0], catalog[1]],
    );
    final m3u = LocalPlaylistService.exportM3uText(pl);
    expect(m3u, contains('#EXTM3U'));
    expect(m3u, contains('#PLAYLIST:Roundtrip'));
    expect(m3u, contains('Lukas Graham - 7 Years'));
    final parsed = parseM3uEntries(m3u);
    final matched = matchM3uEntries(
      playlistName: 'Roundtrip',
      entries: parsed,
      catalog: catalog,
    );
    expect(matched.matchedSongs.map((s) => s.sid).toList(), [
      'local_1',
      'local_2',
    ]);
    expect(matched.unmatchedEntries, isEmpty);
  });
}
