#!/usr/bin/env bash
# Exports the single-threaded web build, zips it and reports the size.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f .templates/web_release.zip ] || tools/build_engine.sh
rm -rf build/web && mkdir -p build/web && touch build/.gdignore
godot --headless --import >/dev/null 2>&1
log=$(godot --headless --export-release Web build/web/index.html 2>&1) || { echo "$log"; exit 1; }
if grep -E "SCRIPT ERROR|^ERROR" <<<"$log"; then exit 1; fi
cp "${JUKE_BUILD:-$HOME/.cache/juke-build}/godot/LICENSE.txt" build/web/GODOT_LICENSE.txt
# notices for the third-party libraries compiled into the engine
cp "${JUKE_BUILD:-$HOME/.cache/juke-build}/godot/COPYRIGHT.txt" build/web/THIRD_PARTY_NOTICES.txt
python3 tools/size_report.py
