class_name CameraAngle
extends RefCounted

## The match camera's angle steps and named presets (Settings.camera_angle),
## the sibling of CameraZoom and used the same way: every screen that sets the
## angle offers the same values and labels them the same way, and they all read
## and write the one setting, which is saved in user://settings.cfg and applied
## live (Settings.camera_angle_changed -> BroadcastCamera.angle).
##
## The angle is a percentage of the default look-down: 100% is the camera as it
## has always been, below it the lens sits lower and looks closer to level,
## above it the lens rises and looks down more steeply (see BroadcastCamera.
## angle for what that moves in each mode). Steps grow with the value so each
## click looks about the same size. 2026-12-28.

const STEPS := [0.4, 0.6, 0.8, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5]
const PRESETS := [
	{"name": "LOW", "angle": 0.6},
	{"name": "STANDARD", "angle": 1.0},
	{"name": "HIGH", "angle": 1.5},
	{"name": "OVERHEAD", "angle": 2.5},
]


## Index of the step nearest `angle`.
static func index_of(angle: float) -> int:
	var best := 0
	for i in STEPS.size():
		if absf(float(STEPS[i]) - angle) < absf(float(STEPS[best]) - angle):
			best = i
	return best


## The angle `step` clicks from `angle` (clamped at the ends; `wrap` goes round).
static func stepped(angle: float, step: int, wrap := false) -> float:
	var i := index_of(angle) + step
	if wrap:
		i = posmod(i, STEPS.size())
	return float(STEPS[clampi(i, 0, STEPS.size() - 1)])


## The next named preset after `angle` (wrapping), for one-button cycling.
static func next_preset(angle: float) -> float:
	for preset: Dictionary in PRESETS:
		if float(preset.angle) > angle + 0.001:
			return float(preset.angle)
	return float(PRESETS[0].angle)


## "HIGH 150%" on a preset, "125%" between them.
static func label(angle: float) -> String:
	for preset: Dictionary in PRESETS:
		if is_equal_approx(float(preset.angle), angle):
			return "%s %d%%" % [preset.name, roundi(angle * 100.0)]
	return "%d%%" % roundi(angle * 100.0)


## Every step as a label, for a row that cycles options.
static func labels() -> Array[String]:
	var out: Array[String] = []
	for a: float in STEPS:
		out.append(label(a))
	return out
