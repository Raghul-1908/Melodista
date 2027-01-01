from contextlib import asynccontextmanager
import base64
import hashlib
import hmac
import json
import os
import re
import subprocess
import threading

from fastapi import FastAPI, HTTPException, Query, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import Response, StreamingResponse
import mutagen
import uvicorn

from config import BASE_DIR, FFMPEG_EXE, HOST, MUSIC_DIRS, PORT
from database import get_db, init_db
from library import (
    decrypt_sid,
    encode_sid,
    extract_picture_raw,
    get_all_songs,
    get_song_by_id,
    song_summary,
    sync_library,
)
from lyrics import (
    extract_word_timestamps_from_lrc,
    fetch_lyrics_with_words,
    get_or_fetch_lyrics_with_words,
    normalize_word_timestamps,
)

_MEDIA_TYPES = {
    ".mp3": "audio/mpeg",
    ".flac": "audio/flac",
    ".wav": "audio/wav",
    ".m4a": "audio/mp4",
    ".aac": "audio/aac",
    ".ogg": "audio/ogg",
    ".opus": "audio/opus",
}

_TRANSCODE_DIR = os.path.join(BASE_DIR, ".transcode_cache")
_transcode_locks: dict[str, threading.Lock] = {}
_transcode_guard = threading.Lock()


@asynccontextmanager
async def lifespan(_app: FastAPI):
    os.makedirs(_TRANSCODE_DIR, exist_ok=True)
    init_db()
    sync_library(MUSIC_DIRS)
    yield


app = FastAPI(title="Melodista Backend", version="2.1.0", lifespan=lifespan)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


def _resolve_token(request: Request, token: str | None) -> str:
    if token:
        return token
    auth = request.headers.get("authorization") or ""
    if auth.lower().startswith("bearer "):
        bearer = auth[7:].strip()
        if bearer:
            return bearer
    raise HTTPException(status_code=401, detail="Missing authentication token")


def get_user_id(token: str) -> int:
    try:
        return int(base64.b64decode(token).decode())
    except Exception:
        raise HTTPException(status_code=401, detail="Invalid token")


def _parse_range_header(range_header: str, file_size: int) -> tuple[int, int]:
    if not range_header.lower().startswith("bytes="):
        raise ValueError("Unsupported range unit")
    spec = range_header[6:].split(",")[0].strip()
    m = re.match(r"^(\d*)-(\d*)$", spec)
    if not m or (m.group(1) == "" and m.group(2) == ""):
        raise ValueError("Invalid range syntax")

    start_str, end_str = m.group(1), m.group(2)
    if start_str == "":
        suffix = int(end_str)
        if suffix <= 0:
            raise ValueError("Empty suffix range")
        start = max(0, file_size - suffix)
        end = file_size - 1
    else:
        start = int(start_str)
        end = int(end_str) if end_str != "" else file_size - 1

    if start >= file_size or start < 0 or end < start:
        raise ValueError("Range out of bounds")

    end = min(end, file_size - 1)
    return start, end


def _get_or_transcode_mp3(song_id: int, src_path: str, kbps: int) -> str | None:
    if not FFMPEG_EXE:
        return None
    out_path = os.path.join(_TRANSCODE_DIR, f"{song_id}_{kbps}.mp3")
    if os.path.isfile(out_path) and os.path.getsize(out_path) > 0:
        return out_path

    lock_key = f"{song_id}_{kbps}"
    with _transcode_guard:
        lock = _transcode_locks.setdefault(lock_key, threading.Lock())

    with lock:
        if os.path.isfile(out_path) and os.path.getsize(out_path) > 0:
            return out_path
        tmp_path = out_path + ".tmp.mp3"
        try:
            subprocess.run(
                [
                    FFMPEG_EXE,
                    "-y",
                    "-i",
                    src_path,
                    "-vn",
                    "-map_metadata",
                    "0",
                    "-c:a",
                    "libmp3lame",
                    "-b:a",
                    f"{kbps}k",
                    tmp_path,
                ],
                check=True,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=90,
            )
            os.replace(tmp_path, out_path)
            return out_path
        except Exception as exc:
            print(f"[TRANSCODE] Failed for id={song_id} ({kbps}k): {exc}")
            if os.path.exists(tmp_path):
                try:
                    os.remove(tmp_path)
                except OSError as exc:
                    print(f"[TRANSCODE] Failed to remove temp file {tmp_path}: {exc}")
            return None


