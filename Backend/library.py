import base64
import io
import os
import re
import threading
import mutagen
from PIL import Image
from fastapi import HTTPException

from config import (
    ALLOWED_AUDIO_EXTS,
    DEFAULT_ARTIST,
    EXCLUDED_PATHS,
    MUSIC_DIRS,
    THUMBNAIL_QUALITY,
    THUMBNAIL_SIZE,
)
from database import get_db

_lock = threading.RLock()
_songs_by_id: dict[int, dict] = {}
_songs_list: list[dict] = []
_deduped_list: list[dict] = []

_FORMAT_PRIORITY = {
    "FLAC": 5,
    "WAV": 4,
    "M4A": 3,
    "OPUS": 2,
    "OGG": 2,
    "AAC": 2,
    "MP3": 1,
}

_COVER_NAMES = (
    "cover.jpg",
    "cover.jpeg",
    "cover.png",
    "folder.jpg",
    "folder.jpeg",
    "folder.png",
    "front.jpg",
    "front.png",
    "album.jpg",
    "album.png",
)


def encode_sid(song_id: int) -> str:
    return base64.b64encode(str(song_id).encode()).decode()


def decrypt_sid(encrypted_sid: str) -> int:
    try:
        decoded = base64.b64decode(encrypted_sid).decode()
        return int(decoded)
    except Exception:
        raise HTTPException(status_code=400, detail="Invalid SID")


def compress_picture(raw_bytes: bytes, size: int = THUMBNAIL_SIZE) -> bytes:
    try:
        img = Image.open(io.BytesIO(raw_bytes))
        img.thumbnail((size, size), Image.LANCZOS)
        if img.mode in ("RGBA", "P", "LA"):
            img = img.convert("RGB")
        buf = io.BytesIO()
        img.save(buf, format="JPEG", quality=THUMBNAIL_QUALITY, optimize=True)
        return buf.getvalue()
    except Exception as exc:
        print(f"[LIBRARY] Image compression failed, using original bytes: {exc}")
        return raw_bytes


def find_folder_cover_path(audio_path: str) -> str | None:
    folder = os.path.dirname(audio_path)
    for candidate_dir in (folder, os.path.dirname(folder)):
        if not candidate_dir or not os.path.isdir(candidate_dir):
            continue
        try:
            entries = os.listdir(candidate_dir)
        except OSError:
            continue
        lower_map = {e.lower(): e for e in entries}
        for name in _COVER_NAMES:
            if name in lower_map:
                return os.path.join(candidate_dir, lower_map[name])
        for e in sorted(entries):
            if e.lower().endswith((".jpg", ".jpeg", ".png")):
                return os.path.join(candidate_dir, e)
    return None


def extract_picture_raw(audio, file_path: str | None = None) -> tuple[bytes | None, str]:
    if audio is not None:
        try:
            if hasattr(audio, "tags") and audio.tags:
                for tag in audio.tags.values():
                    if tag.__class__.__name__ == "APIC" and getattr(tag, "data", None):
                        mime = getattr(tag, "mime", None) or "image/jpeg"
                        return tag.data, mime
                covr = audio.tags.get("covr")
                if covr:
                    raw = bytes(covr[0])
                    mime = "image/png" if raw.startswith(b"\x89PNG") else "image/jpeg"
                    return raw, mime
            if hasattr(audio, "pictures") and audio.pictures:
                pic = audio.pictures[0]
                if getattr(pic, "data", None):
                    return pic.data, getattr(pic, "mime", None) or "image/jpeg"
        except Exception as exc:
            print(f"[LIBRARY] Embedded artwork read failed for {file_path or '<stream>'}: {exc}")

    if file_path:
        cover_path = find_folder_cover_path(file_path)
        if cover_path and os.path.isfile(cover_path):
            try:
                with open(cover_path, "rb") as f:
                    raw = f.read()
                mime = "image/png" if cover_path.lower().endswith(".png") else "image/jpeg"
                return raw, mime
            except OSError as exc:
                print(f"[LIBRARY] Folder cover read failed for {cover_path}: {exc}")
    return None, "image/jpeg"


def extract_picture_b64(
    audio, file_path: str | None = None, thumbnail: bool = True
) -> str | None:
    raw, _ = extract_picture_raw(audio, file_path=file_path)
    if raw is None:
        return None
    if thumbnail:
        raw = compress_picture(raw, size=THUMBNAIL_SIZE)
    return base64.b64encode(raw).decode()


