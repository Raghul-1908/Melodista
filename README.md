# Melodista

A self-hosted music streaming app: a **Flutter** frontend (`lib/`) talking to a **FastAPI** backend that serves your local music library.

## Features

- **Auth** — email/password login with hashed passwords, token-based sessions
- **Library** — scans a local folder for `.flac` / `.wav` / `.mp3` files
- **Playlists** — create, list, add/remove songs, delete
- **Play history & top songs** — tracks plays per user
- **Streaming** — range-request audio streaming (`/play/{song_id}`), including a lossless path, with background playback via `audio_service` / `just_audio` on the Flutter side
- **Cover art** — extracts and caches embedded album art, with thumbnail support
- **Lyrics** — reads embedded lyrics or falls back to the OVH lyrics API
- **AI Remix / recommendations** (`RemixModel.py`) — uses Google's Gemini API to power `LetMeChoose` / song recommendation style features
- **Tamil lyrics transcription** (`generate_word_timestamps.py`) — offline experiment using Whisper + forced alignment to generate word-level timestamps for Tamil songs

## Project structure

```
lib/
  main.dart                  # Flutter app: UI, auth, playlists, player, API calls
  audio_handler.dart         # Background audio playback (audio_service + just_audio)

main.py                      # FastAPI app: routes, streaming, auth, playlists, lyrics, cover art
db.py                        # Scans the local music folder into a song list
RemixModel.py                # Gemini API integration for remix/recommendation features
generate_word_timestamps.py  # Standalone script: ASR + forced alignment for Tamil lyrics
requirements.txt
.env.example
```

## Backend setup

1. **Install dependencies**
   ```bash
   pip install -r requirements.txt
   ```

2. **Configure environment**

   Copy `.env.example` to `.env` and fill in your values:
   ```bash
   cp .env.example .env
   ```

   | Variable | Description |
   |---|---|
   | `GEMINI_API_KEY` | Google Gemini API key, used by `RemixModel.py` |
   | `SONG_LIBRARY_PATH` | Path to the folder containing your music files |
   | `TEST_AUDIO_PATH` | (optional) sample audio file used by `generate_word_timestamps.py` |

3. **Run the server**
   ```bash
   uvicorn main:app --reload
   ```

   The API will be available at `http://localhost:8000`. On first run, `main.py` creates a local SQLite database (`users.db`) with tables for users, playlists, and play history.

## Frontend setup

The Flutter app lives in `lib/`. It expects a full Flutter project scaffold (`pubspec.yaml`, `android/`, etc.) around it — add `lib/` into an existing `flutter create` project, or add the missing scaffold files, then:

1. Set `Config.baseUrl` in `lib/main.dart` to point at wherever your backend is running (e.g. a Tailscale MagicDNS hostname, LAN IP, or `localhost` for the emulator).
2. Install dependencies from `pubspec.yaml` (`http`, `just_audio`, `audio_service`, `shared_preferences`) and run:
   ```bash
   flutter pub get
   flutter run
   ```

## Notes

- `generate_word_timestamps.py` is a standalone experiment (not called by the API) — it needs `torch`, `transformers`, `mutagen`, and `ffmpeg` on the system PATH, plus the `ctc-forced-aligner` CLI for the alignment step.
- Audio files and the SQLite database are intentionally excluded from version control (see `.gitignore`).

