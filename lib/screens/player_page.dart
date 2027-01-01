import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../api.dart';
import '../equalizer_sheet.dart';
import '../main.dart';
import '../services/dsp_service.dart';
import '../services/local_music_service.dart';
import '../widgets/karaoke_lyrics.dart';
import '../widgets/poweramp_waveform.dart';
import '../widgets/queue_sheet.dart';
import '../widgets/song_tile.dart';

Route<T> powerampPlayerRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    opaque: true,
    transitionDuration: const Duration(milliseconds: 380),
    reverseTransitionDuration: const Duration(milliseconds: 300),
    pageBuilder: (context, animation, secondaryAnimation) => page,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curve = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      final slide = Tween<Offset>(
        begin: const Offset(0, 0.14),
        end: Offset.zero,
      ).animate(curve);
      final scale = Tween<double>(begin: 0.96, end: 1.0).animate(curve);
      return FadeTransition(
        opacity: curve,
        child: SlideTransition(
          position: slide,
          child: ScaleTransition(
            scale: scale,
            child: RepaintBoundary(child: child),
          ),
        ),
      );
    },
  );
}

class PlayerPage extends StatefulWidget {
  final String sid;
  final String name;
  final Uint8List? pictureBytes;
  final List<Song>? queue;
  final int queueIndex;

