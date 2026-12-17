#!/usr/bin/env bash
# Builds a stripped, 2D-only, single-threaded Godot 4.8 web release template.
# Toolchain lives in $JUKE_BUILD (default ~/.cache/juke-build), outside the repo.
# Output: <repo>/.templates/web_release.zip
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
B=${JUKE_BUILD:-$HOME/.cache/juke-build}
mkdir -p "$B" "$ROOT/.templates"
cd "$B"
[ -d godot ] || git clone --depth 1 --branch 4.8-stable https://github.com/godotengine/godot.git
[ -d emsdk ] || git clone --depth 1 https://github.com/emscripten-core/emsdk.git
[ -d venv ] || python3 -m venv venv
[ -x venv/bin/scons ] || venv/bin/pip install scons pillow
./emsdk/emsdk install 6.0.12
./emsdk/emsdk activate 6.0.12
source ./emsdk/emsdk_env.sh
cd godot
"$B/venv/bin/scons" platform=web target=template_release threads=no \
  optimize=size_extra lto=full debug_symbols=no deprecated=no \
  disable_3d=yes disable_physics_2d=yes disable_navigation_2d=yes disable_xr=yes \
  disable_advanced_gui=yes minizip=no brotli=no vulkan=no \
  modules_enabled_by_default=no module_gdscript_enabled=yes \
  module_text_server_fb_enabled=yes module_webp_enabled=yes \
  -j"${JOBS:-12}"
cp bin/godot.web.template_release.wasm32.nothreads.zip "$ROOT/.templates/web_release.zip"
