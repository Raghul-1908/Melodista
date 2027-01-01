import base64
import json
import re
import threading
import time
import xml.etree.ElementTree as ET
import zlib

import requests

try:
    import yaml
except ImportError:  # pragma: no cover
    yaml = None

from config import LRCLIB_BASE_URL, LRCLIB_TIMEOUT
from database import get_db

_HEADERS = {"User-Agent": "Melodista/1.0 (https://github.com/melodista)"}
_BROWSER_HEADERS = {
    "User-Agent": (
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
        "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
    )
}

_KRC_KEY = bytes([64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105])
_AMLL_INDEX_URLS = (
    "https://raw.githubusercontent.com/Steve-xmh/amll-ttml-db/main/metadata/raw-lyrics-index.jsonl",
    "https://cdn.jsdelivr.net/gh/Steve-xmh/amll-ttml-db@main/metadata/raw-lyrics-index.jsonl",
)
_AMLL_RAW_BASE_URLS = (
    "https://raw.githubusercontent.com/Steve-xmh/amll-ttml-db/main/raw-lyrics/",
    "https://cdn.jsdelivr.net/gh/Steve-xmh/amll-ttml-db@main/raw-lyrics/",
)
_AMLL_CACHE_TTL_SEC = 3600.0
_amll_lock = threading.Lock()
_amll_index_cache: tuple[float, list[dict]] | None = None

_LINE_TAG_PREFIX_RE = re.compile(r"^((?:\s*\[\d{1,3}:\d{2}(?:\.\d{1,4})?\])+)(.*)$")
_SINGLE_LINE_TAG_RE = re.compile(r"\[(\d{1,3}):(\d{2})(?:\.(\d{1,4}))?\]")
_WORD_TAG_RE = re.compile(r"<(\d{1,3}):(\d{2})(?:\.(\d{1,4}))?>([^<]*)")
_OFFSET_TAG_RE = re.compile(r"^\s*\[offset\s*:\s*([+-]?\d+)\s*\]\s*$", re.IGNORECASE)
_META_TAG_RE = re.compile(r"^\s*\[[a-zA-Z]{1,12}\s*:[^\]]*\]\s*$")
_KRC_LINE_RE = re.compile(r"^\[(\d+),(\d+)\](.+)$")
_KRC_WORD_RE = re.compile(r"<(\d+),(\d+),\d+>([^<]*)")

_CREDIT_LINE_RE = re.compile(
    r"^\s*(?:"
    r"lyrics\s*by|composed\s*by|produced\s*by|arranged\s*by|written\s*by|"
    r"music\s*by|mixed\s*by|mastered\s*by|vocals?\s*by|"
    r"作词|作曲|编曲|制作人|混音|母带|演唱"
    r")\s*[:：]",
    re.IGNORECASE,
)


def _clean_for_query(text: str | None) -> str:
    if not text:
        return ""
    cleaned = re.sub(r"\s*\([^)]*\)\s*", " ", text)
    cleaned = re.sub(r"\s*\[[^\]]*\]\s*", " ", cleaned)
    return re.sub(r"\s+", " ", cleaned).strip()


def _norm_match_key(text: str | None) -> str:
    cleaned = _clean_for_query(text).lower()
    cleaned = re.sub(r"[^\w\s]", " ", cleaned)
    return re.sub(r"\s+", " ", cleaned).strip()


def _token_set(text: str | None) -> set[str]:
    norm = _norm_match_key(text)
    return {tok for tok in norm.split() if len(tok) > 1 or tok.isalnum()}


def _is_candidate_match(
    cand_title: str | None,
    cand_artist: str | None,
    target_title: str,
    target_artist: str | None,
    cand_duration_sec: float | None = None,
    target_duration_sec: float | None = None,
    max_duration_diff: float = 15.0,
) -> bool:
    if target_duration_sec and target_duration_sec > 0 and cand_duration_sec and cand_duration_sec > 0:
        if abs(cand_duration_sec - target_duration_sec) > max_duration_diff:
            return False

    t_norm = _norm_match_key(target_title)
    c_title_norm = _norm_match_key(cand_title)
    if not t_norm or not c_title_norm:
        return False

    if t_norm != c_title_norm:
        t_tokens = _token_set(target_title)
        c_tokens = _token_set(cand_title)
        if not t_tokens or not c_tokens:
            return False
        # Require all target title tokens to match (never match a 1-word substring like "me" inside "summer").
        if not (t_tokens <= c_tokens or c_tokens <= t_tokens and len(c_tokens) >= len(t_tokens)):
            return False

    if target_artist:
        a_norm = _norm_match_key(target_artist)
        c_art_norm = _norm_match_key(cand_artist)
        if a_norm and c_art_norm and a_norm != c_art_norm:
            a_tokens = _token_set(target_artist)
            ca_tokens = _token_set(cand_artist)
            if not (a_tokens & ca_tokens):
                return False

    return True


def _parse_lrc_parts(minutes_s: str, seconds_s: str, frac_s: str | None) -> float:
    minutes = int(minutes_s)
    seconds = int(seconds_s)
    if not frac_s:
        millis = 0
    elif len(frac_s) == 1:
        millis = int(frac_s) * 100
    elif len(frac_s) == 2:
        millis = int(frac_s) * 10
    else:
        millis = int(frac_s[:3])
    return max(0.0, minutes * 60.0 + seconds + millis / 1000.0)


