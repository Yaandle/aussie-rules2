class_name CallForBallCue
extends CanvasLayer

## Call-for-ball indicator (6V, playtest note: "when a player calls for the
## ball in single-player control, draw three small lines under them, like
## / | \"). Three rays fanning down from just under the caller's feet, on
## screen, for DURATION after the call. FullGame._call_for_ball shows it for
## every call, heard or not, the same as the ring's flash: the shout happened
## either way.
##
## 2026-12-28 pass ("improve the quality / fidelity of the call for ball icon",
## before a Career playtest on the 3rd-person camera): the first version was
## three 14 px strokes with a hard 2 px outline, which read as a flicker of
## black and white stripes and did not grow with the player. Now:
##   * each ray is a tapered capsule (round at both ends, thicker at the root),
##     filled and edged with an anti-aliased outline, over a soft shadow, so it
##     stays legible on mown stripes, the white lines and the sky alike;
##   * the whole cue is sized from the caller's height on screen (feet to
##     head), so it is as big as the player is in 3rd person and does not
##     swamp the far FULL_SIDE view (MIN_SCALE .. MAX_SCALE);
##   * it springs out (the middle ray first, the outer two a beat later, each
##     overshooting a little before it settles), breathes while it holds, then
##     drifts down and fades.
## Still drawn in screen space, like the other CanvasLayer cues, and still one
## call: show_for(player).

const DURATION := 0.95
const FADE := 0.3                ## s at the end it fades (and drifts) over
const POP := 0.16                ## s a ray takes to spring out
const STAGGER := 0.05            ## s the outer rays start after the middle one
const REF_HEIGHT := 250.0        ## on-screen px of player height at which the cue is drawn at 1x
const MIN_SCALE := 0.6
const MAX_SCALE := 1.7
const GAP := 13.0                ## px below the feet the rays start (at 1x)
const LENGTH := 32.0             ## px, root to tip
const SPREAD_DEG := 40.0         ## the outer two rays lean
const ROOT_RADIUS := 4.6         ## px half-width at the root
const TIP_RADIUS := 3.0          ## and at the tip
const OUTLINE := 2.0             ## px of ink around each ray
const SHADOW_OFFSET := Vector2(0.0, 3.5)
const BREATH := 0.04             ## fraction the rays swell and shrink by while held
const DRIFT := 8.0               ## px the cue sinks over its fade
const COLOUR := Color("#F7F2E8")
const CAP_POINTS := 8            ## segments in each rounded end

var _target: Node3D = null
var _time := 0.0
var _canvas: Control


func _ready() -> void:
	layer = 5
	_canvas = Control.new()
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.draw.connect(_draw_cue)
	add_child(_canvas)


func show_for(player: Node3D) -> void:
	_target = player
	_time = DURATION
	_canvas.queue_redraw()


func _process(delta: float) -> void:
	if _time <= 0.0:
		return
	_time = maxf(0.0, _time - delta)
	_canvas.queue_redraw()


## Springs from 0 to 1 over POP with a small overshoot (ease-out-back), 0 before
## `delay` has passed.
static func _spring(age: float, delay: float) -> float:
	var p := clampf((age - delay) / POP, 0.0, 1.0)
	if p <= 0.0:
		return 0.0
	var c1 := 1.70158
	var c3 := c1 + 1.0
	return 1.0 + c3 * pow(p - 1.0, 3.0) + c1 * pow(p - 1.0, 2.0)


## A rounded, tapered bar from `from` (radius r0) to `to` (radius r1), as one
## convex polygon: a half circle round each end.
static func _capsule(from: Vector2, to: Vector2, r0: float, r1: float) -> PackedVector2Array:
	var axis := (to - from).normalized()
	var normal := Vector2(-axis.y, axis.x)
	var points := PackedVector2Array()
	for i in CAP_POINTS + 1:
		var a := PI * float(i) / CAP_POINTS
		points.append(to + (normal * cos(a) + axis * sin(a)) * r1)
	for i in CAP_POINTS + 1:
		var a := PI * float(i) / CAP_POINTS
		points.append(from + (-normal * cos(a) - axis * sin(a)) * r0)
	return points


func _draw_cue() -> void:
	if _time <= 0.0 or _target == null or not is_instance_valid(_target):
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var feet := _target.global_position
	if camera.is_position_behind(feet):
		return
	var at := camera.unproject_position(feet)
	var head := feet + Vector3.UP * 1.85
	var height := absf(camera.unproject_position(head).y - at.y) \
		if not camera.is_position_behind(head) else REF_HEIGHT
	var size := clampf(height / REF_HEIGHT, MIN_SCALE, MAX_SCALE)

	var age := DURATION - _time
	var alpha := clampf(_time / FADE, 0.0, 1.0)
	var sink := (1.0 - alpha) * DRIFT * size
	var breath := 1.0 + BREATH * sin(age * TAU * 2.2) * clampf(age / POP, 0.0, 1.0)
	var ink := Color(SoftBrutalist.INK, alpha)
	var fill := Color(COLOUR, alpha)
	var shade := Color(0.0, 0.0, 0.0, 0.30 * alpha)
	var halo := Color(0.0, 0.0, 0.0, 0.10 * alpha)
	var root := at + Vector2(0.0, sink)

	# The middle ray first, the outer two a beat after it.
	for lean: float in [0.0, -SPREAD_DEG, SPREAD_DEG]:
		var spring := _spring(age, 0.0 if lean == 0.0 else STAGGER)
		if spring <= 0.0:
			continue
		var a := deg_to_rad(lean)
		# Down the screen is +y; a negative lean goes down-left, a "/".
		var dir := Vector2(sin(a), cos(a))
		var from := root + dir * GAP * size
		var to := root + dir * (GAP + LENGTH * spring * breath) * size
		var polygon := _capsule(from, to, ROOT_RADIUS * size, TIP_RADIUS * size)
		# Shadow: the shape pushed down a little, with a wider faint halo round it.
		var shadow := PackedVector2Array()
		for point in polygon:
			shadow.append(point + SHADOW_OFFSET * size)
		_canvas.draw_colored_polygon(shadow, shade)
		_canvas.draw_polyline(_closed(shadow), halo, (OUTLINE * 3.0) * size, true)
		# The ray: fill, then an anti-aliased edge that also hides the polygon's jaggies.
		_canvas.draw_colored_polygon(polygon, fill)
		_canvas.draw_polyline(_closed(polygon), ink, OUTLINE * size, true)


static func _closed(points: PackedVector2Array) -> PackedVector2Array:
	var line := points.duplicate()
	line.append(points[0])
	return line
