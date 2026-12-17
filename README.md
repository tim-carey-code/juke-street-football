# Juke Street: Football

60-second arcade street football. Godot 4.8, GDScript, 2D, HTML5.

**Controls.** Arrows/WASD or drag: steer (up sprints, down slows). Tap Space or
the screen: juke, or hurdle when a defender dives. Hold, then let go near a
defender: stiff-arm (hold longer to flatten a big one). A quick flick jukes that way.
Last the full 60 seconds for a survival bonus. Your best score is saved in the browser.

## Commands

    tools/export_web.sh                   # build/web + build/juke-street-web.zip, prints size
    python3 tools/serve.py                # play on this PC and on a phone
    python tools/gen_sprites.py           # needs Pillow
    python tools/gen_audio.py             # needs numpy
    godot --headless -s tests/mechanics.gd   # rules and timing windows
    godot --headless -s tests/bot.gd         # balance across play styles
    node tests/browser_play.mjs              # real input in Chromium (start serve.py first)
    node tests/browser_audio.mjs             # web audio check (same)

The first export compiles a slim 2D-only Godot web template
(`tools/build_engine.sh`, toolchain kept in `~/.cache/juke-build`). The engine
has no 3D, physics, advanced UI or most modules, so a new feature that needs one
must be switched on there and the template rebuilt.

Feel and difficulty are constants at the top of `scripts/sim.gd`.
