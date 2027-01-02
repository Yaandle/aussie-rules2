extends Node

## Headless check of the Body Lab's transport (docs/MOTOR_CONTROL_AUDIT.md,
## Phase 1): that a step is exactly one physics tick, that "stop before contact"
## stops on the frame before the hit and a step runs it, that going back and
## forward through recorded ticks leaves the live run alone, and that all of it
## holds at 240 Hz and when the loop runs faster than the physics. It builds the
## real lab scene and presses its real buttons' functions.
##
##   godot --headless --path . res://scenes/dev/body_lab_check.tscn --fixed-fps 60 --quit-after 6000
##   godot --headless --path . res://scenes/dev/body_lab_check.tscn --quit-after 6000
##
## The first has one process frame per tick; the second (no fixed rate) runs
## many frames between ticks, which is where a step could let two frames of
## animation through. Exit code 1 if anything fails.

var _lab: BodyLab
var _failures := 0


func _ready() -> void:
	_lab = load("res://scenes/dev/body_lab.tscn").instantiate()
	add_child(_lab)
	await _ticks(2)
	await _run_checks()
	print("BODY LAB CHECK: %s (%d failures)" % ["FAIL" if _failures > 0 else "PASS", _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _run_checks() -> void:
	# Playing: the runner counts up, and the telemetry has one reading a frame.
	await _ticks(20)
	var runner := _lab._runner
	_expect(runner.frame >= 15, "runs while playing (frame %d)" % runner.frame)
	_expect(_lab.live_ticks() == runner.frame or _lab.live_ticks() == runner.frame - 1,
		"one reading per frame (%d readings, frame %d)" % [_lab.live_ticks(), runner.frame])

	# Paused: nothing moves.
	_lab.pause()
	await _ticks(3)
	var held := runner.frame
	await _ticks(10)
	_expect(runner.frame == held, "paused holds the frame (%d -> %d)" % [held, runner.frame])

	# Steps: one tick each.
	for i in range(1, 7):
		_lab.step()
		await _ticks(4)
		_expect(runner.frame == held + i, "step %d: frame %d, wanted %d" % [i, runner.frame, held + i])
	_expect(get_tree().paused, "paused again after the steps")

	# Back through the recorded ticks, then forward: the live run doesn't move.
	var live := _lab.live_ticks()
	var frame := runner.frame
	_lab.step_back()
	_lab.step_back()
	await _ticks(3)
	_expect(_lab.display_tick() == live - 3, "back twice shows tick %d (got %d)" % [live - 3, _lab.display_tick()])
	_expect(runner.frame == frame, "reviewing leaves the run alone")
	_lab.step()
	_lab.step()
	await _ticks(3)
	_expect(_lab.display_tick() == live - 1 and runner.frame == frame, "forward again, still the live end")
	_lab.step()
	await _ticks(4)
	_expect(runner.frame == frame + 1, "a step at the live end runs a tick (%d -> %d)" % [frame, runner.frame])

	# Stop before contact, then step into it.
	_lab._pause_at_contact = true
	_lab._restart()
	var wanted := _lab._runner.hit_frame() - 1
	await _ticks(wanted + 20)
	runner = _lab._runner
	_expect(get_tree().paused, "stops before the contact")
	_expect(runner.frame == wanted, "stopped on frame %d, wanted %d" % [runner.frame, wanted])
	_expect(_lab.run().hit_tick < 0, "nothing has been hit yet")
	_lab.step()
	await _ticks(4)
	_expect(_lab.run().hit_tick == wanted, "the step is the hit (hit_tick %d)" % _lab.run().hit_tick)
	_expect(not _lab.run().outcome().is_empty(), "the hit has an outcome")
	_lab.toggle_play()
	await _ticks(90)
	var carrier := _lab.run().telemetry[&"c"] as BodyTelemetry
	_expect(carrier.stats.has("frames"), "the carrier fell after it")
	_expect(carrier.channel("margin").size() == carrier.ticks, "channels are one reading a tick")

	# 240 Hz: the same, four ticks to the frame.
	_lab._pause_at_contact = true
	_lab.set_rate(240)
	_expect(Engine.physics_ticks_per_second == 240, "240 Hz is set")
	wanted = _lab._runner.hit_frame() - 1
	_expect(wanted == 75 * 4 - 1, "the hit frame scales (%d)" % wanted)
	await _ticks(wanted + 40)
	runner = _lab._runner
	_expect(get_tree().paused and runner.frame == wanted, "240 Hz stops on the tick before (%d, wanted %d)" % [runner.frame, wanted])
	_lab.step()
	await _ticks(6)
	_expect(runner.frame == wanted + 1, "240 Hz step is one tick (%d)" % runner.frame)
	_lab.set_rate(60)

	# Every event on every build runs through to a fall or a stand without an error.
	_lab._pause_at_contact = false
	for model: String in ["6thbuild", "7thbuild", "8thbuild", "9thbuild", "10thbuild"]:
		for event: StringName in Scenario.EVENTS:
			_lab._scenario.data.model = model
			_lab._on_event(event)
			await _ticks(75 + 45)
			_expect(_lab.run().hit_tick >= 0, "%s on %s lands" % [event, model])

	# A poke: nobody there, the carrier is knocked.
	_lab._pause_at_contact = false
	_lab._on_event(&"poke")
	await _ticks(75 + 30)
	_expect(_lab.run().hit_tick >= 0, "a poke lands")
	_expect(_lab.run().tackler == null, "a poke has no tackler")
	await _ticks(40)
	var poked := _lab.run().telemetry[&"c"] as BodyTelemetry
	var peak_phase := 0.0
	for v in poked.channel("phase"):
		peak_phase = maxf(peak_phase, v)
	_expect(peak_phase > 0.0, "the poke put the body in a reaction (peak phase %d)" % int(peak_phase))
	# The numbers a baseline keeps are real ones: nothing teleports into them.
	var summary := poked.summary(_lab.run().hit_tick, _lab.run().contact, _lab.run().direction)
	var margin_min: Variant = summary.obs.margin_min
	_expect(margin_min != null and float(margin_min) > -6.0 and float(summary.obs.slip_max) < 30.0,
		"margin and slip are plausible (margin_min %s, slip_max %s)" % [margin_min, summary.obs.slip_max])


func _ticks(count: int) -> void:
	for i in count:
		await get_tree().physics_frame


func _expect(ok: bool, what: String) -> void:
	if ok:
		print("  ok   %s" % what)
	else:
		_failures += 1
		print("  FAIL %s" % what)
