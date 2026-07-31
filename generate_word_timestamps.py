"""import os
import json
import subprocess
import torch

from transformers import pipeline
from mutagen.id3 import ID3, USLT, ID3NoHeaderError
from db import get_all_songs

# =====================================================
# SETTINGS
# =====================================================

FFMPEG_PATH = r"C:\ffmpeg\bin"

os.environ["PATH"] += os.pathsep + FFMPEG_PATH

# =====================================================
# DEVICE
# =====================================================

if torch.cuda.is_available():
    print("Using GPU")
    device = 0
else:
    print("Using CPU")
    device = -1

# =====================================================
# LOAD TAMIL ASR MODEL ONCE
# =====================================================

print("Loading Tamil ASR model...")

asr = pipeline(
    "automatic-speech-recognition",
    model="vasista22/whisper-tamil-medium",
    chunk_length_s=30,
    device=device
)

# Force Tamil transcription
asr.model.config.forced_decoder_ids = (
    asr.tokenizer.get_decoder_prompt_ids(
        language="ta",
        task="transcribe"
    )
)

print("Model loaded!")

# =====================================================
# PROCESS SONGS
# =====================================================

for song in get_all_songs():

    try:

        original_audio = song["path"]

        print("\n================================================")
        print(f"Processing: {song['name']}")
        print("================================================")

        # -------------------------------------------------
        # OUTPUT PATHS
        # -------------------------------------------------

        base_name = os.path.splitext(original_audio)[0]

        mp3_path = base_name + ".mp3"
        lyrics_txt_path = base_name + ".lyrics.txt"
        aligned_json_path = base_name + ".aligned.json"

        # -------------------------------------------------
        # CONVERT FLAC -> MP3
        # -------------------------------------------------

        if not os.path.exists(mp3_path):

            print("Converting FLAC to MP3...")

            subprocess.run([
                "ffmpeg",
                "-y",
                "-i", original_audio,
                "-vn",
                "-ac", "1",
                "-ar", "16000",
                "-ab", "128k",
                mp3_path
            ], check=True)

            print("MP3 created!")

        else:
            print("MP3 already exists.")

        # -------------------------------------------------
        # GENERATE LYRICS
        # -------------------------------------------------

        if not os.path.exists(lyrics_txt_path):

            print("Generating lyrics...")

            result = asr(mp3_path)

            lyrics = result["text"].strip()

            with open(lyrics_txt_path, "w", encoding="utf-8") as f:
                f.write(lyrics)

            print("Lyrics saved!")

        else:

            print("Lyrics already exist.")

            with open(lyrics_txt_path, "r", encoding="utf-8") as f:
                lyrics = f.read().strip()

        # -------------------------------------------------
        # EMBED LYRICS INTO MP3
        # -------------------------------------------------

        print("Embedding lyrics into MP3...")

        try:
            tags = ID3(mp3_path)

        except ID3NoHeaderError:
            tags = ID3()

        tags.delall("USLT")

        tags.add(
            USLT(
                encoding=3,
                lang="tam",
                desc="Lyrics",
                text=lyrics
            )
        )

        tags.save(mp3_path)

        print("Lyrics embedded!")

        # -------------------------------------------------
        # PREPARE TEXT FOR ALIGNMENT
        # -------------------------------------------------

        print("Preparing alignment input...")

        cleaned_lyrics = " ".join(lyrics.split())

        temp_txt = base_name + ".align.txt"

        with open(temp_txt, "w", encoding="utf-8") as f:
            f.write(cleaned_lyrics)

        # -------------------------------------------------
        # RUN CTC FORCED ALIGNER
        # -------------------------------------------------

        print("Running forced alignment...")

        # Install once:
        # pip install ctc-forced-aligner

        subprocess.run([
            "ctc-forced-aligner",
            mp3_path,
            temp_txt,
            "--language", "tam",
            "--output_path", aligned_json_path
        ], check=True)

        print("Alignment complete!")

        # -------------------------------------------------
        # PREVIEW
        # -------------------------------------------------

        if os.path.exists(aligned_json_path):

            with open(aligned_json_path, "r", encoding="utf-8") as f:
                data = json.load(f)

            print("\nSample alignment:")

            for item in data[:5]:
                print(item)

        print("\nDONE!")

    except Exception as e:

        print(f"\nFAILED: {song['name']}")
        print(e)
"""

import os
import torch

from transformers import pipeline

audio = os.environ.get("TEST_AUDIO_PATH", "./Song_Base/sample.flac")

device = "cpu"

print("Loading pipeline")

transcribe = pipeline(
    task="automatic-speech-recognition",
    model="vasista22/whisper-tamil-medium",
    chunk_length_s=30,
    device=device
)

print("Pipeline loaded")

print("Running inference")

result = transcribe(audio)

print(result["text"])