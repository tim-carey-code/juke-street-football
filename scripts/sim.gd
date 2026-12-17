extends RefCounted
## Pure game rules: no nodes, no drawing, no input devices. game.gd feeds it
## intents and reads `events`; tests/bot.gd plays it headless.
## World space: x 0..FIELD_W, y shrinks as the carrier runs upfield.

const FIELD_W := 148.0
const NEAR_GOAL := 900.0      # y of the line we start behind
const START_Y := 880.0
const FAR_GOAL := 0.0
const RUN_TIME := 60.0

# carrier feel
const RUN_SPEED := 66.0
const SPRINT_BONUS := 22.0
const BRAKE := 36.0
const SIDE_SPEED := 88.0
const SIDE_ACCEL := 720.0
const JUKE_TIME := 0.22
const JUKE_SPEED := 180.0
const JUKE_SAFE := 0.2        # seconds at the start of a juke where nobody can grab you
const JUKE_COOLDOWN := 0.42
const JUKE_FOOL_RADIUS := 48.0
const FOOL_TIME := 0.45
const HURDLE_TIME := 0.46
const STIFF_TIME := 0.24
const STIFF_RANGE := 23.0
const STIFF_FULL := 0.45      # hold this long to flatten a big defender
const STIFF_COOLDOWN := 0.9
const STUMBLE_TIME := 2.5     # a second hit inside this window puts you down
const COMBO_TIME := 4.5
const SURVIVE_BONUS := 2000    # x multiplier, for lasting to the whistle
const CARRIER_R := 4.5

const TYPES := {
	"small": {"speed": 74.0, "accel": 210.0, "r": 4.0, "dive": 34.0, "dive_chance": 0.75},
	"medium": {"speed": 62.0, "accel": 160.0, "r": 5.0, "dive": 28.0, "dive_chance": 0.35},
	"big": {"speed": 48.0, "accel": 95.0, "r": 8.0, "dive": 0.0, "dive_chance": 0.0},
}

class Defender:
	var id := 0
	var kind := "medium"
	var pos := Vector2.ZERO
	var vel := Vector2.ZERO
	var state := "run"        # run, windup, dive, down, stagger
	var t := 0.0              # time left in state
	var age := 0.0
	var fooled := 0.0
	var diver := false
	var threatened := false   # has been close enough to count as a dodge
	var counted := false

var rng := RandomNumberGenerator.new()
var phase := "ready"          # ready, play, down, td, over
var phase_t := 0.0
var time_left := RUN_TIME
var level := 1
var score := 0
var combo := 0
var combo_t := 0.0
var best_yards := 0
var pos := Vector2(FIELD_W * 0.5, START_Y)
var vel := Vector2.ZERO
var move := Vector2.ZERO      # intent, -1..1 each axis
var action := ""              # "", juke, hurdle, stiff
var action_t := 0.0
var juke_dir := 1.0
var juke_cd := 0.0
var stiff_cd := 0.0
var stiff_power := 0.0
var stumble_t := 0.0
var end_reason := ""
var survive_bonus := 0
var defenders: Array[Defender] = []
var events: Array = []
var wave_t := 0.7
var wave_n := 0
var view_ahead := 220.0       # how far upfield the screen shows
var stats := {"juke": 0, "hurdle": 0, "break": 0, "dodge": 0, "stumble": 0, "td": 0}
var _next_id := 0


func reset(seed_value: int = -1) -> void:
	if seed_value >= 0:
		rng.seed = seed_value
	else:
		rng.randomize()
	phase = "play"
	time_left = RUN_TIME
	level = 1
	score = 0
	end_reason = ""
	survive_bonus = 0
	for k in stats:
		stats[k] = 0
	_reset_field()


func _reset_field() -> void:
	pos = Vector2(FIELD_W * 0.5, START_Y)
	vel = Vector2.ZERO
	action = ""
	action_t = 0.0
	juke_cd = 0.0
	stiff_cd = 0.0
	stumble_t = 0.0
	combo = 0
	combo_t = 0.0
	best_yards = 0
	defenders.clear()
	wave_t = 0.7
	wave_n = 0


func multiplier() -> int:
	return mini(1 + combo, 8)


func speed_mult() -> float:
	return minf(1.0 + 0.09 * (level - 1), 1.45)


func airborne_height() -> float:
	if action != "hurdle":
		return 0.0
	return sin(PI * clampf(1.0 - action_t / HURDLE_TIME, 0.0, 1.0)) * 11.0


