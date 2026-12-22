extends Node

## Dev-only: drives the animation viewer through its tabs by pressing its real buttons, with a
## cursor drawn over each press, for screen recordings. Writes the unix start time to
## user arg --mark=<file>. Run windowed (borderless, at 0,0) and record the screen:
##   godot --path . res://scenes/dev/viewer_tour.tscn --borderless --position 0,0 -- --mark=<file>

const VIEWER := preload("res://scenes/dev/animation_viewer.tscn")
# [tab, [[button text, hold seconds], ...]]
const TOUR := [
	["LOCOMOTION", [["IDLE", 1.0], ["JOG FWD", 2.4], ["RUN FWD", 2.4], ["STRAFE L", 1.6], ["RUN FWD R", 1.8], ["IDLE", 0.8]]],
	["ACTIONS", [["KICK", 2.2], ["MARK SAFE", 2.2], ["MARK AGGRESSIVE", 2.6], ["HIT-OUT", 2.0]]],
	["CONTESTS", [["SLIDE", 3.4], ["LUNGE", 3.0], ["SMOTHER", 2.8]]],
]
## The cursor ends on BODY LAB, as if opening it (not pressed: the lab is its own recording).
const FINALE := "BODY LAB"
## --short: a timed tour for a narrated cut. [seconds after the start the press lands, button, press it?]
const SHORT := [[1.0, "JOG FWD", true], [2.2, "RUN FWD", true], [3.4, "STRAFE L", true], [4.8, "RUN FWD R", true],
	[5.4, "ACTIONS", true], [6.0, "KICK", true], [6.7, "CONTESTS", true], [7.4, "SLIDE", true], [9.6, "BODY LAB", false]]
const SHORT_END := 10.8

var _viewer: Node
var _cursor: Polygon2D


func _ready() -> void:
	var mark := ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--mark="):
			mark = arg.trim_prefix("--mark=")
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_ALWAYS_ON_TOP, true)
	DisplayServer.window_set_size(Vector2i(1600, 900))
	DisplayServer.window_set_position(Vector2i(0, 0), DisplayServer.MAIN_WINDOW_ID)
	await get_tree().create_timer(0.5).timeout
	_viewer = VIEWER.instantiate()
	add_child(_viewer)
	var layer := CanvasLayer.new()
	layer.layer = 100
	add_child(layer)
	_cursor = Polygon2D.new()
	_cursor.polygon = PackedVector2Array([Vector2(0, 0), Vector2(0, 26), Vector2(7, 20), Vector2(12, 31), Vector2(17, 29), Vector2(12, 18), Vector2(21, 18)])
	_cursor.color = Color(1, 1, 1)
	_cursor.position = Vector2(900, 500)
	layer.add_child(_cursor)
	var outline := Line2D.new()
	outline.points = _cursor.polygon
	outline.closed = true
	outline.width = 2.0
	outline.default_color = Color(0, 0, 0)
	_cursor.add_child(outline)
	for i in 60:
		await get_tree().process_frame
	if mark != "":
		var f := FileAccess.open(mark, FileAccess.WRITE)
		f.store_string(str(Time.get_unix_time_from_system()))
		f.close()
	await get_tree().create_timer(0.5).timeout
	if OS.get_cmdline_user_args().has("--short"):
		await _short_tour()
		get_tree().quit()
		return
	await get_tree().create_timer(0.5).timeout
	for page: Array in TOUR:
		await _press(String(page[0]), 0.9)
		for item: Array in page[1]:
			await _press(String(item[0]), float(item[1]))
	await _press(FINALE, 1.2, false)
	get_tree().quit()


func _find(text: String) -> Button:
	for b in _viewer.find_children("*", "Button", true, false):
		var btn := b as Button
		if btn.text == text and btn.is_visible_in_tree():
			return btn
	return null


func _press(text: String, hold: float, emit := true) -> void:
	var b := _find(text)
	if b == null:
		push_warning("tour: no button " + text)
		return
	var target := b.get_global_rect().get_center()
	var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(_cursor, "position", target, 0.45)
	await tw.finished
	await get_tree().create_timer(0.12).timeout
	if emit:
		if b.toggle_mode:
			b.button_pressed = true
		b.pressed.emit()
	await get_tree().create_timer(0.25).timeout
	print("TOUR ", text, " -> ", _viewer._player_animation.current_state(), " blend ", _viewer._current_blend)
	await get_tree().create_timer(maxf(0.0, hold - 0.25)).timeout


func _short_tour() -> void:
	var t0 := Time.get_ticks_msec()
	for ev: Array in SHORT:
		var lead := float(ev[0]) - 0.57
		var wait := lead - float(Time.get_ticks_msec() - t0) / 1000.0
		if wait > 0.0:
			await get_tree().create_timer(wait).timeout
		await _press(String(ev[1]), 0.0, bool(ev[2]))
	var rest := SHORT_END - float(Time.get_ticks_msec() - t0) / 1000.0
	if rest > 0.0:
		await get_tree().create_timer(rest).timeout
