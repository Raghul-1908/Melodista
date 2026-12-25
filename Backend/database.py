from contextlib import contextmanager
import os
import sqlite3
from config import DB_PATH, LEGACY_ROOT_DB_PATH


@contextmanager
def get_db():
    conn = sqlite3.connect(DB_PATH, timeout=15.0)
    conn.row_factory = sqlite3.Row
    try:
        yield conn
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def init_db():
    with get_db() as conn:
        c = conn.cursor()
        c.execute("PRAGMA journal_mode=WAL")
        c.execute("""
            CREATE TABLE IF NOT EXISTS play_history (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                user_id INTEGER NOT NULL,
                song_sid TEXT NOT NULL,
                song_name TEXT NOT NULL,
                played_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
            )
        """)
        c.execute("""
            CREATE TABLE IF NOT EXISTS users (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL,
                email TEXT UNIQUE NOT NULL,
                password TEXT NOT NULL,
                hifi INTEGER NOT NULL DEFAULT 1,
                has_playlists INTEGER NOT NULL DEFAULT 0
            )
        """)
        c.execute("""
            CREATE TABLE IF NOT EXISTS playlists (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                user_id INTEGER NOT NULL,
                name TEXT NOT NULL,
                created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
            )
        """)
        c.execute("""
            CREATE TABLE IF NOT EXISTS playlist_songs (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                playlist_id INTEGER NOT NULL,
                song_sid TEXT NOT NULL,
                song_name TEXT NOT NULL,
                UNIQUE(playlist_id, song_sid)
            )
        """)
        c.execute("""
            CREATE TABLE IF NOT EXISTS songs (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                path TEXT UNIQUE NOT NULL,
                mtime REAL NOT NULL,
                size INTEGER NOT NULL,
                title TEXT NOT NULL,
                artist TEXT NOT NULL,
                album TEXT NOT NULL,
                year TEXT,
                track_number INTEGER,
                duration INTEGER NOT NULL DEFAULT 0,
                bitrate INTEGER NOT NULL DEFAULT 0,
                sample_rate INTEGER NOT NULL DEFAULT 44100,
                bits_per_sample INTEGER NOT NULL DEFAULT 16,
                format TEXT NOT NULL DEFAULT 'MP3',
                source_root TEXT,
                picture_b64 TEXT,
                lyrics TEXT,
                lyrics_source TEXT,
                lyrics_checked INTEGER NOT NULL DEFAULT 0
            )
        """)
        c.execute("CREATE INDEX IF NOT EXISTS idx_songs_title ON songs(title)")
        c.execute("CREATE INDEX IF NOT EXISTS idx_songs_artist ON songs(artist)")
        c.execute("CREATE INDEX IF NOT EXISTS idx_songs_album ON songs(album)")

        c.execute("PRAGMA table_info(users)")
        user_columns = [row[1] for row in c.fetchall()]
        if "hifi" not in user_columns:
            c.execute("ALTER TABLE users ADD COLUMN hifi INTEGER NOT NULL DEFAULT 1")
        if "has_playlists" not in user_columns:
            c.execute("ALTER TABLE users ADD COLUMN has_playlists INTEGER NOT NULL DEFAULT 0")

        c.execute("PRAGMA table_info(songs)")
        song_columns = [row[1] for row in c.fetchall()]
        if "sample_rate" not in song_columns:
            c.execute("ALTER TABLE songs ADD COLUMN sample_rate INTEGER NOT NULL DEFAULT 44100")
        if "bits_per_sample" not in song_columns:
            c.execute("ALTER TABLE songs ADD COLUMN bits_per_sample INTEGER NOT NULL DEFAULT 16")
        if "format" not in song_columns:
            c.execute("ALTER TABLE songs ADD COLUMN format TEXT NOT NULL DEFAULT 'MP3'")
        if "source_root" not in song_columns:
            c.execute("ALTER TABLE songs ADD COLUMN source_root TEXT")

    _migrate_legacy_root_db()


def _migrate_legacy_root_db():
    """Preserve user/playlist data if it was created in the legacy root users.db."""
    if not os.path.exists(LEGACY_ROOT_DB_PATH):
        return
    if os.path.abspath(LEGACY_ROOT_DB_PATH) == os.path.abspath(DB_PATH):
        return

    with get_db() as dst:
        user_count = dst.execute("SELECT COUNT(*) FROM users").fetchone()[0]
        if user_count > 0:
            return

        src = sqlite3.connect(LEGACY_ROOT_DB_PATH, timeout=10.0)
        try:
            for row in src.execute(
                "SELECT id, name, email, password, hifi, has_playlists FROM users"
            ).fetchall():
                dst.execute(
                    "INSERT OR IGNORE INTO users (id, name, email, password, hifi, has_playlists) VALUES (?, ?, ?, ?, ?, ?)",
                    row,
                )
            for row in src.execute(
                "SELECT id, user_id, name, created_at FROM playlists"
            ).fetchall():
                dst.execute(
                    "INSERT OR IGNORE INTO playlists (id, user_id, name, created_at) VALUES (?, ?, ?, ?)",
                    row,
                )
            for row in src.execute(
                "SELECT id, playlist_id, song_sid, song_name FROM playlist_songs"
            ).fetchall():
                dst.execute(
                    "INSERT OR IGNORE INTO playlist_songs (id, playlist_id, song_sid, song_name) VALUES (?, ?, ?, ?)",
                    row,
                )
            for row in src.execute(
                "SELECT id, user_id, song_sid, song_name, played_at FROM play_history"
            ).fetchall():
                dst.execute(
                    "INSERT OR IGNORE INTO play_history (id, user_id, song_sid, song_name, played_at) VALUES (?, ?, ?, ?, ?)",
                    row,
                )
        except Exception as exc:
            print(f"[DB] Legacy migration skipped: {exc}")
        finally:
            src.close()
