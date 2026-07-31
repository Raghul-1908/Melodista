from fastapi import FastAPI, HTTPException, Query, Request
from fastapi.responses import StreamingResponse, Response
from RemixModel import LetMeChoose
from db import get_all_songs
import uvicorn
import mutagen
import base64
import subprocess
import re
import os
import json
import io
import requests
from urllib.parse import quote_plus
from PIL import Image
import sqlite3
import hashlib
from dotenv import load_dotenv
load_dotenv()

app = FastAPI()
songs = get_all_songs()

# 🔹 DB INIT — creates tables if they don't exist
def init_db():
    conn = sqlite3.connect("users.db")
    c = conn.cursor()
    c.execute("""
    CREATE TABLE IF NOT EXISTS play_history (
    id INTEGER PRIMARY KEY AUTOINCREMENT,.
    user_id INTEGER NOT NULL,
    song_sid TEXT NOT NULL,
    song_name TEXT NOT NULL,
    played_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    )""")
    c.execute("""CREATE TABLE IF NOT EXISTS users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        email TEXT UNIQUE NOT NULL,
        password TEXT NOT NULL,
        hifi INTEGER NOT NULL DEFAULT 1,
        has_playlists INTEGER NOT NULL DEFAULT 0
    )""")
    c.execute("""CREATE TABLE IF NOT EXISTS playlists (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        name TEXT NOT NULL,
        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    )""")
    c.execute("""CREATE TABLE IF NOT EXISTS playlist_songs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        playlist_id INTEGER NOT NULL,
        song_sid TEXT NOT NULL,
        song_name TEXT NOT NULL,
        UNIQUE(playlist_id, song_sid)
    )""")
    c.execute("PRAGMA table_info(users)")
    user_columns = [row[1] for row in c.fetchall()]
    if "hifi" not in user_columns:
        c.execute("ALTER TABLE users ADD COLUMN hifi INTEGER NOT NULL DEFAULT 1")
    if "has_playlists" not in user_columns:
        c.execute("ALTER TABLE users ADD COLUMN has_playlists INTEGER NOT NULL DEFAULT 0")
    conn.commit()
    conn.close()

init_db()

# 🔹 TOKEN HELPER
def get_user_id(token: str) -> int:
    try:
        return int(base64.b64decode(token).decode())
    except Exception:
        raise HTTPException(status_code=401, detail="Invalid token")

# 🔹 LOGIN
@app.post("/login")
def login(email: str = Query(...), password: str = Query(...)):

    email = email.strip().lower()
    password = password.strip()

    hashed = hashlib.sha256(password.encode()).hexdigest()

    print("EMAIL:", email)
    print("HASH:", hashed)

    conn = sqlite3.connect("users.db")
    cursor = conn.cursor()
    cursor.execute("PRAGMA case_sensitive_like = OFF")
    cursor.execute("""
    SELECT id, name, hifi, has_playlists
    FROM users
    WHERE LOWER(TRIM(email)) = ?
        """, (email.strip().lower(),))

    user = cursor.fetchone()

    print("USER:", user)

    conn.close()

    if not user:
        raise HTTPException(status_code=401, detail="Invalid email or password")

    token = base64.b64encode(str(user[0]).encode()).decode()

    return {
        "id": user[0],
        "name": user[1],
        "token": token,
        "hifi": bool(user[2]),
        "has_playlists": bool(user[3]),
    }

@app.get("/user")
def get_user(token: str = Query(...)):
    user_id = get_user_id(token)
    conn = sqlite3.connect("users.db")
    c = conn.cursor()
    c.execute(
        "SELECT id, name, email, hifi, has_playlists FROM users WHERE id = ?",
        (user_id,)
    )
    user = c.fetchone()
    conn.close()

    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    return {
        "id": user[0],
        "name": user[1],
        "email": user[2],
        "hifi": bool(user[3]),
        "has_playlists": bool(user[4]),
    }

@app.post("/user/settings")
def update_user_settings(token: str = Query(...), hifi: bool = Query(...)):
    user_id = get_user_id(token)
    conn = sqlite3.connect("users.db")
    c = conn.cursor()
    c.execute(
        "UPDATE users SET hifi = ? WHERE id = ?",
        (1 if hifi else 0, user_id)
    )
    conn.commit()
    conn.close()
    return {"success": True}

