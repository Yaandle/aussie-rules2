extends Node3D

## Headless check for ballistic air steering (2026-12-23 playtest: a player
## leaping for a mark "runs in the air" and pivots like a helicopter). A sprinter
## leaves the ground and the stick is pushed the opposite way for half a second:
##  1. his horizontal speed is kept (no braking, no hover) and his direction has
##     bent by only AIR_ACCELERATION's worth, nowhere near a reversal;
##  2. the same push on the ground does reverse him (the check is not vacuous);
##  3. with AIR_BALLISTIC off the old behaviour comes back (the switch works).
## Pass/fail is printed per case; exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/air_steer_check.tscn --fixed-fps 60

const PlayerScene := preload("res://scenes/player/player.tscn")


class StickBrain extends PlayerBrain:
	var wish := Vector3.ZERO

	func wish_direction(_c: PlayerController) -> Vector3:
		return wish

	func gait() -> float:
		return 1.0


var _failures := 0


func _ready() -> void:
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200.0, 1.0, 120.0)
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
	await _case(true, true)
	await _case(true, false)
	await _case(false, true)
	print("air_steer_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


func _wait(frames: int) -> void:
	for i in frames:
		await get_tree().physics_frame


## Sprint +x, then (leave the ground if `jump`) push -x for 30 frames.
func _case(ballistic: bool, jump: bool) -> void:
	Tuning.AIR_BALLISTIC = ballistic
	var brain := StickBrain.new()
	var p: PlayerController = PlayerScene.instantiate()
	p.team = Tuning.Team.HOME
	add_child(p)
	p.set_brain(brain)
	p.global_position = Vector3(-40.0, 0.0, 0.0)
	p.face_toward(Vector3.RIGHT * 100.0)
	p._heading = Vector3.RIGHT
	await _wait(10)
	brain.wish = Vector3.RIGHT
	await _wait(150)   # up to speed
	var v0 := Vector2(p.velocity.x, p.velocity.z).length()
	if jump:
		p._pending_jump_speed = 4.5
		await _wait(8)   # off the ground and past the delay
	brain.wish = Vector3.LEFT
	await _wait(30)
	var v1 := Vector2(p.velocity.x, p.velocity.z)
	var kept := v1.length() / maxf(v0, 0.01)
	var still_forward := v1.x > 0.0
	var label := "%s, %s" % ["ballistic" if ballistic else "switch off", "in the air" if jump else "on the ground"]
	if ballistic and jump:
		_report("%s: speed kept (%.0f%% of %.1f) and still heading forward" % [label, kept * 100.0, v0],
			kept > 0.9 and still_forward and not p.is_on_floor(), "v=%s air=%.2f" % [v1, p._air_time])
	elif jump:
		_report("%s: the old steering reverses him" % label, not still_forward or kept < 0.6, "v=%s" % v1)
	else:
		_report("%s: reverses him" % label, not still_forward or kept < 0.6, "v=%s" % v1)
	p.queue_free()
	Tuning.AIR_BALLISTIC = true
	await _wait(2)


func _report(label: String, ok: bool, detail: String) -> void:
	print("  %s %s%s" % ["PASS" if ok else "FAIL", label, "" if ok else "  (" + detail + ")"])
	if not ok:
		_failures += 1
