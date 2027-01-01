import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class Config {
  static const defaultBaseUrl = "http://localhost:6789";
  static String baseUrl = defaultBaseUrl;
  static const httpTimeout = Duration(seconds: 10);

  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    baseUrl = prefs.getString('server_url') ?? defaultBaseUrl;
  }

  static String? normalize(String input) {
    final s = input.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(s);
    if (uri == null || uri.host.isEmpty) return null;
    return uri.scheme == 'http' || uri.scheme == 'https' ? s : null;
  }

  static Future<void> save(String url) async {
    baseUrl = url;
    await (await SharedPreferences.getInstance()).setString('server_url', url);
  }

  static Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    final savedUrl = prefs.getString('server_url') ?? baseUrl;
    await prefs.remove('token');
    await prefs.remove('name');
    await prefs.remove('email');
    await prefs.remove('offline_only');
    await prefs.setString('server_url', savedUrl);
    baseUrl = savedUrl;
  }
}

/// Centralized settings store including Bit-Perfect Audio Layer & granular controls.
class AppSettings {
  static const _channel = MethodChannel('melodia/local_audio');

  // Bit-Perfect & Hi-Fi Audio Layer
  static bool dspExclusiveMode = false; // Standard (false) vs Exclusive (true)
  static String bitPerfectMode = 'off'; // off, when_possible, always
  static bool get bitPerfect => bitPerfectMode != 'off';
  static String audioDriverMode = 'hires_direct'; // standard, hires_direct, usb_dac
  static String sampleRateMode = 'variable'; // variable, native, fixed_44100, fixed_48000, fixed_96000, fixed_192000
  static int bitPerfectSampleRate = 0; // 0 = Match Track, 44100, 48000, 88200, 96000, 192000
  static int outputBitDepth = 0; // 0 = Auto, 16, 24, 32
  static String upsampleMode = 'off'; // off, max, integer
  static bool bitPerfectBypassDsp = true;
  static bool hardwareVolumeLock = true;
  static bool bypassSystemEffects = false;
  static bool useBtHiRes = false;
  static String btSampleRateMode = 'source'; // active, source, 44100, 48000, 96000
  static bool btIntegerDivision = true;
  static String ldacQuality = '990'; // active, 990, 660, 330, abr
  static bool usbDacPriority = true;
  static int dacWarmupMs = 0; // 0, 100, 200, 300, 500, 1000
  static int networkBufferSec = 10; // 4..30
  static bool quickStart = true;
  static double replayGainOffsetDb = 0.0; // -6.0..+12.0
  static String softwareVolumeCurve = 'decibels'; // linear, cubic, decibels
  static bool pauseOnBtDisconnect = true;
  static bool hifi = true;
  static String downloadQuality = 'original'; // original, 320, 192, 128
  static String replayGainMode = 'off'; // off, track, album

  // Playback & Queue
  static double defaultSpeed = 1.0;
  static int crossfadeSeconds = 0;
  static bool pauseOnHeadsetDisconnect = true;
  static int skipPrevThresholdSec = 3;

  // Player, Waveform & Display
  static int waveWindowSec = 45; // 30, 45, 60
  static int waveBarDensity = 3; // 1, 2, 3, 4 bars/sec
  static double waveHeight = 70.0; // 48.0..128.0 px
  static double ambientIntensity = 0.55; // 0.0..0.85
  static double playerBlurSigma = 26.0; // 6.0..50.0
  static double playerTitleSize = 22.0; // 16.0..32.0
  static bool highRefreshRate120 = true;
  static bool showQualityBadge = true;
  static bool keepScreenOn = false;
  static bool showFormatBadges = true;
  static bool compactLists = false;

  // Lyrics & Gestures
  static bool autoFetchLyrics = true;
  static bool localLyricsServerFallback = true;
  static bool karaokeWordGlow = true;
  static double lyricsFontSize = 28.0; // 18.0..42.0
  static double lyricsBlurSigma = 22.0; // 12, 22, 34
  static double lyricsGlassOpacity = 0.42; // 0.25..0.65
  static int lyricsSyncOffsetMs = 0; // -500..+500 ms (+ advances lyrics earlier)
  static bool lyricsCentered = false; // false = Left-Aligned, true = Center-Aligned
  static int doubleTapSeekSec = 10; // 5, 10, 15, 30
  static bool swipeToSkip = true;
  static bool swipeUpLyrics = true;
  static double swipeThresholdFraction = 0.26; // 0.18..0.38