@app.get("/health")
def health():
    unique_songs = get_all_songs(deduped=True)
    all_songs = get_all_songs(deduped=False)
    albums = {s["album"] for s in unique_songs}
    artists = {s["artist"] for s in unique_songs}
    flac_count = sum(1 for s in unique_songs if s.get("format") == "FLAC")
    wav_count = sum(1 for s in unique_songs if s.get("format") == "WAV")
    mp3_count = sum(1 for s in unique_songs if s.get("format") == "MP3")
    return {
        "status": "ok",
        "songs": len(unique_songs),
        "total_files": len(all_songs),
        "flac": flac_count,
        "wav": wav_count,
        "mp3": mp3_count,
        "albums": len(albums),
        "artists": len(artists),
        "ffmpeg": bool(FFMPEG_EXE),
    }


@app.post("/library/rescan")
def rescan_library():
    count = sync_library(MUSIC_DIRS)
    return {"success": True, "songs": count}


@app.post("/login")
def login(email: str = Query(...), password: str = Query(...)):
    clean_email = email.strip().lower()
    clean_password = password.strip()
    if not clean_email or not clean_password:
        raise HTTPException(status_code=400, detail="Email and password are required")

    hashed = hashlib.sha256(clean_password.encode()).hexdigest()

    with get_db() as conn:
        user = conn.execute(
            """
            SELECT id, name, password, hifi, has_playlists
            FROM users
            WHERE LOWER(TRIM(email)) = ?
            """,
            (clean_email,),
        ).fetchone()

        if user is None:
            raw_prefix = clean_email.split("@", 1)[0]
            display_name = (
                raw_prefix.replace(".", " ").replace("_", " ").strip().title()
                or "Listener"
            )
            cur = conn.execute(
                """
                INSERT INTO users (name, email, password, hifi, has_playlists)
                VALUES (?, ?, ?, 1, 0)
                """,
                (display_name, clean_email, hashed),
            )
            user_id = cur.lastrowid
            name = display_name
            hifi = True
            has_playlists = False
        else:
            if not hmac.compare_digest(user["password"], hashed):
                raise HTTPException(status_code=401, detail="Invalid email or password")
            user_id = user["id"]
            name = user["name"]
            hifi = bool(user["hifi"])
            has_playlists = bool(user["has_playlists"])

    token = encode_sid(user_id)
    return {
        "id": user_id,
        "name": name,
        "token": token,
        "hifi": hifi,
        "has_playlists": has_playlists,
    }


@app.get("/user")
def get_user(request: Request, token: str | None = Query(default=None)):
    user_id = get_user_id(_resolve_token(request, token))
    with get_db() as conn:
        user = conn.execute(
            "SELECT id, name, email, hifi, has_playlists FROM users WHERE id = ?",
            (user_id,),
        ).fetchone()

    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    return {
        "id": user["id"],
        "name": user["name"],
        "email": user["email"],
        "hifi": bool(user["hifi"]),
        "has_playlists": bool(user["has_playlists"]),
    }


@app.post("/user/settings")
def update_user_settings(
    request: Request,
    hifi: bool = Query(...),
    token: str | None = Query(default=None),
):
    user_id = get_user_id(_resolve_token(request, token))
    with get_db() as conn:
        conn.execute(
            "UPDATE users SET hifi = ? WHERE id = ?",
            (1 if hifi else 0, user_id),
        )
    return {"success": True, "hifi": hifi}