def _format_lrc_timestamp(seconds: float) -> str:
    total_cs = max(0, int(round(seconds * 100.0)))
    mins, rem_cs = divmod(total_cs, 6000)
    secs, cs = divmod(rem_cs, 100)
    return f"{mins:02d}:{secs:02d}.{cs:02d}"


def _parse_ttml_time(value: str | None) -> float | None:
    if not value:
        return None
    s = value.strip()
    if not s:
        return None
    if s.endswith("ms"):
        try:
            return max(0.0, float(s[:-2]) / 1000.0)
        except ValueError:
            return None
    if s.endswith("s"):
        try:
            return max(0.0, float(s[:-1]))
        except ValueError:
            return None
    parts = s.split(":")
    try:
        if len(parts) == 1:
            return max(0.0, float(parts[0]))
        if len(parts) == 2:
            return max(0.0, int(parts[0]) * 60.0 + float(parts[1]))
        if len(parts) == 3:
            return max(0.0, int(parts[0]) * 3600.0 + int(parts[1]) * 60.0 + float(parts[2]))
    except ValueError:
        return None
    return None


def _estimate_syllables(word: str) -> int:
    clean = re.sub(r"[^\w]", "", word.strip(), flags=re.UNICODE)
    if not clean:
        return 1

    # CJK / Hangul blocks are roughly 1 syllable per character.
    cjk_count = sum(
        1
        for ch in clean
        if ("\u4e00" <= ch <= "\u9fff")
        or ("\u3040" <= ch <= "\u30ff")
        or ("\uac00" <= ch <= "\ud7af")
    )
    if cjk_count > 0:
        return max(1, cjk_count)

    # Indic scripts (Tamil, Devanagari, etc.): count base letters (exclude combining marks).
    indic_letters = sum(1 for ch in clean if "\u0900" <= ch <= "\u0dff" and ch.isalpha())
    if indic_letters > 0:
        return max(1, round(indic_letters * 0.7))

    lower = clean.lower()
    groups = re.findall(r"[aeiouy]+", lower)
    count = len(groups)
    if count > 1 and lower.endswith("e") and not lower.endswith(("le", "ye", "ee")):
        count -= 1
    return max(1, count)


def _cadence_bounds(word: str) -> tuple[float, float, float]:
    """Return (min_dur, target_dur, max_dur) in seconds based on realistic singing cadence."""
    stripped = word.strip()
    syl = _estimate_syllables(stripped)
    alpha_chars = sum(1 for ch in stripped if ch.isalnum())

    punct_pause = 0.0
    if stripped.endswith((".", "!", "?")):
        punct_pause = 0.14
    elif stripped.endswith((",", ";", ":")):
        punct_pause = 0.08
    elif stripped.endswith(("-", "—")):
        punct_pause = 0.05

    min_dur = max(0.14, 0.08 + 0.065 * syl + 0.014 * alpha_chars)
    target_dur = min(1.35, 0.10 + 0.16 * syl + 0.035 * alpha_chars + punct_pause)
    max_dur = min(2.10, max(0.65, 0.30 + 0.30 * syl + 0.055 * alpha_chars + punct_pause))
    return min_dur, target_dur, max_dur


def _is_junk_lyrics(text: str | None, source: str | None) -> bool:
    if not text or not text.strip():
        return True
    stripped = text.strip()
    if _SINGLE_LINE_TAG_RE.search(stripped):
        return False
    low = stripped.lower()
    if any(marker in low for marker in ("samperals", "tamilrockers", "www.", "http://", "https://")):
        return True
    if source in ("embedded_tag", "embedded_uslt"):
        non_empty_lines = [ln for ln in stripped.splitlines() if ln.strip()]
        if len(stripped) < 80 or len(non_empty_lines) <= 2:
            return True
    return False


def _is_credit_junk_line(text: str, start_sec: float) -> bool:
    clean = text.strip()
    if not clean:
        return True
    if _CREDIT_LINE_RE.match(clean):
        return True
    if start_sec <= 5.0 and re.match(r"^(?:by|作词|作曲)\s+\S+", clean, re.IGNORECASE):
        return True
    return False


def _shift_enhanced_body(body: str, delta_sec: float) -> str:
    def _repl(match: re.Match) -> str:
        t = _parse_lrc_parts(match.group(1), match.group(2), match.group(3))
        shifted = max(0.0, t + delta_sec)
        return f"<{_format_lrc_timestamp(shifted)}>{match.group(4)}"

    return _WORD_TAG_RE.sub(_repl, body)


