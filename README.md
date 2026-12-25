# Melodista

A self-hosted lossless & local Hi-Fi music player built with **Flutter** and **FastAPI**. Stream your personal FLAC/WAV/MP3 library from your own server with synced word-level karaoke lyrics, a full-bleed waterfall player, dual-player equal-power crossfade, a native Android Amplifier DSP studio, and a fast offline local music player.

![Platform](https://img.shields.io/badge/Platform-Android-black?logo=android)
![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter)
![FastAPI](https://img.shields.io/badge/FastAPI-0.115-009688?logo=fastapi)
![Python](https://img.shields.io/badge/Python-3.11+-3776AB?logo=python)
![License](https://img.shields.io/badge/License-MIT-green)

> **Download APK:** Grab the latest Android release from [GitHub Releases](https://github.com/Raghul-1908/Melodista/releases/latest).

---

## Screenshots

| Home | Local Music | Library |
| :---: | :---: | :---: |
| ![Home](docs/screenshots/home.png) | ![Local Music](docs/screenshots/local.png) | ![Library](docs/screenshots/library.png) |

| Waterfall Player | Amplifier DSP | Settings |
| :---: | :---: | :---: |
| ![Player](docs/screenshots/player.png) | ![Amplifier DSP](docs/screenshots/dsp.png) | ![Settings](docs/screenshots/settings.png) |

---

## Features

- **Waterfall Now Playing Screen** — Full-bleed album artwork fading seamlessly into a pre-scaled smudged ambient backdrop, moving 45-second center-anchored waveform scrubber (tap or drag to seek), double-tap skip, swipe-left/right track skip, and swipe-up full-screen lyrics.
- **Synced Word-Level Karaoke Lyrics** — Supports embedded ID3v2 `USLT` / FLAC Vorbis lyrics, sidecar `.lrc`, Enhanced LRC, backend lookup, and LRCLIB fallback. Smooth 120Hz frame interpolation, gentle inter-word glide, logarithmic per-letter bob, overlapping chorus lines, and inline sync offset nudges.
- **Native Amplifier DSP Studio** — System Material dark UI with **Standard vs Exclusive (Direct / Bit-Perfect)** modes, 10-Band ISO Graphic EQ + presets (`DynamicsProcessing` on API 28+ with fallback `AndroidEqualizer`), unified **Preamp / Gain Boost** (`-6` to `+15 dB` via `LoudnessEnhancer` + silent anti-clip limiter), hardware **Bass Boost**, **Stereo Widener**, and **Room Reverb**.
- **True Dual-Player Crossfade** — Overlapping equal-power (`cos`/`sin`) crossfade between tracks with broadcast streams so waveforms, lyrics, and DSP stay locked to the active player.
- **Local Music Player & Offline Downloads** — On-device MediaStore scanner with folder picker, format filter chips (`ALL`, `FLAC`, `WAV`, `PCM`, `MP3`, etc.), Local Albums/Artists/Folders views, bounded LRU thumbnail caching, and quality-selectable offline downloads.
- **Bit-Perfect & Hi-Fi Audio Settings** — Android 14+ bit-perfect mixer negotiation, USB DAC detection, Bluetooth codec readout, sample-rate routing, system-effects bypass, and configurable player/lyrics display controls.
- **Clean Online / Local Separation** — Explore & Search stay strictly server-only with a quick offline jump to the Local tab.

---

## Project Structure

```text
Melodista/
├── Backend/
│   ├── main.py                      # FastAPI server endpoints
│   ├── config.py                    # Environment-driven config (default PORT=6789)
│   ├── database.py / db.py          # SQLite user/playlist/history helpers
│   ├── library.py                   # Music indexer & metadata/artwork extraction
│   ├── lyrics.py                    # Lyrics lookup & caching
│   ├── generate_word_timestamps.py  # Optional word-level alignment script
│   ├── requirements.txt
│   └── requirements-ml.txt
├── android/                         # Native Kotlin DSP, MediaStore & thumbnail bridge
├── lib/
│   ├── main.dart                    # App shell, Home, Explore & Search
│   ├── api.dart                     # Config, AppSettings, models & HTTP client
│   ├── audio_handler.dart           # Dual-player crossfade & MediaSession service
│   ├── equalizer_sheet.dart         # Amplifier DSP Studio UI
│   ├── server_settings.dart         # Server URL editor & health check
│   ├── screens/                     # Player, Local Music, Library & Settings
│   ├── services/                    # DSPService & LocalMusicService (LRU cache)
│   └── widgets/                     # CoverArt, MiniPlayer, Waveform, Lyrics, Queue
├── docs/screenshots/                # App screenshots captured on Android
└── pubspec.yaml
```

---

## Setup

### 1. Backend (FastAPI)

```bash
cd Backend
pip install -r requirements.txt
```

Optional `.env` configuration (no secrets are committed):

```env
PORT=6789
MELODISTA_MUSIC_DIRS=/path/to/your/music
```

Start the server:

```bash
uvicorn main:app --host 0.0.0.0 --port 6789
```

### 2. Flutter App

```bash
flutter pub get
flutter run
```

To build a release APK:

```bash
flutter build apk --release
```

On first launch, point the app to your server URL (default: `http://localhost:6789`, or your LAN / Cloudflare Tunnel URL) or tap offline/local mode to play on-device music.

---

## Key API Endpoints

| Endpoint | Description |
| :--- | :--- |
| `GET /health` | Server status check |
| `GET /search?q=<query>&format=<fmt>` | Search indexed catalog |
| `GET /albums` / `GET /artists` | Browse albums & artists |
| `GET /song?sid=<sid>` | Metadata, technical specs & lyrics |
| `GET /play/<id>` | Lossless or transcoded audio stream |
| `GET /cover/<id>?thumb=1` | Cached cover art / thumbnail |
| `GET /lyrics/lookup` | Synced lyrics lookup (LRCLIB / cached) |

---

## License

Released under the **MIT License**.
