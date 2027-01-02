extends Node3D

## Dev check for the LT marking jostle (Jostle; playtest 2027-01-02: "shoulder to
## shoulder, or ... hands in back of player, or ... back up into it and push
## back"). A kicker 30 m off lines up a kick, so there is a contest, and "me" (the
## other team, LT held) starts 2 m from an opponent on each side of him. Cases:
## the spot taken, how close, which way the body faces; that with the stick still
## nobody is walked anywhere; that pushing the stick into him moves him; that
## sprinting away lets go; and that with no contest LT leaves the body alone.
## Pass/fail is printed; exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/jostle_check.tscn --fixed-fps 60

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")
const ME := Tuning.Team.AWAY
const THEM := Tuning.Team.HOME
## The kicker is down -X, so "toward the ball" is -X.
const KICKER_AT := Vector3(-30.0, 0.0, 0.0)


class Scripted extends PlayerBrain:
	var direction := Vector3.ZERO
	var pace := 0.0
	var lt := false
	var aiming := false

	func wish_direction(_controller: PlayerController) -> Vector3:
		return direction

	func gait() -> float:
		return pace

	func wants_shepherd() -> bool:
		return lt

	func wants_kick() -> bool:
		return aiming


var _failures := 0
var _me: PlayerController
var _them: PlayerController
var _kicker: PlayerController
var _ball: Ball
var _mine: Scripted
var _theirs: Scripted
var _kicking: Scripted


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
	for spot: Array in [["beside", Vector3(0.0, 0.0, 2.0), Jostle.Spot.SIDE],
			["behind", Vector3(2.0, 0.0, 0.0), Jostle.Spot.BEHIND],
			["in front", Vector3(-2.0, 0.0, 0.0), Jostle.Spot.FRONT]]:
		await _case_spot(spot[0], spot[1], spot[2])
	await _case_push("backed in, stick into him", Vector3(-2.0, 0.0, 0.0), Vector3(1.0, 0.0, 0.0))
	await _case_push("behind, stick into him", Vector3(2.0, 0.0, 0.0), Vector3(-1.0, 0.0, 0.0))
	await _case_escape()
	await _case_no_contest()
	print("jostle_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


func _player(team: Tuning.Team, at: Vector3, brain: PlayerBrain) -> PlayerController:
	var p: PlayerController = PlayerScene.instantiate()
	p.team = team
	add_child(p)
	p.set_brain(brain)
	p.global_position = at
	return p


func _stage(offset: Vector3, aiming := true) -> void:
	_mine = Scripted.new()
	_theirs = Scripted.new()
	_kicking = Scripted.new()
	_kicking.aiming = aiming
	_kicker = _player(THEM, KICKER_AT, _kicking)
	_them = _player(THEM, Vector3.ZERO, _theirs)
	_me = _player(ME, offset, _mine)
	_ball = BallScene.instantiate()
	add_child(_ball)
	_ball.global_position = KICKER_AT + Vector3(0.0, 1.0, 0.0)
	await get_tree().physics_frame
	_kicker.give_possession(_ball)
	await _run(0.3)


func _clear() -> void:
	for n: Node in [_me, _them, _kicker, _ball]:
		n.queue_free()
	await get_tree().physics_frame


func _run(seconds: float) -> void:
	for f in int(seconds * 60.0):
		await get_tree().physics_frame


func _gap() -> float:
	return Vector2(_me.global_position.x - _them.global_position.x,
		_me.global_position.z - _them.global_position.z).length()


func _case_spot(label: String, offset: Vector3, spot: Jostle.Spot) -> void:
	await _stage(offset)
	_mine.lt = true
	await _run(1.5)
	var over := KICKER_AT - _me.global_position
	over.y = 0.0
	var facing := -_me.global_transform.basis.z
	var off_deg := rad_to_deg(facing.angle_to(over.normalized()))
	_report("%s: takes that spot" % label, _me.jostle_spot() == spot,
		"spot %s, at %s" % [Jostle.Spot.keys()[_me.jostle_spot()], _me.global_position])
	_report("%s: up against him" % label, _gap() < 0.85, "%.2f m" % _gap())
	_report("%s: faces the ball" % label, off_deg < 15.0, "%.0f deg off" % off_deg)
	var held := (_me.global_position + _them.global_position) * 0.5
	await _run(2.0)
	var drift := Vector2(held.x - (_me.global_position.x + _them.global_position.x) * 0.5,
		held.z - (_me.global_position.z + _them.global_position.z) * 0.5).length()
	_report("%s: with the stick still, nobody is walked off" % label, drift < 0.35, "%.2f m in 2 s" % drift)
	await _clear()


func _case_push(label: String, offset: Vector3, into: Vector3) -> void:
	await _stage(offset)
	_mine.lt = true
	await _run(1.5)
	var from := _them.global_position
	_mine.direction = into
	_mine.pace = 0.6
	await _run(2.0)
	var moved := (_them.global_position - from).dot(into)
	_report("%s: he is moved" % label, moved > 0.3, "%.2f m in 2 s, gap %.2f m" % [moved, _gap()])
	await _clear()


func _case_escape() -> void:
	await _stage(Vector3(0.0, 0.0, 2.0))
	_mine.lt = true
	await _run(1.5)
	_mine.direction = Vector3(0.0, 0.0, 1.0)
	_mine.pace = 1.0
	await _run(1.0)
	_report("sprinting away lets go", _gap() > 2.5 and _me.jostle_spot() == Jostle.Spot.NONE,
		"%.2f m away" % _gap())
	await _clear()


func _case_no_contest() -> void:
	await _stage(Vector3(0.0, 0.0, 2.0), false)
	_mine.lt = true
	var from := _me.global_position
	await _run(1.5)
	_report("no kick coming: LT leaves him be", _me.jostle_spot() == Jostle.Spot.NONE
		and _me.global_position.distance_to(from) < 0.2, "moved %.2f m" % _me.global_position.distance_to(from))
	await _clear()


func _report(name: String, ok: bool, detail: String) -> void:
	if not ok:
		_failures += 1
	print("%s  %s  (%s)" % ["PASS" if ok else "FAIL", name, detail])