def normalize_lrc_text(raw_lrc: str | None) -> str | None:
    """Normalize LRC text: apply [offset:], expand multi-timestamps, strip metadata/empty lines, and sort."""
    if not raw_lrc or not raw_lrc.strip():
        return None

    offset_sec = 0.0
    timed_entries: list[tuple[float, int, str]] = []
    plain_lines: list[str] = []
    seq = 0

    for raw_line in raw_lrc.replace("\r\n", "\n").replace("\r", "\n").split("\n"):
        line = raw_line.strip()
        if not line:
            continue

        offset_match = _OFFSET_TAG_RE.match(line)
        if offset_match:
            try:
                offset_sec = int(offset_match.group(1)) / 1000.0
            except ValueError:
                pass
            continue

        tag_match = _LINE_TAG_PREFIX_RE.match(line)
        if tag_match:
            prefix, body = tag_match.group(1), tag_match.group(2).strip()
            if not body:
                continue
            raw_timestamps = [
                _parse_lrc_parts(m.group(1), m.group(2), m.group(3))
                for m in _SINGLE_LINE_TAG_RE.finditer(prefix)
            ]
            if not raw_timestamps:
                continue
            first_raw = raw_timestamps[0]
            has_word_tags = bool(_WORD_TAG_RE.search(body))
            for idx, raw_t in enumerate(raw_timestamps):
                eff_t = max(0.0, raw_t - offset_sec)
                if _is_credit_junk_line(_WORD_TAG_RE.sub(r"\4", body), eff_t):
                    continue
                if has_word_tags:
                    delta = (raw_t - first_raw) - offset_sec if idx > 0 else -offset_sec
                    eff_body = _shift_enhanced_body(body, delta)
                else:
                    eff_body = body
                timed_entries.append((eff_t, seq, eff_body))
                seq += 1
            continue

        if _META_TAG_RE.match(line):
            continue
        plain_lines.append(line)

    if timed_entries:
        timed_entries.sort(key=lambda item: (item[0], item[1]))
        return "\n".join(
            f"[{_format_lrc_timestamp(t)}]{body}" for t, _, body in timed_entries
        )

    cleaned_plain = "\n".join(plain_lines).strip()
    return cleaned_plain or None


def _build_lrc_and_words(timed_lines: list[dict]) -> tuple[str | None, list[dict] | None]:
    """Convert structured timed lines into Enhanced LRC and capped word_timestamps."""
    if not timed_lines:
        return None, None

    timed_lines = sorted(timed_lines, key=lambda ln: ln["start"])
    lrc_rows: list[str] = []
    word_entries: list[dict] = []

    for idx, line in enumerate(timed_lines):
        line_start = max(0.0, float(line["start"]))
        line_end = line.get("end")
        next_line_start = (
            float(timed_lines[idx + 1]["start"]) if idx + 1 < len(timed_lines) else None
        )
        raw_words = line.get("words") or []

        if raw_words:
            clean_tokens: list[dict] = []
            for w in raw_words:
                txt = str(w.get("text") or "")
                if not txt.strip():
                    continue
                ws = max(0.0, float(w["start"]))
                we = float(w["end"]) if w.get("end") is not None else None
                clean_tokens.append({"start": ws, "end": we, "raw": txt, "word": txt.strip()})

            if not clean_tokens:
                continue

            # Preserve spacing between words in Enhanced LRC.
            enhanced_parts: list[str] = []
            for tok in clean_tokens:
                raw_txt = tok["raw"]
                part_text = raw_txt if raw_txt.endswith(" ") else f"{tok['word']} "
                enhanced_parts.append(f"<{_format_lrc_timestamp(tok['start'])}>{part_text}")
            lrc_body = "".join(enhanced_parts).rstrip()
            lrc_rows.append(f"[{_format_lrc_timestamp(line_start)}]{lrc_body}")

            for w_idx, tok in enumerate(clean_tokens):
                ws = tok["start"]
                explicit_we = tok["end"]
                min_dur, target_dur, max_dur = _cadence_bounds(tok["word"])
                is_last_in_line = w_idx == len(clean_tokens) - 1

                if not is_last_in_line:
                    next_ws = clean_tokens[w_idx + 1]["start"]
                    if explicit_we is not None and explicit_we > ws:
                        we = min(explicit_we, next_ws, ws + max(2.2, max_dur))
                    else:
                        we = min(next_ws, ws + max(2.2, max_dur))
                    if next_ws > ws:
                        we = max(we, min(next_ws, ws + min_dur))
                    else:
                        we = ws + min_dur
                else:
                    candidate_end = None
                    if explicit_we is not None and explicit_we > ws:
                        candidate_end = min(explicit_we, ws + max_dur)
                    elif line_end is not None and float(line_end) > ws:
                        candidate_end = min(float(line_end), ws + max_dur)
                    else:
                        candidate_end = ws + target_dur

                    if next_line_start is not None and next_line_start > ws:
                        avail = next_line_start - ws
                        gap_guard = 0.12 if avail > 0.28 else 0.03
                        ceiling = max(ws + 0.06, next_line_start - gap_guard)
                        we = min(candidate_end, ceiling)
                        we = max(we, min(ceiling, ws + min_dur))
                    else:
                        we = max(candidate_end, ws + min_dur)

                if we <= ws:
                    we = ws + 0.08
                word_entries.append(
                    {
                        "start": round(ws, 3),
                        "end": round(we, 3),
                        "word": tok["word"],
                    }
                )
        else:
            text = str(line.get("text") or "").strip()
            if text:
                lrc_rows.append(f"[{_format_lrc_timestamp(line_start)}]{text}")

    if word_entries:
        word_entries.sort(key=lambda w: w["start"])
        for i in range(1, len(word_entries)):
            if word_entries[i]["start"] < word_entries[i - 1]["start"]:
                word_entries[i]["start"] = word_entries[i - 1]["start"]
            if word_entries[i]["end"] <= word_entries[i]["start"]:
                word_entries[i]["end"] = round(word_entries[i]["start"] + 0.08, 3)

    lrc_text = "\n".join(lrc_rows) if lrc_rows else None
    return lrc_text, (word_entries or None)


