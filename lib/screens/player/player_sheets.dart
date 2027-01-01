import 'dart:async';
import 'package:flutter/material.dart';
import '../../api.dart';
import '../../main.dart';
import '../../services/dsp_service.dart';

void showAudioOutputDetailsSheet({
  required BuildContext context,
  required Song? song,
  required String? qualityFallback,
}) {
  unawaited(audio.dsp.refreshOutputInfo());
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.8),
    builder: (sheetCtx) => ValueListenableBuilder<AudioOutputInfo?>(
      valueListenable: audio.dsp.outputInfo,
      builder: (_, info, _) {
        final bpActive = info?.bitPerfectActive ?? AppSettings.bitPerfect;
        final sr = song?.sampleRate ?? info?.activeSampleRate;
        final srText = (sr != null && sr > 0)
            ? '${(sr / 1000).toStringAsFixed(sr % 1000 == 0 ? 0 : 1)} kHz'
            : 'Unknown';
        final outSr = info?.activeSampleRate;
        final outSrText = (outSr != null && outSr > 0)
            ? '${(outSr / 1000).toStringAsFixed(outSr % 1000 == 0 ? 0 : 1)} kHz'
            : srText;
        final rows = <(String, String)>[
          ('Output Device', info?.deviceName ?? 'System AudioTrack'),
          ('Route', info?.deviceType ?? 'System Output'),
          ('Driver Mode', bpActive ? 'Exclusive / Bit-Perfect' : 'Standard Mixing'),
          ('Output Rate', '$outSrText · ${info?.activeBitDepth ?? '16-bit'}'),
          if (info != null)
            ('Mixer Status', info.mixerActive ? 'Direct Mixer Active' : info.bitPerfectReason),
          if (info != null && info.btCodecLabel.isNotEmpty)
            ('Bluetooth Codec', info.btCodecLabel),
          if (info != null && info.usbDacConnected)
            (
              'USB DAC',
              '${info.usbDacName} (${info.usbVid.toRadixString(16).padLeft(4, '0')}:${info.usbPid.toRadixString(16).padLeft(4, '0')})',
            ),
          (
            'Source Format',
            (song?.format ?? '').isNotEmpty
                ? '${song!.format!.toUpperCase()}${song.bitsPerSample != null ? ' · ${song.bitsPerSample}-bit' : ''}'
                : (qualityFallback ?? 'Unknown'),
          ),
          if (song?.bitrate != null && song!.bitrate! > 0)
            ('Source Bitrate', '${song.bitrate} kbps'),
          ('Source Rate', srText),
        ];

        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.85,
          ),
          decoration: const BoxDecoration(
            color: Color(0xFF0A0A0D),
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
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
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Icon(
                        Icons.graphic_eq_rounded,
                        color: Colors.white70,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'Audio Output Details',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      if (bpActive)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.amber.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Text(
                            'DIRECT',
                            style: TextStyle(
                              color: Colors.amberAccent,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                    child: Column(
                      children: [
                        for (var i = 0; i < rows.length; i++)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 11,
                            ),
                            decoration: i == rows.length - 1
                                ? null
                                : BoxDecoration(
                                    border: Border(
                                      bottom: BorderSide(
                                        color: Colors.white.withValues(alpha: 0.06),
                                      ),
                                    ),
                                  ),
                            child: Row(
                              children: [
                                Text(
                                  rows[i].$1,
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    rows[i].$2,
                                    textAlign: TextAlign.right,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

void showSleepTimerSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.8),
    builder: (_) => Container(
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
}

void showAddToPlaylistSheet({
  required BuildContext context,
  required bool loadingPlaylists,
  required List<Playlist> initialPlaylists,
  required Future<void> Function(int playlistId) onAddSong,
  required Future<List<Playlist>> Function(String name) onCreatePlaylist,
  required bool Function() isMounted,
}) {
  var playlists = initialPlaylists;

  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF0A0A0E),
    barrierColor: Colors.black.withValues(alpha: 0.85),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => StatefulBuilder(
      builder: (modalContext, setModalState) => Padding(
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
              if (loadingPlaylists)
                const Padding(
                  padding: EdgeInsets.all(28),
                  child: CircularProgressIndicator(color: Colors.white),
                )
              else if (playlists.isEmpty)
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
                    itemCount: playlists.length,
                    itemBuilder: (_, i) {
                      final p = playlists[i];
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
                            final navigator = Navigator.of(modalContext);
                            await onAddSong(p.id);
                            if (isMounted()) navigator.pop();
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
                        context: modalContext,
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
                                  final updated = await onCreatePlaylist(name);
                                  if (isMounted()) {
                                    playlists = updated;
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