def parse_album_and_year(folder_name: str) -> tuple[str, str | None]:
    cleaned = folder_name.replace("_", " ").strip()
    cleaned = re.sub(r"^www\.[^-\s]+-\s*", "", cleaned, flags=re.IGNORECASE)
    year = None
    ym = re.search(r"[\(\[](\d{4})(?:-[^\)\]]*)?[\)\]]", cleaned)
    if ym:
        year = ym.group(1)
    cleaned = re.sub(r"\s*\[[^\]]*\]", "", cleaned)
    cleaned = re.sub(r"\s*\((?:\d{4}|FLAC|WAV|MP3|24BIT|EMI|ECHO|Sony Music|Think Music|Divo Music|Lyca Music|Tamil)[^)]*\)", "", cleaned, flags=re.IGNORECASE)
    cleaned = re.sub(r"\s+", " ", cleaned).strip(" -")
    return cleaned or folder_name, year


def parse_track_and_title(filename: str) -> tuple[int | None, str]:
    stem = os.path.splitext(filename)[0].strip()
    m = re.match(r"^(\d{1,3})\s*[-._]?\s+(.+)$", stem)
    if m:
        try:
            track_num = int(m.group(1))
        except ValueError:
            track_num = None
        title = m.group(2).strip()
        if title:
            return track_num, title
    return None, re.sub(r"^\d+\s*[-\.]?\s*", "", stem).strip() or stem


def _first_tag_text(tags, keys: list[str]) -> str | None:
    if not tags:
        return None
    for key in keys:
        try:
            val = tags.get(key)
        except Exception:
            continue
        if val is None:
            continue
        if hasattr(val, "text") and val.text:
            text = str(val.text[0]).strip()
            if text:
                return text
        elif isinstance(val, list) and val:
            text = str(val[0]).strip()
            if text:
                return text
        elif isinstance(val, str) and val.strip():
            return val.strip()
    return None


def _extract_embedded_lyrics(audio, file_path: str) -> tuple[str | None, str | None]:
    lrc_path = os.path.splitext(file_path)[0] + ".lrc"
    if os.path.exists(lrc_path):
        try:
            with open(lrc_path, "r", encoding="utf-8", errors="ignore") as f:
                text = f.read().strip()
                if text:
                    return text, "sidecar_lrc"
        except Exception as exc:
            print(f"[LIBRARY] Sidecar lyrics read failed for {lrc_path}: {exc}")

    if not audio:
        return None, None

    try:
        if hasattr(audio, "tags") and audio.tags:
            uslt_frames = [
                v for k, v in audio.tags.items() if str(k).upper().startswith("USLT")
            ]
            if uslt_frames:
                text = str(getattr(uslt_frames[0], "text", "") or "").strip()
                if text:
                    return text, "embedded_uslt"

        for key in ("LYRICS", "lyrics", "UNSYNCEDLYRICS", "unsyncedlyrics", "\xa9lyr"):
            try:
                val = audio.get(key)
            except Exception:
                continue
            if isinstance(val, list) and val:
                text = str(val[0]).strip()
            elif isinstance(val, str):
                text = val.strip()
            elif isinstance(val, bytes):
                text = val.decode(errors="ignore").strip()
            else:
                text = ""
            if text:
                return text, "embedded_tag"
    except Exception as exc:
        print(f"[LIBRARY] Embedded lyrics read failed for {file_path}: {exc}")

    return None, None