@app.get("/playlists")
def get_playlists(request: Request, token: str | None = Query(default=None)):
    user_id = get_user_id(_resolve_token(request, token))
    with get_db() as conn:
        rows = conn.execute(
            "SELECT id, name FROM playlists WHERE user_id = ? ORDER BY id",
            (user_id,),
        ).fetchall()
        playlists = []
        for row in rows:
            first_song = conn.execute(
                "SELECT song_sid FROM playlist_songs WHERE playlist_id = ? ORDER BY id LIMIT 1",
                (row["id"],),
            ).fetchone()
            cover = None
            if first_song:
                try:
                    s = get_song_by_id(decrypt_sid(first_song["song_sid"]))
                    if s:
                        cover = s["picture_b64"]
                except HTTPException:
                    # Referenced song may have been removed from the library index.
                    pass
            playlists.append({"id": row["id"], "name": row["name"], "cover": cover})
    return playlists


@app.post("/playlists/create")
def create_playlist(
    request: Request,
    name: str = Query(...),
    token: str | None = Query(default=None),
):
    user_id = get_user_id(_resolve_token(request, token))
    with get_db() as conn:
        cur = conn.execute(
            "INSERT INTO playlists (user_id, name) VALUES (?, ?)",
            (user_id, name.strip()),
        )
        playlist_id = cur.lastrowid
        conn.execute("UPDATE users SET has_playlists = 1 WHERE id = ?", (user_id,))
    return {"id": playlist_id, "name": name.strip()}


@app.post("/playlists/{playlist_id}/add")
def add_to_playlist(
    playlist_id: int,
    request: Request,
    sid: str = Query(...),
    song_name: str = Query(...),
    token: str | None = Query(default=None),
):
    user_id = get_user_id(_resolve_token(request, token))
    with get_db() as conn:
        owner = conn.execute(
            "SELECT id FROM playlists WHERE id = ? AND user_id = ?",
            (playlist_id, user_id),
        ).fetchone()
        if not owner:
            raise HTTPException(status_code=403, detail="Not your playlist")
        conn.execute(
            "INSERT OR IGNORE INTO playlist_songs (playlist_id, song_sid, song_name) VALUES (?, ?, ?)",
            (playlist_id, sid, song_name),
        )
    return {"success": True}


@app.get("/playlists/{playlist_id}/songs")
def get_playlist_songs(
    playlist_id: int,
    request: Request,
    token: str | None = Query(default=None),
):
    user_id = get_user_id(_resolve_token(request, token))
    with get_db() as conn:
        owner = conn.execute(
            "SELECT id FROM playlists WHERE id = ? AND user_id = ?",
            (playlist_id, user_id),
        ).fetchone()
        if not owner:
            raise HTTPException(status_code=403, detail="Not your playlist")
        rows = conn.execute(
            "SELECT song_sid, song_name FROM playlist_songs WHERE playlist_id = ? ORDER BY id",
            (playlist_id,),
        ).fetchall()

    result = []
    for row in rows:
        sid = row["song_sid"]
        song = None
        try:
            song = get_song_by_id(decrypt_sid(sid))
        except HTTPException:
            # Keep orphaned playlist entries visible using their stored song_name.
            pass
        if song:
            result.append(song_summary(song))
        else:
            result.append({
                "sid": sid,
                "name": row["song_name"],
                "artist": None,
                "album": None,
                "picture": None,
            })
    return result


@app.delete("/playlists/{playlist_id}/songs/{song_sid}")
def remove_from_playlist(
    playlist_id: int,
    song_sid: str,
    request: Request,
    token: str | None = Query(default=None),
):
    user_id = get_user_id(_resolve_token(request, token))
    with get_db() as conn:
        owner = conn.execute(
            "SELECT id FROM playlists WHERE id = ? AND user_id = ?",
            (playlist_id, user_id),
        ).fetchone()
        if not owner:
            raise HTTPException(status_code=403, detail="Not your playlist")
        conn.execute(
            "DELETE FROM playlist_songs WHERE playlist_id = ? AND song_sid = ?",
            (playlist_id, song_sid),
        )
    return {"success": True}


