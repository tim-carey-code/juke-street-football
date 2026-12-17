extends Node2D
## Input, drawing, sound and feel. Rules live in sim.gd.

const Sim := preload("res://scripts/sim.gd")
const BEST_PATH := "user://best.save"   # the browser keeps this between visits
const TAP_TIME := 0.2         # shorter press = tap, longer = hold
const TAP_SLOP := 9.0         # px a tap may wander
const STICK_R := 16.0         # drag distance for full speed
const TEAMS := ["teal", "purple", "blue"]
const SOUNDS := ["juke", "hurdle", "stiff", "crunch", "bump", "combo", "tick", "whistle", "cheer", "touchdown"]

var sim := Sim.new()
var tex := {}
var snd := {}
var meta := {}
var pal := {}
var music: AudioStreamPlayer
var view := Vector2(180, 320)
var cam_y := 0.0
var origin_x := 0.0
var clock := 0.0
var hitstop := 0.0
var shake := 0.0
var flash := 0.0
var duck := 0.0
var slowmo := 0.0
var over_t := 0.0
var best := 0
var new_best := false
var paused := false
var banner := ""
var banner_t := 0.0
var particles: Array = []      # {p, v, life, col, size}
var confetti: Array = []       # {p, v, col}, screen space, over the results panel
var bursts: Array = []         # {p, t}
var popups: Array = []         # {p, t, text, col}
var hit_flash := {}            # defender id (0 = carrier) -> seconds

# pointers: index -> {start, pos, anchor, t, moved}
var touches := {}
var steer_id := -100
var space_t := -1.0
var last_input := ""           # "", touch or keys: wording follows what the player uses
var _web_debug := false


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var colours: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/palette.json"))
	for k in colours:
		pal[k] = Color(colours[k])
	meta = JSON.parse_string(FileAccess.get_file_as_string("res://assets/sprites/sprites.json"))
	var names := ["carrier", "fx_impact", "shadow", "asphalt", "endzone_far", "endzone_near", "neighbours", "houses", "props", "font"]
	for team in TEAMS:
		for body in ["small", "medium", "big"]:
			names.append("def_%s_%s" % [body, team])
	for n in names:
		tex[n] = load("res://assets/sprites/%s.png" % n)
	for n in SOUNDS:
		var p := AudioStreamPlayer.new()
		p.stream = load("res://assets/audio/%s.wav" % n)
		p.max_polyphony = 3
		add_child(p)
		snd[n] = p
	music = AudioStreamPlayer.new()
	music.stream = load("res://assets/audio/music.wav")
	music.volume_db = -9.0
	add_child(music)
	sim.pos = Vector2(Sim.FIELD_W * 0.5, Sim.START_Y)
	_web_debug = OS.has_feature("web") and str(JavaScriptBridge.eval("location.search", true)).contains("debug")
	best = _load_best()
	get_window().size_changed.connect(_fit)
	_fit()


## Personal best. A missing or unreadable save just means zero.
func _load_best() -> int:
	var f := FileAccess.open(BEST_PATH, FileAccess.READ)
	return maxi(f.get_as_text().to_int(), 0) if f else 0


func _record_score() -> void:
	new_best = sim.score > best and best > 0     # the first run has nothing to beat
	if sim.score <= best:
		return
	best = sim.score
	var f := FileAccess.open(BEST_PATH, FileAccess.WRITE)
	if f:
		f.store_string(str(best))


## Low-res canvas: whole-number upscaling where it fits well, filling the window.
func _fit() -> void:
	var win := Vector2(get_window().size)
	var s := minf(win.x / 180.0, win.y / 290.0)
	if floorf(s) >= 1.0 and floorf(s) / s >= 0.85:
		s = floorf(s)
	var want := Vector2i((win / s).round())
	if get_window().content_scale_size != want:
		get_window().content_scale_size = want


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		touches.clear()
		steer_id = -100
		space_t = -1.0
		if sim.phase == "play":
			paused = true