  static final ValueNotifier<int> revision = ValueNotifier(0);

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    dspExclusiveMode = p.getBool('s_dsp_exclusive') ?? false;
    final legacyBp = p.getBool('s_bit_perfect') ?? false;
    bitPerfectMode =
        p.getString('s_bp_mode') ?? (legacyBp ? 'when_possible' : 'off');
    audioDriverMode = p.getString('s_driver_mode') ?? 'hires_direct';
    sampleRateMode = p.getString('s_sr_mode') ?? 'variable';
    bitPerfectSampleRate = p.getInt('s_bp_sr') ?? 0;
    outputBitDepth = p.getInt('s_bit_depth') ?? 0;
    upsampleMode = p.getString('s_upsample_mode') ?? 'off';
    bitPerfectBypassDsp = p.getBool('s_bp_bypass_dsp') ?? true;
    hardwareVolumeLock = p.getBool('s_hw_vol_lock') ?? true;
    bypassSystemEffects =
        p.getBool('s_bypass_sys_fx') ?? p.getBool('s_bypass_samsung') ?? false;
    useBtHiRes = p.getBool('s_bt_hires') ?? false;
    btSampleRateMode = p.getString('s_bt_sr_mode') ?? 'source';
    btIntegerDivision = p.getBool('s_bt_int_div') ?? true;
    ldacQuality = p.getString('s_ldac_quality') ?? '990';
    usbDacPriority = p.getBool('s_usb_priority') ?? true;
    dacWarmupMs = p.getInt('s_dac_warmup') ?? 0;
    networkBufferSec = p.getInt('s_net_buf_sec') ?? 10;
    quickStart = p.getBool('s_quick_start') ?? true;
    replayGainOffsetDb = p.getDouble('s_rg_offset') ?? 0.0;
    softwareVolumeCurve = p.getString('s_vol_curve') ?? 'decibels';
    pauseOnBtDisconnect = p.getBool('s_bt_disconnect_pause') ?? true;
    hifi = p.getBool('hifi') ?? true;
    downloadQuality = p.getString('s_dl_quality') ?? 'original';
    replayGainMode = p.getString('s_replaygain') ?? 'off';

    defaultSpeed = p.getDouble('s_default_speed') ?? 1.0;
    crossfadeSeconds = p.getInt('s_crossfade') ?? 0;
    pauseOnHeadsetDisconnect = p.getBool('s_headset_pause') ?? true;
    skipPrevThresholdSec = p.getInt('s_prev_thresh') ?? 3;

    waveWindowSec = p.getInt('s_wave_window') ?? 45;
    waveBarDensity = (p.getInt('s_wave_density') ?? 3).clamp(1, 4);
    waveHeight = (p.getDouble('s_wave_height') ?? 70.0).clamp(48.0, 128.0);
    ambientIntensity = p.getDouble('s_ambient') ?? 0.55;
    playerBlurSigma = (p.getDouble('s_player_blur') ?? 26.0).clamp(6.0, 50.0);
    playerTitleSize =
        (p.getDouble('s_player_title_sz') ?? 22.0).clamp(16.0, 32.0);
    highRefreshRate120 = p.getBool('s_120hz') ?? true;
    showQualityBadge = p.getBool('s_quality_badge') ?? true;
    keepScreenOn = p.getBool('s_keep_screen_on') ?? false;
    showFormatBadges = p.getBool('s_fmt_badges') ?? true;
    compactLists = p.getBool('s_compact_lists') ?? false;