@app.delete("/playlists/{playlist_id}")
def delete_playlist(
    playlist_id: int,
    request: Request,
    token: str | None = Query(default=None),
):
    user_id = get_user_id(_resolve_token(request, token))
    with get_db() as conn:
        owner = conn.execute(
            "SELECT id FROM playlists WHERE id = ? AND user_id = ?",
            (playlist_id, user_id),
        ).fetchone()
        if not owner:
            raise HTTPException(status_code=403, detail="Not your playlist")
        conn.execute("DELETE FROM playlist_songs WHERE playlist_id = ?", (playlist_id,))
        conn.execute("DELETE FROM playlists WHERE id = ?", (playlist_id,))
        remaining = conn.execute(
            "SELECT COUNT(*) FROM playlists WHERE user_id = ?",
            (user_id,),
        ).fetchone()[0]
        conn.execute(
            "UPDATE users SET has_playlists = ? WHERE id = ?",
            (1 if remaining > 0 else 0, user_id),
        )
    return {"success": True}


@app.post("/record-play")
def record_play(
    request: Request,
    sid: str = Query(...),
    song_name: str = Query(...),
    token: str | None = Query(default=None),
):
    user_id = get_user_id(_resolve_token(request, token))
    with get_db() as conn:
        conn.execute(
            "INSERT INTO play_history (user_id, song_sid, song_name) VALUES (?, ?, ?)",
            (user_id, sid, song_name),
        )
    return {"success": True}


@app.get("/top-songs")
def top_songs(request: Request, token: str | None = Query(default=None)):
    user_id = get_user_id(_resolve_token(request, token))
    with get_db() as conn:
        rows = conn.execute(
            """
            SELECT song_sid, song_name, COUNT(*) AS plays
            FROM play_history
            WHERE user_id = ?
            GROUP BY song_sid
            ORDER BY plays DESC
            LIMIT 5
            """,
            (user_id,),
        ).fetchall()

    result = []
    for row in rows:
        try:
            song = get_song_by_id(decrypt_sid(row["song_sid"]))
        except HTTPException:
            song = None
        if song:
            result.append(song_summary(song))
    return result


def _load_song_word_timestamps(
    song_path: str,
    lyrics_text: str | None,
    fetched_words: list[dict] | None = None,
) -> list[dict] | None:
    stem = os.path.splitext(song_path)[0]
    for candidate in (
        song_path + ".words.json",
        stem + ".words.json",
        stem + ".aligned.json",
    ):
        if os.path.exists(candidate):
            try:
                with open(candidate, "r", encoding="utf-8") as f:
                    normalized = normalize_word_timestamps(json.load(f))
                if normalized:
                    return normalized
            except Exception as exc:
                print(f"[LYRICS] Failed to load word timestamps from {candidate}: {exc}")

    if fetched_words:
        return fetched_words
    return extract_word_timestamps_from_lrc(lyrics_text)


@app.get("/song")
def get_song_by_sid(
    sid: str = Query(...),
    refresh_lyrics: bool = Query(default=False),
):
    song_id = decrypt_sid(sid)
    song = get_song_by_id(song_id)
    if not song:
        raise HTTPException(status_code=404, detail="Song not found")

    lyrics_text, fetched_words = get_or_fetch_lyrics_with_words(song, refresh=refresh_lyrics)
    word_timestamps = _load_song_word_timestamps(song["path"], lyrics_text, fetched_words)

    return {
        "id": song["id"],
        "sid": song["sid"],
        "name": song["title"],
        "title": song["title"],
        "artist": song["artist"],
        "album": song["album"],
        "year": song["year"],
        "track_number": song["track_number"],
        "duration": song["duration"],
        "bitrate": song["bitrate"],
        "sample_rate": song.get("sample_rate") or 44100,
        "bits_per_sample": song.get("bits_per_sample") or 16,
        "format": song.get("format") or os.path.splitext(song["path"])[1].lstrip(".").upper() or "MP3",
        "lyrics": lyrics_text,
        "lyrics_source": song.get("lyrics_source"),
        "picture": song["picture_b64"],
        "word_timestamps": word_timestamps,
    }


