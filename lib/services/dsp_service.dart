import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../api.dart';

class AudioOutputInfo {
  final String deviceName;
  final String deviceType;
  final List<int> sampleRates;
  final List<String> encodings;
  final bool mixerSupported;
  final bool mixerActive;
  final bool bitPerfectActive;
  final String bitPerfectReason;
  final int activeSampleRate;
  final String activeBitDepth;
  final bool usbDacConnected;
  final String usbDacName;
  final int usbVid;
  final int usbPid;
  final String btCodecLabel;
  final bool btPermissionGranted;
  final bool systemEffectsBypassActive;

  const AudioOutputInfo({
    required this.deviceName,
    required this.deviceType,
    required this.sampleRates,
    required this.encodings,
    required this.mixerSupported,
    required this.mixerActive,
    required this.bitPerfectActive,
    required this.bitPerfectReason,
    required this.activeSampleRate,
    required this.activeBitDepth,
    required this.usbDacConnected,
    required this.usbDacName,
    required this.usbVid,
    required this.usbPid,
    required this.btCodecLabel,
    required this.btPermissionGranted,
    required this.systemEffectsBypassActive,
  });

  factory AudioOutputInfo.fromMap(Map<dynamic, dynamic> m) => AudioOutputInfo(
        deviceName: '${m['device_name'] ?? 'System Output'}',
        deviceType: '${m['device_type'] ?? 'Audio Output'}',
        sampleRates: ((m['sample_rates'] as List?) ?? [])
            .map((e) => (e as num).toInt())
            .toList(),
        encodings: ((m['encodings'] as List?) ?? ['16-bit'])
            .map((e) => '$e')
            .toList(),
        mixerSupported: m['mixer_supported'] == true,
        mixerActive: m['mixer_active'] == true,
        bitPerfectActive: m['bit_perfect_active'] == true,
        bitPerfectReason:
            '${m['bit_perfect_reason'] ?? 'Standard Mixing Pipeline'}',
        activeSampleRate: (m['active_sample_rate'] as num?)?.toInt() ?? 44100,
        activeBitDepth: '${m['active_bit_depth'] ?? 'Auto'}',
        usbDacConnected: m['usb_dac_connected'] == true,
        usbDacName: '${m['usb_dac_name'] ?? ''}',
        usbVid: (m['usb_vid'] as num?)?.toInt() ?? 0,
        usbPid: (m['usb_pid'] as num?)?.toInt() ?? 0,
        btCodecLabel: '${m['bt_codec_label'] ?? ''}',
        btPermissionGranted: m['bt_permission_granted'] == true,
        systemEffectsBypassActive:
            m['system_effects_bypass_active'] == true ||
                m['samsung_bypass_active'] == true,
      );
}

/// Amplifier DSP controller for Android audio effects and bit-perfect mode.
class DspService {
  static const _channel = MethodChannel('melodia/dsp');

  static const visualFreqs = [
    31.0,
    62.0,
    125.0,
    250.0,
    500.0,
    1000.0,
    2000.0,
    4000.0,
    8000.0,
    16000.0,
  ];

  static const presets = <String, List<double>>{
    'Flat': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    'Deep Bass': [9.0, 8.0, 6.0, 2.5, 0, 0, 1.5, 3.5, 4.5, 4.5],
    'V-Shape': [8.0, 6.0, 2.5, -2.0, -3.5, -2.0, 1.5, 5.0, 7.0, 7.5],
    'Rock': [7.0, 5.0, 2.0, -1.5, -2.0, 1.0, 3.5, 5.5, 6.0, 5.5],
    'Techno': [9.0, 7.5, 3.0, -2.0, -2.5, 0, 3.5, 5.5, 7.0, 6.5],
    'Vocal Clarity': [-3.5, -2.5, -1.0, 2.0, 5.0, 6.5, 5.5, 3.5, 1.5, 0],
    'Acoustic': [4.5, 3.0, 2.0, 1.5, 2.0, 2.0, 3.0, 4.0, 3.5, 2.0],
    'Late Night': [5.5, 4.0, 1.5, -1.0, -1.5, 0, 2.0, 2.5, -1.0, -2.5],
  };