# ------------------------------------------------------------------ input

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch or event is InputEventMouseButton:
		last_input = "touch"
	elif event is InputEventKey:
		last_input = "keys"
	if event is InputEventScreenTouch:
		_pointer(event.index, event.position, event.pressed, event.canceled)
	elif event is InputEventScreenDrag:
		_drag(event.index, event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_pointer(-1, event.position, event.pressed, false)
	elif event is InputEventMouseMotion and touches.has(-1):
		_drag(-1, event.position)
	elif event is InputEventKey and not event.echo:
		var k: int = event.physical_keycode
		if k == KEY_SPACE or k == KEY_ENTER:
			if event.pressed:
				if _wake():
					return
				space_t = 0.0
			elif space_t >= 0.0:
				if space_t < TAP_TIME:
					sim.tap()
				else:
					sim.release_hold(space_t)
				space_t = -1.0


## Handles "tap to start / resume / restart". True if the press was used up.
func _wake() -> bool:
	if paused:
		paused = false
		return true
	if sim.phase == "ready" or (sim.phase == "over" and over_t > 0.6):
		_start()
		return true
	return sim.phase == "over"


func _start() -> void:
	sim.reset()
	touches.clear()
	steer_id = -100
	space_t = -1.0
	particles.clear()
	confetti.clear()
	bursts.clear()
	popups.clear()
	hit_flash.clear()
	banner = "GO!"
	banner_t = 0.8
	hitstop = 0.0
	slowmo = 0.0
	flash = 0.0
	over_t = 0.0
	snd.whistle.play()
	if not music.playing:
		music.play()


func _pointer(id: int, at: Vector2, pressed: bool, canceled: bool) -> void:
	if pressed:
		if _wake():
			return
		touches[id] = {"start": at, "pos": at, "anchor": at, "t": 0.0, "moved": 0.0}
		if not touches.has(steer_id):
			steer_id = id
		return
	if not touches.has(id):
		return
	var tc: Dictionary = touches[id]
	touches.erase(id)
	if id == steer_id:
		steer_id = touches.keys()[0] if touches.size() > 0 else -100
	if canceled:
		return
	if tc.t < TAP_TIME:
		if tc.moved < TAP_SLOP:
			sim.tap()
		else:                       # quick flick: juke that way
			sim.tap(signf(at.x - tc.start.x))
	else:
		sim.release_hold(tc.t)


func _drag(id: int, at: Vector2) -> void:
	if not touches.has(id):
		return
	var tc: Dictionary = touches[id]
	tc.pos = at
	tc.moved = maxf(tc.moved, at.distance_to(tc.start))
	# The anchor trails the thumb, so cutting back only takes a small reversal.
	var off: Vector2 = at - tc.anchor
	if off.length() > STICK_R:
		tc.anchor = at - off.limit_length(STICK_R)


func _read_move() -> Vector2:
	var m := Vector2(
		float(Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT))
		- float(Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT)),
		float(Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN))
		- float(Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP)))
	if touches.has(steer_id):
		var tc: Dictionary = touches[steer_id]
		var off: Vector2 = tc.pos - tc.anchor
		if absf(off.x) > 2.0:
			m.x = clampf(off.x / (STICK_R * 0.8), -1.0, 1.0)
		if absf(off.y) > 6.0:
			m.y = clampf(off.y / STICK_R, -1.0, 1.0)
	return m


# ------------------------------------------------------------------ update

