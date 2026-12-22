extends Node3D

## Headless check for the 2026-12-22 playtest notes on marks and set shots:
##  1. the protected zone: while a player holds the ball under mark protection,
##     a team-mate and an opponent standing beside him are walked out of the zone
##     (Tuning.PROTECTED_ZONE), not frozen; a player already outside moves freely;
##     the man on the mark is the one exception.
##  2. walk-back cancel: sprinting off a mark plays on (the retreat ends, the
##     protection and the man on the mark are released).
##  3. goal-aim assist: a human's aim line inside the posts is drawn toward the
##     centre of the goal, one far outside them is left alone, and the random error
##     is cut for the shot at goal.
##  4. a kick that reaches a player pressing nothing is a mark (MARK_PASSIVE_TAKE_IS_MARK).
## Pass/fail is printed per case; exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/mark_stoppage_check.tscn --fixed-fps 60

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")


class ScriptedBrain extends PlayerBrain:
	var direction := Vector3.ZERO
	var pace := 0.0

	func wish_direction(_controller: PlayerController) -> Vector3:
		return direction

	func gait() -> float:
		return pace


var _failures := 0
var _marks: Array = []


func _ready() -> void:
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(160.0, 1.0, 120.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	add_child(floor_body)
	# LESSONS.md's same-frame construction race.
	for i in 3:
		var throwaway := PlayerScene.instantiate()
		add_child(throwaway)
		throwaway.queue_free()
	await get_tree().physics_frame
	await _case_zone()
	await _case_cancel()
	await _case_goal_aim()
	await _case_passive_take()
	print("mark_stoppage_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


func _player(team: Tuning.Team, at: Vector3, brain: PlayerBrain) -> PlayerController:
	var p: PlayerController = PlayerScene.instantiate()
	p.team = team
	add_child(p)
	p.set_brain(brain)
	p.global_position = at
	return p


func _give_ball(p: PlayerController) -> Ball:
	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	ball.global_position = p.global_position + Vector3(0.0, 1.0, 0.0)
	await get_tree().physics_frame
	p.give_possession(ball)
	return ball


func _clear(nodes: Array) -> void:
	for n: Node in nodes:
		if is_instance_valid(n):
			n.queue_free()


func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _case_zone() -> void:
	# HOME attacks +x, so "behind" the kicker is -x.
	var kicker := _player(Tuning.Team.HOME, Vector3(0.0, 0.0, 0.0), ScriptedBrain.new())
	var ball := await _give_ball(kicker)
	var mate_brain := ScriptedBrain.new()
	var foe_brain := ScriptedBrain.new()
	var free_brain := ScriptedBrain.new()
	var mark_brain := ScriptedBrain.new()
	var mate := _player(Tuning.Team.HOME, Vector3(-2.0, 0.0, 2.0), mate_brain)
	var foe := _player(Tuning.Team.AWAY, Vector3(2.0, 0.0, -3.0), foe_brain)
	var free := _player(Tuning.Team.AWAY, Vector3(15.0, 0.0, 15.0), free_brain)
	var man := _player(Tuning.Team.AWAY, Vector3(1.0, 0.0, 1.0), mark_brain)
	await get_tree().physics_frame
	kicker.grant_protection(5.0)
	man.stand_the_mark(5.0, Vector3(1.0, 0.0, 0.0), Vector3.LEFT, kicker)
	# The bystanders push toward the kicker; the free player just jogs on.
	mate_brain.direction = (kicker.global_position - mate.global_position).normalized()
	mate_brain.pace = 0.6
	foe_brain.direction = (kicker.global_position - foe.global_position).normalized()
	foe_brain.pace = 0.6
	free_brain.direction = Vector3(0.0, 0.0, -1.0)
	free_brain.pace = 0.6
	var free_start := free.global_position
	for i in 150:
		await get_tree().physics_frame
	_report("a team-mate beside the kicker is walked out of the zone",
		not kicker.in_protected_zone(mate.global_position, -0.5),
		"%.1f m away, at %s" % [_flat(mate.global_position, kicker.global_position), mate.global_position])
	_report("an opponent beside the kicker is walked out of the zone",
		not kicker.in_protected_zone(foe.global_position, -0.5),
		"%.1f m away, at %s" % [_flat(foe.global_position, kicker.global_position), foe.global_position])
	_report("a player outside the zone moves freely (not frozen)",
		_flat(free.global_position, free_start) > 4.0, "moved %.1f m" % _flat(free.global_position, free_start))
	_report("the man on the mark is still held on the mark",
		_flat(man.global_position, Vector3(1.0, 0.0, 0.0)) < 1.0, "at %s" % man.global_position)
	_report("nobody is frozen but the man on the mark",
		not mate.is_standing_the_mark() and not foe.is_standing_the_mark() and man.is_standing_the_mark(),
		"mate %s foe %s man %s" % [mate.is_standing_the_mark(), foe.is_standing_the_mark(), man.is_standing_the_mark()])
	_clear([kicker, ball, mate, foe, free, man])
	await get_tree().physics_frame


func _case_cancel() -> void:
	# Held keys are the human's input: the stick forward with sprint.
	var kicker := _player(Tuning.Team.HOME, Vector3(0.0, 0.0, 30.0), HumanBrain.new())
	var ball := await _give_ball(kicker)
	var man := _player(Tuning.Team.AWAY, Vector3(1.0, 0.0, 30.0), ScriptedBrain.new())
	await get_tree().physics_frame
	kicker.grant_protection(5.0)
	kicker.apply_stand_the_mark(Vector3(0.0, 0.0, 30.0))
	kicker.begin_mark_retreat()
	await get_tree().physics_frame
	# Not sprinting: the walk-back carries on.
	for i in 20:
		await get_tree().physics_frame
	_report("the walk-back runs when nothing is pressed", kicker.is_retreating_from_mark(), "")
	InputManager.gameplay_input_enabled = true
	Input.action_press(&"move_forward", 1.0)
	Input.action_press(&"sprint", 1.0)
	for i in 6:
		await get_tree().physics_frame
	var retreating := kicker.is_retreating_from_mark()
	var protected := kicker.is_protected()
	var held := man.is_standing_the_mark()
	Input.action_release(&"move_forward")
	Input.action_release(&"sprint")
	_report("sprinting away ends the walk-back", not retreating, "retreating %s" % retreating)
	_report("and plays on: protection gone, the man on the mark freed",
		not protected and not held, "protected %s, man held %s" % [protected, held])
	_clear([kicker, ball, man])
	await get_tree().physics_frame


func _case_goal_aim() -> void:
	# 25 m out from the right-hand goal, square to the aim (facing up the ground).
	var x := Tuning.FIELD_HALF_LENGTH - 25.0
	var kicker := _player(Tuning.Team.HOME, Vector3(x, 0.0, 6.0), HumanBrain.new())
	var ball := await _give_ball(kicker)
	await get_tree().physics_frame
	var boot := kicker._boot_point.global_position
	var centre := atan2(-(Tuning.FIELD_HALF_LENGTH - boot.x), -(0.0 - boot.z) * 0.0 - (0.0 - boot.z))
	# yaw of the flat direction boot -> goal centre, the way the controller computes it
	var to_goal := Vector3(Tuning.FIELD_HALF_LENGTH, 0.0, 0.0) - boot
	centre = atan2(-to_goal.x, -to_goal.z)
	var inside := centre + deg_to_rad(3.0)
	kicker._kick_aim_yaw = inside
	var drawn: Dictionary = kicker._goal_aim(inside)
	var pulled := absf(angle_difference(centre, float(drawn.get("yaw", inside))))
	_report("an aim inside the posts is drawn toward the centre of goal",
		not drawn.is_empty() and pulled < deg_to_rad(3.0) * 0.9, "3.0 deg off -> %.2f deg" % rad_to_deg(pulled))
	var wide := centre + deg_to_rad(40.0)
	_report("an aim well outside the posts is left alone", kicker._goal_aim(wide).is_empty(), "")
	kicker._facing_yaw = inside                       # facing the aim: the lesser pull
	var straight := absf(angle_difference(centre, float(kicker._goal_aim(inside).yaw)))
	kicker._facing_yaw = inside + deg_to_rad(90.0)    # square to it: the bigger pull
	var square := absf(angle_difference(centre, float(kicker._goal_aim(inside).yaw)))
	_report("a kicker square-on to the aim is pulled harder", square < straight,
		"facing aim %.2f deg, square-on %.2f deg" % [rad_to_deg(straight), rad_to_deg(square)])
	_clear([kicker, ball])
	await get_tree().physics_frame


func _case_passive_take() -> void:
	var taker := _player(Tuning.Team.HOME, Vector3(0.0, 0.0, -30.0), ScriptedBrain.new())
	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	await get_tree().physics_frame
	taker.mark_caught.connect(func(_tier: Tuning.Action, legal: bool) -> void: _marks.append(legal))
	# A kick from 20 m out, coming in at chest height with nobody pressing anything.
	ball.global_position = Vector3(-3.0, 1.3, -30.0)
	ball.launch(Vector3.RIGHT, 8.0, Vector3.ZERO, null, true)
	ball._flight_origin = Vector3(-23.0, 0.0, -30.0)
	for i in 60:
		await get_tree().physics_frame
	_report("a kick that reaches a player pressing nothing is taken", taker.is_carrying(),
		"ball at %s" % ball.global_position)
	_report("and paid as a mark", _marks == [true] and taker.is_protected(), "marks %s" % [_marks])
	_clear([taker, ball])
	await get_tree().physics_frame


func _report(name: String, ok: bool, detail: String) -> void:
	if not ok:
		_failures += 1
	print("%s  %s  (%s)" % ["PASS" if ok else "FAIL", name, detail])
