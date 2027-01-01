import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../api.dart';
import 'local_playlist_service.dart';

class LocalMusicService {
  static const _channel = MethodChannel('melodia/local_audio');

  static final ValueNotifier<List<Song>> deviceSongs = ValueNotifier([]);
  static final ValueNotifier<List<Song>> downloadedSongs = ValueNotifier([]);
  static final ValueNotifier<List<Song>> recentSongs = ValueNotifier([]);
  static final ValueNotifier<Set<String>> favoriteSids = ValueNotifier({});
  static final ValueNotifier<Set<String>> selectedFolders = ValueNotifier({});
  static final ValueNotifier<String> selectedFormat = ValueNotifier('ALL');
  static final ValueNotifier<Map<String, double>> downloadProgress =
      ValueNotifier({});

  static const int _maxArtCacheEntries = 45;
  static const int _maxFullArtCacheEntries = 4;
  static const int _maxFailedArtEntries = 500;
  static final LinkedHashMap<String, Uint8List> _artCache = LinkedHashMap();
  static final LinkedHashMap<String, Uint8List> _fullArtCache = LinkedHashMap();
  static final Map<String, Future<Uint8List?>> _inFlightArt = {};
  static final Set<String> _failedArt = {};
  static final Map<String, Map<String, dynamic>> _techCache = {};
  static String? _offlineDir;
  static String? _notifArtDir;
  static int _notifArtSeq = 0;

  static Uint8List? getCachedArt(String uri, {bool fullRes = false}) {
    final map = fullRes ? _fullArtCache : _artCache;
    final hit = map.remove(uri);
    if (hit != null) {
      map[uri] = hit;
      return hit;
    }
    if (!fullRes) {
      final full = _fullArtCache[uri];
      if (full != null) return full;
    }
    return null;
  }

  static void _putCachedArt(String uri, Uint8List bytes, {bool fullRes = false}) {
    final map = fullRes ? _fullArtCache : _artCache;
    final maxEntries = fullRes ? _maxFullArtCacheEntries : _maxArtCacheEntries;
    map.remove(uri);
    map[uri] = bytes;
    while (map.length > maxEntries) {
      map.remove(map.keys.first);
    }
    _failedArt.remove(uri);
  }

  static Future<void> init() async {
    await Future.wait([
      _loadDownloadsIndex(),
      _loadRecents(),
      _loadFavorites(),
      _loadFolderFilter(),
      LocalPlaylistService.init(),
    ]);
  }

  static Future<void> _loadFolderFilter() async {
    try {
      final p = await SharedPreferences.getInstance();
      selectedFolders.value = (p.getStringList('local_folders') ?? []).toSet();
      selectedFormat.value = p.getString('local_format') ?? 'ALL';
    } catch (e) {
      debugPrint('[LocalMusic] failed to load folder filter: $e');
    }
  }