func low_threat() -> bool:
	## A diving (or about to dive) defender close enough that a tap should hurdle.
	for d in defenders:
		if d.state == "windup" and d.pos.distance_to(pos) < 40.0:
			return true
		if d.state == "dive" and d.pos.distance_to(pos) < 34.0 and d.vel.dot(pos - d.pos) > 0.0:
			return true
	return false


func nearest(max_dist: float) -> Defender:
	var best: Defender = null
	var best_d := max_dist
	for d in defenders:
		if d.state == "down":
			continue
		var dist := d.pos.distance_to(pos)
		if dist < best_d:
			best_d = dist
			best = d
	return best


## A tap: hurdle if someone is going low, otherwise juke. `dir` -1/0/1.
func tap(dir: float = 0.0) -> void:
	if phase != "play" or action == "hurdle":
		return
	if low_threat():
		action = "hurdle"
		action_t = HURDLE_TIME
		stats.hurdle += 1
		events.append({"type": "hurdle"})
		return
	if juke_cd > 0.0:
		return
	if dir == 0.0:
		dir = signf(move.x) if absf(move.x) > 0.25 else 0.0
	if dir == 0.0:
		var d := nearest(70.0)
		if d != null:
			dir = signf(pos.x - d.pos.x)
		if dir == 0.0:
			dir = 1.0 if pos.x < FIELD_W * 0.5 else -1.0
	juke_dir = signf(dir)
	action = "juke"
	action_t = JUKE_TIME
	juke_cd = JUKE_COOLDOWN
	stats.juke += 1
	events.append({"type": "juke", "dir": juke_dir})
	# Anyone closing in commits to where you were about to be.
	for d in defenders:
		if d.state == "run" and d.pos.distance_to(pos) < JUKE_FOOL_RADIUS and d.pos.y < pos.y + 8.0:
			d.fooled = FOOL_TIME
			d.threatened = true


## Release after holding for `held` seconds.
func release_hold(held: float) -> void:
	if phase != "play" or stiff_cd > 0.0 or action == "hurdle":
		return
	if nearest(STIFF_RANGE + 16.0) == null:
		return
	action = "stiff"
	action_t = STIFF_TIME
	stiff_cd = STIFF_COOLDOWN
	stiff_power = held
	events.append({"type": "stiff"})


func step(dt: float) -> void:
	match phase:
		"down":
			phase_t -= dt
			_move_defenders(dt)
			if phase_t <= 0.0:
				_finish("TACKLED!")
			return
		"td":
			phase_t -= dt
			pos.y = maxf(pos.y - RUN_SPEED * 0.6 * dt, FAR_GOAL - 40.0)
			if phase_t <= 0.0:
				level += 1
				phase = "play"
				_reset_field()
				events.append({"type": "reset"})
			return
		"play":
			pass
		_:
			return

	var before := time_left
	time_left = maxf(time_left - dt, 0.0)
	if time_left < 5.0 and ceilf(before) != ceilf(time_left) and time_left > 0.0:
		events.append({"type": "tick"})
	if time_left <= 0.0:
		events.append({"type": "whistle"})
		survive_bonus = SURVIVE_BONUS * multiplier()
		score += survive_bonus
		_finish("TIME!")
		return

	_move_carrier(dt)
	_spawn(dt)
	_move_defenders(dt)
	_contacts()

	if combo > 0:
		combo_t -= dt
		if combo_t <= 0.0:
			combo = 0
	var yards := int((START_Y - pos.y) / 10.0)
	if yards > best_yards:
		score += (yards - best_yards) * 10
		best_yards = yards
	if phase == "play" and pos.y <= FAR_GOAL:
		var bonus := 1000 * multiplier()
		score += bonus
		stats.td += 1
		phase = "td"
		phase_t = 1.8
		action = ""
		events.append({"type": "td", "bonus": bonus, "pos": pos})


func _finish(reason: String) -> void:
	phase = "over"
	phase_t = 0.0
	end_reason = reason
	events.append({"type": "over"})


func _move_carrier(dt: float) -> void:
	juke_cd -= dt
	stiff_cd -= dt
	stumble_t -= dt
	var forward := RUN_SPEED
	if move.y < 0.0:
		forward += SPRINT_BONUS * -move.y
	else:
		forward -= BRAKE * move.y
	if stumble_t > STUMBLE_TIME - 0.7:
		forward *= 0.55
	vel.x = move_toward(vel.x, move.x * SIDE_SPEED, SIDE_ACCEL * dt)
	vel.y = move_toward(vel.y, -forward, 400.0 * dt)
	if action != "":
		action_t -= dt
		if action == "juke":
			vel.x = juke_dir * JUKE_SPEED
			vel.y = -forward * 0.45   # plant the foot: brief slow-down sells the cut
		if action_t <= 0.0:
			if action == "juke":
				vel.x = juke_dir * SIDE_SPEED * 0.5
			action = ""
	pos += vel * dt
	pos.x = clampf(pos.x, 5.0, FIELD_W - 5.0)
	pos.y = minf(pos.y, NEAR_GOAL + 40.0)