    autoFetchLyrics = p.getBool('s_auto_lyrics') ?? true;
    localLyricsServerFallback = p.getBool('s_local_lyrics_srv') ?? true;
    karaokeWordGlow = p.getBool('s_karaoke_glow') ?? true;
    lyricsFontSize = (p.getDouble('s_lyrics_font') ?? 28.0).clamp(18.0, 42.0);
    lyricsBlurSigma = p.getDouble('s_lyrics_blur') ?? 22.0;
    lyricsGlassOpacity = p.getDouble('s_lyrics_opacity') ?? 0.42;
    lyricsSyncOffsetMs = (p.getInt('s_lyrics_sync_ms') ?? 0).clamp(-500, 500);
    lyricsCentered = p.getBool('s_lyrics_centered') ?? false;
    doubleTapSeekSec = p.getInt('s_dt_seek') ?? 10;
    swipeToSkip = p.getBool('s_swipe_skip') ?? true;
    swipeUpLyrics = p.getBool('s_swipe_lyrics') ?? true;
    swipeThresholdFraction = p.getDouble('s_swipe_thresh') ?? 0.26;

    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod('setHighRefreshRate', {
          'enabled': highRefreshRate120,
        });
        await _channel.invokeMethod('setKeepScreenOn', {
          'enabled': keepScreenOn,
        });
      } catch (e) {
        debugPrint('[Settings] failed to apply window flags: $e');
      }
    }
    revision.value++;
  }

  static Future<void> setBool(
    String key,
    bool value,
    void Function(bool) apply,
  ) async {
    apply(value);
    revision.value++;
    final p = await SharedPreferences.getInstance();
    await p.setBool(key, value);
    if (key == 's_120hz' && Platform.isAndroid) {
      try {
        await _channel.invokeMethod('setHighRefreshRate', {'enabled': value});
      } catch (e) {
        debugPrint('[Settings] setHighRefreshRate failed: $e');
      }
    } else if (key == 's_keep_screen_on' && Platform.isAndroid) {
      try {
        await _channel.invokeMethod('setKeepScreenOn', {'enabled': value});
      } catch (e) {
        debugPrint('[Settings] setKeepScreenOn failed: $e');
      }
    }
  }

  static Future<void> setInt(
    String key,
    int value,
    void Function(int) apply,
  ) async {
    apply(value);
    revision.value++;
    final p = await SharedPreferences.getInstance();
    await p.setInt(key, value);
  }

  static Future<void> setDouble(
    String key,
    double value,
    void Function(double) apply,
  ) async {
    apply(value);
    revision.value++;
    final p = await SharedPreferences.getInstance();
    await p.setDouble(key, value);
  }

  static Future<void> setString(
    String key,
    String value,
    void Function(String) apply,
  ) async {
    apply(value);
    revision.value++;
    final p = await SharedPreferences.getInstance();
    await p.setString(key, value);
  }

  static Future<void> resetToDefaults() async {
    final p = await SharedPreferences.getInstance();
    const keys = [
      's_dsp_exclusive',
      's_bit_perfect',
      's_bp_mode',
      's_driver_mode',
      's_sr_mode',
      's_bp_sr',
      's_bit_depth',
      's_upsample_mode',
      's_bp_bypass_dsp',
      's_hw_vol_lock',
      's_bypass_sys_fx',
      's_bypass_samsung',
      's_bt_hires',
      's_bt_sr_mode',
      's_bt_int_div',
      's_ldac_quality',
      's_usb_priority',
      's_dac_warmup',
      's_net_buf_sec',
      's_quick_start',
      's_rg_offset',
      's_vol_curve',
      's_bt_disconnect_pause',
      'hifi',
      's_dl_quality',
      's_replaygain',
      's_default_speed',
      's_crossfade',
      's_autoplay_radio',
      's_headset_pause',
      's_prev_thresh',
      's_wave_window',
      's_wave_density',
      's_wave_height',
      's_ambient',
      's_player_blur',
      's_player_title_sz',
      's_120hz',
      's_quality_badge',
      's_keep_screen_on',
      's_fmt_badges',
      's_compact_lists',
      's_auto_lyrics',
      's_local_lyrics_srv',
      's_karaoke_glow',
      's_lyrics_font',
      's_lyrics_blur',
      's_lyrics_opacity',
      's_lyrics_sync_ms',
      's_lyrics_centered',
      's_dt_seek',
      's_swipe_skip',
      's_swipe_lyrics',
      's_swipe_thresh',
    ];
    for (final k in keys) {
      await p.remove(k);
    }
    dspExclusiveMode = false;
    bitPerfectMode = 'off';
    audioDriverMode = 'hires_direct';
    sampleRateMode = 'variable';
    bitPerfectSampleRate = 0;
    outputBitDepth = 0;
    upsampleMode = 'off';
    bitPerfectBypassDsp = true;
    hardwareVolumeLock = true;
    bypassSystemEffects = false;
    useBtHiRes = false;
    btSampleRateMode = 'source';
    btIntegerDivision = true;
    ldacQuality = '990';
    usbDacPriority = true;
    dacWarmupMs = 0;
    networkBufferSec = 10;
    quickStart = true;
    replayGainOffsetDb = 0.0;
    softwareVolumeCurve = 'decibels';
    pauseOnBtDisconnect = true;
    hifi = true;
    downloadQuality = 'original';
    replayGainMode = 'off';
    defaultSpeed = 1.0;
    crossfadeSeconds = 0;
    pauseOnHeadsetDisconnect = true;
    skipPrevThresholdSec = 3;
    waveWindowSec = 45;
    waveBarDensity = 3;
    waveHeight = 70.0;
    ambientIntensity = 0.55;
    playerBlurSigma = 26.0;
    playerTitleSize = 22.0;
    highRefreshRate120 = true;
    showQualityBadge = true;
    keepScreenOn = false;
    showFormatBadges = true;
    compactLists = false;
    autoFetchLyrics = true;
    localLyricsServerFallback = true;
    karaokeWordGlow = true;
    lyricsFontSize = 28.0;
    lyricsBlurSigma = 22.0;
    lyricsGlassOpacity = 0.42;
    lyricsSyncOffsetMs = 0;
    lyricsCentered = false;
    doubleTapSeekSec = 10;
    swipeToSkip = true;
    swipeUpLyrics = true;
    swipeThresholdFraction = 0.26;
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod('setHighRefreshRate', {'enabled': true});
        await _channel.invokeMethod('setKeepScreenOn', {'enabled': false});
      } catch (e) {
        debugPrint('[Settings] failed to reset window flags: $e');
      }
    }
    revision.value++;
  }
}