func _process(delta: float) -> void:
	var dt := minf(delta, 1.0 / 20.0)
	view = get_viewport_rect().size
	if not paused:
		clock += dt
		if space_t >= 0.0:
			space_t += dt
		for tc in touches.values():
			tc.t += dt
		sim.move = _read_move()
		sim.view_ahead = view.y * 0.7
		if hitstop > 0.0:
			hitstop -= dt
		else:
			slowmo -= dt
			var steps := 2
			var sdt := dt * (0.35 if slowmo > 0.0 else 1.0) / steps
			for i in steps:
				sim.step(sdt)
			_update_fx(dt)
		_handle_events()
		if sim.phase == "over":
			over_t += dt
		for c in confetti:          # keeps falling for as long as the panel is up
			c.p.y += c.v * dt
			c.p.x += sin(clock * 3.0 + c.v) * 12.0 * dt
			if c.p.y > view.y:
				c.p.y = -4.0
		shake = move_toward(shake, 0.0, dt * 14.0)
		flash = move_toward(flash, 0.0, dt * 3.5)
		duck = move_toward(duck, 0.0, dt * 0.8)
		banner_t -= dt
	music.volume_db = -9.0 - 14.0 * clampf(duck, 0.0, 1.0) - (8.0 if sim.phase == "over" else 0.0)
	music.stream_paused = paused
	var target := sim.pos.y - view.y * 0.70
	cam_y = clampf(target, Sim.FAR_GOAL - 64.0 - 34.0, Sim.NEAR_GOAL + 64.0 - view.y * 0.6)
	origin_x = floorf((view.x - Sim.FIELD_W) * 0.5)
	if _web_debug:
		_publish_debug()
	queue_redraw()


func _publish_debug() -> void:
	var list := []
	for d in sim.defenders:
		list.append([d.kind, d.state, roundf(d.pos.x - sim.pos.x), roundf(d.pos.y - sim.pos.y)])
	var state := {"phase": sim.phase, "time": sim.time_left, "score": sim.score, "best": best, "x": sim.pos.x, "y": sim.pos.y,
		"level": sim.level, "action": sim.action, "paused": paused, "stats": sim.stats, "defenders": list,
		"fps": Engine.get_frames_per_second(), "view": [view.x, view.y]}
	JavaScriptBridge.eval("window.jukeState=%s" % JSON.stringify(state), true)


func _sfx(name: String, pitch := 1.0, db := 0.0) -> void:
	var p: AudioStreamPlayer = snd[name]
	p.pitch_scale = pitch
	p.volume_db = db
	p.play()


func _burst(at: Vector2) -> void:
	bursts.append({"p": at, "t": 0.0})


func _dust(at: Vector2, n: int, col: String, speed: float, life := 0.4) -> void:
	for i in n:
		var v := Vector2.from_angle(randf() * TAU) * randf_range(speed * 0.3, speed)
		particles.append({"p": at, "v": v, "life": life * randf_range(0.6, 1.2), "col": col, "size": 1 + randi() % 2})


func _popup(at: Vector2, text: String, col: String) -> void:
	popups.append({"p": at + Vector2(0, -20), "t": 0.0, "text": text, "col": col})


