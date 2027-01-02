class_name StandCamera
extends Camera3D

## CAM 1: the broadcast camera on the deck over the regional north stand,
## operated the way a real one is (2026-12-24). It stays on its tripod and pans,
## tilts and zooms to keep the ball framed; the model's head turns and tips
## with it.
## Not part of the game's camera rig: scripts/dev/stand_cam.gd puts it in.

## Metres of ground the frame holds across at the ball. A fast or high ball
## (a kick) opens it out, up to WIDTH_MAX. Unplaytested feel guesses.
const WIDTH := 42.0
const WIDTH_MAX := 62.0
const PAN_STIFFNESS := 10.0    ## critically damped spring, 1/s^2
const ZOOM_RATE := 1.1
const TILT_DOWN := 0.12        ## of the vertical field of view
const TILT_LIMIT := 0.3        ## radians the model's head will tip either way
## The lens from the pan axis while the head faces +Z (the model's own shape,
## assets/blender/scripts/build_broadcast_camera.py).
const LENS_OFFSET := Vector3(0.0, 0.39, 0.92)

var ball: Ball = null
## The model's head (BroadcastCameraHead), turned to match the pan, and its
## child on the tilt drum (BroadcastCameraTilt), tipped to match the aim.
var head: Node3D = null
var tilt: Node3D = null

var _pivot := Vector3.ZERO
var _aim := Vector3.ZERO
var _aim_vel := Vector3.ZERO
var _width := WIDTH
var _primed := false


func setup(pan_axis: Vector3) -> void:
	_pivot = pan_axis
	near = 0.3
	far = 1500.0


func _target() -> Vector3:
	var p := ball.global_position if ball != null else Vector3.ZERO
	var reach_x := Tuning.FIELD_HALF_LENGTH + 4.0
	var reach_z := Tuning.FIELD_HALF_WIDTH + 4.0
	return Vector3(clampf(p.x, -reach_x, reach_x), 0.8 + clampf(p.y, 0.0, 14.0) * 0.45,
		clampf(p.z, -reach_z, reach_z))


## One operator tick. Call every frame, whether or not this lens is the live one.
func operate(delta: float) -> void:
	var target := _target()
	if not _primed:
		_aim = target
		_primed = true
	_aim_vel += ((target - _aim) * PAN_STIFFNESS - _aim_vel * 2.0 * sqrt(PAN_STIFFNESS)) * delta
	_aim += _aim_vel * delta
	var yaw := atan2(_aim.x - _pivot.x, _aim.z - _pivot.z)
	global_position = _pivot + Basis(Vector3.UP, yaw) * LENS_OFFSET
	look_at(_aim)
	# Tilted a touch under the ball, as an operator frames it: more ground, less sky.
	rotate_object_local(Vector3.RIGHT, -deg_to_rad(fov * TILT_DOWN))
	if head != null:
		head.global_rotation = Vector3(0.0, yaw, 0.0)
	if tilt != null:
		var flat := Vector2(_aim.x - _pivot.x, _aim.z - _pivot.z).length()
		var drum := head.global_position.y if head != null else _pivot.y
		# The lens points +Z, so a positive turn about X tips it down.
		tilt.rotation.x = clampf(atan2(drum - _aim.y, maxf(flat, 1.0)), -TILT_LIMIT, TILT_LIMIT)
	var speed := ball.linear_velocity.length() if ball != null else 0.0
	var height := ball.global_position.y if ball != null else 0.0
	var wanted := clampf(WIDTH + speed * 0.6 + maxf(height - 2.0, 0.0) * 1.5, WIDTH, WIDTH_MAX)
	_width = lerpf(_width, wanted, 1.0 - exp(-ZOOM_RATE * delta))
	var size := get_viewport().get_visible_rect().size
	var half_w := _width * 0.5 / maxf(global_position.distance_to(_aim), 1.0)
	fov = rad_to_deg(2.0 * atan(half_w * size.y / size.x))
