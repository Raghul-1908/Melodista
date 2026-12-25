import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'api.dart';
import 'main.dart';
import 'services/dsp_service.dart';

const _reverbLabels = [
  (0, 'Off'),
  (1, 'Small Room'),
  (3, 'Medium Hall'),
  (4, 'Large Hall'),
  (5, 'Plate'),
];

/// Clean, lean Amplifier DSP Studio with only genuinely audible controls:
/// - Standard vs Exclusive (bit-perfect bypass) toggle
/// - 10-Band ISO Graphic EQ + presets + glowing spline curve
/// - Unified Preamp / Gain Boost (-6..+15 dB)
/// - Hardware Bass Boost (0..100%)
/// - Stereo Widener / Virtualizer (0..100%)
/// - Room Reverb
class EqualizerSheet extends StatefulWidget {
  const EqualizerSheet({
    super.key,
    this.accent = const Color(0xFF38E8FF),
  });

  final Color accent;

  @override
  State<EqualizerSheet> createState() => _EqualizerSheetState();
}

class _EqualizerSheetState extends State<EqualizerSheet>
    with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this);
  final dsp = audio.dsp;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  String _freqLabel(double hz) => hz >= 1000
      ? '${(hz / 1000).toStringAsFixed(hz % 1000 == 0 ? 0 : 1)}k'
      : '${hz.round()}';

  Color _primary(BuildContext context) {
    final c = Theme.of(context).colorScheme.primary;
    return c.computeLuminance() < 0.15 ? Colors.white : c;
  }

  Color _secondary(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final c = s.secondary;
    return c.computeLuminance() < 0.15 ? s.primary.withValues(alpha: 0.72) : c;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = _primary(context);
    final accentAlt = _secondary(context);
    final exclusive = AppSettings.dspExclusiveMode;
    final activeTint = exclusive ? scheme.tertiary : accent;
    return Container(
      height: MediaQuery.sizeOf(context).height * 0.76,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(
          color: activeTint.withValues(alpha: 0.18),
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 44,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            // Header + Master Standard/Exclusive toggle
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 14, 6),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: activeTint,
                    ),
                    child: Icon(
                      Icons.graphic_eq_rounded,
                      color: scheme.onPrimary,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Amplifier DSP',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          exclusive
                              ? 'Exclusive Direct • DSP bypassed'
                              : 'Standard Mode • 10-Band + Amp Boost',
                          style: TextStyle(
                            color: activeTint.withValues(alpha: 0.85),
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      dsp.resetAll();
                    },
                    child: const Text(
                      'Reset',
                      style: TextStyle(color: Colors.white60, fontSize: 12),
                    ),
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: dsp.eqEnabled,
                    builder: (_, on, _) => Switch(
                      value: !exclusive && on,
                      activeThumbColor: scheme.onPrimary,
                      activeTrackColor: accent,
                      onChanged: exclusive
                          ? null
                          : (v) {
                              HapticFeedback.lightImpact();
                              dsp.setEqEnabled(v);
                            },
                    ),
                  ),
                ],
              ),
            ),
            // Compact Mode Selector
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: _ModePill(
                      label: 'Standard (DSP Active)',
                      selected: !exclusive,
                      color: accent,
                      onTap: () async {
                        HapticFeedback.lightImpact();
                        await dsp.setExclusiveMode(
                          false,
                          sampleRate: audio.current.value?.sampleRate ?? 44100,
                        );
                        if (mounted) setState(() {});
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ModePill(
                      label: 'Exclusive (Direct)',
                      selected: exclusive,
                      color: scheme.tertiary,
                      onTap: () async {
                        HapticFeedback.lightImpact();
                        await dsp.setExclusiveMode(
                          true,
                          sampleRate: audio.current.value?.sampleRate ?? 44100,
                        );
                        if (mounted) setState(() {});
                      },
                    ),
                  ),
                ],
              ),
            ),
            TabBar(
              controller: _tabs,
              indicatorColor: accent,
              labelColor: Colors.white,
              unselectedLabelColor: Colors.white38,
              dividerColor: Colors.white10,
              tabs: const [
                Tab(text: '10-Band EQ'),
                Tab(text: 'Boost & Space'),
              ],
            ),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _buildEqTab(disabled: exclusive, accent: accent, accentAlt: accentAlt),
                  _buildAmpTab(disabled: exclusive, accent: accent, accentAlt: accentAlt),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEqTab({
    required bool disabled,
    required Color accent,
    required Color accentAlt,
  }) {
    return Opacity(
      opacity: disabled ? 0.42 : 1.0,
      child: AbsorbPointer(
        absorbing: disabled,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            children: [
              // Spline curve preview
              ValueListenableBuilder<List<double>>(
                valueListenable: dsp.bandGains,
                builder: (_, gains, _) => ValueListenableBuilder<bool>(
                  valueListenable: dsp.eqEnabled,
                  builder: (_, enabled, _) => Container(
                    height: 92,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: enabled && !disabled
                            ? accent.withValues(alpha: 0.28)
                            : Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                    child: CustomPaint(
                      size: const Size(double.infinity, 72),
                      painter: _SplineEqPainter(
                        gains: gains,
                        enabled: enabled && !disabled,
                        neonA: accent,
                        neonB: accentAlt,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // Presets
              SizedBox(
                height: 34,
                child: ValueListenableBuilder<String?>(
                  valueListenable: dsp.activePreset,
                  builder: (_, active, _) => ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final name in DspService.presets.keys)
                        Padding(
                          padding: const EdgeInsets.only(right: 7),
                          child: _GlowChip(
                            label: name,
                            selected: active == name,
                            accent: accent,
                            onTap: () => dsp.applyPreset(name),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              // 10 ISO Vertical Sliders
              Expanded(
                child: ValueListenableBuilder<List<double>>(
                  valueListenable: dsp.bandGains,
                  builder: (_, gains, _) {
                    const freqs = DspService.visualFreqs;
                    return Row(
                      children: [
                        for (var i = 0; i < min(gains.length, freqs.length); i++)
                          Expanded(
                            child: Column(
                              children: [
                                Text(
                                  '${gains[i] >= 0 ? '+' : ''}${gains[i].toStringAsFixed(0)}',
                                  style: TextStyle(
                                    color: gains[i].abs() > 0.4
                                        ? accent
                                        : Colors.white60,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                Expanded(
                                  child: RotatedBox(
                                    quarterTurns: 3,
                                    child: SliderTheme(
                                      data: SliderTheme.of(context).copyWith(
                                        trackHeight: 3.5,
                                        thumbShape: const RoundSliderThumbShape(
                                          enabledThumbRadius: 6.5,
                                        ),
                                        overlayShape:
                                            const RoundSliderOverlayShape(
                                          overlayRadius: 11,
                                        ),
                                        activeTrackColor: accent,
                                        inactiveTrackColor: Colors.white12,
                                        thumbColor: Colors.white,
                                      ),
                                      child: Slider(
                                        min: -12,
                                        max: 12,
                                        value: gains[i].clamp(-12.0, 12.0),
                                        onChanged: (v) => dsp.setBandGain(i, v),
                                      ),
                                    ),
                                  ),
                                ),
                                Text(
                                  _freqLabel(freqs[i]),
                                  style: const TextStyle(
                                    color: Colors.white38,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAmpTab({
    required bool disabled,
    required Color accent,
    required Color accentAlt,
  }) {
    return Opacity(
      opacity: disabled ? 0.42 : 1.0,
      child: AbsorbPointer(
        absorbing: disabled,
        child: ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          children: [
            // Unified Preamp / Gain Boost
            ValueListenableBuilder<double>(
              valueListenable: dsp.preampDb,
              builder: (_, db, _) => _SliderCard(
                icon: Icons.bolt_rounded,
                title: 'Preamp / Gain Boost',
                subtitle: db > 0.05
                    ? '+${db.toStringAsFixed(1)} dB amplifier drive (anti-clip active)'
                    : (db < -0.05
                        ? '${db.toStringAsFixed(1)} dB attenuation'
                        : '0.0 dB unity'),
                accent: accent,
                enabled: db.abs() > 0.05,
                value: db,
                min: -6.0,
                max: 15.0,
                divisions: 42,
                onChanged: dsp.setPreamp,
                trailingReset: db.abs() > 0.05
                    ? () => dsp.setPreamp(0.0)
                    : null,
              ),
            ),
            const SizedBox(height: 12),
            // Hardware Bass Boost
            ValueListenableBuilder<bool>(
              valueListenable: dsp.bassEnabled,
              builder: (_, on, _) => ValueListenableBuilder<int>(
                valueListenable: dsp.bassStrength,
                builder: (_, strength, _) => _SliderCard(
                  icon: Icons.speaker_rounded,
                  title: 'Bass Boost',
                  subtitle: on ? '${(strength / 10).round()}% punch' : 'Off',
                  accent: accentAlt,
                  enabled: on,
                  showSwitch: true,
                  value: strength.toDouble(),
                  min: 0,
                  max: 1000,
                  divisions: 20,
                  onToggle: (v) {
                    HapticFeedback.lightImpact();
                    dsp.setBass(v, strength);
                  },
                  onChanged: (v) => dsp.setBass(true, v.round()),
                ),
              ),
            ),
            const SizedBox(height: 12),
            // Stereo Widener / Virtualizer
            ValueListenableBuilder<bool>(
              valueListenable: dsp.virtualizerEnabled,
              builder: (_, on, _) => ValueListenableBuilder<int>(
                valueListenable: dsp.virtualizerStrength,
                builder: (_, strength, _) => _SliderCard(
                  icon: Icons.surround_sound_rounded,
                  title: 'Stereo Widener',
                  subtitle: on ? '${(strength / 10).round()}% soundstage' : 'Off',
                  accent: accent,
                  enabled: on,
                  showSwitch: true,
                  value: strength.toDouble(),
                  min: 0,
                  max: 1000,
                  divisions: 20,
                  onToggle: (v) {
                    HapticFeedback.lightImpact();
                    dsp.setVirtualizer(v, strength);
                  },
                  onChanged: (v) => dsp.setVirtualizer(true, v.round()),
                ),
              ),
            ),
            const SizedBox(height: 12),
            // Room Reverb
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.spatial_audio_rounded,
                          color: Colors.white70, size: 19),
                      SizedBox(width: 8),
                      Text(
                        'ROOM REVERB',
                        style: TextStyle(
                          color: Colors.white60,
                          fontSize: 11,
                          letterSpacing: 1.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ValueListenableBuilder<int>(
                    valueListenable: dsp.reverbPreset,
                    builder: (_, cur, _) => Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final (id, name) in _reverbLabels)
                          _GlowChip(
                            label: name,
                            selected: cur == id,
                            accent: accent,
                            onTap: () => dsp.setReverb(id),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            // Output Status Strip
            ValueListenableBuilder<AudioOutputInfo?>(
              valueListenable: dsp.outputInfo,
              builder: (_, info, _) {
                final lines = <String>[
                  info == null
                      ? 'Output: System AudioTrack'
                      : 'Output: ${info.deviceType} (${info.deviceName})',
                  if (info != null)
                    '${(info.activeSampleRate / 1000).toStringAsFixed(info.activeSampleRate % 1000 == 0 ? 0 : 1)} kHz • ${info.activeBitDepth} • ${info.bitPerfectReason}',
                  if (info != null && info.btCodecLabel.isNotEmpty)
                    'Bluetooth: ${info.btCodecLabel}',
                  if (info != null && info.usbDacConnected)
                    'USB DAC: ${info.usbDacName}',
                ];
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'AUDIO PATH',
                        style: TextStyle(
                          color: Colors.white54,
                          fontSize: 10.5,
                          letterSpacing: 1.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final line in lines)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Text(
                            line,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                              height: 1.35,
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

class _ModePill extends StatelessWidget {
  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  const _ModePill({
    required this.label,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 9),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? color : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? color : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.black : Colors.white70,
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}

class _SliderCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color accent;
  final bool enabled;
  final bool showSwitch;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<bool>? onToggle;
  final ValueChanged<double> onChanged;
  final VoidCallback? trailingReset;

  const _SliderCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.enabled,
    this.showSwitch = false,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    this.onToggle,
    required this.onChanged,
    this.trailingReset,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: enabled
              ? accent.withValues(alpha: 0.32)
              : Colors.white.withValues(alpha: 0.08),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(icon, color: enabled ? accent : Colors.white54, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: enabled ? accent : Colors.white54,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              if (trailingReset != null)
                TextButton(
                  onPressed: trailingReset,
                  child: const Text(
                    '0 dB',
                    style: TextStyle(color: Colors.white60, fontSize: 11.5),
                  ),
                ),
              if (showSwitch && onToggle != null)
                Switch(
                  value: enabled,
                  activeThumbColor: Colors.black,
                  activeTrackColor: accent,
                  onChanged: onToggle,
                ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              activeTrackColor: accent,
              inactiveTrackColor: Colors.white12,
              thumbColor: Colors.white,
            ),
            child: Slider(
              min: min,
              max: max,
              divisions: divisions,
              value: value.clamp(min, max),
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

class _GlowChip extends StatelessWidget {
  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  const _GlowChip({
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? accent : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? accent
                : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.black : Colors.white70,
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}

class _SplineEqPainter extends CustomPainter {
  final List<double> gains;
  final bool enabled;
  final Color neonA;
  final Color neonB;

  _SplineEqPainter({
    required this.gains,
    required this.enabled,
    required this.neonA,
    required this.neonB,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final zeroY = size.height / 2;
    canvas.drawLine(
      Offset(0, zeroY),
      Offset(size.width, zeroY),
      Paint()
        ..color = Colors.white12
        ..strokeWidth = 1,
    );
    if (gains.isEmpty) return;

    final pts = <Offset>[];
    for (var i = 0; i < gains.length; i++) {
      final x = (i / max(1, gains.length - 1)) * size.width;
      final norm = ((gains[i] + 12.0) / 24.0).clamp(0.0, 1.0);
      pts.add(Offset(x, size.height - norm * size.height));
    }

    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 0; i < pts.length - 1; i++) {
      final mx = (pts[i].dx + pts[i + 1].dx) / 2;
      path.cubicTo(
        mx,
        pts[i].dy,
        mx,
        pts[i + 1].dy,
        pts[i + 1].dx,
        pts[i + 1].dy,
      );
    }

    final fill = Path.from(path)
      ..lineTo(pts.last.dx, size.height)
      ..lineTo(pts.first.dx, size.height)
      ..close();

    final strokeGrad = LinearGradient(
      colors: enabled ? [neonA, neonB] : [Colors.white30, Colors.white24],
    ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));

    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            (enabled ? neonA : Colors.white30).withValues(alpha: 0.22),
            Colors.transparent,
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height)),
    );
    canvas.drawPath(
      path,
      Paint()
        ..shader = strokeGrad
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );
    for (final p in pts) {
      canvas.drawCircle(
        p,
        enabled ? 3.2 : 2.2,
        Paint()..color = enabled ? Colors.white : Colors.white38,
      );
    }
  }

  @override
  bool shouldRepaint(_SplineEqPainter old) =>
      old.enabled != enabled ||
      old.gains.length != gains.length ||
      !_listEq(old.gains, gains);

  bool _listEq(List<double> a, List<double> b) {
    for (var i = 0; i < a.length; i++) {
      if ((a[i] - b[i]).abs() > 0.01) return false;
    }
    return true;
  }
}