def extract_word_timestamps_from_lrc(lrc_text: str | None) -> list[dict] | None:
    """Synthesize normalized word_timestamps from Enhanced LRC (<mm:ss.xx>word) if present."""
    normalized = normalize_lrc_text(lrc_text)
    if not normalized or not _WORD_TAG_RE.search(normalized):
        return None

    timed_lines: list[dict] = []
    for line in normalized.split("\n"):
        tag_match = _LINE_TAG_PREFIX_RE.match(line)
        if not tag_match:
            continue
        first_m = _SINGLE_LINE_TAG_RE.search(tag_match.group(1))
        if not first_m:
            continue
        line_start = _parse_lrc_parts(first_m.group(1), first_m.group(2), first_m.group(3))
        body = tag_match.group(2)

        words: list[dict] = []
        line_end: float | None = None
        matches = list(_WORD_TAG_RE.finditer(body))
        for m_idx, wm in enumerate(matches):
            w_start = _parse_lrc_parts(wm.group(1), wm.group(2), wm.group(3))
            w_text = wm.group(4) or ""
            if not w_text.strip():
                if m_idx == len(matches) - 1 and words:
                    line_end = w_start
                continue
            words.append({"start": w_start, "end": None, "text": w_text})

        if words:
            timed_lines.append({"start": line_start, "end": line_end, "words": words})
        else:
            plain_body = _WORD_TAG_RE.sub(r"\4", body).strip()
            if plain_body:
                timed_lines.append({"start": line_start, "end": line_end, "text": plain_body, "words": []})

    if not any(ln.get("words") for ln in timed_lines):
        return None
    _, word_timestamps = _build_lrc_and_words(timed_lines)
    return word_timestamps


def normalize_word_timestamps(raw_data) -> list[dict] | None:
    """Normalize .words.json / .aligned.json payloads into bounded [{"start", "end", "word"}]."""
    raw_items: list = []
    if isinstance(raw_data, list):
        raw_items = raw_data
    elif isinstance(raw_data, dict):
        if isinstance(raw_data.get("word_timestamps"), list):
            raw_items = raw_data["word_timestamps"]
        elif isinstance(raw_data.get("words"), list):
            raw_items = raw_data["words"]
        elif isinstance(raw_data.get("segments"), list):
            for seg in raw_data["segments"]:
                if isinstance(seg, dict) and isinstance(seg.get("words"), list):
                    raw_items.extend(seg["words"])

    parsed: list[dict] = []
    for item in raw_items:
        if not isinstance(item, dict):
            continue
        word_str = str(item.get("word") or item.get("text") or item.get("token") or "").strip()
        if not word_str:
            continue

        start_val = item.get("start")
        end_val = item.get("end")
        if start_val is None and item.get("begin") is not None:
            start_val = item.get("begin")
        if start_val is None and item.get("start_ms") is not None:
            start_val = float(item["start_ms"]) / 1000.0
        if end_val is None and item.get("end_ms") is not None:
            end_val = float(item["end_ms"]) / 1000.0
        if start_val is None and isinstance(item.get("timestamp"), (list, tuple)) and len(item["timestamp"]) >= 2:
            start_val, end_val = item["timestamp"][0], item["timestamp"][1]

        if start_val is None:
            continue
        try:
            start_f = max(0.0, float(start_val))
            end_f = float(end_val) if end_val is not None else None
        except (TypeError, ValueError):
            continue

        parsed.append({"start": start_f, "end": end_f, "word": word_str})

    if not parsed:
        return None

    parsed.sort(key=lambda w: w["start"])
    normalized: list[dict] = []
    for idx, item in enumerate(parsed):
        ws = item["start"]
        if normalized and ws < normalized[-1]["start"]:
            ws = normalized[-1]["start"]
        next_ws = parsed[idx + 1]["start"] if idx + 1 < len(parsed) else None
        min_dur, target_dur, max_dur = _cadence_bounds(item["word"])

        raw_we = item["end"]
        if raw_we is not None and raw_we > ws:
            we = min(raw_we, ws + max_dur)
        else:
            we = ws + target_dur

        if next_ws is not None and next_ws > ws:
            avail = next_ws - ws
            if avail > max_dur + 0.35:
                # Instrumental gap after this word: cap cleanly before the pause.
                we = min(we, ws + target_dur if raw_we is None else ws + max_dur, next_ws - 0.12)
            else:
                we = min(we, next_ws)
            we = max(we, min(next_ws, ws + min_dur))
        else:
            we = max(we, ws + min_dur)

        if we <= ws:
            we = ws + 0.08
        normalized.append({"start": round(ws, 3), "end": round(we, 3), "word": item["word"]})

    return normalized or None


def _parse_lyricsfile_yaml(lyricsfile_text: str) -> list[dict] | None:
    if not lyricsfile_text or not lyricsfile_text.strip():
        return None

    doc = None
    if yaml is not None:
        try:
            doc = yaml.safe_load(lyricsfile_text)
        except Exception as exc:
            print(f"[LYRICS] Failed to parse lyricsfile YAML: {exc}")
            doc = None

    if not isinstance(doc, dict) or not isinstance(doc.get("lines"), list):
        return None

    timed_lines: list[dict] = []
    for ln in doc["lines"]:
        if not isinstance(ln, dict):
            continue
        start_ms = ln.get("start_ms")
        if start_ms is None:
            continue
        line_start = max(0.0, float(start_ms) / 1000.0)
        end_ms = ln.get("end_ms")
        line_end = max(line_start, float(end_ms) / 1000.0) if end_ms is not None else None
        line_text = str(ln.get("text") or "").strip()

        raw_words = ln.get("words") or []
        words: list[dict] = []
        for w in raw_words:
            if not isinstance(w, dict) or w.get("start_ms") is None:
                continue
            w_text = str(w.get("text") or "")
            if not w_text.strip():
                continue
            w_start = max(0.0, float(w["start_ms"]) / 1000.0)
            w_end = float(w["end_ms"]) / 1000.0 if w.get("end_ms") is not None else None
            words.append({"start": w_start, "end": w_end, "text": w_text})

        if not words and not line_text:
            continue
        timed_lines.append({"start": line_start, "end": line_end, "text": line_text, "words": words})

    return timed_lines or None