def extract_metadata(file_path: str, root_music_dir: str) -> dict:
    stat = os.stat(file_path)
    filename = os.path.basename(file_path)
    parent_dir = os.path.dirname(file_path)
    ext = os.path.splitext(filename)[1].lstrip(".").upper() or "MP3"

    if os.path.abspath(parent_dir) == os.path.abspath(root_music_dir):
        folder_album, folder_year = "Singles", None
    else:
        folder_album, folder_year = parse_album_and_year(os.path.basename(parent_dir))

    track_from_file, title_from_file = parse_track_and_title(filename)

    audio = None
    try:
        audio = mutagen.File(file_path)
    except Exception as exc:
        print(f"[LIBRARY] Mutagen could not parse {file_path}: {exc}")
        audio = None

    tags = getattr(audio, "tags", None) if audio else None
    info = getattr(audio, "info", None) if audio else None

    title = _first_tag_text(tags, ["TIT2", "title", "\xa9nam"]) or title_from_file
    artist = (
        _first_tag_text(tags, ["TPE1", "artist", "\xa9ART"])
        or _first_tag_text(tags, ["TPE2", "albumartist", "album artist", "aART"])
        or _first_tag_text(tags, ["TCOM", "composer", "\xa9wrt"])
        or DEFAULT_ARTIST
    )
    album = _first_tag_text(tags, ["TALB", "album", "\xa9alb"]) or folder_album
    album_clean, _ = parse_album_and_year(album)
    if album_clean and len(album_clean) >= 2:
        album = album_clean

    year = _first_tag_text(tags, ["TDRC", "TYER", "date", "\xa9day"]) or folder_year
    if year:
        ym = re.search(r"(\d{4})", str(year))
        year = ym.group(1) if ym else None

    track_number = track_from_file
    raw_track = _first_tag_text(tags, ["TRCK", "tracknumber"])
    if raw_track:
        try:
            track_number = int(raw_track.split("/")[0].strip())
        except ValueError:
            pass

    duration = int(getattr(info, "length", 0) or 0)
    raw_bitrate = getattr(info, "bitrate", 0) or 0
    bitrate = int(raw_bitrate / 1000) if raw_bitrate else 0
    sample_rate = int(getattr(info, "sample_rate", 44100) or 44100)
    bits_per_sample = int(getattr(info, "bits_per_sample", 16) or 16)
    if bitrate == 0 and duration > 0:
        bitrate = int((stat.st_size * 8) / (duration * 1000))

    picture_b64 = extract_picture_b64(audio, file_path=file_path, thumbnail=True)
    lyrics, lyrics_source = _extract_embedded_lyrics(audio, file_path)

    return {
        "path": file_path,
        "mtime": stat.st_mtime,
        "size": stat.st_size,
        "title": title,
        "artist": artist,
        "album": album,
        "year": year,
        "track_number": track_number,
        "duration": duration,
        "bitrate": bitrate,
        "sample_rate": sample_rate,
        "bits_per_sample": bits_per_sample,
        "format": ext,
        "source_root": root_music_dir,
        "picture_b64": picture_b64,
        "lyrics": lyrics,
        "lyrics_source": lyrics_source,
        "lyrics_checked": 1 if lyrics else 0,
    }


def _norm_key(text: str) -> str:
    cleaned = re.sub(r"\([^)]*\)|\[[^\]]*\]", " ", text.lower())
    return re.sub(r"[^a-z0-9]+", "", cleaned)


def _quality_rank(song: dict) -> tuple[int, int, int, int]:
    fmt_score = _FORMAT_PRIORITY.get((song.get("format") or "MP3").upper(), 1)
    return (
        fmt_score,
        int(song.get("bits_per_sample") or 16),
        int(song.get("sample_rate") or 44100),
        int(song.get("bitrate") or 0),
    )


def _build_deduped(rows: list[dict]) -> list[dict]:
    best_by_key: dict[str, dict] = {}
    for s in rows:
        t_key = _norm_key(s["title"])
        a_key = _norm_key(s["album"])
        # Key by normalized title + normalized album (or duration bucket if album differs slightly)
        key = f"{a_key}::{t_key}" if a_key else f"dur_{s['duration'] // 5}::{t_key}"
        prev = best_by_key.get(key)
        if prev is None or _quality_rank(s) > _quality_rank(prev):
            best_by_key[key] = s
    return sorted(
        best_by_key.values(),
        key=lambda x: (
            -_FORMAT_PRIORITY.get((x.get("format") or "MP3").upper(), 1),
            x["album"].lower(),
            x["track_number"] if x["track_number"] is not None else 9999,
            x["title"].lower(),
        ),
    )


