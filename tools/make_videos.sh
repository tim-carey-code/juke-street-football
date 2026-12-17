#!/usr/bin/env bash
# CrazyGames preview videos: the static cover, then real gameplay, no sound.
#   tools/make_videos.sh <landscape_seed> <portrait_seed>
# Records off-screen with Xvfb. Find seeds with tests/record.gd (... search).
set -euo pipefail
cd "$(dirname "$0")/.."
PY=${PYTHON:-$HOME/.cache/juke-build/venv/bin/python}
W=build/video
"$PY" tools/gen_covers.py >/dev/null

make() {  # name view_w view_h scale seed cover
  local frames=$W/frames_$1
  rm -rf "$frames" && mkdir -p "$frames"
  # movie mode takes its size from the project settings, so override them for this run
  printf '[display]\nwindow/size/viewport_width=%d\nwindow/size/viewport_height=%d\nwindow/size/window_width_override=%d\nwindow/size/window_height_override=%d\n' "$2" "$3" "$2" "$3" > override.cfg
  env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1800x24" \
    godot --display-driver x11 --rendering-driver opengl3 --audio-driver Dummy \
    --resolution "$2x$3" --fixed-fps 60 --write-movie "$PWD/$frames/f.png" \
    -s tests/record.gd -- "$2" "$3" "$5" >"$W/$1.log" 2>&1
  rm -f override.cfg
  # nearest-neighbour upscale keeps every pixel square; 0.6 s of cover first
  ffmpeg -y -loglevel error -loop 1 -framerate 60 -t 0.6 -i "$6" \
    -framerate 60 -pattern_type glob -i "$frames/f*.png" \
    -filter_complex "[0:v]setsar=1[a];[1:v]scale=iw*$4:ih*$4:flags=neighbor,setsar=1[b];[a][b]concat=n=2:v=1,format=yuv420p" \
    -an -c:v libx264 -crf 18 -preset slow -movflags +faststart "crazygames/preview_$1.mp4"
  echo "preview_$1.mp4: $(ffprobe -v error -select_streams v -show_entries stream=width,height:format=duration,size -of csv=p=0 "crazygames/preview_$1.mp4" | tr '\n' ' ')"
}

mkdir -p crazygames $W
if [ -e override.cfg ]; then echo "override.cfg already exists; not touching it" >&2; exit 1; fi
trap 'rm -f override.cfg' EXIT
make landscape 640 360 3 "$1" crazygames/cover_landscape.png
make portrait 216 324 5 "$2" $W/cover_1080x1620.png