# 🔹 GET ALL PLAYLISTS FOR USER
@app.get("/playlists")
def get_playlists(token: str = Query(...)):
    user_id = get_user_id(token)
    conn = sqlite3.connect("users.db")
    c = conn.cursor()
    c.execute("SELECT id, name FROM playlists WHERE user_id = ?", (user_id,))
    playlists = [
        {"id": row[0], "name": row[1], "cover": None}
        for row in c.fetchall()
    ]
    conn.close()
    return playlists

# 🔹 CREATE PLAYLIST
@app.post("/playlists/create")
def create_playlist(token: str = Query(...), name: str = Query(...)):
    user_id = get_user_id(token)
    conn = sqlite3.connect("users.db")
    c = conn.cursor()
    c.execute("INSERT INTO playlists (user_id, name) VALUES (?, ?)", (user_id, name))
    playlist_id = c.lastrowid
    c.execute("UPDATE users SET has_playlists = 1 WHERE id = ?", (user_id,))
    conn.commit()
    conn.close()
    return {"id": playlist_id, "name": name}

# 🔹 ADD SONG TO PLAYLIST
@app.post("/playlists/{playlist_id}/add")
def add_to_playlist(
    playlist_id: int,
    token: str = Query(...),
    sid: str = Query(...),
    song_name: str = Query(...),
):
    user_id = get_user_id(token)
    conn = sqlite3.connect("users.db")
    c = conn.cursor()
    c.execute(
        "SELECT id FROM playlists WHERE id = ? AND user_id = ?",
        (playlist_id, user_id)
    )
    if not c.fetchone():
        conn.close()
        raise HTTPException(status_code=403, detail="Not your playlist")
    try:
        c.execute(
            "INSERT INTO playlist_songs (playlist_id, song_sid, song_name) VALUES (?, ?, ?)",
            (playlist_id, sid, song_name)
        )
        conn.commit()
    except sqlite3.IntegrityError:
        pass  # already in playlist
    conn.close()
    return {"success": True}

# 🔹 GET SONGS IN PLAYLIST
@app.get("/playlists/{playlist_id}/songs")
def get_playlist_songs(playlist_id: int, token: str = Query(...)):
    user_id = get_user_id(token)
    conn = sqlite3.connect("users.db")
    c = conn.cursor()
    c.execute(
        "SELECT id FROM playlists WHERE id = ? AND user_id = ?",
        (playlist_id, user_id)
    )
    if not c.fetchone():
        conn.close()
        raise HTTPException(status_code=403, detail="Not your playlist")
    c.execute(
        "SELECT song_sid, song_name FROM playlist_songs WHERE playlist_id = ?",
        (playlist_id,)
    )
    songs_list = []
    for row in c.fetchall():
        sid = row[0]
        name = row[1]
        picture = None
        try:
            song_id = decrypt_sid(sid)
            core_song = next((s for s in songs if s["id"] == song_id), None)
            if core_song is not None:
                audio = mutagen.File(core_song["path"])
                picture = extract_picture(audio, thumbnail=True) if audio else None
        except Exception:
            picture = None

        songs_list.append({
            "sid": sid,
            "name": name,
            "picture": picture,
        })

    conn.close()
    return songs_list

# 🔹 DELETE SONG FROM PLAYLIST
@app.delete("/playlists/{playlist_id}/songs/{song_sid}")
def remove_from_playlist(playlist_id: int, song_sid: str, token: str = Query(...)):
    user_id = get_user_id(token)
    conn = sqlite3.connect("users.db")
    c = conn.cursor()
    c.execute(
        "SELECT id FROM playlists WHERE id = ? AND user_id = ?",
        (playlist_id, user_id)
    )
    if not c.fetchone():
        conn.close()
        raise HTTPException(status_code=403, detail="Not your playlist")
    c.execute(
        "DELETE FROM playlist_songs WHERE playlist_id = ? AND song_sid = ?",
        (playlist_id, song_sid)
    )
    conn.commit()
    conn.close()
    return {"success": True}