@app.get("/lyrics/lookup")
def lookup_lyrics(
    title: str = Query(...),
    artist: str | None = Query(default=None),
    album: str | None = Query(default=None),
    duration: int | None = Query(default=None),
):
    lyrics_text, source, word_timestamps = fetch_lyrics_with_words(
        title=title,
        artist=artist,
        album=album,
        duration=duration,
    )
    if lyrics_text and word_timestamps is None:
        word_timestamps = extract_word_timestamps_from_lrc(lyrics_text)
    return {
        "lyrics": lyrics_text,
        "source": source,
        "word_timestamps": word_timestamps,
    }


@app.get("/cover/{song_id}")
def get_cover(song_id: int, thumb: bool = Query(default=False)):
    song = get_song_by_id(song_id)
    if not song or not os.path.exists(song["path"]):
        raise HTTPException(status_code=404, detail="Cover not found")

    if thumb and song.get("picture_b64"):
        try:
            raw = base64.b64decode(song["picture_b64"])
            return Response(
                content=raw,
                media_type="image/jpeg",
                headers={"Cache-Control": "public, max-age=86400"},
            )
        except Exception as exc:
            print(f"[COVER] Failed to decode cached thumbnail for song_id={song_id}: {exc}")

    try:
        audio = mutagen.File(song["path"])
    except Exception as exc:
        print(f"[COVER] Mutagen open failed for song_id={song_id}: {exc}")
        audio = None

    raw, mime = extract_picture_raw(audio, file_path=song["path"])
    if not raw:
        raise HTTPException(status_code=404, detail="Cover not found")

    return Response(
        content=raw,
        media_type=mime,
        headers={"Cache-Control": "public, max-age=86400"},
    )


@app.api_route("/play/{song_id}", methods=["GET", "HEAD"])
def play_song(
    song_id: int,
    request: Request,
    hifi: bool | None = Query(default=None),
    quality: str | None = Query(default=None),
    token: str | None = Query(default=None),
):
    song = get_song_by_id(song_id)
    if not song:
        raise HTTPException(status_code=404, detail="Song not found")

    file_path = song["path"]
    if not os.path.exists(file_path):
        raise HTTPException(status_code=404, detail="Audio file missing")

    if token is not None and hifi is None:
        try:
            user_id = get_user_id(token)
            with get_db() as conn:
                row = conn.execute(
                    "SELECT hifi FROM users WHERE id = ?",
                    (user_id,),
                ).fetchone()
                if row is not None:
                    hifi = bool(row["hifi"])
        except HTTPException:
            # Token is optional on /play; fall back to default hifi streaming.
            pass

    if hifi is None:
        hifi = True

    ext = os.path.splitext(file_path)[1].lower()
    target_kbps: int | None = None
    if quality in ("128", "192", "320"):
        target_kbps = int(quality)
    elif quality is None and not hifi and ext in (".flac", ".wav"):
        target_kbps = 320

    if target_kbps is not None:
        transcoded = _get_or_transcode_mp3(song_id, file_path, target_kbps)
        if transcoded:
            file_path = transcoded
            ext = ".mp3"

    file_size = os.path.getsize(file_path)
    if file_size == 0:
        raise HTTPException(status_code=404, detail="Audio file is empty")

    media_type = _MEDIA_TYPES.get(ext, "application/octet-stream")
    range_header = request.headers.get("range")

    if range_header:
        try:
            start, end = _parse_range_header(range_header, file_size)
        except ValueError:
            raise HTTPException(
                status_code=416,
                detail="Requested Range Not Satisfiable",
                headers={"Content-Range": f"bytes */{file_size}"},
            )
        status_code = 206
    else:
        start, end = 0, file_size - 1
        status_code = 200

    content_length = end - start + 1
    headers = {
        "Accept-Ranges": "bytes",
        "Content-Length": str(content_length),
        "Cache-Control": "no-cache",
    }
    if range_header:
        headers["Content-Range"] = f"bytes {start}-{end}/{file_size}"

    if request.method == "HEAD":
        return Response(status_code=status_code, media_type=media_type, headers=headers)

    chunk_size = 256 * 1024

    def iter_range():
        with open(file_path, "rb") as f:
            f.seek(start)
            remaining = content_length
            while remaining > 0:
                chunk = f.read(min(chunk_size, remaining))
                if not chunk:
                    break
                yield chunk
                remaining -= len(chunk)

    return StreamingResponse(
        iter_range(),
        status_code=status_code,
        media_type=media_type,
        headers=headers,
    )