def _extract_lrclib_payload(item: dict) -> tuple[str | None, str | None, list[dict] | None]:
    lyricsfile = item.get("lyricsfile")
    if item.get("hasWordSync") and isinstance(lyricsfile, str) and lyricsfile.strip():
        parsed_lines = _parse_lyricsfile_yaml(lyricsfile)
        if parsed_lines and any(ln.get("words") for ln in parsed_lines):
            lrc_text, word_ts = _build_lrc_and_words(parsed_lines)
            if lrc_text and word_ts:
                return lrc_text, "lrclib_word", word_ts

    synced = normalize_lrc_text(item.get("syncedLyrics"))
    if synced:
        word_ts = extract_word_timestamps_from_lrc(synced)
        source = "lrclib_word" if word_ts else "lrclib_synced"
        return synced, source, word_ts

    plain = (item.get("plainLyrics") or "").strip()
    if plain:
        return plain, "lrclib_plain", None

    return None, None, None


def _score_lrclib_item(item: dict, target_duration: int | None) -> tuple[int, float]:
    has_word = 1 if (item.get("hasWordSync") and item.get("lyricsfile")) else 0
    has_synced = 1 if (item.get("syncedLyrics") or "").strip() else 0
    has_plain = 1 if (item.get("plainLyrics") or "").strip() else 0
    if not has_word and not has_synced and not has_plain:
        return (-1, -999999.0)

    dur = item.get("duration")
    dur_penalty = 0.0
    if target_duration and target_duration > 0 and isinstance(dur, (int, float)):
        diff = abs(float(dur) - float(target_duration))
        if diff <= 15:
            dur_penalty = -diff
        elif diff <= 30:
            dur_penalty = -100.0 - diff
        else:
            dur_penalty = -2000.0 - diff

    quality = has_word * 4 + has_synced * 2 + has_plain
    if target_duration and target_duration > 0 and isinstance(dur, (int, float)):
        if abs(float(dur) - float(target_duration)) > 20:
            quality = min(quality, 2)
    return (quality, dur_penalty)


def _fetch_from_lrclib(
    title: str,
    artist: str | None = None,
    album: str | None = None,
    duration: int | None = None,
) -> tuple[str | None, str | None, list[dict] | None]:
    clean_title = _clean_for_query(title) or title.strip()
    clean_artist = _clean_for_query(artist)
    clean_album = _clean_for_query(album)

    best_fallback: tuple[str | None, str | None, list[dict] | None] = (None, None, None)

    # 1. Exact /get lookup when title + artist are known.
    if clean_title and clean_artist:
        params: dict[str, str | int] = {
            "track_name": clean_title,
            "artist_name": clean_artist,
        }
        if clean_album:
            params["album_name"] = clean_album
        if duration and duration > 0:
            params["duration"] = duration
        try:
            resp = requests.get(
                f"{LRCLIB_BASE_URL}/get",
                params=params,
                headers=_HEADERS,
                timeout=LRCLIB_TIMEOUT,
            )
            if resp.status_code == 200:
                lrc_text, source, word_ts = _extract_lrclib_payload(resp.json())
                if lrc_text and word_ts:
                    return lrc_text, source, word_ts
                if lrc_text:
                    best_fallback = (lrc_text, source, word_ts)
        except Exception as exc:
            print(f"[LYRICS] LRCLIB /get failed for '{clean_title}': {exc}")

    # 2. Structured /search with track_name + artist_name (can discover wordSync versions).
    if clean_title and clean_artist:
        try:
            resp = requests.get(
                f"{LRCLIB_BASE_URL}/search",
                params={"track_name": clean_title, "artist_name": clean_artist},
                headers=_HEADERS,
                timeout=LRCLIB_TIMEOUT,
            )
            if resp.status_code == 200:
                items = resp.json() or []
                if items:
                    best = max(items, key=lambda it: _score_lrclib_item(it, duration))
                    lrc_text, source, word_ts = _extract_lrclib_payload(best)
                    if lrc_text and word_ts:
                        return lrc_text, source, word_ts
                    if lrc_text and best_fallback[0] is None:
                        best_fallback = (lrc_text, source, word_ts)
        except Exception as exc:
            print(f"[LYRICS] LRCLIB /search failed for '{clean_title}': {exc}")

    if best_fallback[0]:
        return best_fallback

    # 3. Broader /search fallback with title + album, then title alone.
    queries = []
    if clean_title and clean_album:
        queries.append(f"{clean_title} {clean_album}")
    if clean_title:
        queries.append(clean_title)

    for q in queries:
        try:
            resp = requests.get(
                f"{LRCLIB_BASE_URL}/search",
                params={"q": q},
                headers=_HEADERS,
                timeout=LRCLIB_TIMEOUT,
            )
            if resp.status_code == 200:
                items = resp.json() or []
                filtered = [
                    it
                    for it in items
                    if _is_candidate_match(
                        it.get("trackName") or it.get("name"),
                        it.get("artistName"),
                        clean_title,
                        clean_artist or None,
                        cand_duration_sec=it.get("duration"),
                        target_duration_sec=float(duration) if duration else None,
                        max_duration_diff=20.0,
                    )
                ]
                pool = filtered or items
                if pool:
                    best = max(pool, key=lambda it: _score_lrclib_item(it, duration))
                    lrc_text, source, word_ts = _extract_lrclib_payload(best)
                    if lrc_text:
                        return lrc_text, source, word_ts
        except Exception as exc:
            print(f"[LYRICS] LRCLIB fallback search failed for '{q}': {exc}")

    return None, None, None