func _spawn(dt: float) -> void:
	wave_t -= dt
	if wave_t > 0.0 or pos.y < 70.0:
		return
	var active := 0
	for d in defenders:
		if d.state != "down" and d.pos.y < pos.y + 20.0:
			active += 1
	if active >= 2 + mini(level, 4):
		wave_t = 0.3
		return
	wave_n += 1
	wave_t = maxf(1.95 - 0.17 * (level - 1), 1.1) * rng.randf_range(0.85, 1.15)
	var ahead := clampf(view_ahead, 180.0, 330.0)
	if wave_n == 1 and level == 1:
		add_defender("medium", Vector2(pos.x + rng.randf_range(-10.0, 10.0), pos.y - ahead * 0.8))
		return
	var count := 1 + rng.randi_range(0, 1)
	if level >= 2 and rng.randf() < 0.15 + 0.1 * level:
		count += 1
	# Spread a wave across lanes so there is always a way through.
	var lanes := [0, 1, 2, 3]
	for i in count:
		var lane: int = lanes.pop_at(rng.randi_range(0, lanes.size() - 1))
		var at := Vector2(18.0 + lane * (FIELD_W - 36.0) / 3.0 + rng.randf_range(-8.0, 8.0),
				pos.y - ahead - 8.0 - rng.randf_range(0.0, 34.0))
		if i == 0 and wave_n > 2 and rng.randf() < 0.3:   # one runs in off the sideline
			at = Vector2(-10.0 if rng.randf() < 0.5 else FIELD_W + 10.0, pos.y - rng.randf_range(80.0, 150.0))
		var roll := rng.randf()
		var big_share := minf(0.08 + 0.07 * (level - 1), 0.35)
		var kind := "big" if roll < big_share else ("small" if roll < big_share + 0.45 else "medium")
		add_defender(kind, at)


func add_defender(kind: String, at: Vector2) -> Defender:
	var d := Defender.new()
	_next_id += 1
	d.id = _next_id
	d.kind = kind
	d.pos = at
	d.vel = Vector2(0.0, TYPES[kind].speed * 0.5)
	d.diver = rng.randf() < TYPES[kind].dive_chance
	defenders.append(d)
	return d


func _move_defenders(dt: float) -> void:
	for d in defenders:
		var info: Dictionary = TYPES[d.kind]
		var top: float = info.speed * speed_mult()
		d.age += dt
		d.fooled -= dt
		var to := pos - d.pos
		match d.state:
			"run":
				if phase != "play":
					d.vel = d.vel.move_toward(Vector2.ZERO, 200.0 * dt)
				elif d.fooled <= 0.0:
					var lead := clampf(to.length() / top * 0.6, 0.0, 0.7)
					var aim := pos + vel * lead
					var chasing := d.pos.y > pos.y + 12.0
					var want := (aim - d.pos).normalized() * top * (0.82 if chasing else 1.0)
					d.vel = d.vel.move_toward(want, info.accel * speed_mult() * dt)
					var soon := (pos + vel * 0.2).distance_to(d.pos)
					if d.diver and soon < info.dive and d.pos.y < pos.y + 6.0 and d.age > 0.4:
						d.state = "windup"
						d.t = maxf(0.2 - 0.015 * (level - 1), 0.13)
						events.append({"type": "windup", "pos": d.pos})
			"windup":
				d.t -= dt
				d.vel = d.vel.move_toward(Vector2.ZERO, 260.0 * dt)
				if d.t <= 0.0:
					d.state = "dive"
					d.t = 0.3
					d.vel = ((pos + vel * 0.16) - d.pos).normalized() * info.speed * 2.1 * speed_mult()
			"dive":
				d.t -= dt
				if d.t <= 0.0:
					d.state = "down"
					d.t = 1.3
					events.append({"type": "thud", "pos": d.pos})
			"down":
				d.t -= dt
				d.vel = d.vel.move_toward(Vector2.ZERO, 420.0 * dt)
			"stagger":
				d.t -= dt
				d.vel = d.vel.move_toward(Vector2.ZERO, 240.0 * dt)
				if d.t <= 0.0:
					d.state = "run"
		d.pos += d.vel * dt
	for i in defenders.size():      # keep them from stacking into one blob
		for j in range(i + 1, defenders.size()):
			var a := defenders[i]
			var b := defenders[j]
			if a.state != "run" or b.state != "run":
				continue
			var gap := b.pos - a.pos
			var need: float = TYPES[a.kind].r + TYPES[b.kind].r + 3.0
			if gap.length() < need and gap.length() > 0.01:
				var push := gap.normalized() * (need - gap.length()) * 0.5
				a.pos -= push
				b.pos += push
	for i in range(defenders.size() - 1, -1, -1):
		var d := defenders[i]
		if d.pos.y > pos.y + 130.0 or (d.state == "down" and d.t <= 0.0 and d.pos.y > pos.y + 60.0):
			defenders.remove_at(i)