def sync_library(music_dirs: list[str] | str | None = None) -> int:
    """Scan all configured music directories incrementally and refresh in-memory index."""
    if music_dirs is None:
        roots = MUSIC_DIRS
    elif isinstance(music_dirs, str):
        roots = [music_dirs]
    else:
        roots = list(music_dirs)

    excluded_norm = {
        os.path.normcase(os.path.normpath(p)) for p in EXCLUDED_PATHS
    }
    discovered: dict[str, tuple[float, int, str]] = {}
    for root_dir in roots:
        if not os.path.isdir(root_dir):
            print(f"[LIBRARY] Warning: MUSIC_DIR not found: {root_dir}")
            continue
        for root, dirs, files in os.walk(root_dir, onerror=lambda _: None):
            norm_root = os.path.normcase(os.path.normpath(root))
            if norm_root in excluded_norm:
                dirs[:] = []
                continue
            dirs[:] = sorted(
                d
                for d in dirs
                if os.path.normcase(os.path.normpath(os.path.join(root, d)))
                not in excluded_norm
            )
            for file in sorted(files):
                if file.lower().endswith(ALLOWED_AUDIO_EXTS):
                    fp = os.path.normpath(os.path.join(root, file))
                    if os.path.normcase(fp) in excluded_norm:
                        continue
                    try:
                        st = os.stat(fp)
                        discovered[fp] = (st.st_mtime, st.st_size, root_dir)
                    except OSError:
                        continue

    with get_db() as conn:
        existing_rows = {
            row["path"]: (row["id"], row["mtime"], row["size"])
            for row in conn.execute(
                "SELECT id, path, mtime, size FROM songs"
            ).fetchall()
        }

        removed_paths = [p for p in existing_rows if p not in discovered]
        if removed_paths:
            conn.executemany(
                "DELETE FROM songs WHERE path = ?", [(p,) for p in removed_paths]
            )

        inserted = 0
        updated = 0
        for fp, (mtime, size, root_dir) in discovered.items():
            prev = existing_rows.get(fp)
            if prev is not None and prev[1] == mtime and prev[2] == size:
                continue
            meta = extract_metadata(fp, root_dir)
            if prev is None:
                conn.execute(
                    """
                    INSERT INTO songs (
                        path, mtime, size, title, artist, album, year,
                        track_number, duration, bitrate, sample_rate,
                        bits_per_sample, format, source_root, picture_b64,
                        lyrics, lyrics_source, lyrics_checked
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        meta["path"],
                        meta["mtime"],
                        meta["size"],
                        meta["title"],
                        meta["artist"],
                        meta["album"],
                        meta["year"],
                        meta["track_number"],
                        meta["duration"],
                        meta["bitrate"],
                        meta["sample_rate"],
                        meta["bits_per_sample"],
                        meta["format"],
                        meta["source_root"],
                        meta["picture_b64"],
                        meta["lyrics"],
                        meta["lyrics_source"],
                        meta["lyrics_checked"],
                    ),
                )
                inserted += 1
            else:
                conn.execute(
                    """
                    UPDATE songs SET
                        mtime = ?, size = ?, title = ?, artist = ?, album = ?,
                        year = ?, track_number = ?, duration = ?, bitrate = ?,
                        sample_rate = ?, bits_per_sample = ?, format = ?,
                        source_root = ?, picture_b64 = ?,
                        lyrics = COALESCE(?, lyrics),
                        lyrics_source = COALESCE(?, lyrics_source)
                    WHERE id = ?
                    """,
                    (
                        meta["mtime"],
                        meta["size"],
                        meta["title"],
                        meta["artist"],
                        meta["album"],
                        meta["year"],
                        meta["track_number"],
                        meta["duration"],
                        meta["bitrate"],
                        meta["sample_rate"],
                        meta["bits_per_sample"],
                        meta["format"],
                        meta["source_root"],
                        meta["picture_b64"],
                        meta["lyrics"],
                        meta["lyrics_source"],
                        prev[0],
                    ),
                )
                updated += 1

        rows = conn.execute(
            """
            SELECT id, path, mtime, size, title, artist, album, year,
                   track_number, duration, bitrate, sample_rate,
                   bits_per_sample, format, source_root, picture_b64,
                   lyrics, lyrics_source, lyrics_checked
            FROM songs
            ORDER BY album COLLATE NOCASE, COALESCE(track_number, 9999), title COLLATE NOCASE
            """
        ).fetchall()

    with _lock:
        _songs_by_id.clear()
        _songs_list.clear()
        for row in rows:
            item = dict(row)
            item["name"] = item["title"]
            item["sid"] = encode_sid(item["id"])
            _songs_by_id[item["id"]] = item
            _songs_list.append(item)
        _deduped_list.clear()
        _deduped_list.extend(_build_deduped(_songs_list))

    print(
        f"[LIBRARY] Indexed {len(_songs_list)} total ({len(_deduped_list)} unique) "
        f"[+{inserted} new, ~{updated} updated] across {len(roots)} folders"
    )
    return len(_deduped_list)


def get_all_songs(deduped: bool = True) -> list[dict]:
    with _lock:
        return list(_deduped_list if deduped else _songs_list)


def get_song_by_id(song_id: int) -> dict | None:
    with _lock:
        return _songs_by_id.get(song_id)


def find_song_by_name(name: str) -> dict | None:
    target = name.strip().lower()
    with _lock:
        for s in _deduped_list:
            if s["title"].strip().lower() == target:
                return s
        for s in _deduped_list:
            if target in s["title"].strip().lower():
                return s
    return None


def song_summary(song: dict, include_picture: bool = True) -> dict:
    data = {
        "sid": song["sid"],
        "name": song["title"],
        "artist": song["artist"],
        "album": song["album"],
        "year": song["year"],
        "track_number": song["track_number"],
        "duration": song["duration"],
        "bitrate": song["bitrate"],
        "sample_rate": song.get("sample_rate") or 44100,
        "bits_per_sample": song.get("bits_per_sample") or 16,
        "format": song.get("format") or "MP3",
    }
    if include_picture:
        data["picture"] = song["picture_b64"]
    return data
