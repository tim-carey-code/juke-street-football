extends "res://tests/bot.gd"
## Lets the bot play the real game for the CrazyGames preview video (tools/make_videos.sh).
##   -s tests/record.gd -- <view_w> <view_h> <seed>          record SECONDS of play
##   -s tests/record.gd -- <view_w> <view_h> search          find a lively seed (headless)

const SECONDS := 17.4
const START_AT := 430.0      # begin mid-field so a touchdown fits in the clip
const FPS := 60

var game: Node2D
var view_size := Vector2i(640, 360)
var seed_no := 1
var search := false
var frame := 0
var think := 0.0
var holding := -1.0
var brain := RandomNumberGenerator.new()
var held := {}
var seen := {}
var best_score := -1.0


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	view_size = Vector2i(int(args[0]), int(args[1]))
	search = args[2] == "search"
	seed_no = 1 if search else int(args[2])


func _begin() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	# fixed low-res canvas, independent of the window the recorder gets
	root.size_changed.disconnect(game._fit)
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	root.content_scale_size = view_size
	game._start()
	game.sim.reset(seed_no)
	game.sim.pos.y = START_AT
	game.sim.best_yards = int((Sim.START_Y - START_AT) / 10.0)
	brain.seed = seed_no * 977
	seed(seed_no)
	frame = 0
	think = 0.0
	holding = -1.0
	seen = {}


func _key(code: Key, down: bool) -> void:
	if held.get(code, false) == down:
		return
	held[code] = down
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = down
	Input.parse_input_event(e)


func _process(delta: float) -> bool:
	if game == null:
		_begin()
		return false
	var sim: Sim = game.sim
	game.paused = false
	think -= delta
	if sim.phase == "play" and think <= 0.0:
		think = 0.1
		var want := _steer(sim).x
		_key(KEY_A, want < -0.3)
		_key(KEY_D, want > 0.3)
		holding = _react(sim, "sharp", brain, holding)
	if holding >= 0.0:
		holding += delta
	game.space_t = holding
	if sim.action != "":
		seen[sim.action] = seen.get(sim.action, 0) + 1
	if sim.phase == "td" and not seen.has("td_at"):
		seen["td_at"] = frame
	if sim.phase in ["down", "over"] and not seen.has("down_at"):
		seen["down_at"] = frame
	frame += 1
	if frame < int(SECONDS * FPS):
		return false
	if not search:
		return true
	# score the clip: an early touchdown, all three moves, and alive (or a late big hit) at the end
	var value := 0.0
	value += 30.0 if seen.get("td_at", 9999) < 600 else 0.0
	value += minf(sim.stats.juke, 7) * 3 + minf(sim.stats["break"], 6) * 4 + minf(sim.stats.hurdle, 3) * 3
	value += 5.0 if seen.has("stiff") else -10.0
	var down_at: int = seen.get("down_at", 9999)
	value += 15.0 if down_at >= 960 and down_at < 1010 else (0.0 if down_at == 9999 else -60.0 + down_at * 0.04)
	if value > best_score:
		best_score = value
		print("seed %d value %.0f td_at=%s down_at=%s %s" % [seed_no, value, seen.get("td_at"), seen.get("down_at"), sim.stats])
	for k in held.keys():
		_key(k, false)
	game.queue_free()
	game = null
	seed_no += 1
	return seed_no > 250
