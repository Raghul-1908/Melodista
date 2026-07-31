# Melodista Backend

FastAPI backend for **Melodista**, a self-hosted music streaming app (Flutter frontend). It serves your local music library over HTTP, handles auth, playlists, play history, cover art, lyrics, and AI-powered features like remix suggestions.

## Features

- **Auth** — email/password login with hashed passwords, token-based sessions
- **Library** — scans a local folder for `.flac` / `.wav` / `.mp3` files
- **Playlists** — create, list, add/remove songs, delete
- **Play history & top songs** — tracks plays per user
- **Streaming** — range-request audio streaming (`/play/{song_id}`), including a lossless path
- **Cover art** — extracts and caches embedded album art, with thumbnail support
- **Lyrics** — reads embedded lyrics or falls back to the OVH lyrics API
- **AI Remix / recommendations** (`RemixModel.py`) — uses Google's Gemini API to power `LetMeChoose` / song recommendation style features
- **Tamil lyrics transcription** (`generate_word_timestamps.py`) — offline experiment using Whisper + forced alignment to generate word-level timestamps for Tamil songs

## Project structure

```
main.py                      # FastAPI app: routes, streaming, auth, playlists, lyrics, cover art
db.py                        # Scans the local music folder into a song list
RemixModel.py                # Gemini API integration for remix/recommendation features
generate_word_timestamps.py  # Standalone script: ASR + forced alignment for Tamil lyrics
requirements.txt
.env.example
```

## Setup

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

## Notes

- `generate_word_timestamps.py` is a standalone experiment (not called by the API) — it needs `torch`, `transformers`, `mutagen`, and `ffmpeg` on the system PATH, plus the `ctc-forced-aligner` CLI for the alignment step.
- Audio files and the SQLite database are intentionally excluded from version control (see `.gitignore`).
