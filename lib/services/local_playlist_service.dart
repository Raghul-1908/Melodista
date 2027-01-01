import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../api.dart';

class LocalPlaylist {
  final String id;
  final String name;
  final List<Song> songs;
  final int createdAtMs;

  const LocalPlaylist({
    required this.id,
    required this.name,
    required this.songs,
    required this.createdAtMs,
  });

  LocalPlaylist copyWith({
    String? id,
    String? name,
    List<Song>? songs,
    int? createdAtMs,
  }) =>
      LocalPlaylist(
        id: id ?? this.id,
        name: name ?? this.name,
        songs: songs ?? this.songs,
        createdAtMs: createdAtMs ?? this.createdAtMs,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'created_at_ms': createdAtMs,
        'songs': songs.map((s) => s.toJson()).toList(),
      };

  factory LocalPlaylist.fromJson(Map<String, dynamic> j) => LocalPlaylist(
        id: '${j['id'] ?? ''}',
        name: '${j['name'] ?? 'Untitled Playlist'}',
        createdAtMs: (j['created_at_ms'] as num?)?.toInt() ?? 0,
        songs: ((j['songs'] as List?) ?? [])
            .whereType<Map<dynamic, dynamic>>()
            .map((e) => Song.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class M3uEntry {
  final String path;
  final String? displayTitle;
  final String? displayArtist;

  const M3uEntry({
    required this.path,
    this.displayTitle,
    this.displayArtist,
  });
}

class M3uImportResult {
  final String playlistName;
  final List<Song> matchedSongs;
  final List<String> unmatchedEntries;

  const M3uImportResult({
    required this.playlistName,
    required this.matchedSongs,
    required this.unmatchedEntries,
  });

  int get totalEntries => matchedSongs.length + unmatchedEntries.length;
}

/// Parses M3U / M3U8 text into path entries with optional `#EXTINF` metadata.
List<M3uEntry> parseM3uEntries(String rawText) {
  final entries = <M3uEntry>[];
  String? pendingTitle;
  String? pendingArtist;

  for (final rawLine in rawText.split(RegExp(r'\r?\n'))) {
    final line = rawLine.replaceFirst('\uFEFF', '').trim();
    if (line.isEmpty) continue;

    if (line.startsWith('#EXTINF:')) {
      final comma = line.indexOf(',');
      if (comma >= 0 && comma + 1 < line.length) {
        final meta = line.substring(comma + 1).trim();
        final dash = meta.indexOf(' - ');
        if (dash > 0) {
          pendingArtist = meta.substring(0, dash).trim();
          pendingTitle = meta.substring(dash + 3).trim();
        } else {
          pendingArtist = null;
          pendingTitle = meta;
        }
      }
      continue;
    }

    if (line.startsWith('#')) continue;

    entries.add(
      M3uEntry(
        path: line,
        displayTitle: pendingTitle,
        displayArtist: pendingArtist,
      ),
    );
    pendingTitle = null;
    pendingArtist = null;
  }
  return entries;
}

String _normalizePath(String input) {
  var p = input.trim();
  if (p.toLowerCase().startsWith('file://')) {
    try {
      p = Uri.parse(p).toFilePath();
    } catch (_) {
      p = p.substring(7);
    }
  }
  try {
    p = Uri.decodeFull(p);
  } catch (_) {
    // Keep raw text when path contains a literal '%' character.
  }
  return p.replaceAll('\\', '/').replaceAll(RegExp(r'/+'), '/').toLowerCase();
}

String _basename(String normalizedPath) {
  final slash = normalizedPath.lastIndexOf('/');
  return slash >= 0 ? normalizedPath.substring(slash + 1) : normalizedPath;
}

String _stem(String filename) {
  final dot = filename.lastIndexOf('.');
  return dot > 0 ? filename.substring(0, dot) : filename;
}

String _normText(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();

/// Matches parsed M3U entries against the local/downloaded song catalog.
M3uImportResult matchM3uEntries({
  required String playlistName,
  required List<M3uEntry> entries,
  required List<Song> catalog,
}) {
  final byPath = <String, Song>{};
  final byBasename = <String, Song>{};
  final byStem = <String, Song>{};
  final byTitleArtist = <String, Song>{};
  final byTitle = <String, Song>{};

  for (final s in catalog) {
    final rawPath = s.localPath ?? '';
    if (rawPath.isNotEmpty) {
      final norm = _normalizePath(rawPath);
      byPath.putIfAbsent(norm, () => s);
      final base = _basename(norm);
      byBasename.putIfAbsent(base, () => s);
      byStem.putIfAbsent(_stem(base), () => s);
    }
    final nt = _normText(s.name);
    if (nt.isNotEmpty) {
      byTitle.putIfAbsent(nt, () => s);
      final na = _normText(s.artist ?? '');
      if (na.isNotEmpty) {
        byTitleArtist.putIfAbsent('$nt::$na', () => s);
      }
    }
  }

  final matched = <Song>[];
  final seenSids = <String>{};
  final unmatched = <String>[];

  for (final entry in entries) {
    final norm = _normalizePath(entry.path);
    Song? hit = byPath[norm];

    if (hit == null && norm.contains('/')) {
      for (final kv in byPath.entries) {
        if (kv.key.endsWith('/$norm') || norm.endsWith('/${kv.key}')) {
          hit = kv.value;
          break;
        }
      }
    }

    if (hit == null) {
      final base = _basename(norm);
      hit = byBasename[base] ?? byStem[_stem(base)];
    }

    if (hit == null && entry.displayTitle != null) {
      final nt = _normText(entry.displayTitle!);
      final na = _normText(entry.displayArtist ?? '');
      if (nt.isNotEmpty && na.isNotEmpty) {
        hit = byTitleArtist['$nt::$na'];
      }
      hit ??= byTitle[nt];
    }

    if (hit != null) {
      if (seenSids.add(hit.sid)) {
        matched.add(hit);
      }
    } else {
      final rawName = entry.path.replaceAll('\\', '/');
      final slash = rawName.lastIndexOf('/');
      final displayBase = slash >= 0 ? rawName.substring(slash + 1) : rawName;
      unmatched.add(entry.displayTitle ?? displayBase.trim());
    }
  }

  return M3uImportResult(
    playlistName: playlistName.trim().isEmpty
        ? 'Imported Playlist'
        : playlistName.trim(),
    matchedSongs: matched,
    unmatchedEntries: unmatched,
  );
}

class LocalPlaylistService {
  static const _prefsKey = 'local_playlists_v1';
  static final ValueNotifier<List<LocalPlaylist>> playlists = ValueNotifier([]);
  static int _seq = 0;

  static Future<void> init() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getStringList(_prefsKey) ?? [];
      final loaded = <LocalPlaylist>[];
      for (final item in raw) {
        final decoded = jsonDecode(item);
        if (decoded is Map<String, dynamic>) {
          final pl = LocalPlaylist.fromJson(decoded);
          if (pl.id.isNotEmpty) loaded.add(pl);
        }
      }
      playlists.value = loaded;
    } catch (e) {
      debugPrint('[LocalPlaylist] failed to load playlists: $e');
    }
  }

  static Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(
        _prefsKey,
        playlists.value.map((pl) => jsonEncode(pl.toJson())).toList(),
      );
    } catch (e) {
      debugPrint('[LocalPlaylist] failed to save playlists: $e');
    }
  }