  static const _presetPreampDrive = <String, double>{
    'Flat': 0.0,
    'Deep Bass': 4.0,
    'V-Shape': 4.5,
    'Rock': 4.0,
    'Techno': 5.0,
    'Vocal Clarity': 3.5,
    'Acoustic': 3.0,
    'Late Night': 3.5,
  };

  final ValueNotifier<bool> eqEnabled = ValueNotifier(false);
  final ValueNotifier<List<double>> bandGains =
      ValueNotifier(List.filled(10, 0.0));
  final ValueNotifier<String?> activePreset = ValueNotifier(null);

  final ValueNotifier<double> preampDb = ValueNotifier(0.0); // -6..+15 dB
  final ValueNotifier<bool> dynamicsActive = ValueNotifier(false);

  final ValueNotifier<bool> bassEnabled = ValueNotifier(false);
  final ValueNotifier<int> bassStrength = ValueNotifier(500);

  final ValueNotifier<bool> virtualizerEnabled = ValueNotifier(false);
  final ValueNotifier<int> virtualizerStrength = ValueNotifier(450);

  final ValueNotifier<int> reverbPreset = ValueNotifier(0);
  final ValueNotifier<bool> reverbSupported = ValueNotifier(false);

  final ValueNotifier<AudioOutputInfo?> outputInfo = ValueNotifier(null);

  int _sessionId = 0;
  int _lastSyncedSessionId = 0;
  ({
    String mode,
    int sampleRate,
    String sampleRateMode,
    int targetSampleRate,
    int bitDepth,
    String upsampleMode,
    bool bypassSystemEffects,
    String driverMode,
    bool exclusive,
    bool bypassDsp,
  })? _lastBitPerfectConfig;
  AndroidEqualizer? _equalizer;
  VoidCallback? onBtDisconnected;

