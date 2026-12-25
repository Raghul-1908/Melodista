import os
import shutil
from dotenv import load_dotenv

load_dotenv()

BASE_DIR = os.path.dirname(os.path.abspath(__file__))

DB_PATH = os.environ.get(
    "MELODISTA_DB_PATH",
    os.path.join(BASE_DIR, "users.db"),
)

LEGACY_ROOT_DB_PATH = os.path.join(os.path.dirname(BASE_DIR), "users.db")

_DEFAULT_MUSIC_DIRS = [
    os.path.join(BASE_DIR, "music"),
]

_env_excluded = os.environ.get("MELODISTA_EXCLUDED_PATHS")
if _env_excluded:
    EXCLUDED_PATHS = tuple(p.strip() for p in _env_excluded.split(";") if p.strip())
else:
    EXCLUDED_PATHS = (
        "$RECYCLE.BIN",
        "System Volume Information",
    )

_env_dirs = os.environ.get("MELODISTA_MUSIC_DIRS") or os.environ.get("MELODISTA_MUSIC_DIR")
if _env_dirs:
    MUSIC_DIRS = [d.strip() for d in _env_dirs.split(";") if d.strip()]
else:
    MUSIC_DIRS = _DEFAULT_MUSIC_DIRS

MUSIC_DIR = MUSIC_DIRS[0]


def _find_ffmpeg() -> str | None:
    env_ff = os.environ.get("FFMPEG_PATH")
    if env_ff and os.path.isfile(env_ff):
        return env_ff
    found = shutil.which("ffmpeg")
    if found:
        return found
    for candidate in (
        r"C:\Program Files\Softdeluxe\Free Download Manager\ffmpeg.exe",
        r"C:\ffmpeg\bin\ffmpeg.exe",
    ):
        if os.path.isfile(candidate):
            return candidate
    return None


FFMPEG_EXE = _find_ffmpeg()
DEFAULT_ARTIST = os.environ.get("MELODISTA_DEFAULT_ARTIST", "Unknown Artist")

LRCLIB_BASE_URL = os.environ.get("LRCLIB_BASE_URL", "https://lrclib.net/api")
LRCLIB_TIMEOUT = float(os.environ.get("LRCLIB_TIMEOUT", "5.0"))

THUMBNAIL_SIZE = int(os.environ.get("THUMBNAIL_SIZE", "220"))
THUMBNAIL_QUALITY = int(os.environ.get("THUMBNAIL_QUALITY", "78"))

HOST = os.environ.get("HOST", "0.0.0.0")
PORT = int(os.environ.get("PORT", "6789"))

ALLOWED_AUDIO_EXTS = (".flac", ".wav", ".mp3", ".m4a", ".aac", ".ogg", ".opus")
