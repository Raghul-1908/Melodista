import os

def get_all_songs():
    # Set SONG_LIBRARY_PATH in your .env file to point at your local music folder
    path = os.environ.get("SONG_LIBRARY_PATH", "./Song_Base")

    all_songs = []

    for i, (root, dirs, files) in enumerate(os.walk(path)):
        for file in files:
            if file.endswith((".flac", ".wav", ".mp3")):
                full_path = os.path.join(root, file)

                all_songs.append({
                    "id": len(all_songs),
                    "name": file,
                    "path": full_path
                })

    return all_songs
