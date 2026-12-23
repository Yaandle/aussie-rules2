"""Cuts the ground b-roll frame folders into clips.

scripts/dev/field_broll.gd records PNG frames (Godot's movie writer, 1920x1080, 30 fps)
and writes segments.json beside them: each clip's name, start and end second. This
turns every segment into an H.264 MP4 at the frames' own size (no scaling), silent,
visually lossless (CRF 12).

    python tools/encode_field_broll.py <frames_root> <out_dir> [ffmpeg] [folder ...]

<frames_root> holds one folder per ground (state/, regional/), each with its
f########.png frames and segments.json. ffmpeg: the argument, else PATH, else the
copy bundled with the imageio-ffmpeg pip package. Naming folders encodes only those.
"""
import json
import os
import shutil
import subprocess
import sys

FPS = 30


def find_ffmpeg(arg):
    if arg and (shutil.which(arg) or os.path.isfile(arg)):
        return shutil.which(arg) or arg
    found = shutil.which("ffmpeg")
    if found:
        return found
    try:
        import imageio_ffmpeg
        return imageio_ffmpeg.get_ffmpeg_exe()
    except ImportError:
        return None


def main() -> int:
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    root, out_dir = sys.argv[1], sys.argv[2]
    ffmpeg = find_ffmpeg(sys.argv[3] if len(sys.argv) > 3 else "")
    if ffmpeg is None:
        print("no ffmpeg: pass its path as the third argument")
        return 2
    only = set(sys.argv[4:])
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
                "-vf", "format=yuv420p",
                "-c:v", "libx264", "-preset", "slow", "-crf", "12",
                "-movflags", "+faststart", "-an", out,
            ], check=True)
            print("%s  %.1fs" % (out, count / FPS))
    return 0


if __name__ == "__main__":
    sys.exit(main())