# 🔹 DELETE PLAYLIST
@app.delete("/playlists/{playlist_id}")
def delete_playlist(playlist_id: int, token: str = Query(...)):
    user_id = get_user_id(token)
    conn = sqlite3.connect("users.db")
    c = conn.cursor()
    c.execute(
        "SELECT id FROM playlists WHERE id = ? AND user_id = ?",
        (playlist_id, user_id)
    )
    if not c.fetchone():
        conn.close()
        raise HTTPException(status_code=403, detail="Not your playlist")
    c.execute("DELETE FROM playlist_songs WHERE playlist_id = ?", (playlist_id,))
    c.execute("DELETE FROM playlists WHERE id = ?", (playlist_id,))
    c.execute("SELECT COUNT(*) FROM playlists WHERE user_id = ?", (user_id,))
    remaining = c.fetchone()[0] or 0
    c.execute(
        "UPDATE users SET has_playlists = ? WHERE id = ?",
        (1 if remaining > 0 else 0, user_id)
    )
    conn.commit()
    conn.close()
    return {"success": True}

# 🔹 RECORD PLAY HISTORY
@app.post("/record-play")
def record_play(
    token: str = Query(...),
    sid: str = Query(...),
    song_name: str = Query(...)
):
    user_id = get_user_id(token)

    conn = sqlite3.connect("users.db")
    c = conn.cursor()

    c.execute("""
        INSERT INTO play_history
        (user_id, song_sid, song_name)
        VALUES (?, ?, ?)
    """, (user_id, sid, song_name))

    conn.commit()
    conn.close()

    return {"success": True}

# 🔹 GET TOP 3 MOST PLAYED SONGS
@app.get("/top-songs")
def top_songs(token: str = Query(...)):
    user_id = get_user_id(token)

    conn = sqlite3.connect("users.db")
    c = conn.cursor()

    c.execute("""
        SELECT song_sid, song_name, COUNT(*) as plays
        FROM play_history
        WHERE user_id = ?
        GROUP BY song_sid
        ORDER BY plays DESC
        LIMIT 3
    """, (user_id,))

    rows = c.fetchall()
    conn.close()

    result = []

    for row in rows:
        sid = row[0]
        name = row[1]

        song_id = decrypt_sid(sid)

        for song in songs:
            if song["id"] == song_id:
                audio = mutagen.File(song["path"])
                picture = extract_picture(audio, thumbnail=True)

                result.append({
                    "sid": sid,
                    "name": name,
                    "picture": picture
                })

    return result

# 🔹 IMAGE COMPRESSION
def compress_picture(raw_bytes: bytes, size: int = 200) -> bytes:
    try:
        img = Image.open(io.BytesIO(raw_bytes))
        img.thumbnail((size, size), Image.LANCZOS)
        if img.mode in ("RGBA", "P", "LA"):
            img = img.convert("RGB")
        buf = io.BytesIO()
        img.save(buf, format="JPEG", quality=75, optimize=True)
        return buf.getvalue()
    except Exception:
        return raw_bytes

def extract_picture_raw(audio) -> bytes | None:
    if audio is None:
        return None
    try:
        if hasattr(audio, "tags"):
            for tag in audio.tags.values():
                if tag.__class__.__name__ == "APIC":
                    return tag.data
        if hasattr(audio, "pictures") and audio.pictures:
            return audio.pictures[0].data
    except Exception:
        pass
    return None

def extract_picture(audio, thumbnail=False) -> str | None:
    raw = extract_picture_raw(audio)
    if raw is None:
        return None
    if thumbnail:
        raw = compress_picture(raw, size=200)
    return base64.b64encode(raw).decode()

def clean_song_name(raw_name: str) -> str:
    name_without_ext = os.path.splitext(raw_name)[0]
    return re.sub(r'^\d+\s*[-\.]?\s*', '', name_without_ext)


def parse_artist_and_title(raw_name: str) -> tuple[str | None, str]:
    clean_name = clean_song_name(raw_name)
    separators = [" - ", " — ", " – ", "|", ":"]
    for sep in separators:
        if sep in clean_name:
            artist, title = map(str.strip, clean_name.split(sep, 1))
            if artist and title:
                return artist, title
    return None, clean_name


