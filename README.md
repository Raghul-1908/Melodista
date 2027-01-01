# Melodista

An Android music player (Flutter) with a small FastAPI backend for streaming your own music library alongside local files on the phone.

I built it because I use IEMs and headphones, wanted to stream from a home server over LAN or a tunnel, and could not find one Android player with the layout, lyrics, EQ, and local playback setup I wanted.

Prebuilt APKs are under [Releases](https://github.com/Raghul-1908/Melodista/releases).

## Screenshots

| Home | Local Music | Library |
| :---: | :---: | :---: |
| ![Home](docs/screenshots/home.png) | ![Local Music](docs/screenshots/local.png) | ![Library](docs/screenshots/library.png) |

| Player | Amplifier DSP | Settings |
| :---: | :---: | :---: |
| ![Player](docs/screenshots/player.png) | ![Amplifier DSP](docs/screenshots/dsp.png) | ![Settings](docs/screenshots/settings.png) |

## What works

- Streams `.flac`, `.wav`, `.mp3`, `.m4a`, `.aac`, `.ogg`, and `.opus` from the FastAPI backend, with album/artist browsing, search, playlists, cached thumbnails, and offline downloads.
- Plays on-device files on Android via `MediaStore`, with folder filtering, format chips, albums/artists/folders views, and a bounded LRU thumbnail cache.
- Keeps Explore and Search strictly server-only, with a link to Local when the server is unreachable.
- Shows a moving waveform scrubber (tap or drag to seek), double-tap skip, swipe-left/right track skip, and swipe-up lyrics.
- Reads lyrics from sidecar `.lrc` files and embedded ID3v2 `USLT` / FLAC Vorbis tags first, then falls back to the backend (LRCLIB, AMLL TTML DB, KuGou KRC) and direct LRCLIB search. Supports line-level and word-level timing with a manual sync offset.
- Includes a 10-band EQ (`DynamicsProcessing` on Android 9+ with `AndroidEqualizer` fallback), Preamp / Gain Boost (`LoudnessEnhancer`), Bass Boost, Stereo Widener, and a Standard / Exclusive mode toggle.
- Uses two `AudioPlayer` instances for overlapping crossfade when enabled in Standard mode.

## Setup

### Backend

```bash
cd Backend
pip install -r requirements.txt
```

Create `Backend/.env` if you want to override defaults (`.env` is gitignored):

```env
PORT=6789
MELODISTA_MUSIC_DIRS=/path/to/your/music
MELODISTA_EXCLUDED_PATHS=/path/to/skip
```

Run the server:

```bash
uvicorn main:app --host 0.0.0.0 --port 6789
```

### Android app

```bash
flutter pub get
flutter run
```

To build a release APK:

```bash
flutter build apk --release
```

The default server URL is `http://localhost:6789`. Change it in Settings to your LAN IP or tunnel URL, or skip sign-in to use local playback only.

## Layout

- `Backend/` — FastAPI server, SQLite database helpers, library indexer, and lyrics lookup
- `android/` — Kotlin bridge for `MediaStore` scanning, thumbnails, embedded lyrics, display refresh rate, and Android audio effects
- `lib/` — Flutter UI, audio handler, DSP controller, local scanner, and lyrics parser
- `test/` — Unit tests for lyrics parsing and queue logic
- `docs/screenshots/` — Screenshots captured on an Android device

## Known limitations

- **Room Reverb is not wired to the playback engine.** `just_audio` does not expose `attachAuxEffect` or `setAuxEffectSendLevel`, so the reverb effect is ignored on most Android devices.
- **`.dsf` (DSD) files are not indexed** by the backend.
- **Local notification artwork is not exported yet**, so Android's media shade shows a plain background for on-device tracks.
- **Bit-perfect / Exclusive mode** depends on Android 14+ `AudioMixerAttributes` support from both the phone ROM and the connected DAC.
- **Android only in practice.** The iOS, desktop, and web directories are default Flutter templates and have not been tested.