  Future<void> init(
    AndroidEqualizer equalizer,
    AudioPlayer player, {
    VoidCallback? onBluetoothDisconnect,
  }) async {
    _equalizer = equalizer;
    onBtDisconnected = onBluetoothDisconnect;
    if (Platform.isAndroid) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onOutputChanged' && call.arguments is Map) {
          _lastBitPerfectConfig = null;
          outputInfo.value =
              AudioOutputInfo.fromMap(call.arguments as Map<dynamic, dynamic>);
          unawaited(_syncAllNativeEffects());
        } else if (call.method == 'onBtDisconnected') {
          onBtDisconnected?.call();
        }
      });
    }
    await _loadPrefs();
    await applyBitPerfectLayer(
      sampleRate: AppSettings.bitPerfectSampleRate > 0
          ? AppSettings.bitPerfectSampleRate
          : 44100,
    );
    player.androidAudioSessionIdStream.listen((sid) {
      if (sid != null && sid > 0 &&
          (sid != _sessionId || sid != _lastSyncedSessionId)) {
        _sessionId = sid;
        _syncAllNativeEffects();
      }
    });
  }

  Future<void> attachSessionId(int sid) async {
    if (sid > 0 && sid != _sessionId) {
      _sessionId = sid;
      await _syncAllNativeEffects();
    }
  }

  Future<void> _loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    eqEnabled.value = p.getBool('dsp_eq_enabled') ?? false;
    activePreset.value = p.getString('dsp_eq_preset');
    final saved = p.getStringList('dsp_eq_10') ??
        p.getStringList('dsp_eq_bands_10');
    if (saved != null && saved.length == 10) {
      bandGains.value = saved.map((e) => double.tryParse(e) ?? 0.0).toList();
    } else {
      bandGains.value = List.filled(10, 0.0);
    }
    preampDb.value = (p.getDouble('dsp_preamp_db') ?? 0.0).clamp(-6.0, 15.0);
    bassEnabled.value = p.getBool('dsp_bass_on') ?? false;
    bassStrength.value = (p.getInt('dsp_bass_val') ?? 500).clamp(0, 1000);
    virtualizerEnabled.value = p.getBool('dsp_virt_on') ?? false;
    virtualizerStrength.value = (p.getInt('dsp_virt_val') ?? 450).clamp(0, 1000);
    reverbPreset.value = p.getInt('dsp_reverb') ?? 0;
  }

  bool get _bypassDsp {
    if (AppSettings.dspExclusiveMode) return true;
    final active = outputInfo.value?.bitPerfectActive ?? AppSettings.bitPerfect;
    return active && AppSettings.bitPerfectBypassDsp;
  }

  bool get isBitPerfectActive =>
      AppSettings.dspExclusiveMode ||
      (outputInfo.value?.bitPerfectActive ?? AppSettings.bitPerfect);

  Future<void> setExclusiveMode(bool exclusive, {int sampleRate = 44100}) async {
    await AppSettings.setBool(
      's_dsp_exclusive',
      exclusive,
      (v) => AppSettings.dspExclusiveMode = v,
    );
    await AppSettings.setString(
      's_bp_mode',
      exclusive ? 'when_possible' : 'off',
      (x) => AppSettings.bitPerfectMode = x,
    );
    await AppSettings.setBool(
      's_bit_perfect',
      exclusive,
      (_) {},
    );
    await applyBitPerfectLayer(sampleRate: sampleRate);
  }

  Future<bool> requestBtPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('requestBtPermission');
      await refreshOutputInfo();
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  Future<AudioOutputInfo?> applyBitPerfectLayer({int sampleRate = 44100}) async {
    final cfg = (
      mode: AppSettings.bitPerfectMode,
      sampleRate: sampleRate,
      sampleRateMode: AppSettings.sampleRateMode,
      targetSampleRate: AppSettings.bitPerfectSampleRate,
      bitDepth: AppSettings.outputBitDepth,
      upsampleMode: AppSettings.upsampleMode,
      bypassSystemEffects: AppSettings.bypassSystemEffects,
      driverMode: AppSettings.audioDriverMode,
      exclusive: AppSettings.dspExclusiveMode,
      bypassDsp: AppSettings.bitPerfectBypassDsp,
    );
    if (cfg == _lastBitPerfectConfig && outputInfo.value != null) {
      if (_sessionId != _lastSyncedSessionId) {
        await _syncAllNativeEffects();
      }
      return outputInfo.value;
    }

    if (Platform.isAndroid) {
      try {
        final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
          'setBitPerfect',
          {
            'mode': cfg.mode,
            'enabled': AppSettings.bitPerfect,
            'trackSampleRate': cfg.sampleRate,
            'sampleRateMode': cfg.sampleRateMode,
            'targetSampleRate': cfg.targetSampleRate,
            'bitDepth': cfg.bitDepth,
            'upsampleMode': cfg.upsampleMode,
            'exclusiveMode': cfg.exclusive,
            'bypassSystemEffects': cfg.bypassSystemEffects,
            'driverMode': cfg.driverMode,
          },
        );
        if (raw != null) {
          outputInfo.value = AudioOutputInfo.fromMap(raw);
          _lastBitPerfectConfig = cfg;
        }
      } catch (e) {
        debugPrint('[DSP] setBitPerfect failed: $e');
      }
    } else {
      _lastBitPerfectConfig = cfg;
    }
    await _syncAllNativeEffects();
    return outputInfo.value;
  }

  Future<AudioOutputInfo?> refreshOutputInfo() async {
    if (!Platform.isAndroid) return null;
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getAudioOutputInfo',
      );
      if (raw != null) {
        final prev = outputInfo.value;
        final next = AudioOutputInfo.fromMap(raw);
        if (prev == null ||
            next.deviceName != prev.deviceName ||
            next.deviceType != prev.deviceType ||
            next.usbVid != prev.usbVid ||
            next.usbPid != prev.usbPid) {
          _lastBitPerfectConfig = null;
        }
        outputInfo.value = next;
      }
    } catch (e) {
      debugPrint('[DSP] refreshOutputInfo failed: $e');
    }
    return outputInfo.value;
  }

  Future<void> _syncAllNativeEffects() async {
    if (!Platform.isAndroid || _sessionId <= 0 || _bypassDsp) {
      dynamicsActive.value = false;
      await _applyHardwareEq();
      _lastSyncedSessionId = _sessionId;
      return;
    }
    try {
      await _channel.invokeMethod('attachSession', {'sessionId': _sessionId});
      await _syncDynamics();
      await _applyHardwareEq();
      await _channel.invokeMethod('setBassBoost', {
        'sessionId': _sessionId,
        'enabled': bassEnabled.value,
        'strength': bassStrength.value,
      });
      await _channel.invokeMethod('setVirtualizer', {
        'sessionId': _sessionId,
        'enabled': virtualizerEnabled.value,
        'strength': virtualizerStrength.value,
      });
      if (reverbSupported.value) {
        final ok = await _channel.invokeMethod<bool>('setReverb', {
          'sessionId': _sessionId,
          'preset': reverbPreset.value,
        });
        reverbSupported.value = ok == true;
      }
      _lastSyncedSessionId = _sessionId;
    } catch (e) {
      debugPrint('[DSP] failed to sync native effects: $e');
    }
  }

  Future<void> _syncDynamics() async {
    if (!Platform.isAndroid || _sessionId <= 0 || _bypassDsp) {
      dynamicsActive.value = false;
      return;
    }
    try {
      final ok = await _channel.invokeMethod<bool>('applyDynamics', {
        'sessionId': _sessionId,
        'eqEnabled': eqEnabled.value,
        'bandGains': bandGains.value,
        'bandFreqs': visualFreqs,
        'preampDb': preampDb.value,
      });
      dynamicsActive.value = ok == true;
    } catch (_) {
      dynamicsActive.value = false;
    }
  }

  Future<void> _applyHardwareEq() async {
    final eq = _equalizer;
    if (eq == null) return;
    try {
      final useFallbackEq = !_bypassDsp && !dynamicsActive.value && eqEnabled.value;
      await eq.setEnabled(useFallbackEq);
      if (!useFallbackEq) return;
      final params = await eq.parameters;
      final gains = bandGains.value;
      for (final band in params.bands) {
        final target = _interpolateGain(band.centerFrequency, gains, visualFreqs);
        await band.setGain(
          target.clamp(params.minDecibels, params.maxDecibels).toDouble(),
        );
      }
    } catch (e) {
      debugPrint('[DSP] failed to apply hardware EQ: $e');
    }
  }

  double _interpolateGain(double hz, List<double> gains, List<double> freqs) {
    if (gains.isEmpty || freqs.isEmpty) return 0.0;
    final logHz = log(max(hz, 20.0));
    if (hz <= freqs.first) return gains.first;
    if (hz >= freqs.last) return gains.last;
    final n = min(gains.length, freqs.length);
    for (var i = 0; i < n - 1; i++) {
      final f0 = freqs[i];
      final f1 = freqs[i + 1];
      if (hz >= f0 && hz <= f1) {
        final t = (logHz - log(f0)) / (log(f1) - log(f0));
        return gains[i] + (gains[i + 1] - gains[i]) * t;
      }
    }
    return 0.0;
  }

  Future<void> setEqEnabled(bool enabled) async {
    eqEnabled.value = enabled;
    final p = await SharedPreferences.getInstance();
    await p.setBool('dsp_eq_enabled', enabled);
    await _syncDynamics();
    await _applyHardwareEq();
  }

  Future<void> setBandGain(int index, double db) async {
    if (index < 0 || index >= bandGains.value.length) return;
    final next = List<double>.from(bandGains.value);
    next[index] = db.clamp(-12.0, 12.0).toDouble();
    bandGains.value = next;
    activePreset.value = null;
    eqEnabled.value = true;
    final p = await SharedPreferences.getInstance();
    await p.setBool('dsp_eq_enabled', true);
    await p.remove('dsp_eq_preset');
    await p.setStringList(
      'dsp_eq_10',
      next.map((v) => v.toStringAsFixed(2)).toList(),
    );
    await _syncDynamics();
    await _applyHardwareEq();
  }

  Future<void> applyPreset(String name) async {
    final values = presets[name];
    if (values == null) return;
    final next = List<double>.from(values);
    bandGains.value = next;
    activePreset.value = name;
    eqEnabled.value = name != 'Flat';
    preampDb.value = _presetPreampDrive[name] ?? 0.0;
    final p = await SharedPreferences.getInstance();
    await p.setBool('dsp_eq_enabled', eqEnabled.value);
    await p.setString('dsp_eq_preset', name);
    await p.setDouble('dsp_preamp_db', preampDb.value);
    await p.setStringList(
      'dsp_eq_10',
      next.map((v) => v.toStringAsFixed(2)).toList(),
    );
    await _syncDynamics();
    await _applyHardwareEq();
  }

  Future<void> setPreamp(double db) async {
    preampDb.value = db.clamp(-6.0, 15.0).toDouble();
    final p = await SharedPreferences.getInstance();
    await p.setDouble('dsp_preamp_db', preampDb.value);
    await _syncDynamics();
  }

  Future<void> setBass(bool enabled, int strength) async {
    bassEnabled.value = enabled;
    bassStrength.value = strength.clamp(0, 1000);
    final p = await SharedPreferences.getInstance();
    await p.setBool('dsp_bass_on', bassEnabled.value);
    await p.setInt('dsp_bass_val', bassStrength.value);
    if (Platform.isAndroid && _sessionId > 0 && !_bypassDsp) {
      await _channel.invokeMethod('setBassBoost', {
        'sessionId': _sessionId,
        'enabled': bassEnabled.value,
        'strength': bassStrength.value,
      });
    }
  }

  Future<void> setVirtualizer(bool enabled, int strength) async {
    virtualizerEnabled.value = enabled;
    virtualizerStrength.value = strength.clamp(0, 1000);
    final p = await SharedPreferences.getInstance();
    await p.setBool('dsp_virt_on', virtualizerEnabled.value);
    await p.setInt('dsp_virt_val', virtualizerStrength.value);
    if (Platform.isAndroid && _sessionId > 0 && !_bypassDsp) {
      await _channel.invokeMethod('setVirtualizer', {
        'sessionId': _sessionId,
        'enabled': virtualizerEnabled.value,
        'strength': virtualizerStrength.value,
      });
    }
  }

  Future<void> setReverb(int preset) async {
    reverbPreset.value = preset;
    final p = await SharedPreferences.getInstance();
    await p.setInt('dsp_reverb', preset);
    if (!reverbSupported.value) return;
    if (Platform.isAndroid && _sessionId > 0 && !_bypassDsp) {
      final ok = await _channel.invokeMethod<bool>('setReverb', {
        'sessionId': _sessionId,
        'preset': preset,
      });
      if (ok != true) reverbSupported.value = false;
    }
  }

  Future<void> resetAll() async {
    bandGains.value = List.filled(10, 0.0);
    activePreset.value = 'Flat';
    eqEnabled.value = false;
    preampDb.value = 0.0;
    bassEnabled.value = false;
    bassStrength.value = 500;
    virtualizerEnabled.value = false;
    virtualizerStrength.value = 450;
    reverbPreset.value = 0;
    final p = await SharedPreferences.getInstance();
    await p.setBool('dsp_eq_enabled', false);
    await p.setString('dsp_eq_preset', 'Flat');
    await p.setStringList('dsp_eq_10', List.filled(10, '0.00'));
    await p.setDouble('dsp_preamp_db', 0.0);
    await p.setBool('dsp_bass_on', false);
    await p.setInt('dsp_bass_val', 500);
    await p.setBool('dsp_virt_on', false);
    await p.setInt('dsp_virt_val', 450);
    await p.setInt('dsp_reverb', 0);
    await _syncAllNativeEffects();
  }
}