def fetch_lyrics_from_ovh(artist: str, title: str) -> str | None:
    try:
        url = f"https://api.lyrics.ovh/v1/{quote_plus(artist)}/{quote_plus(title)}"
        response = requests.get(url, timeout=8)
        if response.status_code == 200:
            data = response.json()
            lyrics = data.get("lyrics")
            if isinstance(lyrics, str) and lyrics.strip():
                return lyrics.strip()
    except Exception:
        pass
    return None


def fetch_external_lyrics(song_name: str) -> str | None:
    artist, title = parse_artist_and_title(song_name)
    if artist and title:
        lyrics = fetch_lyrics_from_ovh(artist, title)
        if lyrics:
            return lyrics
    return None


def get_song_details(song):
    audio = mutagen.File(song["path"])
    duration = int(audio.info.length) if audio and hasattr(audio, 'info') else 0
    bitrate = int(audio.info.bitrate / 1000) if audio and hasattr(audio, 'info') else 0
    lyrics = None
    if audio:
        try:
            uslt_frames = [v for k, v in audio.items() if k.upper().startswith("USLT")]
            if uslt_frames:
                lyrics = uslt_frames[0].text
            else:
                lyrics_value = (
                    audio.get("LYRICS")
                    or audio.get("lyrics")
                    or audio.get("UNSYNCEDLYRICS")
                    or audio.get("unsyncedlyrics")
                )
                if isinstance(lyrics_value, list) and lyrics_value:
                    lyrics = lyrics_value[0]
                elif isinstance(lyrics_value, str):
                    lyrics = lyrics_value
                elif isinstance(lyrics_value, bytes):
                    lyrics = lyrics_value.decode(errors="ignore")
        except Exception:
            lyrics = None

    if not lyrics:
        fallback_lyrics = fetch_external_lyrics(song["name"])
        if fallback_lyrics:
            print(f"[LYRICS] Fallback loaded for '{song['name']}'")
            lyrics = fallback_lyrics

    return {
        "id": song["id"],
        "name": clean_song_name(song["name"]),
        "duration": duration,
        "bitrate": bitrate,
        "lyrics": lyrics,
        "picture": extract_picture(audio, thumbnail=True) if audio else None,
    }

def decrypt_sid(encrypted_sid: str) -> int:
    try:
        decoded = base64.b64decode(encrypted_sid).decode()
        return int(decoded)
    except:
        raise HTTPException(status_code=400, detail="Invalid SID")

@app.get("/song")
def get_song_by_sid(sid: str = Query(...)):
    song_id = decrypt_sid(sid)
    for song in songs:
        if song["id"] == song_id:
            details = get_song_details(song)
            words_path = song["path"] + ".words.json"
            if os.path.exists(words_path):
                with open(words_path, "r", encoding="utf-8") as f:
                    details["word_timestamps"] = json.load(f)
            else:
                details["word_timestamps"] = None
            return details
    raise HTTPException(status_code=404, detail="Song not found")

# 🔹 COVER ENDPOINT
@app.get("/cover/{song_id}")
def get_cover(song_id: int):

    for song in songs:

        if song["id"] == song_id:

            audio = mutagen.File(song["path"])

            raw = extract_picture_raw(audio)

            if raw:
                return Response(
                    content=raw,
                    media_type="image/jpeg"
                )

    raise HTTPException(
        status_code=404,
        detail="Cover not found"
    )