func _handle_events() -> void:
	for e in sim.events:
		match e.type:
			"juke":
				_sfx("juke", randf_range(0.95, 1.1))
				_dust(sim.pos + Vector2(-e.dir * 4, 2), 8, "paint", 45.0, 0.25)
			"hurdle":
				_sfx("hurdle")
				_dust(sim.pos, 5, "paint", 30.0, 0.25)
			"stiff":
				_sfx("juke", 0.7, -4.0)
			"shove":
				_sfx("bump", 1.1)
				hit_flash[_id_at(e.pos)] = 0.08
				hitstop = 0.04
				shake = maxf(shake, 2.0)
			"break":
				_sfx("stiff", 0.8 if e.big else 1.0)
				_sfx("bump", 0.9, -3.0)
				hit_flash[_id_at(e.pos)] = 0.12
				_burst((e.pos + sim.pos) * 0.5 + Vector2(0, -8))
				hitstop = 0.11 if e.big else 0.075
				shake = maxf(shake, 4.0 if e.big else 2.5)
			"stumble":
				_sfx("bump", 0.85)
				hit_flash[0] = 0.12
				_burst(e.pos + Vector2(0, -8))
				hitstop = 0.09
				shake = maxf(shake, 3.0)
				_popup(e.pos, "STUMBLE!", "orange")
			"tackle":
				_sfx("crunch", 1.0, 2.0)
				hit_flash[0] = 0.2
				_burst(e.pos + Vector2(0, -8))
				_dust(e.pos, 26, "paint", 90.0, 0.7)
				hitstop = 0.17          # the freeze is what makes it land
				slowmo = 0.55
				shake = 8.0 if e.by == "big" else 6.0
				flash = 0.6
				duck = 1.2
				if navigator_can_vibrate():
					Input.vibrate_handheld(90)
			"thud":
				_dust(e.pos, 6, "paint", 28.0, 0.3)
			"reward":
				_popup(e.pos, "%s +%d" % [e.label, e.points], "flash")
				_sfx("combo", 1.0 + 0.08 * mini(e.combo, 8), -4.0)
			"tick":
				_sfx("tick")
			"whistle":
				_sfx("whistle")
			"td":
				_sfx("touchdown", 1.0, 2.0)
				banner = "TOUCHDOWN!"
				banner_t = 1.8
				shake = 3.0
				for i in 70:
					particles.append({"p": e.pos + Vector2(randf_range(-70, 70), randf_range(-60, 10)),
						"v": Vector2(randf_range(-20, 20), randf_range(-10, 40)), "life": randf_range(1.0, 1.8),
						"col": ["orange", "teal", "flash", "paint"][i % 4], "size": 2})
			"reset":
				banner = "LEVEL %d" % sim.level
				banner_t = 1.0
				particles.clear()
				popups.clear()
				bursts.clear()
			"over":
				over_t = 0.0
				touches.clear()
				_record_score()
				space_t = -1.0
				if _survived():
					_sfx("touchdown", 1.0, 2.0)
					for i in 90:
						confetti.append({"p": Vector2(randf() * view.x, randf_range(-view.y, 0.0)),
							"v": randf_range(35.0, 75.0), "col": ["orange", "teal", "flash", "paint"][i % 4]})
	sim.events.clear()


func _survived() -> bool:
	return sim.phase == "over" and sim.end_reason == "TIME!"


func navigator_can_vibrate() -> bool:
	return OS.has_feature("web_android") or OS.has_feature("android")


func _id_at(at: Vector2) -> int:
	for d in sim.defenders:
		if d.pos.is_equal_approx(at):
			return d.id
	return -1


func _update_fx(dt: float) -> void:
	for p in particles:
		p.p += p.v * dt
		p.v *= 1.0 - 2.5 * dt
		p.life -= dt
	particles = particles.filter(func(p): return p.life > 0.0)
	for b in bursts:
		b.t += dt
	bursts = bursts.filter(func(b): return b.t < 0.22)
	for p in popups:
		p.t += dt
		p.p.y -= 14.0 * dt
	popups = popups.filter(func(p): return p.t < 0.9)
	for k in hit_flash.keys():
		hit_flash[k] -= dt
		if hit_flash[k] <= 0.0:
			hit_flash.erase(k)


# ------------------------------------------------------------------ drawing

func _text(s: String, at: Vector2, col := "paint", scale := 1, centre := true) -> void:
	var f: Dictionary = meta.font
	var row: int = f.colours.find(col)
	var w := s.length() * int(f.w) * scale - scale
	var x := roundf(at.x - (w * 0.5 if centre else 0.0))
	for pass_i in 2:
		var r: int = row if pass_i == 1 else f.colours.find("outline")
		var off := Vector2.ZERO if pass_i == 1 else Vector2(scale, scale)
		for i in s.length():
			var c: int = f.chars.find(s[i])
			if c < 0:
				continue
			draw_texture_rect_region(tex.font,
				Rect2(Vector2(x + i * int(f.w) * scale, roundf(at.y)) + off, Vector2(f.w, f.h) * scale),
				Rect2(c * int(f.w), r * int(f.h), f.w, f.h))


func _sprite(name: String, anim: String, frame: int, up: bool, feet: Vector2) -> void:
	var a: Dictionary = meta.anims[anim]
	var row: int = int(a.row) + (int(meta.rows_per_facing) if up else 0)
	draw_texture_rect_region(tex[name], Rect2(feet.round() + Vector2(-12, -22), Vector2(24, 24)),
		Rect2(frame * 24, row * 24, 24, 24))