  const PlayerPage({
    super.key,
    required this.sid,
    required this.name,
    this.pictureBytes,
    this.queue,
    this.queueIndex = 0,
  });

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> with TickerProviderStateMixin {
  late final _drag = AnimationController.unbounded(vsync: this);
  late final _artSnapCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );
  late final _heartBurstCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 680),
  );
  bool _heartBurstActive = false;

  bool _canDragMinimize = false;
  bool _showLyrics = false;
  bool _loadingPlaylists = false;
  bool _loadingLyrics = false;
  List<Playlist> _playlists = [];

  // Finger-following horizontal artwork drag state
  double _artDragDx = 0;
  double _artDragStart = 0;
  bool _artFromEdge = false;
  double _artSwipeUpDy = 0;

  // Double-tap seek indicator
  bool _seekForward = true;
  bool _seekIndicatorVisible = false;
  Timer? _seekHideTimer;

  late String _sid = widget.sid;
  late String _currentName = widget.name;
  late Uint8List? _picture = widget.pictureBytes;
  String? _artist;
  String? _album;
  String? _quality;
  String? _plain;
  List<LyricLine> _lines = [];
  List<WordTimestamp> _wordTimestamps = const [];
  Color _ambient = const Color(0xFF141418);
  bool _isLocal = false;

  @override
  void initState() {
    super.initState();
    audio.current.addListener(_onSong);
    audio.error.addListener(_onError);
    AppSettings.revision.addListener(_onSettingsChanged);
    _artSnapCtrl.addListener(() {
      if (mounted) {
        setState(() {
          _artDragDx = _artDragStart * (1 - Curves.easeOutCubic.transform(_artSnapCtrl.value));
        });
      }
    });

    final queue = widget.queue ?? [];
    final initial = Song(
      sid: widget.sid,
      name: widget.name,
      pictureBytes: widget.pictureBytes,
    );
    final seedSong = (queue.isNotEmpty && widget.queueIndex >= 0 && widget.queueIndex < queue.length)
        ? queue[widget.queueIndex]
        : (audio.current.value?.sid == widget.sid ? audio.current.value! : initial);
    _sid = seedSong.sid;
    _currentName = seedSong.name;
    _artist = seedSong.artist;
    _album = seedSong.album;
    _isLocal = seedSong.isLocal;
    _quality = _buildSpecLabel(seedSong);
    if (seedSong.pictureBytes != null && seedSong.pictureBytes!.isNotEmpty) {
      _picture = seedSong.pictureBytes;
    } else if (seedSong.isLocal && seedSong.localUri != null) {
      _picture = LocalMusicService.getCachedArt(seedSong.localUri!, fullRes: true) ??
          LocalMusicService.getCachedArt(seedSong.localUri!);
    }

    // Start audio, palette & metadata after the first frame paints so route open hits 120fps immediately
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        audio.playQueue(
          queue.isEmpty ? [initial] : queue,
          queue.isEmpty ? 0 : widget.queueIndex,
        ),
      );
      _tint();
      _loadMetadata(seedSong);
    });
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    _tint();
    setState(() {});
  }

  void _onSong() {
    final s = audio.current.value;
    if (s != null && s.sid != _sid) _show(s);
  }

  void _show(Song? song) {
    if (song == null || !mounted) return;
    final isNewSong = song.sid != _sid;
    setState(() {
      _artDragDx = 0;
      _sid = song.sid;
      _currentName = song.name;
      _artist = song.artist;
      _album = song.album;
      if (song.pictureBytes != null && song.pictureBytes!.isNotEmpty) {
        _picture = song.pictureBytes;
      } else if (song.isLocal && song.localUri != null) {
        _picture = LocalMusicService.getCachedArt(song.localUri!, fullRes: true) ??
            LocalMusicService.getCachedArt(song.localUri!);
      } else if (isNewSong && song.isLocal) {
        _picture = null;
      }
      _isLocal = song.isLocal;
      _quality = _buildSpecLabel(song);
      _plain = null;
      _lines = [];
      _wordTimestamps = const [];
    });
    _tint();
    _loadMetadata(song);
  }

  String? _buildSpecLabel(Song song) {
    final spec = song.techSpecLabel;
    if (spec.isNotEmpty) return spec;
    if (song.isLocal) return 'LOCAL • ${song.format ?? "AUDIO"}';
    return null;
  }

  Future<void> _tint() async {
    final intensity = AppSettings.ambientIntensity;
    if (intensity <= 0.01) {
      if (mounted) setState(() => _ambient = Colors.black);
      return;
    }
    final bytes = _picture;
    ImageProvider? provider;
    if (bytes != null) {
      provider = ResizeImage(MemoryImage(bytes), width: 32, height: 32);
    } else if (!_isLocal) {
      provider = ResizeImage(
        NetworkImage('${Config.baseUrl}/cover/${_decodePlayId(_sid)}?thumb=1'),
        width: 32,
        height: 32,
      );
    }
    if (provider == null) {
      if (mounted) setState(() => _ambient = const Color(0xFF141418));
      return;
    }
    try {
      final scheme = await ColorScheme.fromImageProvider(
        provider: provider,
        brightness: Brightness.dark,
      );
      if (mounted) {
        setState(() {
          _ambient = Color.lerp(
            Colors.black,
            scheme.primaryContainer,
            intensity,
          )!;
        });
      }
    } catch (e) {
      debugPrint('[Player] failed to extract ambient color: $e');
    }
  }

  String _decodePlayId(String sid) {
    try {
      return int.parse(utf8.decode(base64.decode(sid))).toString();
    } catch (_) {
      return sid;
    }
  }

  Future<({String? lyrics, List<WordTimestamp> words})?> _lookupServerLyrics(
    Song song,
  ) async {
    try {
      final cleanTitle = song.name
          .replaceAll(RegExp(r'\s*\([^)]*\)\s*'), ' ')
          .replaceAll(RegExp(r'^\d+\s*[-._]?\s*'), '')
          .trim();
      final artist = (song.artist ?? _artist ?? '').trim();
      final album = (song.album ?? _album ?? '').trim();
      if (cleanTitle.isEmpty) return null;

      final uri = Uri.parse('${Config.baseUrl}/lyrics/lookup').replace(
        queryParameters: {
          'title': cleanTitle,
          if (artist.isNotEmpty && artist != 'Unknown Artist') 'artist': artist,
          if (album.isNotEmpty) 'album': album,
          if (song.duration != null && song.duration! > 0)
            'duration': '${song.duration}',
        },
      );
      final res = await Api.get(uri);
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final rawLyrics = (data['lyrics'] as String?)?.trim();
      final rawWt = data['word_timestamps'] as List?;
      return (lyrics: rawLyrics, words: parseWordTimestamps(rawWt));
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadMetadata(
    Song song, {
    bool refreshLyrics = false,
  }) async {
    final sid = song.sid;
    if (song.isLocal && song.localUri != null && song.localUri!.isNotEmpty) {
      LocalMusicService.loadArtForUri(song.localUri!, fullRes: true)
          .then((art) {
        if (!mounted || sid != _sid) return;
        if (art != null && art.isNotEmpty) {
          setState(() => _picture = art);
          _tint();
        }
      });
    }
    final hasLocalFile =
        (song.localPath != null && song.localPath!.isNotEmpty) ||
            (song.localUri != null && song.localUri!.isNotEmpty);
    if (hasLocalFile && !refreshLyrics) {
      final localLrc = await LocalMusicService.loadLocalLyrics(song);
      if (!mounted || sid != _sid) return;
      if (localLrc != null && localLrc.trim().isNotEmpty) {
        final localLines = buildLyricLines(localLrc);
        setState(() {
          _loadingLyrics = false;
          _plain = localLrc;
          _wordTimestamps = const [];
          _lines = localLines;
        });
        if (song.isLocal) return;
      }
    }
    if (song.isLocal) {
      final enriched = await LocalMusicService.loadTechInfo(song);
      if (!mounted || sid != _sid) return;
      setState(() {
        _quality = _buildSpecLabel(enriched);
        _loadingLyrics = true;
      });
      final lrc = await LocalMusicService.loadLocalLyrics(
        enriched,
        forceRemote: refreshLyrics,
      );
      if (!mounted || sid != _sid) return;
      final initialLines = buildLyricLines(lrc ?? '');
      setState(() {
        _loadingLyrics = false;
        _plain = lrc;
        _wordTimestamps = const [];
        _lines = initialLines;
      });

      final needsServerWords = AppSettings.localLyricsServerFallback &&
          AppSettings.autoFetchLyrics &&
          (initialLines.isEmpty || initialLines.every((l) => l.words.isEmpty));
      if (needsServerWords) {
        final lookup = await _lookupServerLyrics(enriched);
        if (!mounted || sid != _sid || lookup == null) return;
        final lookupHasSynced =
            lookup.lyrics != null && parseLrc(lookup.lyrics!).isNotEmpty;
        if (lookup.words.isNotEmpty ||
            (initialLines.isEmpty && lookupHasSynced) ||
            ((_plain == null || _plain!.trim().isEmpty) &&
                lookup.lyrics != null &&
                lookup.lyrics!.isNotEmpty)) {
          final effectiveText = (initialLines.isEmpty && lookupHasSynced)
              ? lookup.lyrics!
              : ((_plain != null && _plain!.trim().isNotEmpty)
                  ? _plain!
                  : (lookup.lyrics ?? ''));
          setState(() {
            _plain = effectiveText;
            _wordTimestamps = lookup.words;
            _lines = buildLyricLines(
              effectiveText,
              wordTimestamps: lookup.words,
            );
          });
        }
      }
      return;
    }

    try {
      if (refreshLyrics) setState(() => _loadingLyrics = true);
      final res = await Api.get(
        Uri.parse('${Config.baseUrl}/song').replace(
          queryParameters: {
            'sid': sid,
            if (refreshLyrics) 'refresh_lyrics': 'true',
          },
        ),
      );
      if (res.statusCode != 200 || !mounted || sid != _sid) {
        if (mounted) setState(() => _loadingLyrics = false);
        return;
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final updatedSong = song.copyWith(
        artist: data['artist'] as String?,
        album: data['album'] as String?,
        bitrate: (data['bitrate'] as num?)?.toInt(),
        sampleRate: (data['sample_rate'] as num?)?.toInt(),
        bitsPerSample: (data['bits_per_sample'] as num?)?.toInt(),
        format: data['format'] as String?,
      );
      final offline = LocalMusicService.isDownloaded(sid);
      var rawLyrics = data['lyrics'] as String?;
      var parsedWt = parseWordTimestamps(data['word_timestamps'] as List?);

      if ((rawLyrics == null || rawLyrics.trim().isEmpty) &&
          AppSettings.autoFetchLyrics) {
        final lookup = await _lookupServerLyrics(updatedSong);
        if (!mounted || sid != _sid) return;
        if (lookup != null) {
          rawLyrics ??= lookup.lyrics;
          if (parsedWt.isEmpty) parsedWt = lookup.words;
        }
      }

      setState(() {
        _loadingLyrics = false;
        if (data['picture'] is String && (data['picture'] as String).isNotEmpty) {
          try {
            final decoded = base64Decode(data['picture'] as String);
            if (decoded.isNotEmpty) _picture = decoded;
          } catch (e) {
            debugPrint('[Player] failed to decode cover image: $e');
          }
        }
        _artist = updatedSong.artist ?? _artist;
        _album = updatedSong.album ?? _album;
        final spec = updatedSong.techSpecLabel;
        _quality = offline && spec.isNotEmpty
            ? 'OFFLINE • $spec'
            : (spec.isNotEmpty ? spec : null);
        _plain = rawLyrics;
        _wordTimestamps = parsedWt;
        _lines = buildLyricLines(rawLyrics ?? '', wordTimestamps: parsedWt);
      });
      _tint();
    } catch (e) {
      if (mounted) setState(() => _loadingLyrics = false);
      debugPrint('metadata: $e');
    }
  }

  void _onError() {
    final message = audio.error.value;
    if (message == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(label: 'Retry', onPressed: audio.retry),
      ),
    );
  }

  Future<List<Playlist>> fetchPlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('token');
    if (token == null) return [];
    final res = await Api.get(
      Uri.parse("${Config.baseUrl}/playlists?token=$token"),
    );
    if (res.statusCode != 200) return [];
    final data = jsonDecode(res.body) as List;
    return data.map((e) => Playlist.fromJson(e)).toList();
  }

  Future<void> createPlaylist(String name) async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('token');
    if (token == null) return;
    await Api.post(
      Uri.parse(
        "${Config.baseUrl}/playlists/create?token=$token&name=${Uri.encodeComponent(name)}",
      ),
    );
  }

  Future<void> addSongToPlaylist(int playlistId) async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('token');
    if (token == null) return;
    final res = await Api.post(
      Uri.parse(
        "${Config.baseUrl}/playlists/$playlistId/add?token=$token&sid=$_sid&song_name=${Uri.encodeComponent(_currentName)}",
      ),
    );
    if (res.statusCode == 200 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Added to playlist"),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _showPlaylistSheet() async {
    if (_isLocal) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Server playlists are for streamed tracks'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    setState(() => _loadingPlaylists = true);
    _playlists = await fetchPlaylists();
    if (mounted) setState(() => _loadingPlaylists = false);
    if (!mounted) return;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0A0A0E),
      barrierColor: Colors.black.withValues(alpha: 0.85),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => StatefulBuilder(
        builder: (context, setModalState) => Padding(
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
                if (_loadingPlaylists)
                  const Padding(
                    padding: EdgeInsets.all(28),
                    child: CircularProgressIndicator(color: Colors.white),
                  )
                else if (_playlists.isEmpty)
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
                      itemCount: _playlists.length,
                      itemBuilder: (_, i) {
                        final p = _playlists[i];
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
                              final navigator = Navigator.of(context);
                              await addSongToPlaylist(p.id);
                              if (mounted) navigator.pop();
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
                          context: context,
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
                                    await createPlaylist(name);
                                    final updated = await fetchPlaylists();
                                    if (mounted) {
                                      setState(() => _playlists = updated);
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

  @override
  void dispose() {
    AppSettings.revision.removeListener(_onSettingsChanged);
    audio.current.removeListener(_onSong);
    audio.error.removeListener(_onError);
    _seekHideTimer?.cancel();
    _drag.dispose();
    _artSnapCtrl.dispose();
    _heartBurstCtrl.dispose();
    super.dispose();
  }

  void _triggerHeartBurst() {
    HapticFeedback.mediumImpact();
    setState(() => _heartBurstActive = true);
    _heartBurstCtrl.forward(from: 0).whenComplete(() {
      if (mounted) setState(() => _heartBurstActive = false);
    });
  }

  void _seekBy(int seconds) {
    final end = audio.duration ?? Duration.zero;
    final ms = (audio.position.inMilliseconds + seconds * 1000)
        .clamp(0, end.inMilliseconds);
    audio.seek(Duration(milliseconds: ms));
  }

  void _triggerDoubleTapSeek(bool forward) {
    _seekForward = forward;
    final step = AppSettings.doubleTapSeekSec;
    _seekBy(forward ? step : -step);
    _seekHideTimer?.cancel();
    setState(() => _seekIndicatorVisible = true);
    _seekHideTimer = Timer(const Duration(milliseconds: 620), () {
      if (mounted) setState(() => _seekIndicatorVisible = false);
    });
  }

  void _sheet(Widget child) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black.withValues(alpha: 0.8),
        builder: (_) => child,
      );

  void _equalizer() => _sheet(EqualizerSheet(accent: _ambient));
  void _queue() => _sheet(const QueueSheet());

  void _sleepTimer() => _sheet(
        Container(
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

  Future<void> _downloadOffline() async {
    final active = audio.current.value;
    if (active == null || active.isLocal) return;
    if (LocalMusicService.isDownloaded(active.sid)) {
      await LocalMusicService.removeDownload(active.sid);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Removed offline copy'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }
    await showDownloadQualitySheet(
      context,
      active.copyWith(
        artist: _artist,
        album: _album,
        pictureBytes: _picture,
      ),
    );
  }

  Widget _buildArtImage() {
    if (_picture != null && _picture!.isNotEmpty) {
      return Image.memory(
        _picture!,
        key: ValueKey('mem_${_sid}_${_picture.hashCode}'),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => Container(
          color: const Color(0xFF0E0E12),
          child: const Icon(
            Icons.music_note_rounded,
            size: 84,
            color: Colors.white24,
          ),
        ),
      );
    }
    if (!_isLocal) {
      return Image.network(
        '${Config.baseUrl}/cover/${_decodePlayId(_sid)}',
        key: ValueKey('net_$_sid'),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => Container(
          color: const Color(0xFF0E0E12),
          child: const Icon(
            Icons.music_note_rounded,
            size: 84,
            color: Colors.white24,
          ),
        ),
      );
    }
    return Container(
      key: ValueKey('empty_$_sid'),
      color: const Color(0xFF0E0E12),
      child: const Icon(
        Icons.music_note_rounded,
        size: 84,
        color: Colors.white24,
      ),
    );
  }

  /// Finger-following horizontal track skip + swipe-up-to-open-lyrics artwork card.
  Widget _artworkCard(double cardWidth) {
    final screenW = MediaQuery.sizeOf(context).width;
    final norm = (_artDragDx / max(1.0, cardWidth)).clamp(-1.0, 1.0);
    final tilt = norm * 0.06;
    final scale = 1.0 - (norm.abs() * 0.08);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTapDown: (d) => _seekForward = d.localPosition.dx > cardWidth / 2,
      onDoubleTap: () => _triggerDoubleTapSeek(_seekForward),
      onHorizontalDragStart: AppSettings.swipeToSkip
          ? (d) {
              _artSnapCtrl.stop();
              _artFromEdge = d.globalPosition.dx < 24 ||
                  d.globalPosition.dx > screenW - 24;
              _artDragDx = 0;
            }
          : null,
      onHorizontalDragUpdate: AppSettings.swipeToSkip
          ? (d) {
              if (_artFromEdge) return;
              setState(() => _artDragDx += d.delta.dx);
            }
          : null,
      onHorizontalDragEnd: AppSettings.swipeToSkip
          ? (d) {
              if (_artFromEdge) return;
              final v = d.primaryVelocity ?? 0;
              final threshold = cardWidth * AppSettings.swipeThresholdFraction;
              final committed =
                  _artDragDx.abs() >= threshold || (v.abs() >= 520 && _artDragDx.abs() > 24);
              if (committed) {
                if (_artDragDx < 0 || v < -520) {
                  audio.skipToNext();
                } else {
                  audio.skipToPrevious();
                }
              } else {
                _artDragStart = _artDragDx;
                _artSnapCtrl.forward(from: 0);
              }
            }
          : null,
      onVerticalDragStart: (_) {
        _artSwipeUpDy = 0;
        _canDragMinimize = true;
      },
      onVerticalDragUpdate: (d) {
        _artSwipeUpDy += d.delta.dy;
        if (_artSwipeUpDy > 0) {
          _drag.value = max(0, _drag.value + d.delta.dy);
        }
      },
      onVerticalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (AppSettings.swipeUpLyrics && (_artSwipeUpDy < -44 || v < -340)) {
          _drag.value = 0;
          setState(() => _showLyrics = true);
        } else if (_drag.value > 96 || (_drag.value > 20 && v > 480)) {
          Navigator.pop(context);
        } else if (_drag.value > 0) {
          _drag.animateWith(
            SpringSimulation(
              const SpringDescription(mass: 1, stiffness: 420, damping: 34),
              _drag.value,
              0,
              v,
            ),
          );
        }
        _artSwipeUpDy = 0;
      },
      child: Transform.translate(
        offset: Offset(_artDragDx, 0),
        child: Transform.rotate(
          angle: tilt,
          child: Transform.scale(
            scale: scale,
            child: Hero(
              tag: 'hero_art_$_sid',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(26),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFF0A0A0E),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.10),
                    ),
                    borderRadius: BorderRadius.circular(26),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _buildArtImage(),
                      // Subtle bottom gradient + clean "Lyrics" swipe hint
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 68,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.65),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: 10,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: GestureDetector(
                            onTap: () => setState(() => _showLyrics = true),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.55),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.14),
                                ),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.keyboard_arrow_up_rounded,
                                    color: Colors.white70,
                                    size: 16,
                                  ),
                                  SizedBox(width: 4),
                                  Text(
                                    'LYRICS',
                                    style: TextStyle(
                                      color: Colors.white70,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 1.4,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: _seekIndicatorVisible ? 1 : 0,
                          duration: const Duration(milliseconds: 160),
                          child: Align(
                            alignment: Alignment(
                              _seekForward ? 0.65 : -0.65,
                              0,
                            ),
                            child: AnimatedScale(
                              scale: _seekIndicatorVisible ? 1.0 : 0.72,
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeOutBack,
                              child: Container(
                                width: 92,
                                height: 92,
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.70),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.25),
                                  ),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      _seekForward
                                          ? Icons.fast_forward_rounded
                                          : Icons.fast_rewind_rounded,
                                      color: Colors.white,
                                      size: 28,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${AppSettings.doubleTapSeekSec}s',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _topHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(
              Icons.keyboard_arrow_down_rounded,
              color: Colors.white70,
              size: 28,
            ),
            onPressed: () => Navigator.pop(context),
          ),
          Expanded(
            child: Column(
              children: [
                Container(
                  width: 36,
                  height: 3.5,
                  margin: const EdgeInsets.only(bottom: 5),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Text(
                  (_album ?? (_isLocal ? 'ON DEVICE' : 'MELODISTA')).toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white60,
                    fontSize: 10.5,
                    letterSpacing: 1.6,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Queue',
            icon: const Icon(Icons.queue_music_rounded, color: Colors.white70),
            onPressed: _queue,
          ),
        ],
      ),
    );
  }

  /// Melodista editorial track title row + quick Favorite, Download & Playlist actions
  Widget _titleAndActions() {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _currentName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: AppSettings.playerTitleSize,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                _artist ?? 'Unknown Artist',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.65),
                  fontSize: (AppSettings.playerTitleSize * 0.62).clamp(12.0, 18.0),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        ValueListenableBuilder<Set<String>>(
          valueListenable: LocalMusicService.favoriteSids,
          builder: (_, favs, _) {
            final fav = favs.contains(_sid);
            return IconButton(
              icon: AnimatedScale(
                scale: fav ? 1.15 : 1.0,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutBack,
                child: Icon(
                  fav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: fav ? Colors.redAccent : Colors.white70,
                ),
              ),
              onPressed: () {
                final willFav = !fav;
                LocalMusicService.toggleFavorite(_sid);
                if (willFav) _triggerHeartBurst();
              },
            );
          },
        ),
        if (!_isLocal)
          ValueListenableBuilder<Map<String, double>>(
            valueListenable: LocalMusicService.downloadProgress,
            builder: (_, prog, _) {
              final p = prog[_sid];
              if (p != null) {
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(
                      value: p,
                      color: Colors.white,
                      strokeWidth: 2,
                    ),
                  ),
                );
              }
              return ValueListenableBuilder<List<Song>>(
                valueListenable: LocalMusicService.downloadedSongs,
                builder: (_, _, _) {
                  final saved = LocalMusicService.isDownloaded(_sid);
                  return IconButton(
                    icon: Icon(
                      saved
                          ? Icons.offline_pin_rounded
                          : Icons.download_rounded,
                      color: saved ? Colors.white : Colors.white70,
                    ),
                    onPressed: _downloadOffline,
                  );
                },
              );
            },
          ),
        if (!_isLocal)
          IconButton(
            icon: const Icon(Icons.playlist_add_rounded, color: Colors.white70),
            onPressed: _showPlaylistSheet,
          ),
      ],
    );
  }

  /// Standalone moving 45s waveform + spacious Melodista transport buttons below it.
  Widget _waveformAndTransport() {
    return StreamBuilder<Duration>(
      stream: audio.positionStream,
      builder: (context, snapshot) => StreamBuilder<PlayerState>(
        stream: audio.playerStateStream,
        builder: (context, state) {
          final processing = state.data?.processingState;
          final buffering = processing == ProcessingState.loading ||
              processing == ProcessingState.buffering;
          final playing = audio.playing;
          final step = AppSettings.doubleTapSeekSec;

          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MelodistaMovingWave(
                seed: _sid,
                position: snapshot.data ?? Duration.zero,
                duration: audio.duration ?? Duration.zero,
                isPlaying: playing,
                onSeek: audio.seek,
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    icon: const Icon(
                      Icons.replay_10_rounded,
                      color: Colors.white70,
                      size: 26,
                    ),
                    onPressed: () => _seekBy(-step),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.skip_previous_rounded,
                      color: Colors.white,
                      size: 34,
                    ),
                    onPressed: audio.skipToPrevious,
                  ),
                  GestureDetector(
                    onTap: () => playing ? audio.pause() : audio.play(),
                    child: Container(
                      width: 66,
                      height: 66,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.white.withValues(alpha: 0.18),
                            blurRadius: 18,
                          ),
                        ],
                      ),
                      child: buffering
                          ? const Padding(
                              padding: EdgeInsets.all(20),
                              child: CircularProgressIndicator(
                                color: Colors.black,
                                strokeWidth: 2.6,
                              ),
                            )
                          : AnimatedSwitcher(
                              duration: const Duration(milliseconds: 180),
                              transitionBuilder: (child, anim) =>
                                  ScaleTransition(scale: anim, child: child),
                              child: Icon(
                                playing
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                key: ValueKey<bool>(playing),
                                color: Colors.black,
                                size: 36,
                              ),
                            ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.skip_next_rounded,
                      color: Colors.white,
                      size: 34,
                    ),
                    onPressed: audio.skipToNext,
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.forward_10_rounded,
                      color: Colors.white70,
                      size: 26,
                    ),
                    onPressed: () => _seekBy(step),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _utilityDock() {
    final repeat = audio.repeat;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.36),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Row(
        children: [
          ValueListenableBuilder<bool>(
            valueListenable: audio.dsp.eqEnabled,
            builder: (_, eqOn, _) => IconButton(
              icon: Icon(
                Icons.graphic_eq_rounded,
                color: AppSettings.bitPerfect
                    ? Colors.amberAccent
                    : (eqOn ? Colors.white : Colors.white54),
                size: 21,
              ),
              onPressed: _equalizer,
            ),
          ),
          ValueListenableBuilder<Duration?>(
            valueListenable: audio.sleepRemaining,
            builder: (_, left, _) => ValueListenableBuilder<bool>(
              valueListenable: audio.sleepAtTrackEnd,
              builder: (_, endTrack, _) {
                final on = endTrack || left != null;
                return IconButton(
                  icon: Icon(
                    Icons.timer_outlined,
                    color: on ? Colors.white : Colors.white54,
                    size: 21,
                  ),
                  onPressed: _sleepTimer,
                );
              },
            ),
          ),
          Expanded(
            child: ValueListenableBuilder<AudioOutputInfo?>(
              valueListenable: audio.dsp.outputInfo,
              builder: (_, info, _) {
                final bpActive =
                    info?.bitPerfectActive ?? AppSettings.bitPerfect;
                final routeTag = (info?.usbDacConnected == true)
                    ? 'USB DAC • '
                    : (info != null && info.btCodecLabel.isNotEmpty
                        ? '${info.btCodecLabel.split(" • ").first} • '
                        : '');
                return Center(
                  child: (AppSettings.showQualityBadge &&
                          (_quality != null || bpActive))
                      ? Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: bpActive
                                ? Colors.amber.withValues(alpha: 0.14)
                                : Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            bpActive
                                ? 'BIT-PERFECT • $routeTag${_quality ?? "${(info?.activeSampleRate ?? 44100) ~/ 1000}kHz"}'
                                : '$routeTag${_quality ?? ""}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: bpActive
                                  ? Colors.amberAccent
                                  : Colors.white70,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.5,
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                );
              },
            ),
          ),
          IconButton(
            icon: Icon(
              repeat == AudioServiceRepeatMode.one
                  ? Icons.repeat_one_rounded
                  : Icons.repeat_rounded,
              color: repeat != AudioServiceRepeatMode.none
                  ? Colors.white
                  : Colors.white54,
              size: 21,
            ),
            onPressed: () async {
              const modes = [
                AudioServiceRepeatMode.none,
                AudioServiceRepeatMode.all,
                AudioServiceRepeatMode.one,
              ];
              await audio.setRepeatMode(modes[(modes.indexOf(repeat) + 1) % 3]);
              if (mounted) setState(() {});
            },
          ),
          IconButton(
            icon: Icon(
              Icons.shuffle_rounded,
              color: audio.shuffled ? Colors.white : Colors.white54,
              size: 21,
            ),
            onPressed: () async {
              await audio.setShuffleMode(
                audio.shuffled
                    ? AudioServiceShuffleMode.none
                    : AudioServiceShuffleMode.all,
              );
              if (mounted) setState(() {});
            },
          ),
        ],
      ),
    );
  }

  /// Waterfall mode: huge full-bleed artwork extending down behind the lower controls
  Widget _waterfallArtwork(double width, double height) {
    final screenW = MediaQuery.sizeOf(context).width;
    final norm = (_artDragDx / max(1.0, width)).clamp(-1.0, 1.0);
    final tilt = norm * 0.04;
    final scale = 1.0 - (norm.abs() * 0.05);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTapDown: (d) => _seekForward = d.localPosition.dx > width / 2,
      onDoubleTap: () => _triggerDoubleTapSeek(_seekForward),
      onHorizontalDragStart: AppSettings.swipeToSkip
          ? (d) {
              _artSnapCtrl.stop();
              _artFromEdge = d.globalPosition.dx < 24 ||
                  d.globalPosition.dx > screenW - 24;
              _artDragDx = 0;
            }
          : null,
      onHorizontalDragUpdate: AppSettings.swipeToSkip
          ? (d) {
              if (_artFromEdge) return;
              setState(() => _artDragDx += d.delta.dx);
            }
          : null,
      onHorizontalDragEnd: AppSettings.swipeToSkip
          ? (d) {
              if (_artFromEdge) return;
              final v = d.primaryVelocity ?? 0;
              final threshold = width * AppSettings.swipeThresholdFraction;
              final committed = _artDragDx.abs() >= threshold ||
                  (v.abs() >= 520 && _artDragDx.abs() > 24);
              if (committed) {
                if (_artDragDx < 0 || v < -520) {
                  audio.skipToNext();
                } else {
                  audio.skipToPrevious();
                }
              } else {
                _artDragStart = _artDragDx;
                _artSnapCtrl.forward(from: 0);
              }
            }
          : null,
      onVerticalDragStart: (_) {
        _artSwipeUpDy = 0;
        _canDragMinimize = true;
      },
      onVerticalDragUpdate: (d) {
        _artSwipeUpDy += d.delta.dy;
        if (_artSwipeUpDy > 0) {
          _drag.value = max(0, _drag.value + d.delta.dy);
        }
      },
      onVerticalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (AppSettings.swipeUpLyrics && (_artSwipeUpDy < -44 || v < -340)) {
          _drag.value = 0;
          setState(() => _showLyrics = true);
        } else if (_drag.value > 96 || (_drag.value > 20 && v > 480)) {
          Navigator.pop(context);
        } else if (_drag.value > 0) {
          _drag.animateWith(
            SpringSimulation(
              const SpringDescription(mass: 1, stiffness: 420, damping: 34),
              _drag.value,
              0,
              v,
            ),
          );
        }
        _artSwipeUpDy = 0;
      },
      child: Transform.translate(
        offset: Offset(_artDragDx, 0),
        child: Transform.rotate(
          angle: tilt,
          child: Transform.scale(
            scale: scale,
            child: RepaintBoundary(
              child: ShaderMask(
                shaderCallback: (rect) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.0, 0.48, 0.78, 1.0],
                  colors: [
                    Colors.white,
                    Colors.white,
                    Color(0x88FFFFFF),
                    Colors.transparent,
                  ],
                ).createShader(rect),
                blendMode: BlendMode.dstIn,
                child: SizedBox(
                  width: width,
                  height: height,
                  child: _buildArtImage(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPlayerBody(BoxConstraints box, bool isLandscape) {
    if (isLandscape) {
      final artSize = min(box.maxHeight - 64, box.maxWidth * 0.42);
      return Column(
        children: [
          _topHeader(),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
              child: Row(
                children: [
                  SizedBox(
                    width: artSize,
                    height: artSize,
                    child: _artworkCard(artSize),
                  ),
                  const SizedBox(width: 24),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _titleAndActions(),
                        _waveformAndTransport(),
                        _utilityDock(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    // Portrait waterfall layout: huge edge-to-edge art flows behind the lower controls
    final waterfallH = box.maxHeight * 0.74;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Huge waterfall album artwork extending down behind title & transport
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: waterfallH,
          child: _waterfallArtwork(box.maxWidth, waterfallH),
        ),
        // Double-tap seek visual indicator centered over upper artwork
        IgnorePointer(
          child: AnimatedOpacity(
            opacity: _seekIndicatorVisible ? 1 : 0,
            duration: const Duration(milliseconds: 160),
            child: Align(
              alignment: Alignment(_seekForward ? 0.65 : -0.65, -0.35),
              child: AnimatedScale(
                scale: _seekIndicatorVisible ? 1.0 : 0.72,
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutBack,
                child: Container(
                  width: 92,
                  height: 92,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.65),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        _seekForward
                            ? Icons.fast_forward_rounded
                            : Icons.fast_rewind_rounded,
                        color: Colors.white,
                        size: 28,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${AppSettings.doubleTapSeekSec}s',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        // Foreground UI floating seamlessly over the waterfall fade
        SafeArea(
          child: Column(
            children: [
              _topHeader(),
              const Spacer(),
              GestureDetector(
                onTap: () => setState(() => _showLyrics = true),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.32),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.16),
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.keyboard_arrow_up_rounded,
                        color: Colors.white,
                        size: 16,
                      ),
                      SizedBox(width: 4),
                      Text(
                        'LYRICS',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: _titleAndActions(),
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: _waveformAndTransport(),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: _utilityDock(),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;

    return PopScope(
      canPop: !_showLyrics,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _showLyrics) {
          setState(() => _showLyrics = false);
        }
      },
      child: GestureDetector(
        onVerticalDragStart: _showLyrics
            ? null
            : (d) => _canDragMinimize =
                d.globalPosition.dy < MediaQuery.sizeOf(context).height * 0.52,
        onVerticalDragUpdate: _showLyrics
            ? null
            : (d) {
                if (_canDragMinimize) {
                  _drag.value = max(0, _drag.value + d.delta.dy);
                }
              },
        onVerticalDragEnd: _showLyrics
            ? null
            : (d) {
                if (!_canDragMinimize) return;
                final velocity = d.primaryVelocity ?? 0;
                if (_drag.value > 96 || (_drag.value > 20 && velocity > 480)) {
                  Navigator.pop(context);
                } else {
                  _drag.animateWith(
                    SpringSimulation(
                      const SpringDescription(
                        mass: 1,
                        stiffness: 420,
                        damping: 34,
                      ),
                      _drag.value,
                      0,
                      velocity,
                    ),
                  );
                }
              },
        child: AnimatedBuilder(
          animation: _drag,
          builder: (context, child) {
            final y = max(0.0, _drag.value - 18);
            return Transform.translate(
              offset: Offset(0, y),
              child: Transform.scale(
                scale: 1 - min(0.12, y / 2200),
                child: child,
              ),
            );
          },
          child: Scaffold(
            backgroundColor: Colors.black,
            body: Stack(
              fit: StackFit.expand,
              children: [
                // 1. Main Player Surface (fast pre-scaled smudged album-art aura + waterfall artwork)
                Visibility(
                  visible: !_showLyrics,
                  maintainState: true,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if ((_picture != null && _picture!.isNotEmpty) || !_isLocal)
                        Positioned.fill(
                          child: RepaintBoundary(
                            child: FittedBox(
                              fit: BoxFit.cover,
                              clipBehavior: Clip.hardEdge,
                              child: SizedBox(
                                width: 96,
                                height: 180,
                                child: ImageFiltered(
                                  imageFilter: ImageFilter.blur(
                                    sigmaX: 12,
                                    sigmaY: 12,
                                    tileMode: TileMode.mirror,
                                  ),
                                  child: (_picture != null && _picture!.isNotEmpty)
                                      ? Image.memory(
                                          _picture!,
                                          cacheWidth: 64,
                                          fit: BoxFit.cover,
                                          gaplessPlayback: true,
                                        )
                                      : Image.network(
                                          '${Config.baseUrl}/cover/${_decodePlayId(_sid)}?thumb=1',
                                          cacheWidth: 64,
                                          fit: BoxFit.cover,
                                          gaplessPlayback: true,
                                          errorBuilder: (_, _, _) =>
                                              const SizedBox.shrink(),
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      // Light, airy frosted smudge veil so album colors glow gently behind everything
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: const [0.0, 0.45, 0.85, 1.0],
                            colors: [
                              _ambient.withValues(alpha: 0.22),
                              Color.lerp(_ambient, const Color(0xFF1A1A22), 0.45)!
                                  .withValues(alpha: 0.38),
                              Colors.black.withValues(alpha: 0.54),
                              Colors.black.withValues(alpha: 0.72),
                            ],
                          ),
                        ),
                        child: LayoutBuilder(
                          builder: (context, box) => isLandscape
                              ? SafeArea(child: _buildPlayerBody(box, true))
                              : _buildPlayerBody(box, false),
                        ),
                      ),
                    ],
                  ),
                ),

                // 1b. Big Favorite Heart Burst Overlay
                if (_heartBurstActive)
                  IgnorePointer(
                    child: AnimatedBuilder(
                      animation: _heartBurstCtrl,
                      builder: (context, _) {
                        final t = _heartBurstCtrl.value;
                        final scale = t < 0.35
                            ? Curves.easeOutBack.transform(t / 0.35) * 1.25
                            : 1.25 - 0.25 * ((t - 0.35) / 0.65);
                        final opacity = t < 0.6 ? 1.0 : (1.0 - (t - 0.6) / 0.4);
                        return Center(
                          child: Opacity(
                            opacity: opacity.clamp(0.0, 1.0),
                            child: Transform.scale(
                              scale: scale,
                              child: Icon(
                                Icons.favorite_rounded,
                                size: 118,
                                color: Colors.redAccent,
                                shadows: [
                                  Shadow(
                                    color: Colors.redAccent.withValues(alpha: 0.6),
                                    blurRadius: 34,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),

                // 2. Full-Screen Immersive Lyrics Mode (album art becomes full background, player hidden)
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 360),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.10),
                        end: Offset.zero,
                      ).animate(anim),
                      child: child,
                    ),
                  ),
                  child: !_showLyrics
                      ? const SizedBox.shrink()
                      : FullScreenLyricsView(
                          key: ValueKey('fs_lyrics_$_sid'),
                          songTitle: _currentName,
                          artistName: _artist ?? 'Unknown Artist',
                          lines: _lines,
                          wordTimestamps: _wordTimestamps,
                          loading: _loadingLyrics,
                          plainText: _plain,
                          pictureBytes: _picture,
                          fallbackCoverUrl: _isLocal
                              ? null
                              : '${Config.baseUrl}/cover/${_decodePlayId(_sid)}',
                          onRefresh: audio.current.value == null
                              ? null
                              : () => _loadMetadata(
                                    audio.current.value!,
                                    refreshLyrics: true,
                                  ),
                          onClose: () => setState(() => _showLyrics = false),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