def _get_amll_index() -> list[dict]:
    global _amll_index_cache
    now = time.monotonic()
    with _amll_lock:
        if _amll_index_cache and (now - _amll_index_cache[0]) < _AMLL_CACHE_TTL_SEC:
            return _amll_index_cache[1]

    entries: list[dict] = []
    for url in _AMLL_INDEX_URLS:
        try:
            resp = requests.get(url, headers=_BROWSER_HEADERS, timeout=6.0)
            if resp.status_code == 200 and resp.text:
                for line in resp.text.splitlines():
                    if not line.strip():
                        continue
                    try:
                        obj = json.loads(line)
                    except Exception:
                        continue
                    meta_dict: dict[str, list[str]] = {}
                    for pair in obj.get("metadata") or []:
                        if isinstance(pair, list) and len(pair) == 2 and isinstance(pair[1], list):
                            meta_dict[str(pair[0])] = [str(v) for v in pair[1]]
                    fname = obj.get("rawLyricFile")
                    if fname and meta_dict.get("musicName"):
                        entries.append({"meta": meta_dict, "file": fname})
                break
        except Exception as exc:
            print(f"[LYRICS] AMLL index fetch failed ({url}): {exc}")
            continue

    if entries:
        with _amll_lock:
            _amll_index_cache = (time.monotonic(), entries)
    return entries


def _parse_ttml_spans(parent_elem: ET.Element) -> list[dict]:
    """Extract merged word tokens from TTML <span> children inside <p> or x-bg <span>."""
    raw_pieces: list[tuple[float, float, str, bool]] = []

    for child in parent_elem:
        tag_name = child.tag.split("}")[-1].lower()
        if tag_name != "span":
            continue
        role = ""
        for k, v in child.attrib.items():
            if k.split("}")[-1] == "role":
                role = v
                break
        if role in ("x-translation", "x-roman", "x-bg"):
            continue
        begin = _parse_ttml_time(child.attrib.get("begin"))
        end = _parse_ttml_time(child.attrib.get("end"))
        txt = "".join(child.itertext())
        if begin is None or not txt:
            continue
        if end is None or end < begin:
            end = begin + 0.25
        has_leading_space = txt[:1].isspace()
        has_trailing_space = (child.tail or "").startswith((" ", "\t")) or txt[-1:].isspace()

        if has_leading_space and raw_pieces:
            prev = raw_pieces[-1]
            raw_pieces[-1] = (prev[0], prev[1], prev[2], True)

        parts = txt.strip().split()
        if len(parts) <= 1:
            clean_part = txt.strip()
            if clean_part:
                raw_pieces.append((begin, end, clean_part, has_trailing_space))
        else:
            total_chars = max(1, sum(len(p) for p in parts))
            cursor = begin
            span_dur = max(0.08, end - begin)
            for p_idx, part in enumerate(parts):
                p_dur = span_dur * (len(part) / total_chars)
                p_end = cursor + p_dur
                trailing = True if p_idx < len(parts) - 1 else has_trailing_space
                raw_pieces.append((cursor, p_end, part, trailing))
                cursor = p_end

    # Merge consecutive syllable spans that are NOT separated by whitespace.
    merged: list[dict] = []
    buf_text = ""
    buf_start: float | None = None
    buf_end: float | None = None

    for begin, end, txt, has_trailing_space in raw_pieces:
        if buf_start is None:
            buf_start = begin
            buf_end = end
            buf_text = txt
        else:
            buf_text += txt
            buf_end = max(buf_end or end, end)

        if has_trailing_space:
            merged.append({"start": buf_start, "end": buf_end, "text": f"{buf_text} "})
            buf_text = ""
            buf_start = None
            buf_end = None

    if buf_start is not None and buf_text:
        merged.append({"start": buf_start, "end": buf_end, "text": f"{buf_text} "})

    return merged


def _parse_ttml_lyrics(ttml_xml: str) -> tuple[str | None, list[dict] | None]:
    try:
        root = ET.fromstring(ttml_xml)
    except ET.ParseError:
        return None, None

    timed_lines: list[dict] = []
    for elem in root.iter():
        if elem.tag.split("}")[-1].lower() != "p":
            continue
        p_begin = _parse_ttml_time(elem.attrib.get("begin"))
        p_end = _parse_ttml_time(elem.attrib.get("end"))
        words = _parse_ttml_spans(elem)
        if words:
            start = p_begin if p_begin is not None else words[0]["start"]
            timed_lines.append({"start": start, "end": p_end, "words": words})

        # Extract backing vocals (<span ttm:role="x-bg">) only when sequential (non-overlapping).
        last_main_start = words[-1]["start"] if words else (p_begin or 0.0)
        for child in elem:
            if child.tag.split("}")[-1].lower() != "span":
                continue
            role = next((v for k, v in child.attrib.items() if k.split("}")[-1] == "role"), "")
            if role == "x-bg":
                bg_words = _parse_ttml_spans(child)
                if bg_words and bg_words[0]["start"] >= last_main_start:
                    bg_begin = _parse_ttml_time(child.attrib.get("begin")) or bg_words[0]["start"]
                    bg_end = _parse_ttml_time(child.attrib.get("end"))
                    timed_lines.append({"start": bg_begin, "end": bg_end, "words": bg_words})

    return _build_lrc_and_words(timed_lines)


