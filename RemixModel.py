import os
import re
import json
import time
from google import genai
from google.genai import types
from google.api_core import exceptions

# ── Stopwords (stripped from user queries to cut tokens) ─────────────────────
_SW = {
    "a","an","the","is","are","was","were","be","been","being","have","has",
    "had","do","does","did","will","would","could","should","may","might",
    "must","shall","can","i","me","my","we","our","you","your","he","she",
    "it","they","what","which","who","this","that","these","those","am",
    "for","of","at","by","with","into","to","from","up","in","on","and",
    "or","not","so","but","just","also","than","some","any","all","both",
    "want","like","need","give","play","put","listen","something","songs",
    "music","song","tracks","track","please","now","get","make","feel","s","t",
}

def _clean(text: str) -> str:
    """Lowercase, keep alphanumeric, drop stopwords."""
    words = re.findall(r"[a-zA-Z0-9]+", text.lower())
    kept  = [w for w in words if w not in _SW]
    return " ".join(kept) if kept else text.strip()


# ── Gemini client (singleton) ─────────────────────────────────────────────────
_client: genai.Client | None = None

def _get_client() -> genai.Client:
    global _client
    if _client is None:
        key = os.environ.get("GEMINI_API_KEY")
        if not key:
            raise EnvironmentError("GEMINI_API_KEY not set")
        _client = genai.Client(api_key=key)
    return _client


# Lean system prompt — shared across both functions
_SYS = "Melodia music AI. Reply JSON only, no markdown."

# Model: 2.5-flash for reasoning quality; swap "gemini-3.1-flash-lite" for higher free RPM
MODEL = "gemini-2.5-flash"


def _call(prompt: str, max_retries: int = 3) -> str:
    """Single Gemini call with exponential back-off on rate limits."""
    client = _get_client()
    for attempt in range(max_retries):
        try:
            resp = client.models.generate_content(
                model=MODEL,
                contents=prompt,
                config=types.GenerateContentConfig(
                    system_instruction=_SYS,
                    temperature=0.5,        # lower = more deterministic, fewer wasted tokens
                    max_output_tokens=512,  # safe ceiling for any song names
                ),
            )
            return resp.text.strip()
        except exceptions.ResourceExhausted:
            wait = 2 ** attempt
            print(f"[Gemini] rate-limited → retry in {wait}s")
            time.sleep(wait)
    raise RuntimeError("Gemini max retries exceeded")


def _parse_json(raw: str, key: str) -> list:
    """Parse JSON from model output, stripping accidental markdown fences."""
    clean = raw.replace("```json", "").replace("```", "").strip()
    try:
        return json.loads(clean).get(key, [])[:5]
    except (json.JSONDecodeError, AttributeError):
        return []


# ── Public API ────────────────────────────────────────────────────────────────

def LetMeChoose(Query: str, top_songs: list[str], recent_songs: list[str]) -> dict:
    """
    Pick 5 songs from the user's library that best match Query.
    Model returns indices only (tiny output) — we map back to names.
    1 API request.
    """
    if not top_songs and not recent_songs:
        return {"query": Query, "selected_songs": []}

    # Deduplicate library, cap at 20 entries to keep prompt tiny
    library = list(dict.fromkeys(top_songs + recent_songs))[:20]
    q       = _clean(Query)

    # Send numbered list so model returns indices, not full names
    # e.g. {"s":[0,3,1,4,2]} — output is always tiny regardless of song name length
    numbered = "\n".join(f"{i}:{s}" for i, s in enumerate(library))
    prompt = (
        f"Q:{q}\n"
        f"Songs:\n{numbered}\n"
        'Pick 5 indices matching mood/genre. JSON:{"s":[0,1,2,3,4]}'
    )

    raw     = _call(prompt)
    indices = _parse_json(raw, "s")

    # Map indices back to song names, guard against out-of-range
    try:
        selected = [library[i] for i in indices if isinstance(i, int) and i < len(library)][:5]
    except (TypeError, IndexError):
        selected = []

    if not selected:
        print(f"[LetMeChoose] parse failed, using fallback\nRaw: {raw}")
        selected = top_songs[:5]

    return {"query": Query, "selected_songs": selected}


def SongRecommender(Query: str, top_songs: list[str], recent_songs: list[str]) -> list[str]:
    """
    Recommend 5 songs (can be outside library) matching Query.
    1 API request.
    """
    q      = _clean(Query)
    # Cap lists to reduce token count — top 5 + recent 3 is enough signal
    top    = ",".join(top_songs[:5])    or "none"
    recent = ",".join(recent_songs[:3]) or "none"

    prompt = (
        f"Q:{q}\n"
        f"Top:{top}\n"
        f"Recent:{recent}\n"
        'Recommend 5 songs (artist+genre of top[0]). JSON:{"r":["Name-Artist","...","...","...","..."]}'
    )

    raw  = _call(prompt)
    recs = _parse_json(raw, "r")

    if not recs:
        print(f"[SongRecommender] parse failed\nRaw: {raw}")

    return recs


# ── Smoke test ────────────────────────────────────────────────────────────────
if __name__ == "__main__":
    top    = ["Blinding Lights - The Weeknd", "Shape of You - Ed Sheeran", "Levitating - Dua Lipa"]
    recent = ["Stay - The Kid LAROI", "Peaches - Justin Bieber"]

    print("=== LetMeChoose ===")
    print(json.dumps(LetMeChoose("songs that make me feel happy and energetic", top, recent), indent=2))

    print("\n=== SongRecommender ===")
    for i, s in enumerate(SongRecommender("I want sad rainy day music to listen to", top, recent), 1):
        print(f"  {i}. {s}")