  static LocalPlaylist? byId(String id) {
    for (final pl in playlists.value) {
      if (pl.id == id) return pl;
    }
    return null;
  }

  static Future<LocalPlaylist> createPlaylist(
    String name, {
    List<Song> initialSongs = const [],
  }) async {
    final clean = name.trim().isEmpty ? 'Untitled Playlist' : name.trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    final pl = LocalPlaylist(
      id: 'lpl_${now}_${_seq++}',
      name: clean,
      songs: List<Song>.from(initialSongs),
      createdAtMs: now,
    );
    playlists.value = [pl, ...playlists.value];
    await _save();
    return pl;
  }

  static Future<void> renamePlaylist(String id, String newName) async {
    final clean = newName.trim();
    if (clean.isEmpty) return;
    playlists.value = [
      for (final pl in playlists.value)
        if (pl.id == id) pl.copyWith(name: clean) else pl,
    ];
    await _save();
  }

  static Future<void> deletePlaylist(String id) async {
    playlists.value = playlists.value.where((pl) => pl.id != id).toList();
    await _save();
  }

  static Future<bool> addSong(String id, Song song) async {
    final added = await addSongs(id, [song]);
    return added > 0;
  }

  static Future<int> addSongs(String id, List<Song> songs) async {
    var addedCount = 0;
    playlists.value = [
      for (final pl in playlists.value)
        if (pl.id == id)
          () {
            final existingKeys =
                pl.songs.map((s) => s.localPath ?? s.sid).toSet();
            final next = List<Song>.from(pl.songs);
            for (final s in songs) {
              final k = s.localPath ?? s.sid;
              if (existingKeys.add(k)) {
                next.add(s);
                addedCount++;
              }
            }
            return pl.copyWith(songs: next);
          }()
        else
          pl,
    ];
    if (addedCount > 0) await _save();
    return addedCount;
  }

  static Future<void> removeSongAt(String id, int index) async {
    playlists.value = [
      for (final pl in playlists.value)
        if (pl.id == id && index >= 0 && index < pl.songs.length)
          () {
            final next = List<Song>.from(pl.songs)..removeAt(index);
            return pl.copyWith(songs: next);
          }()
        else
          pl,
    ];
    await _save();
  }

