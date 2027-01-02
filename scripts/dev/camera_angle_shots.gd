extends Control

## Dev tool (2026-12-28): the match camera's ANGLE option, side by side. A grid of
## CameraModePreview renders (the same component the Career and Full Game pregame
## screens show), one column per angle, 3RD PERSON on the top row and FULL-SIDE
## on the bottom, written to one PNG. Windowed only (a renderer is needed).
##
##   godot --path . res://scenes/dev/camera_angle_shots.tscn -- --out=<file.png> \
##       [--angles=0.4,1.0,2.5] [--cell=560x315] [--zoom=1.0] [--field=park|bush|regional|stadium] [--wait=2.5]
##
## Nothing is saved: Settings is only changed in memory.

var _cell := Vector2i(560, 315)

var _out := ""
var _angles: Array[float] = [0.4, 1.0, 2.5]
var _zoom := 1.0
var _wait := 2.5
var _t := 0.0
var _done := false


func _ready() -> void:
	var field := "park"
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"out": _out = kv[1]
			"zoom": _zoom = float(kv[1])
			"wait": _wait = float(kv[1])
			"cell":
				var wh := kv[1].split("x")
				_cell = Vector2i(int(wh[0]), int(wh[1]))
			"field": field = kv[1]
			"angles":
				_angles.clear()
				for part in kv[1].split(","):
					_angles.append(float(part))
	if _out.is_empty():
		push_error("camera_angle_shots: --out=<file.png> is required")
		get_tree().quit(1)
		return
	match field:
		"bush": Settings.field_style = Settings.FieldStyle.OVAL_1
		"regional": Settings.field_style = Settings.FieldStyle.REGIONAL
		"stadium": Settings.field_style = Settings.FieldStyle.SMALL_STADIUM
		_: Settings.field_style = Settings.FieldStyle.CLASSIC
	var bg := ColorRect.new()
	bg.color = Color("#2b2b2b")
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	for row in 2:
		for col in _angles.size():
			var preview := CameraModePreview.new()
			preview.mode = BroadcastCamera.Mode.CHASE if row == 0 else BroadcastCamera.Mode.FULL_SIDE
			preview.zoom = _zoom
			preview.angle = _angles[col]
			preview.position = Vector2(col * _cell.x, row * _cell.y)
			preview.size = Vector2(_cell)
			add_child(preview)
			var tag := Label.new()
			tag.text = "%s  %s" % ["3RD PERSON" if row == 0 else "FULL-SIDE", CameraAngle.label(_angles[col])]
			tag.position = preview.position + Vector2(8, 4)
			tag.add_theme_color_override(&"font_color", Color.WHITE)
			tag.add_theme_color_override(&"font_outline_color", Color.BLACK)
			tag.add_theme_constant_override(&"outline_size", 6)
			add_child(tag)
	get_window().size = Vector2i(_cell.x * _angles.size(), _cell.y * 2)
	get_window().content_scale_size = get_window().size


func _process(delta: float) -> void:
	_t += delta
	if _t < _wait or _done:
		return
	_done = true
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(_out)
	get_tree().quit()
