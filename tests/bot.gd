extends SceneTree
## Headless balance check:  godot --headless -s tests/bot.gd
## Plays many seeded runs with several strategies and prints how they did.
## A healthy game rewards "skilled" far above the lazy ones.

const Sim := preload("res://scripts/sim.gd")
const DT := 1.0 / 120.0
const RUNS := 300


func _init() -> void:
	for policy in ["idle", "spam", "wiggle", "weave", "timing", "skilled", "sharp"]:
		var total := {"score": 0.0, "secs": 0.0, "td": 0.0, "juke": 0.0, "hurdle": 0.0, "break": 0.0, "dodge": 0.0, "stumble": 0.0}
		var timeouts := 0
		var scored := 0
		for i in RUNS:
			var sim := _play(policy, i + 1)
			total.score += sim.score
			total.secs += Sim.RUN_TIME - sim.time_left
			for k in sim.stats:
				total[k] += sim.stats[k]
			timeouts += int(sim.end_reason == "TIME!")
			scored += int(sim.stats.td > 0)
		var line := "%-8s" % policy
		for k in total:
			line += " %s=%.1f" % [k, total[k] / RUNS]
		print(line, " reached_td=%d%% full_run=%d%%" % [scored * 100 / RUNS, timeouts * 100 / RUNS])
	quit()


func _play(policy: String, seed_value: int) -> Sim:
	var sim := Sim.new()
	sim.reset(seed_value)
	var brain := RandomNumberGenerator.new()
	brain.seed = seed_value * 977
	var think := 0.0
	var holding := -1.0
	var ticks := 0
	while sim.phase != "over" and ticks < 120 * 120:
		ticks += 1
		think -= DT
		match policy:
			"spam":
				if ticks % 55 == 0:
					sim.tap(1.0 if brain.randf() < 0.5 else -1.0)
			"wiggle":
				sim.move.x = 1.0 if (ticks / 60) % 2 == 0 else -1.0
			"weave", "timing", "skilled", "sharp":
				# humans see, then act: steering updates on a reaction delay
				if think <= 0.0:
					think = 0.1 if policy == "sharp" else 0.18
					sim.move = _steer(sim) if policy != "timing" else Vector2.ZERO
					if policy != "weave":
						holding = _react(sim, policy, brain, holding)
				if holding >= 0.0:
					holding += DT
		sim.step(DT)
		sim.events.clear()
	return sim


## Head for the lane with the least trouble in it.
func _steer(sim: Sim) -> Vector2:
	var best_x := sim.pos.x
	var best := INF
	for lane in 9:
		var x := 10.0 + lane * (Sim.FIELD_W - 20.0) / 8.0
		var cost := absf(x - sim.pos.x) * 0.004 + absf(x - Sim.FIELD_W * 0.5) * 0.002
		for d in sim.defenders:
			if d.state == "down" or d.pos.y > sim.pos.y + 4.0:
				continue
			var ahead := sim.pos.y - d.pos.y
			if ahead > 150.0:
				continue
			var off := absf(d.pos.x + d.vel.x * 0.3 - x)
			if off < 34.0:
				cost += (1.0 - off / 34.0) * (1.0 - ahead / 170.0) * (2.0 if d.kind == "big" else 1.0)
		if cost < best:
			best = cost
			best_x = x
	return Vector2(clampf((best_x - sim.pos.x) / 14.0, -1.0, 1.0), 0.0)


func _react(sim: Sim, policy: String, brain: RandomNumberGenerator, holding: float) -> float:
	if sim.low_threat():
		sim.tap()
		return -1.0
	var d := sim.nearest(60.0)
	if d == null or d.pos.y > sim.pos.y + 6.0:
		return -1.0
	var dist := d.pos.distance_to(sim.pos)
	if policy == "skilled" or policy == "sharp":
		if holding >= 0.0 and dist < 26.0:
			sim.release_hold(holding)
			return -1.0
		if holding < 0.0 and d.kind != "big" and dist > 34.0 and brain.randf() < 0.3:
			return 0.0
	var closing := dist < (34.0 if d.kind != "big" else 40.0)
	if holding < 0.0 and closing and d.state == "run":
		var side := signf(sim.pos.x - d.pos.x)
		if side == 0.0:
			side = 1.0
		if (side > 0 and sim.pos.x > Sim.FIELD_W - 30.0) or (side < 0 and sim.pos.x < 30.0):
			side = -side
		sim.tap(side)
	return holding