func _screen(p: Vector2) -> Vector2:
	return Vector2(origin_x + p.x, p.y - cam_y)


func _draw() -> void:
	var sh := Vector2.ZERO
	if shake > 0.0 and not paused:
		sh = Vector2(randf_range(-shake, shake), randf_range(-shake, shake)).round()
	draw_set_transform(sh, 0.0, Vector2.ONE)
	_draw_field()
	_draw_actors()
	_draw_fx()
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if flash > 0.0:
		draw_rect(Rect2(Vector2.ZERO, view), Color(pal.flash, flash * 0.6))
	_draw_hud()


func _draw_field() -> void:
	var cy := roundf(cam_y)
	var fx := origin_x
	draw_rect(Rect2(-12, -12, view.x + 24, view.y + 24), pal.purple_dark)
	# field
	var y0 := int(floorf(cy / 128.0)) - 1
	for j in range(y0, y0 + int(view.y / 128.0) + 3):
		for i in 2:
			var w := minf(128.0, Sim.FIELD_W - i * 128.0)
			draw_texture_rect_region(tex.asphalt, Rect2(fx + i * 128, j * 128 - cy, w, 128), Rect2(0, 0, w, 128))
	# yard lines and hash marks, kept faint so players pop
	var faint := Color(pal.paint, 0.28)
	for yd in range(0, 91, 10):
		var ly := roundf(yd * 10.0 - cy)
		if ly < -10 or ly > view.y + 10:
			continue
		draw_rect(Rect2(fx, ly, Sim.FIELD_W, 1), faint)
		if yd > 0 and yd < 90 and yd % 20 == 0:      # yards left to the far end zone
			_text(str(yd), Vector2(fx + 14, ly - 9))
		for h in range(1, 10, 2):
			draw_rect(Rect2(fx + 48, ly + h * 10, 4, 1), faint)
			draw_rect(Rect2(fx + Sim.FIELD_W - 52, ly + h * 10, 4, 1), faint)
	for zone in [["endzone_far", -64.0], ["endzone_near", Sim.NEAR_GOAL]]:
		draw_texture_rect_region(tex[zone[0]], Rect2(fx, zone[1] - cy, Sim.FIELD_W, 64),
			Rect2((168 - Sim.FIELD_W) * 0.5, 0, Sim.FIELD_W, 64))
	_draw_yards(cy)
	# sidelines, fences and the neighbourhood
	for side: int in [-1, 1]:
		var edge := fx - 2.0 if side < 0 else fx + Sim.FIELD_W
		draw_rect(Rect2(edge, -12, 2, view.y + 24), pal.paint)
		var walk := edge - 20.0 if side < 0 else edge + 2.0
		draw_rect(Rect2(walk, -12, 20, view.y + 24), pal.blue_dark)
		var first := int(floorf(cy / 22.0)) - 1
		for k in range(first, first + int(view.y / 22.0) + 3):
			var gy := k * 22.0 - cy
			var h: int = absi(hash(Vector2i(k, side)))
			draw_rect(Rect2(walk, gy, 20, 1), pal.blue)
			var post := edge + side * 20.0 + (2.0 if side > 0 else -2.0)
			draw_rect(Rect2(post - 1, gy, 2, 22), pal.blue)
			draw_rect(Rect2(post - 2, gy, 4, 3), pal.paint)
			if h % 3 != 0:
				var who := h % 8
				var cheer := 1 if int(clock * (7.0 if sim.phase == "td" or _survived() else 2.5) + h) % 2 == 0 else 0
				var nx := edge - 16.0 - (h / 7) % 3 if side < 0 else edge + 2.0 + (h / 7) % 3
				draw_texture_rect_region(tex.neighbours, Rect2(nx, gy, 16, 20), Rect2(who * 16, cheer * 20, 16, 20))
			else:
				var nx := edge - 17.0 if side < 0 else edge + 3.0
				draw_texture_rect_region(tex.props, Rect2(nx, gy + 3, 16, 16), Rect2((h / 11) % 5 * 16, 0, 16, 16))
