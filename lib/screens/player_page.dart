import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../api.dart';
import '../equalizer_sheet.dart';
import '../main.dart';
import '../services/local_music_service.dart';
import '../widgets/karaoke_lyrics.dart';
import '../widgets/queue_sheet.dart';
import '../widgets/song_tile.dart';
import 'player/player_artwork.dart';
import 'player/player_controls.dart';
import 'player/player_sheets.dart';

export 'player/player_route.dart';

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

  double _artDragDx = 0;
  double _artDragStart = 0;
  bool _artFromEdge = false;
  double _artSwipeUpDy = 0;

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
          _artDragDx = _artDragStart *
              (1 - Curves.easeOutCubic.transform(_artSnapCtrl.value));
        });
      }
    });

    final queue = widget.queue ?? [];
    final initial = Song(
      sid: widget.sid,
      name: widget.name,
      pictureBytes: widget.pictureBytes,
    );
    final seedSong = (queue.isNotEmpty &&
            widget.queueIndex >= 0 &&
            widget.queueIndex < queue.length)
        ? queue[widget.queueIndex]
        : (audio.current.value?.sid == widget.sid
            ? audio.current.value!
            : initial);
    _sid = seedSong.sid;
    _currentName = seedSong.name;
    _artist = seedSong.artist;
    _album = seedSong.album;
    _isLocal = seedSong.isLocal;
    _quality = _buildSpecLabel(seedSong);
    if (seedSong.pictureBytes != null && seedSong.pictureBytes!.isNotEmpty) {
      _picture = seedSong.pictureBytes;
    } else if (seedSong.isLocal && seedSong.localUri != null) {
      _picture =
          LocalMusicService.getCachedArt(seedSong.localUri!, fullRes: true) ??
              LocalMusicService.getCachedArt(seedSong.localUri!);
    }

    // Start playback and metadata after the first frame paints so the route animation stays smooth.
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
        _picture =
            LocalMusicService.getCachedArt(song.localUri!, fullRes: true) ??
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
    } catch (e) {
      debugPrint('[Player] server lyrics lookup failed: $e');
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

  Future<List<Playlist>> _fetchPlaylists() async {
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

  Future<void> _createPlaylist(String name) async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('token');
    if (token == null) return;
    await Api.post(
      Uri.parse(
        "${Config.baseUrl}/playlists/create?token=$token&name=${Uri.encodeComponent(name)}",
      ),
    );
  }

  Future<void> _addSongToPlaylist(int playlistId) async {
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
    _playlists = await _fetchPlaylists();
    if (mounted) setState(() => _loadingPlaylists = false);
    if (!mounted) return;

    showAddToPlaylistSheet(
      context: context,
      loadingPlaylists: _loadingPlaylists,
      initialPlaylists: _playlists,
      isMounted: () => mounted,
      onAddSong: _addSongToPlaylist,
      onCreatePlaylist: (name) async {
        await _createPlaylist(name);
        final updated = await _fetchPlaylists();
        if (mounted) setState(() => _playlists = updated);
        return updated;
      },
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
  void _sleepTimer() => showSleepTimerSheet(context);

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

  void _onArtDragStart(DragStartDetails d, double screenW) {
    _artSnapCtrl.stop();
    _artFromEdge =
        d.globalPosition.dx < 24 || d.globalPosition.dx > screenW - 24;
    _artDragDx = 0;
  }

  void _onArtDragUpdate(DragUpdateDetails d) {
    if (_artFromEdge) return;
    setState(() => _artDragDx += d.delta.dx);
  }

  void _onArtDragEnd(DragEndDetails d, double width) {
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

  void _onArtVerticalDragStart(DragStartDetails _) {
    _artSwipeUpDy = 0;
    _canDragMinimize = true;
  }

  void _onArtVerticalDragUpdate(DragUpdateDetails d) {
    _artSwipeUpDy += d.delta.dy;
    if (_artSwipeUpDy > 0) {
      _drag.value = max(0, _drag.value + d.delta.dy);
    }
  }

  void _onArtVerticalDragEnd(DragEndDetails d) {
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
  }

  Widget _buildPlayerBody(BoxConstraints box, bool isLandscape) {
    final playId = _decodePlayId(_sid);
    final albumLabel = _album ?? (_isLocal ? 'ON DEVICE' : 'MELODISTA');
    final artImage = PlayerArtImage(
      sid: _sid,
      playId: playId,
      isLocal: _isLocal,
      pictureBytes: _picture,
    );
    final header = PlayerTopHeader(
      albumLabel: albumLabel,
      onClose: () => Navigator.pop(context),
      onOpenQueue: _queue,
    );
    final titleAndActions = PlayerTitleAndActions(
      sid: _sid,
      title: _currentName,
      artist: _artist ?? 'Unknown Artist',
      isLocal: _isLocal,
      onFavoriteAdded: _triggerHeartBurst,
      onDownload: _downloadOffline,
      onAddToPlaylist: _showPlaylistSheet,
    );
    final waveformAndTransport = PlayerWaveformAndTransport(
      sid: _sid,
      onSeekBy: _seekBy,
    );
    final utilityDock = PlayerUtilityDock(
      quality: _quality,
      onOpenEqualizer: _equalizer,
      onOpenSleepTimer: _sleepTimer,
      onModeChanged: () {
        if (mounted) setState(() {});
      },
    );
    final screenW = MediaQuery.sizeOf(context).width;

    if (isLandscape) {
      final artSize = min(box.maxHeight - 64, box.maxWidth * 0.42);
      return Column(
        children: [
          header,
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
              child: Row(
                children: [
                  SizedBox(
                    width: artSize,
                    height: artSize,
                    child: PlayerArtworkCard(
                      cardWidth: artSize,
                      sid: _sid,
                      artDragDx: _artDragDx,
                      swipeToSkip: AppSettings.swipeToSkip,
                      seekIndicatorVisible: _seekIndicatorVisible,
                      seekForward: _seekForward,
                      doubleTapSeekSec: AppSettings.doubleTapSeekSec,
                      artImage: artImage,
                      onDoubleTapDown: (d) =>
                          _seekForward = d.localPosition.dx > artSize / 2,
                      onDoubleTap: () => _triggerDoubleTapSeek(_seekForward),
                      onHorizontalDragStart: (d) => _onArtDragStart(d, screenW),
                      onHorizontalDragUpdate: _onArtDragUpdate,
                      onHorizontalDragEnd: (d) => _onArtDragEnd(d, artSize),
                      onVerticalDragStart: _onArtVerticalDragStart,
                      onVerticalDragUpdate: _onArtVerticalDragUpdate,
                      onVerticalDragEnd: _onArtVerticalDragEnd,
                      onOpenLyrics: () => setState(() => _showLyrics = true),
                    ),
                  ),
                  const SizedBox(width: 24),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        titleAndActions,
                        waveformAndTransport,
                        utilityDock,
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

    final waterfallH = box.maxHeight * 0.74;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: waterfallH,
          child: PlayerWaterfallArtwork(
            width: box.maxWidth,
            height: waterfallH,
            artDragDx: _artDragDx,
            swipeToSkip: AppSettings.swipeToSkip,
            artImage: artImage,
            onDoubleTapDown: (d) =>
                _seekForward = d.localPosition.dx > box.maxWidth / 2,
            onDoubleTap: () => _triggerDoubleTapSeek(_seekForward),
            onHorizontalDragStart: (d) => _onArtDragStart(d, screenW),
            onHorizontalDragUpdate: _onArtDragUpdate,
            onHorizontalDragEnd: (d) => _onArtDragEnd(d, box.maxWidth),
            onVerticalDragStart: _onArtVerticalDragStart,
            onVerticalDragUpdate: _onArtVerticalDragUpdate,
            onVerticalDragEnd: _onArtVerticalDragEnd,
          ),
        ),
        PlayerSeekIndicator(
          visible: _seekIndicatorVisible,
          forward: _seekForward,
          seconds: AppSettings.doubleTapSeekSec,
          verticalAlignment: -0.35,
          backgroundAlpha: 0.65,
        ),
        SafeArea(
          child: Column(
            children: [
              header,
              const Spacer(),
              PlayerLyricsPill(
                onTap: () => setState(() => _showLyrics = true),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: titleAndActions,
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: waveformAndTransport,
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: utilityDock,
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