class Api {
  static VoidCallback? onUnauthorized;

  static Future<http.Response> get(Uri uri) => _send(http.get, uri);
  static Future<http.Response> post(Uri uri) =>
      _send((u, {headers}) => http.post(u, headers: headers), uri);
  static Future<http.Response> delete(Uri uri) =>
      _send((u, {headers}) => http.delete(u, headers: headers), uri);

  static Future<http.Response> _send(
    Future<http.Response> Function(Uri, {Map<String, String>? headers}) call,
    Uri uri,
  ) async {
    final token = (await SharedPreferences.getInstance()).getString('token');
    final res = await call(uri, headers: {
      if (token != null) 'Authorization': 'Bearer $token',
    }).timeout(Config.httpTimeout);
    if (res.statusCode == 401 && token != null) onUnauthorized?.call();
    return res;
  }
}

Uint8List? decodeBase64Image(String? s) {
  if (s == null || s.isEmpty) return null;
  try {
    return base64Decode(s);
  } on FormatException {
    return null;
  }
}

class Song {
  final String sid;
  final String name;
  final String? artist;
  final String? album;
  final String? year;
  final int? trackNumber;
  final int? duration;
  final int? bitrate;
  final int? sampleRate;
  final int? bitsPerSample;
  final String? format;
  final String? localUri;
  final String? localPath;
  final String? folder;
  final Uint8List? pictureBytes;

  bool get isLocal => localUri != null && localUri!.isNotEmpty;

  const Song({
    required this.sid,
    required this.name,
    this.artist,
    this.album,
    this.year,
    this.trackNumber,
    this.duration,
    this.bitrate,
    this.sampleRate,
    this.bitsPerSample,
    this.format,
    this.localUri,
    this.localPath,
    this.folder,
    this.pictureBytes,
  });

  String get techSpecLabel {
    final parts = <String>[];
    if (sampleRate != null && sampleRate! > 0) {
      final khz = sampleRate! / 1000.0;
      parts.add(
        '${khz == khz.roundToDouble() ? khz.toInt() : khz.toStringAsFixed(1)} KHZ',
      );
    }
    if (bitsPerSample != null && bitsPerSample! > 16) {
      parts.add('${bitsPerSample}BIT');
    }
    if (bitrate != null && bitrate! > 0) {
      parts.add('$bitrate KBPS');
    }
    if (format != null && format!.isNotEmpty) {
      parts.add(format!.toUpperCase());
    }
    return parts.join(' • ');
  }

  Song copyWith({
    String? artist,
    String? album,
    String? year,
    int? trackNumber,
    int? duration,
    int? bitrate,
    int? sampleRate,
    int? bitsPerSample,
    String? format,
    String? localUri,
    String? localPath,
    String? folder,
    Uint8List? pictureBytes,
  }) {
    return Song(
      sid: sid,
      name: name,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      year: year ?? this.year,
      trackNumber: trackNumber ?? this.trackNumber,
      duration: duration ?? this.duration,
      bitrate: bitrate ?? this.bitrate,
      sampleRate: sampleRate ?? this.sampleRate,
      bitsPerSample: bitsPerSample ?? this.bitsPerSample,
      format: format ?? this.format,
      localUri: localUri ?? this.localUri,
      localPath: localPath ?? this.localPath,
      folder: folder ?? this.folder,
      pictureBytes: pictureBytes ?? this.pictureBytes,
    );
  }

