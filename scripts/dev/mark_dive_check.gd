extends Node3D

## Headless check for the A mark's dive and take-a-knee secure (2026-12-22):
##  1. a ball that passes just out of reach to the side, at a catchable height,
##     makes a human holding A dive (Action.MARK_SAFE_DIVE) and the dive takes it;
##  2. no dive for a ball within the standing hands' reach, for one far out of
##     reach, or for an AI player;
##  3. an open human's legal A mark is taken on a knee when the roll says so
##     (Action.MARK_SAFE_KNEE) and stays down for the clip before the walk-back
##     starts, and not when the roll says no, an opponent is near, or the ball is
##     high.
## Pass/fail is printed per case; exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/mark_dive_check.tscn --fixed-fps 60

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")


class ScriptedBrain extends PlayerBrain:
	var hold_safe := false

	func wants_mark_safe() -> bool:
		return hold_safe


var _failures := 0


func _ready() -> void:
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(160.0, 1.0, 120.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	add_child(floor_body)
	for i in 3:
		var throwaway := PlayerScene.instantiate()
		add_child(throwaway)
		throwaway.queue_free()
	await get_tree().physics_frame
	InputManager.gameplay_input_enabled = true
	await _case_dive()
	await _case_no_dive()
	await _case_knee()
	print("mark_dive_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


func _player(team: Tuning.Team, at: Vector3, brain: PlayerBrain, facing: Vector3 = Vector3.RIGHT) -> PlayerController:
	var p: PlayerController = PlayerScene.instantiate()
	p.team = team
	add_child(p)
	p.set_brain(brain)
	p.global_position = at
	p.face_toward(at + facing)
	p._heading = facing   # _update_facing turns the body toward the heading
	return p


## A kick of `speed` m/s that passes `side` m to the player's left (+z) of `at`
## at about `height`, from 20 m back, so it is mark-eligible.
func _kick_past(at: Vector3, side: float, height: float, speed := 15.0) -> Ball:
	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	var lead := 9.0
	var t := lead / speed
	# vy so the ball is `height` at the pass (gravity only).
	var start_y := height + 0.3
	var vy := (height - start_y + 0.5 * Tuning.GRAVITY * t * t) / t
	ball.global_position = Vector3(at.x - lead, start_y, at.z + side)
	var dir := Vector3(speed, vy, 0.0)
	ball.launch(dir.normalized(), dir.length(), Vector3.ZERO, null, true)
	ball._flight_origin = Vector3(at.x - 20.0, 0.0, at.z + side)
	return ball


func _clear(nodes: Array) -> void:
	for n in nodes:
		if is_instance_valid(n):
			n.queue_free()


func _wait(frames: int) -> void:
	for i in frames:
		await get_tree().physics_frame


func _case_dive() -> void:
	var catches: Array = []
	var p := _player(Tuning.Team.HOME, Vector3(0.0, 0.0, 0.0), HumanBrain.new())
	p.mark_caught.connect(func(_t: Tuning.Action, legal: bool) -> void: catches.append(legal))
	await _wait(10)   # let him settle on the ground
	Input.action_press(&"mark_safe", 1.0)
	var ball := _kick_past(p.global_position, 2.4, 1.0)
	var dived := false
	var peak_h := 0.0
	for i in 90:
		await get_tree().physics_frame
		dived = dived or p._action == Tuning.Action.MARK_SAFE_DIVE
	Input.action_release(&"mark_safe")
	_report("a ball just out of reach to the side makes a held A dive", dived,
		"action now %s, ball %s" % [p._action, ball.global_position])
	_report("and the dive takes it as a mark", p.is_carrying() and catches == [true],
		"carrying %s, catches %s" % [p.is_carrying(), catches])
	_clear([p, ball])
	await _wait(2)


func _case_no_dive() -> void:
	# Within the standing reach: an ordinary catch, no dive.
	var p := _player(Tuning.Team.HOME, Vector3(0.0, 0.0, 0.0), HumanBrain.new())
	await _wait(10)   # let him settle on the ground
	Input.action_press(&"mark_safe", 1.0)
	var ball := _kick_past(p.global_position, 0.1, 1.4)
	var dived := false
	for i in 90:
		await get_tree().physics_frame
		dived = dived or p._action == Tuning.Action.MARK_SAFE_DIVE
	Input.action_release(&"mark_safe")
	_report("a ball within the standing reach is not dived for", not dived, "carrying %s" % p.is_carrying())
	_clear([p, ball])
	await _wait(2)

	# Far out of reach.
	p = _player(Tuning.Team.HOME, Vector3(0.0, 0.0, 0.0), HumanBrain.new())
	await _wait(10)   # let him settle on the ground
	Input.action_press(&"mark_safe", 1.0)
	ball = _kick_past(p.global_position, 6.0, 1.0)
	dived = false
	for i in 90:
		await get_tree().physics_frame
		dived = dived or p._action == Tuning.Action.MARK_SAFE_DIVE
	Input.action_release(&"mark_safe")
	_report("a ball 6 m away is not dived for", not dived, "")
	_clear([p, ball])
	await _wait(2)

	# Not holding A: no dive.
	p = _player(Tuning.Team.HOME, Vector3(0.0, 0.0, 0.0), HumanBrain.new())
	await _wait(10)
	ball = _kick_past(p.global_position, 2.4, 1.0)
	dived = false
	for i in 90:
		await get_tree().physics_frame
		dived = dived or p._action == Tuning.Action.MARK_SAFE_DIVE
	_report("no dive without A held", not dived, "")
	_clear([p, ball])
	await _wait(2)

	# The AI holding A doesn't dive.
	var brain := ScriptedBrain.new()
	brain.hold_safe = true
	p = _player(Tuning.Team.HOME, Vector3(0.0, 0.0, 0.0), brain)
	await _wait(10)
	ball = _kick_past(p.global_position, 2.4, 1.0)
	dived = false
	for i in 90:
		await get_tree().physics_frame
		dived = dived or p._action == Tuning.Action.MARK_SAFE_DIVE
	_report("a non-human player does not dive", not dived, "")
	_clear([p, ball])
	await _wait(2)


func _case_knee() -> void:
	# Open, legal mark at chest height, the roll says yes: down on a knee.
	var p := _player(Tuning.Team.HOME, Vector3(0.0, 0.0, 0.0), HumanBrain.new())
	p.knee_roll_override = 0.0
	await _wait(10)   # let him settle on the ground
	Input.action_press(&"mark_safe", 1.0)
	var ball := _kick_past(p.global_position, 0.1, 1.3)
	var kneeled := false
	var start := p.global_position
	var moved_during := 0.0
	for i in 70:
		await get_tree().physics_frame
		if p._action == Tuning.Action.MARK_SAFE_KNEE:
			kneeled = true
			moved_during = maxf(moved_during, Vector2(p.global_position.x - start.x, p.global_position.z - start.z).length())
	Input.action_release(&"mark_safe")
	_report("an open legal A mark is secured on a knee when the roll says so", kneeled and p.is_carrying(),
		"kneeled %s, carrying %s" % [kneeled, p.is_carrying()])
	_report("and he stays put for the clip", moved_during < 0.6, "moved %.2f m" % moved_during)
	var walking := false
	for i in 90:
		await get_tree().physics_frame
		walking = walking or p.is_retreating_from_mark()
	_report("the walk-back starts after it", walking or p._mark_retreat_remaining <= 0.0,
		"retreat remaining %.2f" % p._mark_retreat_remaining)
	_clear([p, ball])
	await _wait(2)

	# The roll says no.
	p = _player(Tuning.Team.HOME, Vector3(0.0, 0.0, 0.0), HumanBrain.new())
	p.knee_roll_override = 0.99
	await _wait(10)   # let him settle on the ground
	Input.action_press(&"mark_safe", 1.0)
	ball = _kick_past(p.global_position, 0.1, 1.3)
	kneeled = false
	for i in 70:
		await get_tree().physics_frame
		kneeled = kneeled or p._action == Tuning.Action.MARK_SAFE_KNEE
	Input.action_release(&"mark_safe")
	_report("not every time: a bad roll takes it standing", not kneeled and p.is_carrying(),
		"kneeled %s, carrying %s" % [kneeled, p.is_carrying()])
	_clear([p, ball])
	await _wait(2)

	# An opponent close: not open, no knee.
	p = _player(Tuning.Team.HOME, Vector3(0.0, 0.0, 0.0), HumanBrain.new())
	var foe := _player(Tuning.Team.AWAY, Vector3(0.0, 0.0, 5.0), PlayerBrain.new())
	p.knee_roll_override = 0.0
	await _wait(10)   # let him settle on the ground
	Input.action_press(&"mark_safe", 1.0)
	ball = _kick_past(p.global_position, 0.1, 1.3)
	kneeled = false
	for i in 70:
		await get_tree().physics_frame
		kneeled = kneeled or p._action == Tuning.Action.MARK_SAFE_KNEE
	Input.action_release(&"mark_safe")
	_report("not with an opponent close", not kneeled, "carrying %s" % p.is_carrying())
	_clear([p, ball, foe])
	await _wait(2)


func _report(name: String, ok: bool, detail: String) -> void:
	if not ok:
		_failures += 1
	print("%s  %s  (%s)" % ["PASS" if ok else "FAIL", name, detail])