  static Future<void> reorderSongs(
    String id,
    int oldIndex,
    int newIndex, {
    bool adjustNewIndex = true,
  }) async {
    var target = newIndex;
    if (adjustNewIndex && oldIndex < target) target -= 1;
    playlists.value = [
      for (final pl in playlists.value)
        if (pl.id == id &&
            oldIndex >= 0 &&
            oldIndex < pl.songs.length &&
            target >= 0 &&
            target < pl.songs.length &&
            oldIndex != target)
          () {
            final next = List<Song>.from(pl.songs);
            final moved = next.removeAt(oldIndex);
            next.insert(target, moved);
            return pl.copyWith(songs: next);
          }()
        else
          pl,
    ];
    await _save();
  }

  static Future<M3uImportResult> importM3uText({
    required String name,
    required String content,
    required List<Song> catalog,
  }) async {
    final entries = parseM3uEntries(content);
    final result = matchM3uEntries(
      playlistName: name,
      entries: entries,
      catalog: catalog,
    );
    if (result.matchedSongs.isNotEmpty) {
      await createPlaylist(
        result.playlistName,
        initialSongs: result.matchedSongs,
      );
    }
    return result;
  }

  static Future<M3uImportResult> importM3uFile(
    File file, {
    required List<Song> catalog,
    String? nameOverride,
  }) async {
    final content = await file.readAsString();
    final rawName = (nameOverride ?? '').trim().isNotEmpty
        ? nameOverride!.trim()
        : _stem(_basename(_normalizePath(file.path)));
    return importM3uText(
      name: rawName,
      content: content,
      catalog: catalog,
    );
  }

  /// Serializes a local playlist to standard `#EXTM3U` / M3U8 text.
  static String exportM3uText(LocalPlaylist playlist) {
    final buf = StringBuffer('#EXTM3U\n');
    buf.writeln('#PLAYLIST:${playlist.name}');
    for (final s in playlist.songs) {
      final durSec = (s.duration ?? 0) > 0 ? s.duration! : -1;
      final artist = (s.artist ?? '').trim();
      final label = artist.isNotEmpty ? '$artist - ${s.name}' : s.name;
      buf.writeln('#EXTINF:$durSec,$label');
      final target = (s.localPath ?? '').trim().isNotEmpty
          ? s.localPath!.trim()
          : (s.localUri ?? '').trim().isNotEmpty
              ? s.localUri!.trim()
              : '${s.name}.${(s.format ?? 'flac').toLowerCase()}';
      buf.writeln(target);
    }
    return buf.toString();
  }

  /// Writes `<sanitized_name>.m3u8` to Android Music/Playlists (or Download fallback).
  static Future<File> exportM3uFile(
    LocalPlaylist playlist, {
    Directory? directoryOverride,
  }) async {
    final safeName = playlist.name
        .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_')
        .trim();
    final fileName = '${safeName.isEmpty ? 'playlist' : safeName}.m3u8';
    final candidates = <Directory>[
      ?directoryOverride,
      if (Platform.isAndroid) ...[
        Directory('/storage/emulated/0/Music/Playlists'),
        Directory('/storage/emulated/0/Download'),
      ],
      Directory('${Directory.systemTemp.path}/melodista_playlists'),
    ];
    final content = exportM3uText(playlist);
    Object? lastError;
    for (final dir in candidates) {
      try {
        if (!dir.existsSync()) await dir.create(recursive: true);
        final out = File('${dir.path}${Platform.pathSeparator}$fileName');
        await out.writeAsString(content, flush: true);
        return out;
      } catch (e) {
        lastError = e;
        debugPrint('[LocalPlaylist] export failed in ${dir.path}: $e');
      }
    }
    throw FileSystemException('Unable to export M3U playlist', '$lastError');
  }

  /// Finds readable `.m3u` / `.m3u8` files in scanned song folders and common
  /// Android audio directories without requiring a native file-picker plugin.
  static Future<List<File>> discoverM3uFiles(List<Song> catalog) async {
    final dirs = <String>{};
    for (final s in catalog) {
      final p = s.localPath;
      if (p != null && p.isNotEmpty) {
        final parent = File(p).parent.path;
        if (parent.isNotEmpty) dirs.add(parent);
      }
    }
    if (Platform.isAndroid) {
      dirs.addAll(const [
        '/storage/emulated/0/Music',
        '/storage/emulated/0/Music/Playlists',
        '/storage/emulated/0/Playlists',
        '/storage/emulated/0/Download',
      ]);
    }

    final found = <String, File>{};
    for (final dirPath in dirs) {
      final dir = Directory(dirPath);
      try {
        if (!dir.existsSync()) continue;
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is! File) continue;
          final lower = entity.path.toLowerCase();
          if (lower.endsWith('.m3u') || lower.endsWith('.m3u8')) {
            found[entity.path] = entity;
          }
        }
      } catch (e) {
        debugPrint('[LocalPlaylist] skip dir $dirPath: $e');
      }
    }
    final list = found.values.toList()
      ..sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
    return list;
  }
}
