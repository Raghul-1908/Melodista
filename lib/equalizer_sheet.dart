import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'api.dart';
import 'main.dart';
import 'services/dsp_service.dart';

/// Hardware-inspired Equalizer & Amplifier sheet with animated response curve
/// and bipolar studio faders. Room Reverb is omitted because `just_audio` /
/// ExoPlayer does not expose `attachAuxEffect` or `setAuxEffectSendLevel`.
class EqualizerSheet extends StatefulWidget {
  const EqualizerSheet({
    super.key,
    this.accent = const Color(0xFFFFFFFF),
  });

  final Color accent;

  @override
  State<EqualizerSheet> createState() => _EqualizerSheetState();
}

class _EqualizerSheetState extends State<EqualizerSheet>
    with TickerProviderStateMixin {
  final dsp = audio.dsp;
  int _tab = 0; // 0 = EQ, 1 = Amp

  late final _enterCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
  );
  late final _curveMorphCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    value: 1.0,
  );
  List<double> _fromGains = List.filled(10, 0.0);
  List<double> _toGains = List.filled(10, 0.0);
  List<double> _lastGains = List.filled(10, 0.0);

  @override
  void initState() {
    super.initState();
    _fromGains = List<double>.from(dsp.bandGains.value);
    _toGains = List<double>.from(dsp.bandGains.value);
    _lastGains = List<double>.from(dsp.bandGains.value);
    dsp.bandGains.addListener(_onBandsChanged);
    _enterCtrl.forward();
  }

  void _onBandsChanged() {
    final next = dsp.bandGains.value;
    var maxDelta = 0.0;
    for (var i = 0; i < math.min(next.length, _lastGains.length); i++) {
      maxDelta = math.max(maxDelta, (next[i] - _lastGains[i]).abs());
    }
    _fromGains = _currentMorphedGains();
    _toGains = List<double>.from(next);
    _lastGains = List<double>.from(next);
    // Morph smoothly on preset/reset jumps; snap instantly during finger drag.
    if (maxDelta > 1.4 && !MediaQuery.disableAnimationsOf(context)) {
      _curveMorphCtrl.forward(from: 0);
    } else {
      _curveMorphCtrl.value = 1.0;
    }
  }

  List<double> _currentMorphedGains() {
    final t = Curves.easeOutCubic.transform(_curveMorphCtrl.value);
    return List<double>.generate(10, (i) {
      final a = i < _fromGains.length ? _fromGains[i] : 0.0;
      final b = i < _toGains.length ? _toGains[i] : 0.0;
      return a + (b - a) * t;
    });
  }

  @override
  void dispose() {
    dsp.bandGains.removeListener(_onBandsChanged);
    _enterCtrl.dispose();
    _curveMorphCtrl.dispose();
    super.dispose();
  }

  String _freqLabel(double hz) => hz >= 1000
      ? '${(hz / 1000).toStringAsFixed(hz % 1000 == 0 ? 0 : 1)}k'
      : '${hz.round()}';

  Color _resolveAccent() {
    if (AppSettings.dspExclusiveMode) return const Color(0xFFFFC15E);
    final hsl = HSLColor.fromColor(widget.accent);
    if (hsl.saturation < 0.14 || hsl.lightness < 0.12) {
      return const Color(0xFFF2F4F8);
    }
    return hsl
        .withSaturation(hsl.saturation.clamp(0.28, 0.72))
        .withLightness(hsl.lightness.clamp(0.62, 0.78))
        .toColor();
  }

  @override
  Widget build(BuildContext context) {
    final accent = _resolveAccent();
    final exclusive = AppSettings.dspExclusiveMode;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final sheetHeight = math.min(MediaQuery.sizeOf(context).height * 0.74, 650.0);

    final body = Container(
      height: sheetHeight,
      decoration: BoxDecoration(
        color: const Color(0xFF0C0C10),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            // Clean studio header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 14, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Equalizer',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                          ),
                        ),
                        const SizedBox(height: 2),
                        ValueListenableBuilder<double>(
                          valueListenable: dsp.preampDb,
                          builder: (_, db, _) {
                            final dbText = db > 0.05
                                ? '+${db.toStringAsFixed(1)} dB'
                                : (db < -0.05
                                    ? '${db.toStringAsFixed(1)} dB'
                                    : '0.0 dB');
                            return AnimatedSwitcher(
                              duration: const Duration(milliseconds: 200),
                              child: Text(
                                exclusive
                                    ? 'Direct · Bit-perfect output'
                                    : 'Standard · $dbText preamp',
                                key: ValueKey('$exclusive::$dbText'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: exclusive
                                      ? accent.withValues(alpha: 0.90)
                                      : Colors.white54,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Reset all',
                    icon: const Icon(
                      Icons.refresh_rounded,
                      color: Colors.white60,
                      size: 21,
                    ),
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      dsp.resetAll();
                    },
                  ),
                  const SizedBox(width: 2),
                  ValueListenableBuilder<bool>(
                    valueListenable: dsp.eqEnabled,
                    builder: (_, on, _) => _PowerPill(
                      enabled: !exclusive && on,
                      accent: accent,
                      disabled: exclusive,
                      onTap: () {
                        HapticFeedback.lightImpact();
                        dsp.setEqEnabled(!on);
                      },
                    ),
                  ),
                ],
              ),
            ),
            // Animated sliding mode selector + tab switcher row
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
              child: Row(
                children: [
                  Expanded(
                    flex: 5,
                    child: _SlidingSegmented(
                      leftLabel: 'Standard',
                      rightLabel: 'Direct',
                      rightSelected: exclusive,
                      accent: accent,
                      onChanged: (toDirect) async {
                        HapticFeedback.selectionClick();
                        await dsp.setExclusiveMode(
                          toDirect,
                          sampleRate: audio.current.value?.sampleRate ?? 44100,
                        );
                        if (mounted) setState(() {});
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 4,
                    child: _SlidingSegmented(
                      leftLabel: 'EQ',
                      rightLabel: 'Amp',
                      rightSelected: _tab == 1,
                      accent: Colors.white,
                      subtle: true,
                      onChanged: (toAmp) {
                        HapticFeedback.selectionClick();
                        setState(() => _tab = toAmp ? 1 : 0);
                      },
                    ),
                  ),
                ],
              ),
            ),
            // Direct bypass notice
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: exclusive
                  ? Container(
                      margin: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: accent.withValues(alpha: 0.28),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.graphic_eq_rounded,
                            color: accent,
                            size: 15,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'EQ and tone shaping are bypassed in Direct mode.',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: accent,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: reduce
                    ? Duration.zero
                    : const Duration(milliseconds: 240),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) => SlideTransition(
                  position: Tween<Offset>(
                    begin: Offset(_tab == 0 ? -0.06 : 0.06, 0),
                    end: Offset.zero,
                  ).animate(anim),
                  child: FadeTransition(opacity: anim, child: child),
                ),
                child: _tab == 0
                    ? _buildEqTab(
                        key: const ValueKey('tab_eq'),
                        disabled: exclusive,
                        accent: accent,
                        bottomInset: bottomInset,
                      )
                    : _buildAmpTab(
                        key: const ValueKey('tab_amp'),
                        disabled: exclusive,
                        accent: accent,
                        bottomInset: bottomInset,
                      ),
              ),
            ),
          ],
        ),
      ),
    );

    if (reduce) return body;
    return AnimatedBuilder(
      animation: _enterCtrl,
      builder: (context, child) {
        final t = Curves.easeOutCubic.transform(_enterCtrl.value);
        return Transform.translate(
          offset: Offset(0, (1 - t) * 18),
          child: child,
        );
      },
      child: body,
    );
  }

  Widget _buildEqTab({
    required Key key,
    required bool disabled,
    required Color accent,
    required double bottomInset,
  }) {
    return AnimatedOpacity(
      key: key,
      duration: const Duration(milliseconds: 220),
      opacity: disabled ? 0.36 : 1.0,
      child: AbsorbPointer(
        absorbing: disabled,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 2, 16, 12 + bottomInset * 0.25),
          child: Column(
            children: [
              // Animated frequency-response curve
              RepaintBoundary(
                child: ValueListenableBuilder<bool>(
                  valueListenable: dsp.eqEnabled,
                  builder: (_, enabled, _) => AnimatedBuilder(
                    animation: Listenable.merge([_curveMorphCtrl, dsp.bandGains]),
                    builder: (_, _) {
                      final gains = _currentMorphedGains();
                      return Container(
                        height: 112,
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF131319),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.07),
                          ),
                        ),
                        child: CustomPaint(
                          size: const Size(double.infinity, 90),
                          painter: _EqResponsePainter(
                            gains: gains,
                            enabled: enabled && !disabled,
                            accent: accent,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              // Presets
              SizedBox(
                height: 36,
                child: ValueListenableBuilder<String?>(
                  valueListenable: dsp.activePreset,
                  builder: (_, active, _) => ListView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    children: [
                      for (final name in DspService.presets.keys)
                        Padding(
                          padding: const EdgeInsets.only(right: 7),
                          child: _PresetChip(
                            label: name,
                            selected: active == name,
                            accent: accent,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              dsp.applyPreset(name);
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              // 10 precision bipolar studio faders
              Expanded(
                child: ValueListenableBuilder<bool>(
                  valueListenable: dsp.eqEnabled,
                  builder: (_, eqOn, _) => AnimatedBuilder(
                    animation: Listenable.merge([_curveMorphCtrl, dsp.bandGains]),
                    builder: (_, _) {
                      final gains = _currentMorphedGains();
                      const freqs = DspService.visualFreqs;
                      return Row(
                        children: [
                          for (var i = 0; i < math.min(gains.length, freqs.length); i++)
                            Expanded(
                              child: _StudioBandFader(
                                value: gains[i].clamp(-12.0, 12.0),
                                freqLabel: _freqLabel(freqs[i]),
                                accent: eqOn && !disabled
                                    ? accent
                                    : Colors.white54,
                                onChanged: (v) => dsp.setBandGain(i, v),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAmpTab({
    required Key key,
    required bool disabled,
    required Color accent,
    required double bottomInset,
  }) {
    return AnimatedOpacity(
      key: key,
      duration: const Duration(milliseconds: 220),
      opacity: disabled ? 0.36 : 1.0,
      child: AbsorbPointer(
        absorbing: disabled,
        child: ListView(
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(16, 4, 16, 18 + bottomInset * 0.25),
          children: [
            ValueListenableBuilder<double>(
              valueListenable: dsp.preampDb,
              builder: (_, db, _) => _ToneControlCard(
                icon: Icons.tune_rounded,
                title: 'Preamp',
                readout:
                    '${db > 0.05 ? '+' : ''}${db.toStringAsFixed(1)} dB',
                accent: accent,
                active: db.abs() > 0.05,
                value: db,
                min: -6.0,
                max: 15.0,
                bipolarZero: 0.0,
                onChanged: (v) => dsp.setPreamp((v * 2).round() / 2.0),
                onReset: db.abs() > 0.05
                    ? () {
                        HapticFeedback.selectionClick();
                        dsp.setPreamp(0.0);
                      }
                    : null,
              ),
            ),
            const SizedBox(height: 10),
            ValueListenableBuilder<bool>(
              valueListenable: dsp.bassEnabled,
              builder: (_, on, _) => ValueListenableBuilder<int>(
                valueListenable: dsp.bassStrength,
                builder: (_, strength, _) => _ToneControlCard(
                  icon: Icons.speaker_rounded,
                  title: 'Bass',
                  readout: on ? '${(strength / 10).round()}%' : 'Off',
                  accent: accent,
                  active: on,
                  showToggle: true,
                  value: strength.toDouble(),
                  min: 0,
                  max: 1000,
                  onToggle: (v) {
                    HapticFeedback.lightImpact();
                    dsp.setBass(v, strength);
                  },
                  onChanged: (v) => dsp.setBass(true, (v / 50).round() * 50),
                ),
              ),
            ),
            const SizedBox(height: 10),
            ValueListenableBuilder<bool>(
              valueListenable: dsp.virtualizerEnabled,
              builder: (_, on, _) => ValueListenableBuilder<int>(
                valueListenable: dsp.virtualizerStrength,
                builder: (_, strength, _) => _ToneControlCard(
                  icon: Icons.surround_sound_rounded,
                  title: 'Stereo Width',
                  readout: on ? '${(strength / 10).round()}%' : 'Off',
                  accent: accent,
                  active: on,
                  showToggle: true,
                  value: strength.toDouble(),
                  min: 0,
                  max: 1000,
                  onToggle: (v) {
                    HapticFeedback.lightImpact();
                    dsp.setVirtualizer(v, strength);
                  },
                  onChanged: (v) =>
                      dsp.setVirtualizer(true, (v / 50).round() * 50),
                ),
              ),
            ),
            const SizedBox(height: 14),
            ValueListenableBuilder<AudioOutputInfo?>(
              valueListenable: dsp.outputInfo,
              builder: (_, info, _) {
                final outSr = info?.activeSampleRate ?? 44100;
                final srLabel =
                    '${(outSr / 1000).toStringAsFixed(outSr % 1000 == 0 ? 0 : 1)} kHz';
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF131319),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.06),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'AUDIO OUTPUT',
                        style: TextStyle(
                          color: Colors.white38,
                          fontSize: 10.5,
                          letterSpacing: 1.4,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      _InfoRow(
                        label: 'Device',
                        value: info == null
                            ? 'System Audio'
                            : '${info.deviceType} · ${info.deviceName}',
                      ),
                      _InfoRow(
                        label: 'Format',
                        value: '$srLabel · ${info?.activeBitDepth ?? '16-bit'}',
                      ),
                      if (info != null && info.btCodecLabel.isNotEmpty)
                        _InfoRow(
                          label: 'Bluetooth',
                          value: info.btCodecLabel,
                        ),
                      if (info != null && info.usbDacConnected)
                        _InfoRow(
                          label: 'USB DAC',
                          value: info.usbDacName,
                        ),
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text(
                          'Room Reverb unavailable on ExoPlayer (no aux-effect send API).',
                          style: TextStyle(
                            color: Colors.white30,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.white38,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PowerPill extends StatelessWidget {
  const _PowerPill({
    required this.enabled,
    required this.accent,
    required this.disabled,
    required this.onTap,
  });

  final bool enabled;
  final Color accent;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: disabled ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: enabled
              ? accent
              : Colors.white.withValues(alpha: disabled ? 0.04 : 0.08),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: enabled
                ? accent
                : Colors.white.withValues(alpha: disabled ? 0.06 : 0.14),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.power_settings_new_rounded,
              size: 14,
              color: enabled
                  ? Colors.black
                  : (disabled ? Colors.white24 : Colors.white70),
            ),
            const SizedBox(width: 4),
            Text(
              enabled ? 'ON' : 'OFF',
              style: TextStyle(
                color: enabled
                    ? Colors.black
                    : (disabled ? Colors.white24 : Colors.white70),
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SlidingSegmented extends StatelessWidget {
  const _SlidingSegmented({
    required this.leftLabel,
    required this.rightLabel,
    required this.rightSelected,
    required this.accent,
    required this.onChanged,
    this.subtle = false,
  });

  final String leftLabel;
  final String rightLabel;
  final bool rightSelected;
  final Color accent;
  final ValueChanged<bool> onChanged;
  final bool subtle;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 36,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xFF15151C),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment:
                rightSelected ? Alignment.centerRight : Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1.0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: subtle
                      ? Colors.white.withValues(alpha: 0.14)
                      : accent,
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(false),
                  child: Center(
                    child: Text(
                      leftLabel,
                      maxLines: 1,
                      style: TextStyle(
                        color: !rightSelected
                            ? (subtle ? Colors.white : Colors.black)
                            : Colors.white54,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(true),
                  child: Center(
                    child: Text(
                      rightLabel,
                      maxLines: 1,
                      style: TextStyle(
                        color: rightSelected
                            ? (subtle ? Colors.white : Colors.black)
                            : Colors.white54,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? accent.withValues(alpha: 0.16)
              : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected
                ? accent.withValues(alpha: 0.65)
                : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? accent : Colors.white70,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// Precision bipolar studio fader filling outward from the center 0 dB line.
class _StudioBandFader extends StatefulWidget {
  const _StudioBandFader({
    required this.value,
    required this.freqLabel,
    required this.accent,
    required this.onChanged,
  });

  final double value;
  final String freqLabel;
  final Color accent;
  final ValueChanged<double> onChanged;

  @override
  State<_StudioBandFader> createState() => _StudioBandFaderState();
}

class _StudioBandFaderState extends State<_StudioBandFader> {
  bool _dragging = false;
  bool _snappedZero = false;

  void _handleDy(double localY, double trackHeight) {
    if (trackHeight <= 1) return;
    final frac = (1.0 - (localY / trackHeight)).clamp(0.0, 1.0);
    var next = -12.0 + frac * 24.0;
    if (next.abs() < 0.40) {
      next = 0.0;
      if (!_snappedZero) {
        HapticFeedback.selectionClick();
        _snappedZero = true;
      }
    } else {
      _snappedZero = false;
    }
    widget.onChanged((next * 2).round() / 2.0);
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.value.abs() > 0.25;
    final rounded = widget.value.round();
    final dbLabel = rounded == 0
        ? '0'
        : '${rounded > 0 ? '+' : ''}$rounded';

    return Column(
      children: [
        Text(
          dbLabel,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            color: active || _dragging ? widget.accent : Colors.white38,
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              const padV = 10.0;
              final usableH = math.max(1.0, box.maxHeight - padV * 2);
              final centerY = box.maxHeight / 2;
              final frac = ((widget.value + 12.0) / 24.0).clamp(0.0, 1.0);
              final thumbY = padV + (1.0 - frac) * usableH;

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragStart: (d) {
                  setState(() => _dragging = true);
                  _handleDy(d.localPosition.dy - padV, usableH);
                },
                onVerticalDragUpdate: (d) =>
                    _handleDy(d.localPosition.dy - padV, usableH),
                onVerticalDragEnd: (_) => setState(() => _dragging = false),
                onVerticalDragCancel: () => setState(() => _dragging = false),
                onTapDown: (d) =>
                    _handleDy(d.localPosition.dy - padV, usableH),
                onDoubleTap: () {
                  HapticFeedback.selectionClick();
                  widget.onChanged(0.0);
                },
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // Thin recessed rail
                    Positioned(
                      top: padV,
                      bottom: padV,
                      child: Container(
                        width: 3,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    // 0 dB center notch
                    Positioned(
                      top: centerY - 0.75,
                      child: Container(
                        width: 11,
                        height: 1.5,
                        color: Colors.white.withValues(alpha: 0.24),
                      ),
                    ),
                    // Bipolar active fill from 0 dB to thumb
                    Positioned(
                      top: math.min(centerY, thumbY),
                      height: (centerY - thumbY).abs(),
                      child: Container(
                        width: 3,
                        decoration: BoxDecoration(
                          color: widget.accent,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    // Thumb knob
                    Positioned(
                      top: thumbY - 12,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        width: 24,
                        height: 24,
                        alignment: Alignment.center,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 120),
                          width: _dragging ? 17 : 13,
                          height: _dragging ? 17 : 13,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white,
                            border: Border.all(
                              color: active || _dragging
                                  ? widget.accent
                                  : Colors.black,
                              width: _dragging ? 2.5 : 1.5,
                            ),
                            boxShadow: _dragging
                                ? [
                                    BoxShadow(
                                      color:
                                          widget.accent.withValues(alpha: 0.45),
                                      blurRadius: 10,
                                    ),
                                  ]
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Text(
          widget.freqLabel,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            color: _dragging ? Colors.white : Colors.white38,
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _ToneControlCard extends StatelessWidget {
  const _ToneControlCard({
    required this.icon,
    required this.title,
    required this.readout,
    required this.accent,
    required this.active,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.showToggle = false,
    this.onToggle,
    this.onReset,
    this.bipolarZero,
  });

  final IconData icon;
  final String title;
  final String readout;
  final Color accent;
  final bool active;
  final bool showToggle;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onReset;
  final double? bipolarZero;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      decoration: BoxDecoration(
        color: const Color(0xFF131319),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: active
              ? accent.withValues(alpha: 0.30)
              : Colors.white.withValues(alpha: 0.06),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(
                icon,
                color: active ? accent : Colors.white54,
                size: 19,
              ),
              const SizedBox(width: 10),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              if (onReset != null)
                GestureDetector(
                  onTap: onReset,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      'Reset',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.45),
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: active
                      ? accent.withValues(alpha: 0.14)
                      : Colors.white.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  readout,
                  style: TextStyle(
                    color: active ? accent : Colors.white54,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (showToggle && onToggle != null) ...[
                const SizedBox(width: 6),
                SizedBox(
                  height: 30,
                  child: Switch(
                    value: active,
                    activeThumbColor: Colors.black,
                    activeTrackColor: accent,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onChanged: onToggle,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          bipolarZero != null
              ? LayoutBuilder(
                  builder: (_, box) {
                    const padH = 14.0;
                    final trackW = math.max(1.0, box.maxWidth - padH * 2);
                    final zeroFrac =
                        ((bipolarZero! - min) / (max - min)).clamp(0.0, 1.0);
                    final valFrac =
                        ((value - min) / (max - min)).clamp(0.0, 1.0);
                    final x0 = padH + zeroFrac * trackW;
                    final x1 = padH + valFrac * trackW;
                    return Stack(
                      alignment: Alignment.center,
                      children: [
                        Positioned(
                          left: padH,
                          right: padH,
                          child: Container(
                            height: 3,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        Positioned(
                          left: x0 - 0.75,
                          child: Container(
                            width: 1.5,
                            height: 10,
                            color: Colors.white.withValues(alpha: 0.28),
                          ),
                        ),
                        Positioned(
                          left: x0 < x1 ? x0 : x1,
                          width: (x1 - x0).abs(),
                          child: Container(
                            height: 3,
                            decoration: BoxDecoration(
                              color: active ? accent : Colors.white38,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 7,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 14,
                            ),
                            activeTrackColor: Colors.transparent,
                            inactiveTrackColor: Colors.transparent,
                            thumbColor: Colors.white,
                          ),
                          child: Slider(
                            min: min,
                            max: max,
                            value: value.clamp(min, max),
                            onChanged: onChanged,
                          ),
                        ),
                      ],
                    );
                  },
                )
              : SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 7,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 14,
                    ),
                    activeTrackColor: active ? accent : Colors.white38,
                    inactiveTrackColor: Colors.white.withValues(alpha: 0.12),
                    thumbColor: Colors.white,
                  ),
                  child: Slider(
                    min: min,
                    max: max,
                    value: value.clamp(min, max),
                    onChanged: onChanged,
                  ),
                ),
        ],
      ),
    );
  }
}

class _EqResponsePainter extends CustomPainter {
  const _EqResponsePainter({
    required this.gains,
    required this.enabled,
    required this.accent,
  });

  final List<double> gains;
  final bool enabled;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height / 2;
    final maxAmp = size.height * 0.42;

    // Subtle dB reference grid
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.06)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, midY - maxAmp), Offset(size.width, midY - maxAmp), gridPaint);
    canvas.drawLine(Offset(0, midY + maxAmp), Offset(size.width, midY + maxAmp), gridPaint);
    canvas.drawLine(
      Offset(0, midY),
      Offset(size.width, midY),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.16)
        ..strokeWidth = 1,
    );

    if (gains.length < 2) return;
    final points = <Offset>[];
    for (var i = 0; i < gains.length; i++) {
      final x = (i / (gains.length - 1)) * size.width;
      final norm = (gains[i] / 12.0).clamp(-1.0, 1.0);
      points.add(Offset(x, midY - norm * maxAmp));
    }

    final linePath = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 0; i < points.length - 1; i++) {
      final p0 = points[i];
      final p1 = points[i + 1];
      final cx = (p0.dx + p1.dx) / 2;
      linePath.cubicTo(cx, p0.dy, cx, p1.dy, p1.dx, p1.dy);
    }

    final fillPath = Path.from(linePath)
      ..lineTo(size.width, midY)
      ..lineTo(0, midY)
      ..close();

    final lineColor = enabled ? accent : Colors.white38;
    canvas.drawPath(
      fillPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            lineColor.withValues(alpha: enabled ? 0.22 : 0.06),
            lineColor.withValues(alpha: 0.0),
          ],
        ).createShader(Offset.zero & size),
    );

    if (enabled) {
      canvas.drawPath(
        linePath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..color = lineColor.withValues(alpha: 0.16)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
    }
    canvas.drawPath(
      linePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..color = lineColor,
    );

    for (final p in points) {
      canvas.drawCircle(p, 2.6, Paint()..color = lineColor);
    }
  }

  @override
  bool shouldRepaint(covariant _EqResponsePainter old) =>
      old.enabled != enabled || old.accent != accent || old.gains != gains;
}