func _draw_yards(cy: float) -> void:
	## Wider screens see the block behind the sidelines: houses and a few stragglers.
	var reach := (view.x - Sim.FIELD_W) * 0.5 - 24.0
	if reach <= 30.0:            # a thinner strip only shows odd slivers of roof
		return
	var first := int(floorf(cy / 64.0)) - 1
	for k in range(first, first + int(view.y / 64.0) + 3):
		var gy := k * 64.0 - cy
		for side: int in [-1, 1]:
			var col := 0
			while col * 52.0 < reach:
				var h: int = absi(hash(Vector3i(k, side, col)))
				var out := 26.0 + col * 52.0
				var x := origin_x - out - 48.0 if side < 0 else origin_x + Sim.FIELD_W + out
				draw_texture_rect_region(tex.houses, Rect2(x, gy, 48, 56), Rect2(h % 4 * 48, 0, 48, 56))
				if h % 3 == 0:
					draw_texture_rect_region(tex.neighbours, Rect2(x + h % 30, gy + 44, 16, 20),
						Rect2(h % 8 * 16, (int(clock * 2.0 + h) % 2) * 20, 16, 20))
				elif h % 3 == 1:
					draw_texture_rect_region(tex.props, Rect2(x + h % 32, gy + 48, 16, 16), Rect2(h % 5 * 16, 0, 16, 16))
				col += 1


func _draw_actors() -> void:
	var list: Array = [{"y": sim.pos.y, "d": null}]
	for d in sim.defenders:
		list.append({"y": d.pos.y, "d": d})
	list.sort_custom(func(a, b): return a.y < b.y)
	for item in list:
		if item.d == null:
			_draw_carrier()
		else:
			_draw_defender(item.d)


func _shadow(feet: Vector2, wide: float) -> void:
	draw_texture_rect(tex.shadow, Rect2(feet.round() + Vector2(-wide * 0.5, -3), Vector2(wide, 7)), false)


func _draw_defender(d) -> void:
	var feet := _screen(d.pos) + Vector2(0, 6)
	if feet.y < -30 or feet.y > view.y + 30:
		if feet.y < 0 and feet.y > -90 and sim.phase == "play":   # incoming marker
			_text("!", Vector2(origin_x + clampf(d.pos.x, 4, Sim.FIELD_W - 4), 34), "orange")
		return
	var name := "def_%s_%s" % [d.kind, TEAMS[(sim.level - 1) % TEAMS.size()]]
	var up: bool = d.vel.y < -12.0
	_shadow(feet, {"small": 12.0, "medium": 14.0, "big": 20.0}[d.kind])
	var anim := "run"
	var frame := int(d.age * 12.0) % 4
	match d.state:
		"windup":
			anim = "hurdle"
			frame = 2
		"dive":
			anim = "tackled"
			frame = 0
			feet.y -= 3
		"down":
			anim = "tackled"
			frame = 2
		"stagger":
			anim = "tackled"
			frame = 0
		"run":
			if d.vel.length() < 8.0:
				anim = "idle"
				frame = int(clock * 3.0) % 2
	if hit_flash.has(d.id):
		anim = "flash"
		frame = 0
	_sprite(name, anim, frame, up, feet)
	if d.state == "windup":
		_text("!", feet + Vector2(0, -34), "flash")


