#!/bin/bash
# Turns a screen recording into docs/demo.gif (README) and docs/demo.mp4 (sharing).
# Usage: demo/make-clip.sh recording.mov [start-seconds] [length-seconds]
set -euo pipefail
in=${1:?usage: demo/make-clip.sh recording.mov [start] [length]}
start=${2:-0}
length=${3:-30}
out="$(cd "$(dirname "$0")/.." && pwd)/docs"
command -v ffmpeg >/dev/null || { echo "needs ffmpeg (brew install ffmpeg)"; exit 1; }

trim=(-ss "$start" -t "$length" -i "$in")
ffmpeg -loglevel error -y "${trim[@]}" -vf "scale=1280:-2:flags=lanczos,fps=30" \
  -c:v libx264 -pix_fmt yuv420p -crf 23 -movflags +faststart -an "$out/demo.mp4"
ffmpeg -loglevel error -y "${trim[@]}" -filter_complex \
  "fps=12,scale=800:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4" \
  "$out/demo.gif"
ls -lh "$out/demo.gif" "$out/demo.mp4"