  factory Song.fromJson(Map<String, dynamic> j) => Song(
        sid: '${j['sid'] ?? j['song_sid'] ?? ''}',
        name: '${j['name'] ?? j['title'] ?? j['song_name'] ?? ''}',
        artist: j['artist'] as String?,
        album: j['album'] as String?,
        year: j['year']?.toString(),
        trackNumber: (j['track_number'] as num?)?.toInt(),
        duration: (j['duration'] as num?)?.toInt(),
        bitrate: (j['bitrate'] as num?)?.toInt(),
        sampleRate: (j['sample_rate'] as num?)?.toInt(),
        bitsPerSample: (j['bits_per_sample'] as num?)?.toInt(),
        format: j['format'] as String?,
        localUri: j['local_uri'] as String?,
        localPath: j['local_path'] as String?,
        folder: j['folder'] as String?,
        pictureBytes: decodeBase64Image(j['picture'] as String?),
      );

  Map<String, dynamic> toJson() => {
        'sid': sid,
        'name': name,
        'artist': artist,
        'album': album,
        'year': year,
        'track_number': trackNumber,
        'duration': duration,
        'bitrate': bitrate,
        'sample_rate': sampleRate,
        'bits_per_sample': bitsPerSample,
        'format': format,
        'local_uri': localUri,
        'local_path': localPath,
        'folder': folder,
        if (pictureBytes != null) 'picture': base64Encode(pictureBytes!),
      };

  String get playId {
    try {
      return int.parse(utf8.decode(base64.decode(sid))).toString();
    } catch (_) {
      return sid;
    }
  }

  String get thumbUrl => '${Config.baseUrl}/cover/$playId?thumb=1';
  String get fullCoverUrl => '${Config.baseUrl}/cover/$playId';
}

class AlbumInfo {
  final String name;
  final String artist;
  final String? year;
  final int songCount;
  final int? coverSongId;
  final String? format;
  final Uint8List? pictureBytes;

  const AlbumInfo({
    required this.name,
    required this.artist,
    this.year,
    required this.songCount,
    this.coverSongId,
    this.format,
    this.pictureBytes,
  });

  String? get thumbUrl =>
      coverSongId != null ? '${Config.baseUrl}/cover/$coverSongId?thumb=1' : null;

  factory AlbumInfo.fromJson(Map<String, dynamic> j) => AlbumInfo(
        name: '${j['name'] ?? 'Unknown Album'}',
        artist: '${j['artist'] ?? 'Unknown Artist'}',
        year: j['year']?.toString(),
        songCount: (j['song_count'] as num?)?.toInt() ?? 0,
        coverSongId: (j['cover_song_id'] as num?)?.toInt(),
        format: j['format'] as String?,
        pictureBytes: decodeBase64Image(j['picture'] as String?),
      );
}

class ArtistInfo {
  final String name;
  final int songCount;
  final int albumCount;
  final int? coverSongId;
  final Uint8List? pictureBytes;

  const ArtistInfo({
    required this.name,
    required this.songCount,
    required this.albumCount,
    this.coverSongId,
    this.pictureBytes,
  });

  String? get thumbUrl =>
      coverSongId != null ? '${Config.baseUrl}/cover/$coverSongId?thumb=1' : null;

  factory ArtistInfo.fromJson(Map<String, dynamic> j) => ArtistInfo(
        name: '${j['name'] ?? 'Unknown Artist'}',
        songCount: (j['song_count'] as num?)?.toInt() ?? 0,
        albumCount: (j['album_count'] as num?)?.toInt() ?? 0,
        coverSongId: (j['cover_song_id'] as num?)?.toInt(),
        pictureBytes: decodeBase64Image(j['picture'] as String?),
      );
}

class Playlist {
  final int id;
  final String name;
  final Uint8List? coverBytes;
  Playlist({required this.id, required this.name, this.coverBytes});

  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
        id: j['id'],
        name: j['name'],
        coverBytes: decodeBase64Image(j['cover'] as String?),
      );
}