func _draw_carrier() -> void:
	var feet := _screen(sim.pos) + Vector2(0, 6)
	var h := sim.airborne_height()
	_shadow(feet, 14.0 - h * 0.4)
	var anim := "run"
	var frame := int(clock * 12.0) % 4
	var up := true
	if sim.phase == "ready":
		anim = "idle"
		frame = int(clock * 3.0) % 2
	elif sim.phase == "down" or (sim.phase == "over" and sim.end_reason == "TACKLED!"):
		anim = "tackled"
		frame = 2 if sim.phase == "over" else clampi(int((1.0 - sim.phase_t) * 8.0), 0, 2)
	elif sim.phase == "over":        # made it: bouncing, facing the crowd
		anim = "hurdle"
		frame = int(clock * 6.0) % 3
		up = false
	elif sim.phase == "td":
		anim = "hurdle"
		frame = int(clock * 6.0) % 3
		up = false
	elif sim.action == "juke":
		anim = "juke"
		frame = clampi(int((1.0 - sim.action_t / Sim.JUKE_TIME) * 4.0), 0, 3)
		for i in 2:        # after-images
			var a: Dictionary = meta.anims.juke
			var back := feet + Vector2(-sim.juke_dir * (7 + i * 7), 0)
			draw_texture_rect_region(tex.carrier, Rect2(back.round() + Vector2(-12, -22), Vector2(24, 24)),
				Rect2(frame * 24, (int(a.row) + int(meta.rows_per_facing)) * 24, 24, 24), Color(1, 1, 1, 0.4 - i * 0.18))
	elif sim.action == "hurdle":
		anim = "hurdle"
		frame = clampi(int((1.0 - sim.action_t / Sim.HURDLE_TIME) * 3.0), 0, 2)
	elif sim.action == "stiff":
		anim = "stiff"
		frame = 1
	if hit_flash.has(0):
		anim = "flash"
		frame = 0
	var blink: bool = sim.stumble_t > 0.0 and sim.phase == "play" and int(clock * 14.0) % 2 == 0
	if not blink:
		_sprite("carrier", anim, frame, up, feet + Vector2(0, -h))
	# hold-to-stiff-arm charge
	var held := space_t
	if touches.has(steer_id):
		held = maxf(held, touches[steer_id].t)
	if held >= TAP_TIME and sim.phase == "play" and sim.stiff_cd <= 0.0 \
			and sim.nearest(Sim.STIFF_RANGE + 40.0) != null:
		var k := clampf(held / Sim.STIFF_FULL, 0.0, 1.0)
		var col: Color = pal.flash if k >= 1.0 else pal.paint
		if sim.nearest(Sim.STIFF_RANGE + 16.0) != null:
			draw_arc(feet + Vector2(0, -10), Sim.STIFF_RANGE, 0, TAU, 28, Color(col, 0.7), 1.0)
		draw_rect(Rect2(feet.x - 8, feet.y + 5, 16, 3), pal.outline)
		draw_rect(Rect2(feet.x - 7, feet.y + 6, roundf(14 * k), 1), col)
	if sim.low_threat() and sim.action != "hurdle" and sim.phase == "play":
		_text("JUMP!", feet + Vector2(0, -36), "flash")


func _draw_fx() -> void:
	for p in particles:
		draw_rect(Rect2(_screen(p.p).round(), Vector2(p.size, p.size)), pal[p.col])
	for b in bursts:
		var f := clampi(int(b.t / 0.055), 0, 3)
		draw_texture_rect_region(tex.fx_impact, Rect2(_screen(b.p).round() - Vector2(16, 16), Vector2(32, 32)),
			Rect2(f * 32, 0, 32, 32))
	for p in popups:
		var at := _screen(p.p)
		var half: float = p.text.length() * 3.0
		at.x = clampf(at.x, half + 2.0, view.x - half - 2.0)
		_text(p.text, at, p.col)
	if touches.has(steer_id) and touches[steer_id].t > TAP_TIME:
		var tc: Dictionary = touches[steer_id]
		draw_arc(tc.anchor, STICK_R, 0, TAU, 24, Color(pal.paint, 0.25), 1.0)
		draw_circle(tc.pos, 4.0, Color(pal.paint, 0.35))


