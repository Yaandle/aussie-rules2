extends Node3D

## Dev-only headless probe of the Aggressive mark's leap (Y), for the jump
## pass of 2026-12-08. A player runs at a set pace, commits the leap
## (PlayerController._begin_aggressive_mark, the same call a Y press makes
## once the ball is in range) and the probe records what the body does:
## the peak and when it comes, the air time, the pace kept in the air and on
## landing, and how long until the player is moving at their old pace again
## (the dead time a jump costs). Prints one row per run pace.
##
##   godot --headless --path . res://scenes/dev/jump_probe.tscn --fixed-fps 60
##
## Numbers only: nothing is graded. Compare before and after a change.

const PlayerScene := preload("res://scenes/player/player.tscn")
const PACES := [0.0, 4.8, 8.4]
const FRAMES := 150


class RunBrain extends PlayerBrain:
	var pace := 0.0

	func wish_direction(_controller: PlayerController) -> Vector3:
		return Vector3.FORWARD if pace > 0.1 else Vector3.ZERO

	func gait() -> float:
		return 1.0 if pace > 6.0 else 0.5


func _ready() -> void:
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200.0, 1.0, 200.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	add_child(floor_body)
	for pace: float in PACES:
		await _run(pace)
	get_tree().quit()


func _run(pace: float) -> void:
	var p: PlayerController = PlayerScene.instantiate()
	add_child(p)
	p.global_position = Vector3(0.0, 0.0, 60.0)
	var brain := RunBrain.new()
	brain.pace = pace
	p.set_brain(brain)
	# Run up to the pace first.
	for i in 150:
		await get_tree().physics_frame
	var pre := Vector2(p.velocity.x, p.velocity.z).length()
	p._begin_aggressive_mark()
	var peak := 0.0
	var peak_t := 0.0
	var land_t := -1.0
	var land_speed := 0.0
	var free_t := -1.0
	var recover_t := -1.0
	var air_min := pre
	var left := false
	for f in FRAMES:
		await get_tree().physics_frame
		var t := float(f + 1) / 60.0
		var h := p.global_position.y
		if h > peak:
			peak = h
			peak_t = t
		var s := Vector2(p.velocity.x, p.velocity.z).length()
		if not p.is_on_floor():
			left = true
			air_min = minf(air_min, s)
		elif left and land_t < 0.0:
			land_t = t
			land_speed = s
		if left and free_t < 0.0 and p._action == Tuning.Action.NONE and land_t >= 0.0:
			free_t = t
		if land_t >= 0.0 and recover_t < 0.0 and s >= pre * 0.9 - 0.01:
			recover_t = t
	print("jump  pace %.1f (held %.1f) | peak %.2f m at %.2f s | air %.2f s | pace in air min %.1f, on landing %.1f | action free at %.2f s | back to 90%% pace at %.2f s" % [
		pace, pre, peak, peak_t, land_t, air_min, land_speed, free_t, recover_t])
	p.queue_free()
	await get_tree().physics_frame