def _fetch_from_amll(
    title: str,
    artist: str | None = None,
) -> tuple[str | None, str | None, list[dict] | None]:
    clean_title = _clean_for_query(title) or title.strip()
    clean_artist = _clean_for_query(artist)
    if not clean_title:
        return None, None, None

    index = _get_amll_index()
    if not index:
        return None, None, None

    t_norm = _norm_match_key(clean_title)
    scored_files: list[tuple[int, str]] = []
    for entry in index:
        meta = entry["meta"]
        titles = meta.get("musicName") or []
        artists = meta.get("artists") or []
        title_ok = any(
            _is_candidate_match(t, artists[0] if artists else None, clean_title, None)
            for t in titles
        )
        if not title_ok:
            continue
        if clean_artist and artists:
            artist_ok = any(
                _is_candidate_match(titles[0], a, clean_title, clean_artist)
                for a in artists
            )
            if not artist_ok:
                continue
        exact_score = 2 if any(_norm_match_key(t) == t_norm for t in titles) else 1
        if any("live" in t.lower() for t in titles) and "live" not in clean_title.lower():
            exact_score -= 1
        scored_files.append((exact_score, entry["file"]))

    if not scored_files:
        return None, None, None

    scored_files.sort(key=lambda pair: pair[0], reverse=True)
    matched_file = scored_files[0][1]

    for base_url in _AMLL_RAW_BASE_URLS:
        try:
            resp = requests.get(f"{base_url}{matched_file}", headers=_BROWSER_HEADERS, timeout=5.0)
            if resp.status_code == 200 and "<p" in resp.text:
                lrc_text, word_ts = _parse_ttml_lyrics(resp.text)
                if lrc_text and word_ts:
                    return lrc_text, "amll_ttml", word_ts
        except Exception as exc:
            print(f"[LYRICS] AMLL TTML fetch failed ({base_url}{matched_file}): {exc}")
            continue

    return None, None, None


def _decode_krc(content_b64: str) -> str | None:
    try:
        raw = base64.b64decode(content_b64)
        if not raw.startswith(b"krc1"):
            return None
        decrypted = bytes(b ^ _KRC_KEY[i % 16] for i, b in enumerate(raw[4:]))
        return zlib.decompress(decrypted).decode("utf-8", errors="replace")
    except Exception:
        return None


def _parse_krc_lyrics(krc_text: str) -> tuple[str | None, list[dict] | None]:
    offset_sec = 0.0
    timed_lines: list[dict] = []

    for raw_line in krc_text.replace("\r\n", "\n").split("\n"):
        line = raw_line.strip()
        if not line:
            continue
        offset_match = _OFFSET_TAG_RE.match(line)
        if offset_match:
            try:
                offset_sec = int(offset_match.group(1)) / 1000.0
            except ValueError:
                pass
            continue

        line_match = _KRC_LINE_RE.match(line)
        if not line_match:
            continue
        line_start = max(0.0, int(line_match.group(1)) / 1000.0 - offset_sec)
        line_dur = int(line_match.group(2)) / 1000.0
        line_end = line_start + max(0.0, line_dur)
        body = line_match.group(3)

        # Strip credit lines and [0, ...] title-artist banners.
        plain_preview = _KRC_WORD_RE.sub(r"\3", body).strip()
        if _is_credit_junk_line(plain_preview, line_start):
            continue
        if line_start < 1.5 and " - " in plain_preview and line_dur < 1.5:
            continue

        words: list[dict] = []
        buf_text = ""
        buf_start: float | None = None
        buf_end: float | None = None

        for wm in _KRC_WORD_RE.finditer(body):
            rel_start = int(wm.group(1)) / 1000.0
            w_dur = int(wm.group(2)) / 1000.0
            w_txt = wm.group(3) or ""
            ws = max(0.0, line_start + rel_start)
            we = ws + max(0.02, w_dur)

            if not w_txt:
                continue
            if w_txt.isspace():
                if buf_start is not None and buf_text:
                    words.append({"start": buf_start, "end": buf_end, "text": f"{buf_text} "})
                    buf_text = ""
                    buf_start = None
                    buf_end = None
                continue

            if buf_start is None:
                buf_start = ws
                buf_end = we
                buf_text = w_txt.lstrip()
            else:
                buf_text += w_txt.lstrip()
                buf_end = max(buf_end or we, we)

            if w_txt.endswith((" ", "\t")):
                words.append({"start": buf_start, "end": buf_end, "text": f"{buf_text.strip()} "})
                buf_text = ""
                buf_start = None
                buf_end = None

        if buf_start is not None and buf_text.strip():
            words.append({"start": buf_start, "end": buf_end, "text": f"{buf_text.strip()} "})

        if words:
            timed_lines.append({"start": line_start, "end": line_end, "words": words})

    return _build_lrc_and_words(timed_lines)