func _draw_hud() -> void:
	var cx := floorf(view.x * 0.5)
	var wide := minf(view.x, 196.0)
	var left := floorf((view.x - wide) * 0.5)
	var right := left + wide
	if sim.phase != "ready":
		draw_rect(Rect2(left, 0, wide, 22), Color(pal.outline, 0.75))
		_text(str(sim.score), Vector2(left + 4, 4), "paint", 2, false)
		var secs := str(ceili(sim.time_left))
		_text(secs, Vector2(right - 4 - secs.length() * 12, 4), "orange" if sim.time_left < 10.0 else "paint", 2, false)
		if sim.combo > 0 and sim.phase != "over":
			_text("X%d" % sim.multiplier(), Vector2(right - 34, 25), "flash", 2)
			draw_rect(Rect2(right - 46, 41, roundf(24 * sim.combo_t / Sim.COMBO_TIME), 2), pal.flash)
	if banner_t > 0.0 and sim.phase != "over":
		_text(banner, Vector2(cx, view.y * 0.3), "flash", 2)
	if sim.phase == "ready":
		draw_rect(Rect2(left, view.y * 0.1, wide, 66), Color(pal.outline, 0.85))
		_text("JUKE STREET", Vector2(cx, view.y * 0.1 + 8), "orange", 2)
		_text("FOOTBALL", Vector2(cx, view.y * 0.1 + 28), "teal", 3)
		if best > 0:
			_text("BEST %d" % best, Vector2(cx, view.y * 0.1 + 54), "flash")
		var y := view.y * 0.78
		draw_rect(Rect2(cx - 78, y - 6, 156, 54), pal.outline)
		# Nothing pressed yet, so explain both ways to play.
		_text("DRAG OR ARROWS: MOVE", Vector2(cx, y), "paint")
		_text("TAP OR SPACE: JUKE", Vector2(cx, y + 11), "paint")
		_text("HOLD + LET GO: STIFF ARM", Vector2(cx, y + 22), "paint")
		if int(clock * 2.0) % 2 == 0:
			_text("TAP OR PRESS SPACE", Vector2(cx, y + 36), "flash")
	if sim.phase == "over":
		draw_rect(Rect2(Vector2.ZERO, view), Color(pal.outline, 0.55))
		var y := floorf(view.y * 0.24)
		var extra := 24.0 if _survived() else 0.0     # room for the taller headline
		draw_rect(Rect2(cx - 72, y, 144, 130 + extra), Color(pal.outline, 0.92))
		draw_rect(Rect2(cx - 72, y, 144, 2), pal.orange)
		if _survived():
			_text("YOU", Vector2(cx, y + 9), "flash", 2)
			_text("SURVIVED!", Vector2(cx, y + 27), "flash" if int(clock * 4.0) % 2 == 0 else "orange", 2)
			y += extra
		else:
			_text(sim.end_reason, Vector2(cx, y + 10), "orange", 2)
		_text("SCORE", Vector2(cx, y + 32), "paint")
		_text(str(sim.score), Vector2(cx, y + 43), "flash", 3)
		_text("TOUCHDOWNS %d" % sim.stats.td, Vector2(cx, y + 72), "teal")
		if _survived():
			_text("SURVIVAL BONUS +%d" % sim.survive_bonus, Vector2(cx, y + 21), "paint")
		_text("BROKEN %d  DODGED %d" % [sim.stats["break"], sim.stats.dodge], Vector2(cx, y + 84), "paint")
		if new_best:
			_text("NEW BEST!", Vector2(cx, y + 98), "flash" if int(clock * 4.0) % 2 == 0 else "orange")
		else:
			_text("BEST %d" % best, Vector2(cx, y + 98), "paint")
		if over_t > 0.6 and int(clock * 2.0) % 2 == 0:
			_text("SPACE TO RUN IT BACK" if last_input == "keys" else "TAP TO RUN IT BACK",
				Vector2(cx, y + 115), "flash")
	for c in confetti:
		draw_rect(Rect2(c.p.round(), Vector2(2, 2)), pal[c.col])
	if paused:
		draw_rect(Rect2(Vector2.ZERO, view), Color(pal.outline, 0.6))
		_text("PAUSED", Vector2(cx, view.y * 0.4), "paint", 2)
		_text("TAP TO RESUME", Vector2(cx, view.y * 0.4 + 20), "flash")