  static Future<void> setSelectedFolders(Set<String> folders) async {
    selectedFolders.value = Set.from(folders);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList('local_folders', folders.toList());
    } catch (e) {
      debugPrint('[LocalMusic] failed to save folder filter: $e');
    }
  }

  static Future<void> setSelectedFormat(String format) async {
    final norm = format.trim().toUpperCase();
    selectedFormat.value = norm.isEmpty ? 'ALL' : norm;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('local_format', selectedFormat.value);
    } catch (e) {
      debugPrint('[LocalMusic] failed to save format filter: $e');
    }
  }

  static String normalizedFormat(Song song) {
    var fmt = (song.format ?? '').trim().toUpperCase();
    if (fmt.isEmpty && song.localPath != null) {
      final dot = song.localPath!.lastIndexOf('.');
      if (dot >= 0 && dot + 1 < song.localPath!.length) {
        fmt = song.localPath!.substring(dot + 1).toUpperCase();
      }
    }
    return switch (fmt) {
      'MPEG' => 'MP3',
      'X-WAV' || 'WAVE' => 'WAV',
      'X-FLAC' => 'FLAC',
      'MP4' => 'M4A',
      'X-AAC' => 'AAC',
      _ => fmt.isEmpty ? 'AUDIO' : fmt,
    };
  }

  static bool matchesFormat(Song song, String filter) {
    final f = filter.trim().toUpperCase();
    if (f.isEmpty || f == 'ALL') return true;
    final actual = normalizedFormat(song);
    if (f == 'PCM') {
      return actual == 'WAV' ||
          actual == 'PCM' ||
          actual == 'AIFF' ||
          actual == 'AIF';
    }
    return actual == f;
  }

  static List<String> availableFormatsFor(List<Song> songs) {
    final set = <String>{};
    for (final s in songs) {
      set.add(normalizedFormat(s));
    }
    const order = ['FLAC', 'WAV', 'PCM', 'ALAC', 'AIFF', 'MP3', 'M4A', 'OPUS', 'OGG', 'AAC'];
    if (set.contains('WAV') || set.contains('AIFF')) {
      set.add('PCM');
    }
    final list = set.toList()
      ..sort((a, b) {
        final ia = order.indexOf(a);
        final ib = order.indexOf(b);
        if (ia >= 0 && ib >= 0) return ia.compareTo(ib);
        if (ia >= 0) return -1;
        if (ib >= 0) return 1;
        return a.compareTo(b);
      });
    return ['ALL', ...list];
  }

  static List<String> get availableFolders {
    final set = <String>{};
    for (final s in deviceSongs.value) {
      if (s.folder != null && s.folder!.isNotEmpty) set.add(s.folder!);
    }
    return set.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  static List<Song> get folderFilteredDeviceSongs {
    final sel = selectedFolders.value;
    if (sel.isEmpty) return deviceSongs.value;
    return deviceSongs.value
        .where((s) => sel.contains(s.folder ?? 'Device Storage'))
        .toList();
  }

  static List<Song> get filteredDeviceSongs {
    final fmt = selectedFormat.value;
    return folderFilteredDeviceSongs
        .where((s) => matchesFormat(s, fmt))
        .toList();
  }

  static Future<bool> hasPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('hasPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> requestPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('requestPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<List<Song>> scanDeviceSongs({bool askPermission = false}) async {
    if (!Platform.isAndroid) return [];
    var granted = await hasPermission();
    if (!granted && askPermission) {
      granted = await requestPermission();
    }
    if (!granted) return [];

    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('getLocalSongs');
      if (raw == null) return [];
      _failedArt.clear();
      final songs = raw.map((item) {
        final m = Map<String, dynamic>.from(item as Map);
        final uri = '${m['uri'] ?? ''}';
        final tech = _techCache[uri];
        return Song(
          sid: 'local_${m['id']}',
          name: '${m['title'] ?? 'Unknown Track'}',
          artist: m['artist'] as String?,
          album: m['album'] as String?,
          trackNumber: (m['track_number'] as num?)?.toInt(),
          duration: (m['duration'] as num?)?.toInt(),
          bitrate: (tech?['bitrate'] as num?)?.toInt() ??
              (m['bitrate'] as num?)?.toInt(),
          sampleRate: (tech?['sample_rate'] as num?)?.toInt(),
          format: m['format'] as String?,
          localUri: uri,
          localPath: m['path'] as String?,
          folder: m['folder'] as String?,
          pictureBytes: _artCache[uri],
        );
      }).toList();
      deviceSongs.value = songs;
      return songs;
    } catch (e) {
      debugPrint('[LocalMusic] scan error: $e');
      return [];
    }
  }

  static Future<Uint8List?> loadArtForUri(
    String uri, {
    bool fullRes = false,
  }) {
    final cached = getCachedArt(uri, fullRes: fullRes);
    if (cached != null && cached.isNotEmpty) return Future.value(cached);
    if (!fullRes && _failedArt.contains(uri)) return Future.value(null);
    if (!Platform.isAndroid) return Future.value(null);

    final key = fullRes ? 'full::$uri' : 'thumb::$uri';
    final existing = _inFlightArt[key];
    if (existing != null) return existing;

    final future = () async {
      try {
        final bytes = await _channel.invokeMethod<Uint8List>(
          'getSongArt',
          {'uri': uri, 'fullRes': fullRes},
        );
        if (bytes != null && bytes.isNotEmpty) {
          _putCachedArt(uri, bytes, fullRes: fullRes);
          return bytes;
        }
        if (!fullRes) {
          if (_failedArt.length >= _maxFailedArtEntries) {
            _failedArt.remove(_failedArt.first);
          }
          _failedArt.add(uri);
        }
        return null;
      } catch (_) {
        return null;
      } finally {
        _inFlightArt.remove(key);
      }
    }();
    _inFlightArt[key] = future;
    return future;
  }

  static Future<Song> loadTechInfo(Song song) async {
    if (!Platform.isAndroid || song.localUri == null) return song;
    final uri = song.localUri!;
    if (_techCache.containsKey(uri)) {
      final t = _techCache[uri]!;
      return song.copyWith(
        sampleRate: (t['sample_rate'] as num?)?.toInt() ?? song.sampleRate,
        bitrate: (t['bitrate'] as num?)?.toInt() ?? song.bitrate,
      );
    }
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getAudioTechInfo',
        {'uri': uri},
      );
      if (raw != null) {
        final t = Map<String, dynamic>.from(raw);
        _techCache[uri] = t;
        final enriched = song.copyWith(
          sampleRate: (t['sample_rate'] as num?)?.toInt() ?? song.sampleRate,
          bitrate: ((t['bitrate'] as num?)?.toInt() ?? 0) > 0
              ? (t['bitrate'] as num).toInt()
              : song.bitrate,
        );
        final idx = deviceSongs.value.indexWhere((s) => s.sid == song.sid);
        if (idx >= 0) {
          final updated = List<Song>.from(deviceSongs.value);
          updated[idx] = enriched;
          deviceSongs.value = updated;
        }
        return enriched;
      }
    } catch (e) {
      debugPrint('[LocalMusic] failed to load tech info: $e');
    }
    return song;
  }

  static Future<String> _getNotifArtDir() async {
    if (_notifArtDir != null) return _notifArtDir!;
    if (Platform.isAndroid) {
      try {
        final d = await _channel.invokeMethod<String>('getNotifArtDir');
        if (d != null && d.isNotEmpty) {
          _notifArtDir = d;
          return d;
        }
      } catch (e) {
        debugPrint('[LocalMusic] getNotifArtDir failed: $e');
      }
    }
    final fallback =
        Directory('${Directory.systemTemp.path}/notif_art');
    if (!fallback.existsSync()) fallback.createSync(recursive: true);
    _notifArtDir = fallback.path;
    return _notifArtDir!;
  }

  static Future<Uri?> writeNotificationArtFile(Song song) async {
    final seq = ++_notifArtSeq;
    try {
      final uri = song.localUri;
      Uint8List? bytes;
      if (uri != null && uri.isNotEmpty) {
        bytes = getCachedArt(uri, fullRes: true);
      }
      if ((bytes == null || bytes.isEmpty) && uri != null && uri.isNotEmpty) {
        bytes = await loadArtForUri(uri, fullRes: true);
        if (seq != _notifArtSeq) return null;
      }
      if (bytes == null || bytes.isEmpty) {
        if (song.pictureBytes != null && song.pictureBytes!.isNotEmpty) {
          bytes = song.pictureBytes;
        } else if (uri != null && uri.isNotEmpty) {
          bytes = getCachedArt(uri, fullRes: false);
        }
      }
      if (bytes == null || bytes.isEmpty || seq != _notifArtSeq) return null;

      final dirPath = await _getNotifArtDir();
      if (seq != _notifArtSeq) return null;
      final dir = Directory(dirPath);
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }

      final safeId = song.sid.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final fileName = 'art_${safeId}_${bytes.length}.jpg';
      final targetPath = '$dirPath/$fileName';
      final targetFile = File(targetPath);

      if (!targetFile.existsSync() || targetFile.lengthSync() != bytes.length) {
        final tmpFile = File('$targetPath.part');
        await tmpFile.writeAsBytes(bytes, flush: true);
        if (seq != _notifArtSeq) {
          try {
            if (tmpFile.existsSync()) await tmpFile.delete();
          } catch (_) {}
          return null;
        }
        await tmpFile.rename(targetPath);
      }

      if (seq != _notifArtSeq) return null;
      for (final entity in dir.listSync()) {
        if (seq != _notifArtSeq) return null;
        if (entity is File && entity.path != targetFile.path) {
          try {
            entity.deleteSync();
          } catch (e) {
            debugPrint('[LocalMusic] failed to delete stale notif art: $e');
          }
        }
      }
      return seq == _notifArtSeq ? Uri.file(targetPath) : null;
    } catch (e) {
      debugPrint('[LocalMusic] writeNotificationArtFile failed: $e');
      return null;
    }
  }

  static Future<String> _getOfflineDir() async {
    if (_offlineDir != null) return _offlineDir!;
    if (Platform.isAndroid) {
      try {
        final d = await _channel.invokeMethod<String>('getOfflineDir');
        if (d != null && d.isNotEmpty) {
          _offlineDir = d;
          return d;
        }
      } catch (e) {
        debugPrint('[Offline] getOfflineDir failed: $e');
      }
    }
    final fallback =
        Directory('${Directory.systemTemp.path}/melodista_offline');
    if (!fallback.existsSync()) fallback.createSync(recursive: true);
    _offlineDir = fallback.path;
    return _offlineDir!;
  }

  static Future<int> getOfflineStorageBytes() async {
    var total = 0;
    for (final s in downloadedSongs.value) {
      if (s.localPath != null) {
        try {
          final f = File(s.localPath!);
          if (f.existsSync()) total += await f.length();
        } catch (e) {
          debugPrint('[Offline] failed to stat ${s.localPath}: $e');
        }
      }
    }
    return total;
  }

  static Future<void> clearAllDownloads() async {
    for (final s in downloadedSongs.value) {
      if (s.localPath != null) {
        try {
          final f = File(s.localPath!);
          if (f.existsSync()) await f.delete();
        } catch (e) {
          debugPrint('[Offline] failed to delete ${s.localPath}: $e');
        }
      }
    }
    downloadedSongs.value = [];
    await _saveDownloadsIndex();
  }

  static Future<void> _loadDownloadsIndex() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList('offline_downloads') ?? [];
      final list = <Song>[];
      for (final item in raw) {
        final s = Song.fromJson(jsonDecode(item) as Map<String, dynamic>);
        if (s.localPath != null && File(s.localPath!).existsSync()) {
          list.add(s);
        }
      }
      downloadedSongs.value = list;
    } catch (e) {
      debugPrint('[Offline] index load error: $e');
    }
  }

  static Future<void> _saveDownloadsIndex() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      'offline_downloads',
      downloadedSongs.value.map((s) => jsonEncode(s.toJson())).toList(),
    );
  }

  static Song? findOfflineCopy(String sid) {
    for (final s in downloadedSongs.value) {
      if (s.sid == sid && s.localPath != null && File(s.localPath!).existsSync()) {
        return s;
      }
    }
    return null;
  }

  static bool isDownloaded(String sid) => findOfflineCopy(sid) != null;

  static Future<bool> downloadSong(
    Song song, {
    String? quality,
  }) async {
    if (song.isLocal) return true;
    final chosen = quality ?? AppSettings.downloadQuality;
    final sid = song.sid;
    downloadProgress.value = {...downloadProgress.value, sid: 0.05};
    final client = http.Client();
    try {
      final dir = await _getOfflineDir();
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');
      final uri = Uri.parse('${Config.baseUrl}/play/${song.playId}').replace(
        queryParameters: {
          'token': ?token,
          'quality': chosen,
        },
      );
      final req = http.Request('GET', uri);
      if (token != null) req.headers['Authorization'] = 'Bearer $token';
      final res = await client.send(req).timeout(const Duration(seconds: 120));
      if (res.statusCode >= 400) {
        throw Exception('HTTP ${res.statusCode}');
      }

      final ext = chosen == 'original'
          ? (song.format ?? 'mp3').toLowerCase()
          : 'mp3';
      final safeId = song.playId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final filePath = '$dir/track_${safeId}_$chosen.$ext';
      final tmpFile = File('$filePath.part');
      final sink = tmpFile.openWrite();
      final total = res.contentLength ?? 0;
      var received = 0;

      await for (final chunk in res.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          downloadProgress.value = {
            ...downloadProgress.value,
            sid: (received / total).clamp(0.05, 0.99),
          };
        }
      }
      await sink.close();
      await tmpFile.rename(filePath);

      final saved = song.copyWith(
        localUri: Uri.file(filePath).toString(),
        localPath: filePath,
        format: ext.toUpperCase(),
        bitrate: chosen == 'original' ? song.bitrate : int.tryParse(chosen),
      );
      downloadedSongs.value = [
        saved,
        ...downloadedSongs.value.where((s) => s.sid != sid),
      ];
      await _saveDownloadsIndex();
      return true;
    } catch (e) {
      debugPrint('[Offline] download failed for ${song.name}: $e');
      return false;
    } finally {
      client.close();
      final next = Map<String, double>.from(downloadProgress.value);
      next.remove(sid);
      downloadProgress.value = next;
    }
  }

  static Future<void> removeDownload(String sid) async {
    final existing = findOfflineCopy(sid);
    if (existing?.localPath != null) {
      try {
        final f = File(existing!.localPath!);
        if (f.existsSync()) await f.delete();
      } catch (e) {
        debugPrint('[Offline] failed to delete ${existing!.localPath}: $e');
      }
    }
    downloadedSongs.value =
        downloadedSongs.value.where((s) => s.sid != sid).toList();
    await _saveDownloadsIndex();
  }

  static Future<void> _loadRecents() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList('recent_songs') ?? [];
      recentSongs.value = raw
          .map((e) => Song.fromJson(jsonDecode(e) as Map<String, dynamic>))
          .toList();
    } catch (e) {
      debugPrint('[LocalMusic] failed to load recents: $e');
    }
  }

  static Future<void> recordRecent(Song song) async {
    final updated = [
      song,
      ...recentSongs.value.where((s) => s.sid != song.sid),
    ].take(20).toList();
    recentSongs.value = updated;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        'recent_songs',
        updated.map((s) => jsonEncode(s.toJson())).toList(),
      );
    } catch (e) {
      debugPrint('[LocalMusic] failed to save recents: $e');
    }
  }

  static Future<void> _loadFavorites() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      favoriteSids.value = (prefs.getStringList('favorite_sids') ?? []).toSet();
    } catch (e) {
      debugPrint('[LocalMusic] failed to load favorites: $e');
    }
  }

  static bool isFavorite(String sid) => favoriteSids.value.contains(sid);

  static Future<bool> toggleFavorite(String sid) async {
    final next = Set<String>.from(favoriteSids.value);
    final added = !next.contains(sid);
    if (added) {
      next.add(sid);
    } else {
      next.remove(sid);
    }
    favoriteSids.value = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('favorite_sids', next.toList());
    } catch (e) {
      debugPrint('[LocalMusic] failed to save favorites: $e');
    }
    return added;
  }

  // Checks sidecar .lrc and embedded tags first, then backend server, then LRCLIB.
  static Future<String?> loadLocalLyrics(
    Song song, {
    bool forceRemote = false,
  }) async {
    if (!forceRemote) {
      final candidatePaths = <String>[];
      if (song.localPath != null && song.localPath!.isNotEmpty) {
        candidatePaths.add(song.localPath!);
      }
      if (song.localUri != null && song.localUri!.startsWith('file://')) {
        try {
          final filePath = Uri.parse(song.localUri!).toFilePath();
          if (filePath.isNotEmpty && !candidatePaths.contains(filePath)) {
            candidatePaths.add(filePath);
          }
        } catch (e) {
          debugPrint('[LocalLyrics] invalid file URI ${song.localUri}: $e');
        }
      }
      for (final p in candidatePaths) {
        final dot = p.lastIndexOf('.');
        final base = dot > 0 ? p.substring(0, dot) : p;
        final lrcFile = File('$base.lrc');
        if (lrcFile.existsSync()) {
          try {
            final txt = await lrcFile.readAsString();
            if (txt.trim().isNotEmpty) return txt.trim();
          } catch (e) {
            debugPrint('[LocalLyrics] failed to read $base.lrc: $e');
          }
        }
      }

      if (Platform.isAndroid) {
        try {
          final embedded = await _channel.invokeMethod<String>(
            'getEmbeddedLyrics',
            {'uri': song.localUri, 'path': song.localPath},
          );
          if (embedded != null && embedded.trim().isNotEmpty) {
            return embedded.trim();
          }
        } catch (e) {
          debugPrint('[LocalLyrics] getEmbeddedLyrics failed: $e');
        }
      }
    }

    if (!AppSettings.autoFetchLyrics) return null;

    final cleanTitle = song.name
        .replaceAll(RegExp(r'\s*\([^)]*\)\s*'), ' ')
        .replaceAll(RegExp(r'^\d+\s*[-._]?\s*'), '')
        .trim();
    final artist = (song.artist ?? '').trim();
    final album = (song.album ?? '').trim();

    if (AppSettings.localLyricsServerFallback) {
      try {
        final uri = Uri.parse('${Config.baseUrl}/lyrics/lookup').replace(
          queryParameters: {
            'title': cleanTitle,
            if (artist.isNotEmpty && artist != 'Unknown Artist')
              'artist': artist,
            if (album.isNotEmpty) 'album': album,
            if (song.duration != null && song.duration! > 0)
              'duration': '${song.duration}',
          },
        );
        final res = await Api.get(uri);
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          final lrc = (data['lyrics'] as String?)?.trim();
          if (lrc != null && lrc.isNotEmpty) return lrc;
        }
      } catch (e) {
        debugPrint('[LocalLyrics] server lookup failed: $e');
      }
    }

    try {
      final params = <String, String>{
        'track_name': cleanTitle,
        if (artist.isNotEmpty && artist != 'Unknown Artist')
          'artist_name': artist,
      };
      final uri = Uri.https('lrclib.net', '/api/search', params);
      final res = await http
          .get(uri, headers: {'User-Agent': 'Melodista/1.0'})
          .timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        final list = jsonDecode(res.body) as List;
        for (final item in list) {
          final synced = (item['syncedLyrics'] as String?)?.trim();
          if (synced != null && synced.isNotEmpty) return synced;
        }
        for (final item in list) {
          final plain = (item['plainLyrics'] as String?)?.trim();
          if (plain != null && plain.isNotEmpty) return plain;
        }
      }
    } catch (e) {
      debugPrint('[LocalLyrics] LRCLIB fallback failed: $e');
    }
    return null;
  }
}
