extends SceneTree
## Rule checks plus the timing windows that decide how the game feels.
##   godot --headless -s tests/mechanics.gd     (exit code 1 on failure)

const Sim := preload("res://scripts/sim.gd")
const DT := 1.0 / 120.0
var failed := 0


func _check(ok: bool, what: String) -> void:
	print(("  ok    " if ok else "  FAIL  ") + what)
	failed += int(not ok)


func _fresh() -> Sim:
	var s := Sim.new()
	s.reset(1)
	s.pos.y = 600.0
	s.vel = Vector2(0, -Sim.RUN_SPEED)
	s.wave_t = 999.0
	return s


## One defender comes straight down the carrier's lane; tap when it is `at` px away.
func _duel(kind: String, at: float, dir: float) -> String:
	var s := _fresh()
	var d := s.add_defender(kind, s.pos + Vector2(0, -110))
	d.diver = false
	var tapped := false
	for i in 360:
		if not tapped and d.pos.distance_to(s.pos) <= at:
			tapped = true
			if dir != 0.0:
				s.tap(dir)
		s.step(DT)
		if s.phase == "down":
			return "tackled"
		for e in s.events:
			if e.type == "stumble":
				return "stumble"
		s.events.clear()
		if d.pos.y > s.pos.y + 45.0:
			return "miss"
	return "miss"


func _window(kind: String) -> Array:
	var good := []
	for at in range(10, 61):
		if _duel(kind, at, 1.0) == "miss":
			good.append(at)
	return good


func _init() -> void:
	print("juke and tackle")
	for kind in ["small", "medium", "big"]:
		_check(_duel(kind, 0.0, 0.0) != "miss", "%s hits a runner who does nothing" % kind)
		var w := _window(kind)
		var closing: float = Sim.RUN_SPEED + Sim.TYPES[kind].speed
		print("        %s: a cut works from %d to %d px out (%d ms of slack)" % [kind,
			w.min() if w else 0, w.max() if w else 0, w.size() / closing * 1000.0])
		_check(w.size() / closing > 0.12, "%s juke window is over 120 ms" % kind)
	_check(_duel("medium", 55.0, 1.0) != "miss" or _duel("medium", 60.0, 1.0) != "miss", "juking far too early does not work")

	print("hurdle")
	var s := _fresh()
	var d := s.add_defender("small", s.pos + Vector2(0, -90))
	d.diver = true
	var jumped := false
	for i in 300:
		if not jumped and s.low_threat() and d.pos.distance_to(s.pos) < 30.0:
			s.tap()
			jumped = s.action == "hurdle"
		s.step(DT)
	_check(jumped and s.phase == "play" and s.stats.stumble == 0, "a tap clears a diving tackle")
	_check(s.stats["break"] == 1 and s.combo >= 1, "hurdling builds combo")

	print("stiff arm")
	for case in [["medium", 0.25, "down"], ["big", 0.25, "stagger"], ["big", 0.6, "down"]]:
		s = _fresh()
		d = s.add_defender(case[0], s.pos + Vector2(0, -36))
		d.diver = false
		s.release_hold(case[1])
		for i in 24:
			s.step(DT)
		_check(d.state == case[2], "%s held %.2fs ends up %s (got %s)" % [case[0], case[1], case[2], d.state])

	print("touchdown, clock, combo")
	s = _fresh()
	s.pos.y = 2.0
	s.combo = 2
	s.combo_t = 4.0
	for i in 30:
		s.step(DT)
	_check(s.phase == "td" and s.score >= 3000, "crossing the goal pays 1000 x multiplier")
	for i in 260:
		s.step(DT)
	_check(s.phase == "play" and s.level == 2 and s.pos.y > Sim.START_Y - 80.0, "field resets one level meaner")
	_check(s.speed_mult() > 1.0, "defenders are faster at level 2")
	s = _fresh()
	s.time_left = 0.05
	for i in 30:
		s.step(DT)
	_check(s.phase == "over" and s.end_reason == "TIME!", "clock running out ends the run")
	_check(s.survive_bonus == 2000 and s.score >= 2000, "lasting to the whistle pays the survival bonus")
	print("FAILED %d" % failed if failed else "all passed")
	quit(1 if failed else 0)
