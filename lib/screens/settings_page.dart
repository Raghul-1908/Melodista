import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../api.dart';
import '../equalizer_sheet.dart';
import '../main.dart';
import '../server_settings.dart';
import '../services/dsp_service.dart';
import '../services/local_music_service.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _rescanning = false;
  int _offlineBytes = 0;

  @override
  void initState() {
    super.initState();
    _loadStorage();
    audio.dsp.refreshOutputInfo();
  }

  Future<void> _loadStorage() async {
    final b = await LocalMusicService.getOfflineStorageBytes();
    if (mounted) setState(() => _offlineBytes = b);
  }

  Future<void> _rescanServer() async {
    setState(() => _rescanning = true);
    try {
      final res = await Api.post(Uri.parse("${Config.baseUrl}/library/rescan"));
      if (mounted) {
        final msg = res.statusCode == 200
            ? "Rescanned: ${jsonDecode(res.body)['songs']} unique songs"
            : "Rescan failed (${res.statusCode})";
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("$e"), behavior: SnackBarBehavior.floating),
        );
      }
    } finally {
      if (mounted) setState(() => _rescanning = false);
    }
  }

  Future<void> _logout() async {
    await Config.clearSession();
    await audio.stop();
    if (mounted) {
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute<void>(builder: (_) => const LoginPage()),
        (_) => false,
      );
    }
  }

  Future<void> _confirmResetSettings() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF13131A),
        title: const Text(
          'Reset All Settings?',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
        content: const Text(
          'This restores all audio, playback, display, lyrics, and gesture settings to their default values.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: Colors.white60)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Reset',
              style: TextStyle(
                color: Colors.redAccent,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await AppSettings.resetToDefaults();
    await audio.dsp.applyBitPerfectLayer(
      sampleRate: audio.current.value?.sampleRate ?? 44100,
    );
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('All settings reset to defaults'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Widget _group({
    required IconData icon,
    required String title,
    required String subtitle,
    required List<Widget> children,
    bool initiallyExpanded = false,
    Color? accent,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: const Color(0xFF0E0E13),
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: Theme(
          data: Theme.of(context).copyWith(
            dividerColor: Colors.transparent,
            splashColor: Colors.white.withValues(alpha: 0.05),
            highlightColor: Colors.transparent,
          ),
          child: ExpansionTile(
            initiallyExpanded: initiallyExpanded,
            shape: const Border(),
            collapsedShape: const Border(),
            backgroundColor: Colors.transparent,
            collapsedBackgroundColor: Colors.transparent,
            tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            childrenPadding: const EdgeInsets.only(bottom: 8),
            leading: Icon(icon, color: accent ?? Colors.white),
            title: Text(
              title,
              style: TextStyle(
                color: accent ?? Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 15,
              ),
            ),
            subtitle: Text(
              subtitle,
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
            iconColor: Colors.white54,
            collapsedIconColor: Colors.white38,
            children: children,
          ),
        ),
      ),
    );
  }

  Widget _switchTile({
    required String title,
    required String subtitle,
    required bool value,
    required Future<void> Function(bool) onChanged,
  }) =>
      SwitchListTile(
        dense: true,
        title: Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
            fontSize: 14,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: const TextStyle(color: Colors.white54, fontSize: 11.5),
        ),
        value: value,
        activeThumbColor: Colors.black,
        activeTrackColor: Colors.white,
        onChanged: (v) async {
          await onChanged(v);
          if (mounted) setState(() {});
        },
      );

  Widget _choiceTile<T>({
    required String title,
    required T current,
    required List<(T, String)> options,
    required Future<void> Function(T) onSelected,
  }) {
    final label = options
        .firstWhere((e) => e.$1 == current, orElse: () => options.first)
        .$2;
    return ListTile(
      dense: true,
      title: Text(
        title,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w600,
          fontSize: 14,
        ),
      ),
      subtitle: Text(
        label,
        style: const TextStyle(color: Colors.white54, fontSize: 11.5),
      ),
      trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38),
      onTap: () => showModalBottomSheet<void>(
        context: context,
        backgroundColor: const Color(0xFF0A0A0E),
        barrierColor: Colors.black.withValues(alpha: 0.85),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              for (final (val, text) in options)
                ListTile(
                  title: Text(text),
                  trailing: val == current
                      ? const Icon(Icons.check_rounded, color: Colors.white)
                      : null,
                  onTap: () async {
                    await onSelected(val);
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) setState(() {});
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sliderTile({
    required String title,
    required String subtitle,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required String badge,
    required ValueChanged<double> onChanged,
  }) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                ),
                Text(
                  badge,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            Text(
              subtitle,
              style: const TextStyle(color: Colors.white54, fontSize: 11.5),
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                activeTrackColor: Colors.white,
                inactiveTrackColor: Colors.white12,
                thumbColor: Colors.white,
              ),
              child: Slider(
                value: value.clamp(min, max),
                min: min,
                max: max,
                divisions: divisions,
                onChanged: onChanged,
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final dsp = audio.dsp;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(title: const Text("SETTINGS")),
      body: ListView(
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          48 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          // 1. BIT-PERFECT & HI-FI AUDIO LAYER
          ValueListenableBuilder<AudioOutputInfo?>(
            valueListenable: dsp.outputInfo,
            builder: (_, info, _) {
              final bpActive = info?.bitPerfectActive ?? AppSettings.bitPerfect;
              final ratesText = (info == null || info.sampleRates.isEmpty)
                  ? 'Auto'
                  : info.sampleRates
                      .map((r) => '${(r / 1000).toStringAsFixed(r % 1000 == 0 ? 0 : 1)}k')
                      .join(', ');
              final encText = (info == null || info.encodings.isEmpty)
                  ? '16-bit'
                  : info.encodings.join(' • ');
              return _group(
                icon: Icons.verified_rounded,
                title: 'Bit-Perfect & Lossless Engine',
                subtitle: AppSettings.bitPerfect
                    ? '${bpActive ? "ACTIVE" : "STANDBY"} • ${AppSettings.bitPerfectMode == "always" ? "Always" : "When Possible"}'
                    : 'Off • Standard mixer & DSP active',
                initiallyExpanded: true,
                accent: bpActive
                    ? Colors.amberAccent
                    : (AppSettings.bitPerfect ? Colors.white : null),
                children: [
                  if (info != null)
                    Container(
                      margin: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF13131A),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: bpActive
                              ? Colors.amberAccent.withValues(alpha: 0.35)
                              : Colors.white10,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${info.deviceType}: ${info.deviceName}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: bpActive
                                      ? Colors.amberAccent.withValues(alpha: 0.16)
                                      : Colors.white10,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  bpActive ? 'BIT-PERFECT' : 'STANDARD',
                                  style: TextStyle(
                                    color: bpActive
                                        ? Colors.amberAccent
                                        : Colors.white60,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            info.bitPerfectReason,
                            style: TextStyle(
                              color: bpActive
                                  ? Colors.amberAccent
                                  : Colors.white70,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Supported Hz: $ratesText\nPCM Depths: $encText • Active: ${(info.activeSampleRate / 1000).toStringAsFixed(info.activeSampleRate % 1000 == 0 ? 0 : 1)}kHz ${info.activeBitDepth}',
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11,
                              height: 1.35,
                            ),
                          ),
                          if (info.usbDacConnected)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'USB DAC: ${info.usbDacName} (${info.usbVid.toRadixString(16)}:${info.usbPid.toRadixString(16)})',
                                style: const TextStyle(
                                  color: Colors.lightGreenAccent,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          if (info.btCodecLabel.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'Bluetooth Codec: ${info.btCodecLabel}',
                                style: const TextStyle(
                                  color: Colors.lightBlueAccent,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  _choiceTile<bool>(
                    title: 'DSP Audio Output Mode',
                    current: AppSettings.dspExclusiveMode,
                    options: const [
                      (false, 'Standard (Shared mixer, EQ & crossfade enabled)'),
                      (true, 'Exclusive (Direct bit-perfect & unity 0 dB lock)'),
                    ],
                    onSelected: (v) async {
                      await AppSettings.setBool(
                        's_dsp_exclusive',
                        v,
                        (x) => AppSettings.dspExclusiveMode = x,
                      );
                      await AppSettings.setString(
                        's_bp_mode',
                        v ? 'always' : 'off',
                        (x) => AppSettings.bitPerfectMode = x,
                      );
                      await AppSettings.setBool(
                        's_bit_perfect',
                        v,
                        (_) {},
                      );
                      if (v) {
                        await AppSettings.setBool(
                          'hifi',
                          true,
                          (x) => AppSettings.hifi = x,
                        );
                        await audio.setPlaybackSpeed(1.0);
                      }
                      await dsp.applyBitPerfectLayer(
                        sampleRate: audio.current.value?.sampleRate ?? 44100,
                      );
                    },
                  ),
                  _choiceTile<String>(
                    title: 'Bit-Perfect Mode',
                    current: AppSettings.bitPerfectMode,
                    options: const [
                      ('off', 'Off (Standard DSP & Mixer)'),
                      ('when_possible', 'When Possible (Native Sample Rate Match)'),
                      ('always', 'Always On (Bypass All DSP & Resampling)'),
                    ],
                    onSelected: (v) async {
                      await AppSettings.setString(
                        's_bp_mode',
                        v,
                        (x) => AppSettings.bitPerfectMode = x,
                      );
                      await AppSettings.setBool(
                        's_bit_perfect',
                        v != 'off',
                        (_) {},
                      );
                      await AppSettings.setBool(
                        's_dsp_exclusive',
                        v == 'always',
                        (x) => AppSettings.dspExclusiveMode = x,
                      );
                      if (v != 'off') {
                        await AppSettings.setBool(
                          'hifi',
                          true,
                          (x) => AppSettings.hifi = x,
                        );
                        await audio.setPlaybackSpeed(1.0);
                      }
                      await dsp.applyBitPerfectLayer(
                        sampleRate: audio.current.value?.sampleRate ?? 44100,
                      );
                    },
                  ),
                  _choiceTile<String>(
                    title: 'Internal Audio Driver',
                    current: AppSettings.audioDriverMode,
                    options: const [
                      ('hires_direct', 'HiRes Direct Driver (Android 14+ Bit-Perfect)'),
                      ('usb_dac', 'External USB DAC Priority'),
                      ('standard', 'Standard Android Audio Driver'),
                    ],
                    onSelected: (v) async {
                      await AppSettings.setString(
                        's_driver_mode',
                        v,
                        (x) => AppSettings.audioDriverMode = x,
                      );
                      await dsp.applyBitPerfectLayer(
                        sampleRate: audio.current.value?.sampleRate ?? 44100,
                      );
                    },
                  ),
                  _choiceTile<String>(
                    title: 'Android Sample Rate Routing',
                    current: AppSettings.sampleRateMode,
                    options: const [
                      ('variable', 'Variable (Change According to Source)'),
                      ('native', 'Device Native Sample Rate'),
                      ('fixed_44100', 'Fixed 44.1 kHz (CD RedBook)'),
                      ('fixed_48000', 'Fixed 48.0 kHz (Android Native)'),
                      ('fixed_96000', 'Fixed 96.0 kHz (Studio Master)'),
                      ('fixed_192000', 'Fixed 192.0 kHz (Ultra Hi-Res)'),
                    ],
                    onSelected: (v) async {
                      await AppSettings.setString(
                        's_sr_mode',
                        v,
                        (x) => AppSettings.sampleRateMode = x,
                      );
                      await dsp.applyBitPerfectLayer(
                        sampleRate: audio.current.value?.sampleRate ?? 44100,
                      );
                    },
                  ),
                  _choiceTile<int>(
                    title: 'Output PCM Bit Depth',
                    current: AppSettings.outputBitDepth,
                    options: const [
                      (0, 'Auto (Negotiate Best Supported)'),
                      (16, 'Force 16-bit PCM'),
                      (24, '24-bit Packed Hi-Res'),
                      (32, '32-bit Hi-Res PCM'),
                    ],
                    onSelected: (v) async {
                      await AppSettings.setInt(
                        's_bit_depth',
                        v,
                        (x) => AppSettings.outputBitDepth = x,
                      );
                      await dsp.applyBitPerfectLayer(
                        sampleRate: audio.current.value?.sampleRate ?? 44100,
                      );
                    },
                  ),
                  _choiceTile<String>(
                    title: 'Upsample Mode',
                    current: AppSettings.upsampleMode,
                    options: const [
                      ('off', 'Off (Untouched Bit-Perfect Rate)'),
                      ('integer', 'Integer Multiple Only (e.g. 44.1 -> 88.2 / 176.4)'),
                      ('max', 'Max DAC Supported Sample Rate'),
                    ],
                    onSelected: (v) async {
                      await AppSettings.setString(
                        's_upsample_mode',
                        v,
                        (x) => AppSettings.upsampleMode = x,
                      );
                      await dsp.applyBitPerfectLayer(
                        sampleRate: audio.current.value?.sampleRate ?? 44100,
                      );
                    },
                  ),
                  _switchTile(
                    title: 'Bypass System Audio Effects',
                    subtitle: 'Closes external Android EQ / spatial audio sessions for pure output',
                    value: AppSettings.bypassSystemEffects,
                    onChanged: (v) async {
                      await AppSettings.setBool(
                        's_bypass_sys_fx',
                        v,
                        (x) => AppSettings.bypassSystemEffects = x,
                      );
                      await dsp.applyBitPerfectLayer(
                        sampleRate: audio.current.value?.sampleRate ?? 44100,
                      );
                    },
                  ),
                  _switchTile(
                    title: 'Auto-Bypass DSP in Bit-Perfect',
                    subtitle: 'Disable EQ, BassBoost & Preamp when Bit-Perfect is active',
                    value: AppSettings.bitPerfectBypassDsp,
                    onChanged: (v) async {
                      await AppSettings.setBool(
                        's_bp_bypass_dsp',
                        v,
                        (x) => AppSettings.bitPerfectBypassDsp = x,
                      );
                      await dsp.applyBitPerfectLayer(
                        sampleRate: audio.current.value?.sampleRate ?? 44100,
                      );
                    },
                  ),
                  _switchTile(
                    title: 'Unity 0 dB Hardware Volume Lock',
                    subtitle: 'Lock digital player gain to 100% during Bit-Perfect playback',
                    value: AppSettings.hardwareVolumeLock,
                    onChanged: (v) => AppSettings.setBool(
                      's_hw_vol_lock',
                      v,
                      (x) => AppSettings.hardwareVolumeLock = x,
                    ),
                  ),
                  _switchTile(
                    title: 'Hi-Fi Lossless Streaming',
                    subtitle: AppSettings.hifi
                        ? 'Original FLAC / WAV stream'
                        : 'FFmpeg 320kbps MP3 stream',
                    value: AppSettings.hifi,
                    onChanged: (v) async {
                      await AppSettings.setBool('hifi', v, (x) => AppSettings.hifi = x);
                      final token =
                          (await SharedPreferences.getInstance()).getString('token');
                      if (token != null) {
                        try {
                          await Api.post(
                            Uri.parse(
                              "${Config.baseUrl}/user/settings?token=$token&hifi=$v",
                            ),
                          );
                        } catch (e) {
                          debugPrint('[Settings] failed to sync hifi setting: $e');
                        }
                      }
                    },
                  ),
                  _choiceTile<String>(
                    title: 'Default Download Quality',
                    current: AppSettings.downloadQuality,
                    options: const [
                      ('original', 'Original Lossless (FLAC / WAV / Native)'),
                      ('320', 'Extreme (320 kbps MP3)'),
                      ('192', 'Balanced (192 kbps MP3)'),
                      ('128', 'Data Saver (128 kbps MP3)'),
                    ],
                    onSelected: (v) => AppSettings.setString(
                      's_dl_quality',
                      v,
                      (x) => AppSettings.downloadQuality = x,
                    ),
                  ),
                ],
              );
            },
          ),

          // 1B. USB DAC, BLUETOOTH HI-RES & BUFFER ENGINE
          _group(
            icon: Icons.usb_rounded,
            title: 'USB DAC, Bluetooth & Buffer',
            subtitle: 'LDAC profile, DAC warm-up, ReplayGain offset & stream buffer',
            children: [
              _switchTile(
                title: 'Prioritize External USB DAC',
                subtitle: 'Prefer connected USB Audio Class DACs over internal output when supported by Android',
                value: AppSettings.usbDacPriority,
                onChanged: (v) => AppSettings.setBool(
                  's_usb_priority',
                  v,
                  (x) => AppSettings.usbDacPriority = x,
                ),
              ),
              _choiceTile<int>(
                title: 'DAC Warm-Up Silence Delay',
                current: AppSettings.dacWarmupMs,
                options: const [
                  (0, 'None (Instant Start)'),
                  (100, '100 ms'),
                  (200, '200 ms'),
                  (300, '300 ms'),
                  (500, '500 ms'),
                  (1000, '1000 ms (Slow USB DAC Lock)'),
                ],
                onSelected: (v) => AppSettings.setInt(
                  's_dac_warmup',
                  v,
                  (x) => AppSettings.dacWarmupMs = x,
                ),
              ),
              _switchTile(
                title: 'Use HiRes Direct over Bluetooth',
                subtitle: 'Best-effort hint to Android; actual codec/rate depends on headset & OS support',
                value: AppSettings.useBtHiRes,
                onChanged: (v) => AppSettings.setBool(
                  's_bt_hires',
                  v,
                  (x) => AppSettings.useBtHiRes = x,
                ),
              ),
              _choiceTile<String>(
                title: 'LDAC / Bluetooth Quality Target',
                current: AppSettings.ldacQuality,
                options: const [
                  ('990', 'Audio Quality Priority (990/909 kbps)'),
                  ('660', 'Balanced Quality (660/606 kbps)'),
                  ('330', 'Connection Stability (330/303 kbps)'),
                  ('abr', 'Adaptive Bit Rate (ABR)'),
                  ('active', 'Use System Default'),
                ],
                onSelected: (v) => AppSettings.setString(
                  's_ldac_quality',
                  v,
                  (x) => AppSettings.ldacQuality = x,
                ),
              ),
              _switchTile(
                title: 'BT Integer Sample Rate Division',
                subtitle: 'Choose exact factor (e.g. 176.4k -> 88.2k instead of 96k)',
                value: AppSettings.btIntegerDivision,
                onChanged: (v) => AppSettings.setBool(
                  's_bt_int_div',
                  v,
                  (x) => AppSettings.btIntegerDivision = x,
                ),
              ),
              _switchTile(
                title: 'Pause on Bluetooth Disconnect',
                subtitle: 'Immediately pause playback when BT headset disconnects',
                value: AppSettings.pauseOnBtDisconnect,
                onChanged: (v) => AppSettings.setBool(
                  's_bt_disconnect_pause',
                  v,
                  (x) => AppSettings.pauseOnBtDisconnect = x,
                ),
              ),
              ListTile(
                dense: true,
                leading: const Icon(
                  Icons.bluetooth_searching_rounded,
                  color: Colors.lightBlueAccent,
                ),
                title: const Text(
                  'Inspect Active Bluetooth Codec',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
                subtitle: const Text(
                  'Reads live LDAC / aptX / SSC / AAC sample rate & bit depth',
                  style: TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
                onTap: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  final ok = await dsp.requestBtPermission();
                  if (mounted) {
                    final codec = dsp.outputInfo.value?.btCodecLabel ?? '';
                    messenger.showSnackBar(
                      SnackBar(
                        content: Text(
                          ok
                              ? (codec.isNotEmpty
                                  ? 'Active BT Codec: $codec'
                                  : 'BT permission granted (connect BT audio to read codec)')
                              : 'Bluetooth Connect permission denied',
                        ),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
              ),
              _sliderTile(
                title: 'Network Buffer Size',
                subtitle: 'Pre-buffer depth for hi-res FLAC/WAV network streams (next track)',
                value: AppSettings.networkBufferSec.toDouble(),
                min: 4,
                max: 30,
                divisions: 13,
                badge: '${AppSettings.networkBufferSec}s',
                onChanged: (v) async {
                  await AppSettings.setInt(
                    's_net_buf_sec',
                    v.round(),
                    (x) => AppSettings.networkBufferSec = x,
                  );
                  if (mounted) setState(() {});
                },
              ),
              _switchTile(
                title: 'Quick Start Network Playback',
                subtitle: 'Start playback after initial buffer threshold (fast skip response)',
                value: AppSettings.quickStart,
                onChanged: (v) => AppSettings.setBool(
                  's_quick_start',
                  v,
                  (x) => AppSettings.quickStart = x,
                ),
              ),
              _choiceTile<String>(
                title: 'ReplayGain Mode',
                current: AppSettings.replayGainMode,
                options: const [
                  ('off', 'Off'),
                  ('track', 'Track Gain'),
                  ('album', 'Album Gain'),
                ],
                onSelected: (v) => AppSettings.setString(
                  's_replaygain',
                  v,
                  (x) => AppSettings.replayGainMode = x,
                ),
              ),
              _sliderTile(
                title: 'ReplayGain Preamp Compensation',
                subtitle: 'Applies gain offset when Bit-Perfect unity lock is off',
                value: AppSettings.replayGainOffsetDb,
                min: -6.0,
                max: 12.0,
                divisions: 36,
                badge:
                    '${AppSettings.replayGainOffsetDb >= 0 ? "+" : ""}${AppSettings.replayGainOffsetDb.toStringAsFixed(1)} dB',
                onChanged: (v) async {
                  await AppSettings.setDouble(
                    's_rg_offset',
                    v,
                    (x) => AppSettings.replayGainOffsetDb = x,
                  );
                  if (mounted) setState(() {});
                },
              ),
              _choiceTile<String>(
                title: 'Software Volume Curve',
                current: AppSettings.softwareVolumeCurve,
                options: const [
                  ('decibels', 'Decibels (Logarithmic)'),
                  ('cubic', 'Cubic'),
                  ('linear', 'Linear'),
                ],
                onSelected: (v) => AppSettings.setString(
                  's_vol_curve',
                  v,
                  (x) => AppSettings.softwareVolumeCurve = x,
                ),
              ),
            ],
          ),

          // 2. DSP & SOUND SHAPING
          _group(
            icon: Icons.graphic_eq_rounded,
            title: 'DSP, Equalizer & Preamp',
            subtitle: '10-band EQ, Bass Boost, Stereo Widener, +15dB Preamp',
            children: [
              ListTile(
                dense: true,
                title: const Text(
                  'Open Full DSP Audio Studio',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                subtitle: const Text(
                  '10-Band EQ, Preamp Boost, Bass & Stereo Widener',
                  style: TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
                trailing: const Icon(Icons.open_in_new_rounded, size: 19),
                onTap: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => const EqualizerSheet(),
                ),
              ),
              ValueListenableBuilder<double>(
                valueListenable: dsp.preampDb,
                builder: (_, db, _) => _switchTile(
                  title: 'Preamp / Gain Boost',
                  subtitle: db > 0.05
                      ? '+${db.toStringAsFixed(1)} dB amplifier boost'
                      : (db < -0.05
                          ? '${db.toStringAsFixed(1)} dB attenuation'
                          : 'Disabled (0.0 dB)'),
                  value: db > 0.05,
                  onChanged: (v) => dsp.setPreamp(v ? 5.0 : 0.0),
                ),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: dsp.bassEnabled,
                builder: (_, on, _) => ValueListenableBuilder<int>(
                  valueListenable: dsp.bassStrength,
                  builder: (_, strength, _) => _switchTile(
                    title: 'Hardware Bass Boost',
                    subtitle: '${(strength / 10).round()}% strength',
                    value: on,
                    onChanged: (v) => dsp.setBass(v, strength),
                  ),
                ),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: dsp.virtualizerEnabled,
                builder: (_, on, _) => ValueListenableBuilder<int>(
                  valueListenable: dsp.virtualizerStrength,
                  builder: (_, strength, _) => _switchTile(
                    title: 'Stereo Widener / Virtualizer',
                    subtitle: '${(strength / 10).round()}% width',
                    value: on,
                    onChanged: (v) => dsp.setVirtualizer(v, strength),
                  ),
                ),
              ),
            ],
          ),

          // 3. PLAYBACK & QUEUE
          _group(
            icon: Icons.play_circle_outline_rounded,
            title: 'Playback & Queue',
            subtitle: 'Speed, crossfade, headset focus, prev threshold',
            children: [
              _choiceTile<double>(
                title: 'Default Playback Speed',
                current: AppSettings.defaultSpeed,
                options: const [
                  (0.75, '0.75x'),
                  (1.0, '1.0x (Normal)'),
                  (1.25, '1.25x'),
                  (1.5, '1.5x'),
                ],
                onSelected: (v) async {
                  await AppSettings.setDouble(
                    's_default_speed',
                    v,
                    (x) => AppSettings.defaultSpeed = x,
                  );
                  await audio.setPlaybackSpeed(v);
                },
              ),
              _choiceTile<int>(
                title: 'Crossfade / Gapless',
                current: AppSettings.crossfadeSeconds,
                options: const [
                  (0, 'Gapless / Off'),
                  (2, '2 seconds'),
                  (4, '4 seconds'),
                  (6, '6 seconds'),
                ],
                onSelected: (v) => AppSettings.setInt(
                  's_crossfade',
                  v,
                  (x) => AppSettings.crossfadeSeconds = x,
                ),
              ),
              _switchTile(
                title: 'Pause on Headset Disconnect',
                subtitle: 'Pause immediately when audio output unplugs',
                value: AppSettings.pauseOnHeadsetDisconnect,
                onChanged: (v) => AppSettings.setBool(
                  's_headset_pause',
                  v,
                  (x) => AppSettings.pauseOnHeadsetDisconnect = x,
                ),
              ),
              _choiceTile<int>(
                title: 'Previous Track Restart Threshold',
                current: AppSettings.skipPrevThresholdSec,
                options: const [
                  (0, 'Always go to previous track'),
                  (3, 'Restart track after 3 seconds'),
                  (5, 'Restart track after 5 seconds'),
                ],
                onSelected: (v) => AppSettings.setInt(
                  's_prev_thresh',
                  v,
                  (x) => AppSettings.skipPrevThresholdSec = x,
                ),
              ),
            ],
          ),

          // 4. DISPLAY, 120HZ & WAVEFORM
          _group(
            icon: Icons.bolt_rounded,
            title: 'Display, 120Hz & Waveform',
            subtitle: 'Refresh rate, moving 45s wave window, ambient tint, lists',
            children: [
              _switchTile(
                title: '120Hz High Refresh Rate Lock',
                subtitle: 'Lock max display Hz for silky 120fps animations',
                value: AppSettings.highRefreshRate120,
                onChanged: (v) => AppSettings.setBool(
                  's_120hz',
                  v,
                  (x) => AppSettings.highRefreshRate120 = x,
                ),
              ),
              _choiceTile<int>(
                title: 'Moving Waveform Time Window',
                current: AppSettings.waveWindowSec,
                options: const [
                  (30, '30 seconds visible'),
                  (45, '45 seconds visible (Recommended)'),
                  (60, '60 seconds visible'),
                ],
                onSelected: (v) => AppSettings.setInt(
                  's_wave_window',
                  v,
                  (x) => AppSettings.waveWindowSec = x,
                ),
              ),
              _choiceTile<int>(
                title: 'Waveform Bar Density',
                current: AppSettings.waveBarDensity,
                options: const [
                  (1, 'Ultra Wide (1 / sec)'),
                  (2, 'Wide Bars (2 / sec)'),
                  (3, 'Balanced (3 / sec)'),
                  (4, 'Fine Detail (4 / sec)'),
                ],
                onSelected: (v) => AppSettings.setInt(
                  's_wave_density',
                  v,
                  (x) => AppSettings.waveBarDensity = x,
                ),
              ),
              _sliderTile(
                title: 'Waveform Height',
                subtitle: 'Adjust the height of the moving waveform scrubber',
                value: AppSettings.waveHeight,
                min: 48.0,
                max: 128.0,
                divisions: 16,
                badge: '${AppSettings.waveHeight.round()} px',
                onChanged: (v) async {
                  await AppSettings.setDouble(
                    's_wave_height',
                    v,
                    (x) => AppSettings.waveHeight = x,
                  );
                  if (mounted) setState(() {});
                },
              ),
              _choiceTile<double>(
                title: 'Ambient Album-Art Tint',
                current: AppSettings.ambientIntensity,
                options: const [
                  (0.0, 'Pure AMOLED Black (0%)'),
                  (0.35, 'Minimal Tint (35%)'),
                  (0.55, 'Balanced Tint (55%)'),
                  (0.85, 'Rich Tint (85%)'),
                ],
                onSelected: (v) => AppSettings.setDouble(
                  's_ambient',
                  v,
                  (x) => AppSettings.ambientIntensity = x,
                ),
              ),
              _sliderTile(
                title: 'Player Background Blur',
                subtitle: 'Controls frosted artwork blur behind the player',
                value: AppSettings.playerBlurSigma,
                min: 6.0,
                max: 50.0,
                divisions: 22,
                badge: '${AppSettings.playerBlurSigma.round()}',
                onChanged: (v) async {
                  await AppSettings.setDouble(
                    's_player_blur',
                    v,
                    (x) => AppSettings.playerBlurSigma = x,
                  );
                  if (mounted) setState(() {});
                },
              ),
              _sliderTile(
                title: 'Player Title / Text Size',
                subtitle: 'Scale song title size on the Now Playing screen',
                value: AppSettings.playerTitleSize,
                min: 16.0,
                max: 32.0,
                divisions: 16,
                badge: '${AppSettings.playerTitleSize.round()}sp',
                onChanged: (v) async {
                  await AppSettings.setDouble(
                    's_player_title_sz',
                    v,
                    (x) => AppSettings.playerTitleSize = x,
                  );
                  if (mounted) setState(() {});
                },
              ),
              _switchTile(
                title: 'Show kHz / kbps / Format Pill',
                subtitle: 'Display live audio specs in player',
                value: AppSettings.showQualityBadge,
                onChanged: (v) => AppSettings.setBool(
                  's_quality_badge',
                  v,
                  (x) => AppSettings.showQualityBadge = x,
                ),
              ),
              _switchTile(
                title: 'Show Format Badges in Lists',
                subtitle: 'FLAC / WAV / MP3 chips on song cards',
                value: AppSettings.showFormatBadges,
                onChanged: (v) => AppSettings.setBool(
                  's_fmt_badges',
                  v,
                  (x) => AppSettings.showFormatBadges = x,
                ),
              ),
              _switchTile(
                title: 'Compact Song Rows',
                subtitle: 'Show more songs per screen',
                value: AppSettings.compactLists,
                onChanged: (v) => AppSettings.setBool(
                  's_compact_lists',
                  v,
                  (x) => AppSettings.compactLists = x,
                ),
              ),
              _switchTile(
                title: 'Keep Screen On',
                subtitle: 'Prevent screen sleep while listening',
                value: AppSettings.keepScreenOn,
                onChanged: (v) => AppSettings.setBool(
                  's_keep_screen_on',
                  v,
                  (x) => AppSettings.keepScreenOn = x,
                ),
              ),
            ],
          ),

          // 5. LYRICS & GESTURES
          _group(
            icon: Icons.lyrics_outlined,
            title: 'Lyrics & Gestures',
            subtitle: 'Full-screen lyrics blur, glow, local fallback, finger threshold',
            children: [
              _switchTile(
                title: 'Auto-Fetch Missing Lyrics',
                subtitle: 'Use local file tags/.lrc first, then ask server/LRCLIB',
                value: AppSettings.autoFetchLyrics,
                onChanged: (v) => AppSettings.setBool(
                  's_auto_lyrics',
                  v,
                  (x) => AppSettings.autoFetchLyrics = x,
                ),
              ),
              _switchTile(
                title: 'Local Player: Ask Server Fallback',
                subtitle: 'If local song has no embedded lyrics, query Melodista server',
                value: AppSettings.localLyricsServerFallback,
                onChanged: (v) => AppSettings.setBool(
                  's_local_lyrics_srv',
                  v,
                  (x) => AppSettings.localLyricsServerFallback = x,
                ),
              ),
              _switchTile(
                title: 'Letter-by-Letter Karaoke Glow',
                subtitle: 'Neon letter illumination on active lyrics',
                value: AppSettings.karaokeWordGlow,
                onChanged: (v) => AppSettings.setBool(
                  's_karaoke_glow',
                  v,
                  (x) => AppSettings.karaokeWordGlow = x,
                ),
              ),
              _sliderTile(
                title: 'Lyrics Font Size',
                subtitle: 'Large: 28sp • XL: 34sp • Huge: 40sp',
                value: AppSettings.lyricsFontSize,
                min: 18.0,
                max: 42.0,
                divisions: 12,
                badge: '${AppSettings.lyricsFontSize.round()}sp',
                onChanged: (v) async {
                  await AppSettings.setDouble(
                    's_lyrics_font',
                    v,
                    (x) => AppSettings.lyricsFontSize = x,
                  );
                  if (mounted) setState(() {});
                },
              ),
              _choiceTile<double>(
                title: 'Lyrics Background Art Blur',
                current: AppSettings.lyricsBlurSigma,
                options: const [
                  (12.0, 'Light Blur (Art clear)'),
                  (22.0, 'Balanced Frosted'),
                  (34.0, 'Deep Soft Blur'),
                ],
                onSelected: (v) => AppSettings.setDouble(
                  's_lyrics_blur',
                  v,
                  (x) => AppSettings.lyricsBlurSigma = x,
                ),
              ),
              _choiceTile<double>(
                title: 'Lyrics Overlay Darkening',
                current: AppSettings.lyricsGlassOpacity,
                options: const [
                  (0.28, 'Extra Transparent (28%)'),
                  (0.42, 'Balanced (42%)'),
                  (0.62, 'High Contrast (62%)'),
                ],
                onSelected: (v) => AppSettings.setDouble(
                  's_lyrics_opacity',
                  v,
                  (x) => AppSettings.lyricsGlassOpacity = x,
                ),
              ),
              _choiceTile<bool>(
                title: 'Lyrics Alignment Style',
                current: AppSettings.lyricsCentered,
                options: const [
                  (false, 'Left-Aligned'),
                  (true, 'Center-Aligned'),
                ],
                onSelected: (v) => AppSettings.setBool(
                  's_lyrics_centered',
                  v,
                  (x) => AppSettings.lyricsCentered = x,
                ),
              ),
              _sliderTile(
                title: 'Lyrics Sync Offset',
                subtitle: 'Fine-tune timing (+ advances lyrics earlier, - delays)',
                value: AppSettings.lyricsSyncOffsetMs.toDouble(),
                min: -500,
                max: 500,
                divisions: 20,
                badge:
                    '${AppSettings.lyricsSyncOffsetMs > 0 ? '+' : ''}${AppSettings.lyricsSyncOffsetMs} ms',
                onChanged: (v) async {
                  await AppSettings.setInt(
                    's_lyrics_sync_ms',
                    v.round(),
                    (x) => AppSettings.lyricsSyncOffsetMs = x,
                  );
                  if (mounted) setState(() {});
                },
              ),
              _choiceTile<int>(
                title: 'Double-Tap Seek Step',
                current: AppSettings.doubleTapSeekSec,
                options: const [
                  (5, '5 seconds'),
                  (10, '10 seconds'),
                  (15, '15 seconds'),
                  (30, '30 seconds'),
                ],
                onSelected: (v) => AppSettings.setInt(
                  's_dt_seek',
                  v,
                  (x) => AppSettings.doubleTapSeekSec = x,
                ),
              ),
              _switchTile(
                title: 'Finger-Follow Swipe to Skip',
                subtitle: 'Drag artwork left/right and release past threshold',
                value: AppSettings.swipeToSkip,
                onChanged: (v) => AppSettings.setBool(
                  's_swipe_skip',
                  v,
                  (x) => AppSettings.swipeToSkip = x,
                ),
              ),
              _choiceTile<double>(
                title: 'Swipe Commit Distance',
                current: AppSettings.swipeThresholdFraction,
                options: const [
                  (0.18, 'Sensitive (18% width)'),
                  (0.26, 'Balanced (26% width)'),
                  (0.36, 'Deliberate (36% width)'),
                ],
                onSelected: (v) => AppSettings.setDouble(
                  's_swipe_thresh',
                  v,
                  (x) => AppSettings.swipeThresholdFraction = x,
                ),
              ),
              _switchTile(
                title: 'Swipe Up on Artwork for Full-Screen Lyrics',
                subtitle: 'Swipe up on album art to enter full-screen lyrics',
                value: AppSettings.swipeUpLyrics,
                onChanged: (v) => AppSettings.setBool(
                  's_swipe_lyrics',
                  v,
                  (x) => AppSettings.swipeUpLyrics = x,
                ),
              ),
            ],
          ),

          // 6. SERVER, STORAGE & ACCOUNT
          _group(
            icon: Icons.dns_outlined,
            title: 'Server, Storage & Account',
            subtitle: 'Server URL, library rescan, cache, offline storage',
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: ServerSettings(),
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.sync_rounded, color: Colors.white70),
                title: const Text('Rescan Server Library (FLAC/WAV/MP3)'),
                trailing: _rescanning
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        ),
                      )
                    : const Icon(Icons.chevron_right_rounded),
                onTap: _rescanning ? null : _rescanServer,
              ),
              ListTile(
                dense: true,
                leading: const Icon(
                  Icons.cleaning_services_rounded,
                  color: Colors.white70,
                ),
                title: const Text('Clear Cover Image Cache'),
                onTap: () {
                  PaintingBinding.instance.imageCache.clear();
                  PaintingBinding.instance.imageCache.clearLiveImages();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Image cache cleared'),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
              ),
              ListTile(
                dense: true,
                leading:
                    const Icon(Icons.sd_storage_rounded, color: Colors.white70),
                title: const Text('Clear Offline Downloads'),
                subtitle: Text(
                  '${(_offlineBytes / (1024 * 1024)).toStringAsFixed(1)} MB stored',
                  style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
                onTap: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  await LocalMusicService.clearAllDownloads();
                  await _loadStorage();
                  if (mounted) {
                    messenger.showSnackBar(
                      const SnackBar(
                        content: Text('Offline downloads cleared'),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(
                  Icons.restore_rounded,
                  color: Colors.amberAccent,
                ),
                title: const Text(
                  'Reset All Settings to Defaults',
                  style: TextStyle(
                    color: Colors.amberAccent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: _confirmResetSettings,
              ),
              ListTile(
                dense: true,
                leading:
                    const Icon(Icons.logout_rounded, color: Colors.redAccent),
                title: const Text(
                  'Sign Out / Switch Mode',
                  style: TextStyle(
                    color: Colors.redAccent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onTap: _logout,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