@app.get("/play/{song_id}")
def play_song(
    song_id: int,
    request: Request,
    hifi: bool | None = Query(default=None),
    token: str | None = Query(default=None)
):

    # 🔹 Get HiFi preference
    if token is not None and hifi is None:

        try:

            user_id = get_user_id(token)

            conn = sqlite3.connect("users.db")
            c = conn.cursor()

            c.execute(
                "SELECT hifi FROM users WHERE id = ?",
                (user_id,)
            )

            row = c.fetchone()

            conn.close()

            if row is not None:
                hifi = bool(row[0])

        except HTTPException:
            pass

    # 🔹 Default to MP3 for stability
    if hifi is None:
        hifi = False

    # 🔹 Find song
    for song in songs:

        if song["id"] == song_id:

            file_path = song["path"]

            if not os.path.exists(file_path):
                raise HTTPException(
                    status_code=404,
                    detail="Audio file missing"
                )

            file_size = os.path.getsize(file_path)
            ext = os.path.splitext(file_path)[1].lower()

            print(f"🎵 Streaming: {file_path}")
            print(f"🎵 HiFi: {hifi}")

            # ==================================================
            # 🔹 MP3 STREAMING
            # ==================================================
            if not hifi or ext == ".mp3":
                def iter_file():
                    with open(file_path, "rb") as f:
                        while chunk := f.read(1024 * 256):
                            yield chunk

                return StreamingResponse(
                    iter_file(),
                    media_type="audio/mpeg",
                    headers={
                        "Accept-Ranges": "bytes",
                        "Content-Length": str(file_size),
                        "Cache-Control": "no-cache",
                    },
                )
            # ==================================================
            # 🔹 LOSSLESS STREAMING
            # ==================================================

            range_header = request.headers.get("range")

            start = 0
            end = file_size - 1

            if range_header:

                print("📦 Range:", range_header)

                bytes_range = range_header.replace(
                    "bytes=",
                    ""
                ).split("-")

                start = int(bytes_range[0])

                if len(bytes_range) > 1 and bytes_range[1]:
                    end = int(bytes_range[1])

            chunk_size = 1024 * 256

            def iter_lossless():

                with open(file_path, "rb") as f:

                    f.seek(start)

                    remaining = end - start + 1

                    while remaining > 0:

                        chunk = f.read(
                            min(chunk_size, remaining)
                        )

                        if not chunk:
                            break

                        yield chunk

                        remaining -= len(chunk)

            media = (
                "audio/flac"
                if ext == ".flac"
                else "audio/wav"
            )

            headers = {
                "Accept-Ranges": "bytes",
                "Content-Length": str(end - start + 1),
                "Cache-Control": "no-cache",
            }

            if range_header:

                headers["Content-Range"] = (
                    f"bytes {start}-{end}/{file_size}"
                )

            return StreamingResponse(
                iter_lossless(),
                media_type=media,
                status_code=206 if range_header else 200,
                headers=headers,
            )

    raise HTTPException(
        status_code=404,
        detail="Song not found"
    )

@app.get("/search")
def search_song(q: str = Query(default="")):
    result = []
    for song in songs:
        if not q or q.lower() in song["name"].lower():
            audio = mutagen.File(song["path"])
            picture = extract_picture(audio, thumbnail=True) if audio else None
            result.append({
                "sid": base64.b64encode(str(song["id"]).encode()).decode(),
                "name": clean_song_name(song["name"]),
                "picture": picture
            })
    return result

# 🔹 REMIX ENDPOINT
@app.post("/remix")
def remix(
    token: str = Query(...),
    prompt: str = Query(...)
):
    if len(prompt) > 100:
        raise HTTPException(
            status_code=400,
            detail="Prompt too long"
        )

    user_id = get_user_id(token)

    conn = sqlite3.connect("users.db")
    c = conn.cursor()

    # Top 3 songs
    c.execute("""
        SELECT song_name
        FROM play_history
        WHERE user_id = ?
        GROUP BY song_sid
        ORDER BY COUNT(*) DESC
        LIMIT 3
    """, (user_id,))

    top_songs = [x[0] for x in c.fetchall()]

    # Previous 3 songs
    c.execute("""
        SELECT song_name
        FROM play_history
        WHERE user_id = ?
        ORDER BY played_at DESC
        LIMIT 3
    """, (user_id,))

    recent_songs = [x[0] for x in c.fetchall()]

    conn.close()

    result = LetMeChoose(
        Query=prompt,
        top_songs=top_songs,
        recent_songs=recent_songs
    )

    selected_track = None
    for song_name in result.get("selected_songs", []):
        normalized_request = song_name.strip().lower()
        for song in songs:
            if clean_song_name(song["name"]).strip().lower() == normalized_request:
                audio = mutagen.File(song["path"])
                selected_track = {
                    "sid": base64.b64encode(str(song["id"]).encode()).decode(),
                    "name": clean_song_name(song["name"]),
                    "picture": extract_picture(audio, thumbnail=True) if audio else None,
                }
                break
        if selected_track is not None:
            break

    return {
        "success": True,
        "result": selected_track or result,
    }

if __name__ == "__main__":
    uvicorn.run(app, host="0.0.0.0", port=8000)