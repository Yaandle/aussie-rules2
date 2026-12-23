"""Cuts the Career b-roll frame folders into clips.

scripts/dev/career_broll.gd records PNG frames (Godot's movie writer, 30 fps)
and writes segments.json beside them: each clip's start and end second. This
turns every segment into a 1920x1080 H.264 MP4 (the frames are 1600x900, the
project's window size, so this is a clean 16:9 upscale), silent.

    python tools/encode_career_broll.py <frames_root> <out_dir> [ffmpeg] [folder ...]

<frames_root> holds one folder per recording (menu/, summary/, ...), each with
its f########.png frames and segments.json. ffmpeg: the argument, else PATH
(pass "ffmpeg" to take PATH when you also name folders). Folders named after it
are the only ones encoded.
"""
import json
import os
import shutil
import subprocess
import sys

FPS = 30


def main() -> int:
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    root, out_dir = sys.argv[1], sys.argv[2]
    ffmpeg = sys.argv[3] if len(sys.argv) > 3 else "ffmpeg"
    ffmpeg = shutil.which(ffmpeg) or ffmpeg
    only = set(sys.argv[4:])
    if shutil.which(ffmpeg) is None:
        print("no ffmpeg: pass its path as the third argument")
        return 2
    os.makedirs(out_dir, exist_ok=True)
    for folder in sorted(os.listdir(root)):
        if only and folder not in only:
            continue
        seg_path = os.path.join(root, folder, "segments.json")
        if not os.path.isfile(seg_path):
            continue
        with open(seg_path, encoding="utf-8") as f:
            segments = json.load(f)
        for seg in sorted(segments, key=lambda s: s["name"]):
            first = int(round(seg["start"] * FPS))
            count = int(round((seg["end"] - seg["start"]) * FPS))
            out = os.path.join(out_dir, seg["name"] + ".mp4")
            subprocess.run([
                ffmpeg, "-y", "-loglevel", "error",
                "-framerate", str(FPS), "-start_number", str(first),
                "-i", os.path.join(root, folder, "f%08d.png"),
                "-frames:v", str(count),
                "-vf", "scale=1920:1080:flags=lanczos,format=yuv420p",
                "-c:v", "libx264", "-preset", "slow", "-crf", "14",
                "-movflags", "+faststart", "-an", out,
            ], check=True)
            print("%s  %.1fs" % (out, count / FPS))
    return 0


if __name__ == "__main__":
    sys.exit(main())