def _fetch_from_kugou(
    title: str,
    artist: str | None = None,
    duration: int | None = None,
) -> tuple[str | None, str | None, list[dict] | None]:
    clean_title = _clean_for_query(title) or title.strip()
    clean_artist = _clean_for_query(artist)
    if not clean_title:
        return None, None, None

    keyword = f"{clean_artist} - {clean_title}" if clean_artist else clean_title
    params: dict[str, str | int] = {
        "ver": 1,
        "man": "yes",
        "client": "mobi",
        "keyword": keyword,
    }
    if duration and duration > 0:
        params["duration"] = int(duration) * 1000

    try:
        resp = requests.get(
            "http://lyrics.kugou.com/search",
            params=params,
            headers=_BROWSER_HEADERS,
            timeout=5.0,
        )
        if resp.status_code != 200:
            return None, None, None
        candidates = (resp.json() or {}).get("candidates") or []
    except Exception:
        return None, None, None

    for cand in candidates[:5]:
        cand_dur_sec = (float(cand["duration"]) / 1000.0) if cand.get("duration") else None
        if not _is_candidate_match(
            cand.get("song"),
            cand.get("singer"),
            clean_title,
            clean_artist or None,
            cand_duration_sec=cand_dur_sec,
            target_duration_sec=float(duration) if duration else None,
            max_duration_diff=15.0,
        ):
            continue
        try:
            dl = requests.get(
                "http://lyrics.kugou.com/download",
                params={
                    "ver": 1,
                    "client": "pc",
                    "id": cand["id"],
                    "accesskey": cand["accesskey"],
                    "fmt": "krc",
                },
                headers=_BROWSER_HEADERS,
                timeout=5.0,
            )
            if dl.status_code != 200:
                continue
            content_b64 = (dl.json() or {}).get("content")
            if not content_b64:
                continue
            krc_text = _decode_krc(content_b64)
            if not krc_text:
                continue
            lrc_text, word_ts = _parse_krc_lyrics(krc_text)
            if lrc_text and word_ts:
                return lrc_text, "kugou_krc", word_ts
        except Exception as exc:
            print(f"[LYRICS] KuGou KRC download failed for '{clean_title}': {exc}")
            continue

    return None, None, None


def fetch_lyrics_with_words(
    title: str,
    artist: str | None = None,
    album: str | None = None,
    duration: int | None = None,
) -> tuple[str | None, str | None, list[dict] | None]:
    """Fetch best available lyrics and word_timestamps from LRCLIB, AMLL TTML DB, and KuGou KRC."""
    lrc_text, source, word_ts = _fetch_from_lrclib(
        title=title,
        artist=artist,
        album=album,
        duration=duration,
    )
    if lrc_text and word_ts:
        return lrc_text, source, word_ts

    # Upgrade line/plain LRCLIB results with word-level sources when reachable & matched.
    amll_lrc, amll_src, amll_words = _fetch_from_amll(title=title, artist=artist)
    if amll_lrc and amll_words:
        return amll_lrc, amll_src, amll_words

    kugou_lrc, kugou_src, kugou_words = _fetch_from_kugou(
        title=title,
        artist=artist,
        duration=duration,
    )
    if kugou_lrc and kugou_words:
        return kugou_lrc, kugou_src, kugou_words

    return lrc_text, source, word_ts


def fetch_lyrics_from_lrclib(
    title: str,
    artist: str | None = None,
    album: str | None = None,
    duration: int | None = None,
) -> tuple[str | None, str | None]:
    lrc_text, source, _ = fetch_lyrics_with_words(
        title=title,
        artist=artist,
        album=album,
        duration=duration,
    )
    return lrc_text, source


def get_or_fetch_lyrics_with_words(
    song: dict,
    refresh: bool = False,
) -> tuple[str | None, list[dict] | None]:
    cached_lyrics = song.get("lyrics")
    cached_source = song.get("lyrics_source")
    if cached_lyrics and not refresh and not _is_junk_lyrics(cached_lyrics, cached_source):
        normalized = normalize_lrc_text(cached_lyrics)
        return normalized, extract_word_timestamps_from_lrc(normalized)
    if song.get("lyrics_checked") and not refresh and not _is_junk_lyrics(cached_lyrics, cached_source):
        return None, None

    lyrics_text, source, word_ts = fetch_lyrics_with_words(
        title=song.get("title") or song.get("name") or "",
        artist=song.get("artist"),
        album=song.get("album"),
        duration=song.get("duration"),
    )

    song["lyrics"] = lyrics_text
    song["lyrics_source"] = source
    song["lyrics_checked"] = 1

    try:
        with get_db() as conn:
            conn.execute(
                """
                UPDATE songs
                SET lyrics = ?, lyrics_source = ?, lyrics_checked = 1
                WHERE id = ?
                """,
                (lyrics_text, source, song["id"]),
            )
    except Exception as exc:
        print(f"[LYRICS] Failed to cache lyrics for id={song['id']}: {exc}")

    if lyrics_text:
        print(f"[LYRICS] Loaded ({source}) for '{song.get('title')}' [{song.get('album')}]")

    return lyrics_text, word_ts


def get_or_fetch_lyrics(song: dict, refresh: bool = False) -> str | None:
    lyrics_text, _ = get_or_fetch_lyrics_with_words(song, refresh=refresh)
    return lyrics_text