@app.get("/search")
def search_song(
    q: str = Query(default=""),
    format: str = Query(default=""),
    limit: int = Query(default=100, ge=1, le=600),
    offset: int = Query(default=0, ge=0),
    include_pictures: bool = Query(default=False),
):
    needle = q.strip().lower()
    fmt = format.strip().upper()
    all_songs = get_all_songs(deduped=True)

    filtered = [
        s
        for s in all_songs
        if (not fmt or (s.get("format") or "").upper() == fmt)
        and (
            not needle
            or needle in s["title"].lower()
            or needle in s["artist"].lower()
            or needle in s["album"].lower()
            or (s["year"] and needle in s["year"])
        )
    ]

    page = filtered[offset : offset + limit]
    return [song_summary(s, include_picture=include_pictures) for s in page]


@app.get("/albums")
def list_albums(
    limit: int = Query(default=200, ge=1, le=1000),
    offset: int = Query(default=0, ge=0),
    include_pictures: bool = Query(default=False),
):
    albums: dict[str, dict] = {}
    for s in get_all_songs(deduped=True):
        key = s["album"]
        if key not in albums:
            albums[key] = {
                "name": s["album"],
                "artist": s["artist"],
                "year": s["year"],
                "song_count": 0,
                "cover_song_id": s["id"],
                "format": s.get("format") or "MP3",
                "picture": s["picture_b64"] if include_pictures else None,
            }
        albums[key]["song_count"] += 1
    ordered = sorted(albums.values(), key=lambda a: a["name"].lower())
    return ordered[offset : offset + limit]


@app.get("/albums/{album_name}/songs")
def get_album_songs(
    album_name: str,
    include_pictures: bool = Query(default=False),
):
    target = album_name.strip().lower()
    matched = [
        song_summary(s, include_picture=include_pictures)
        for s in get_all_songs(deduped=True)
        if s["album"].strip().lower() == target
    ]
    if not matched:
        raise HTTPException(status_code=404, detail="Album not found")
    return matched


@app.get("/artists")
def list_artists(include_pictures: bool = Query(default=False)):
    artists: dict[str, dict] = {}
    for s in get_all_songs(deduped=True):
        key = s["artist"]
        if key not in artists:
            artists[key] = {
                "name": s["artist"],
                "song_count": 0,
                "albums": set(),
                "cover_song_id": s["id"],
                "picture": s["picture_b64"] if include_pictures else None,
            }
        artists[key]["song_count"] += 1
        artists[key]["albums"].add(s["album"])

    return sorted(
        [
            {
                "name": v["name"],
                "song_count": v["song_count"],
                "album_count": len(v["albums"]),
                "cover_song_id": v["cover_song_id"],
                "picture": v["picture"],
            }
            for v in artists.values()
        ],
        key=lambda a: a["name"].lower(),
    )


@app.get("/artists/{artist_name}/songs")
def get_artist_songs(
    artist_name: str,
    include_pictures: bool = Query(default=False),
):
    target = artist_name.strip().lower()
    matched = [
        song_summary(s, include_picture=include_pictures)
        for s in get_all_songs(deduped=True)
        if s["artist"].strip().lower() == target
    ]
    if not matched:
        raise HTTPException(status_code=404, detail="Artist not found")
    return matched


if __name__ == "__main__":
    uvicorn.run(app, host=HOST, port=PORT)