func _contacts() -> void:
	for d in defenders:
		var info: Dictionary = TYPES[d.kind]
		var dist := d.pos.distance_to(pos)
		if d.state == "down":
			_count_dodge(d, dist)
			continue
		if action == "stiff" and dist < STIFF_RANGE + info.r - 5.0 and d.state != "stagger":
			_stiff_hit(d)
			continue
		if dist < 30.0:
			d.threatened = true
		if d.state == "stagger":
			continue
		var safe: bool = (action == "juke" and JUKE_TIME - action_t < JUKE_SAFE) \
				or (action == "hurdle" and (d.state != "run" or d.kind == "small"))
		# A faked-out defender is off balance and can barely reach.
		var reach: float = CARRIER_R + info.r * (0.45 if d.fooled > 0.0 else 1.0)
		if dist < reach and not safe:
			_hit(d)
			if phase != "play":
				return
			continue
		_count_dodge(d, dist)


func _count_dodge(d: Defender, dist: float) -> void:
	if not d.threatened or d.counted:
		return
	var passed := pos.y < d.pos.y - 14.0
	var whiffed := d.state == "down" and dist < 46.0
	if not (passed or whiffed):
		return
	d.counted = true
	if action == "hurdle":
		_reward(200, "HURDLE!", d.pos)
		stats["break"] += 1
	else:
		_reward(100, "ANKLES!" if d.fooled > -0.5 else "MISSED!", d.pos)
		stats.dodge += 1


func _reward(points: int, label: String, at: Vector2) -> void:
	combo += 1
	combo_t = COMBO_TIME
	var gain := points * multiplier()
	score += gain
	events.append({"type": "reward", "label": label, "points": gain, "pos": at, "combo": combo})


func _stiff_hit(d: Defender) -> void:
	var away := (d.pos - pos).normalized()
	d.counted = true
	d.fooled = 0.0
	if d.kind == "big" and stiff_power < STIFF_FULL:
		d.state = "stagger"
		d.t = 0.7
		d.vel = away * 90.0
		vel.x -= away.x * 60.0
		events.append({"type": "shove", "pos": d.pos})
		return
	d.state = "down"
	d.t = 1.6
	d.vel = away * (170.0 if d.kind != "big" else 110.0)
	stats["break"] += 1
	events.append({"type": "break", "pos": d.pos, "big": d.kind == "big"})
	_reward(200 if d.kind != "big" else 400, "TRUCKED!" if d.kind == "big" else "STIFF ARM!", d.pos)


func _hit(d: Defender) -> void:
	# Big always flattens you; medium only square-on; a second knock always does.
	var gap := d.pos - pos
	var square := absf(gap.x) < absf(gap.y) * 0.9
	var hard := d.kind == "big" or stumble_t > 0.0 \
			or (d.kind == "medium" and d.state == "run" and square and action != "hurdle")
	d.counted = true
	if hard:
		phase = "down"
		phase_t = 1.0
		action = ""
		combo = 0
		var shove := d.vel if d.vel.length() > 20.0 else (pos - d.pos).normalized() * 60.0
		vel = shove
		d.state = "down"
		d.t = 9.0
		d.vel = shove * 0.35
		pos += shove.normalized() * 6.0
		events.append({"type": "tackle", "pos": pos, "dir": shove.normalized(), "by": d.kind})
	else:
		stumble_t = STUMBLE_TIME
		combo = 0
		stats.stumble += 1
		vel.x += d.vel.x * 0.5
		d.state = "down"
		d.t = 1.6
		d.vel *= 0.25
		events.append({"type": "stumble", "pos": pos})
