extends Node

## Dev-only: opens the Body Lab or the Ragdoll Lab and presses a few of its real buttons with a drawn
## cursor, for screen recordings (see viewer_tour.gd). User args: --lab=body|ragdoll --mark=<file>.

const SCENES := {"body": "res://scenes/dev/body_lab.tscn", "ragdoll": "res://scenes/dev/physics_ragdoll_lab.tscn"}
# [button text, seconds to hold after]
const STEPS := {
	"body": [["COM", 0.7], ["SUPPORT", 0.7], ["RESTART", 6.0]],
	"ragdoll": [["TACKLE", 5.5]],
}

var _lab: Node
var _cursor: Polygon2D


func _ready() -> void:
	var which := "body"
	var mark := ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--lab="):
			which = arg.trim_prefix("--lab=")
		elif arg.begins_with("--mark="):
			mark = arg.trim_prefix("--mark=")
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_ALWAYS_ON_TOP, true)
	DisplayServer.window_set_size(Vector2i(1600, 900))
	DisplayServer.window_set_position(Vector2i(0, 0), DisplayServer.MAIN_WINDOW_ID)
	await get_tree().create_timer(0.5).timeout
	_lab = (load(SCENES[which]) as PackedScene).instantiate()
	add_child(_lab)
	var layer := CanvasLayer.new()
	layer.layer = 100
	layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(layer)
	_cursor = Polygon2D.new()
	_cursor.polygon = PackedVector2Array([Vector2(0, 0), Vector2(0, 26), Vector2(7, 20), Vector2(12, 31), Vector2(17, 29), Vector2(12, 18), Vector2(21, 18)])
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
	await get_tree().create_timer(1.2).timeout
	for step: Array in STEPS[which]:
		await _press(String(step[0]), float(step[1]))
	get_tree().quit()


func _find(text: String) -> Button:
	for b in _lab.find_children("*", "Button", true, false):
		var btn := b as Button
		if btn.text == text and btn.is_visible_in_tree():
			return btn
	return null


func _press(text: String, hold: float) -> void:
	var b := _find(text)
	if b == null:
		push_warning("lab tour: no button " + text)
		await get_tree().create_timer(hold).timeout
		return
	var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(_cursor, "position", b.get_global_rect().get_center(), 0.45)
	await tw.finished
	await get_tree().create_timer(0.12).timeout
	if b.toggle_mode:
		b.button_pressed = true
	b.pressed.emit()
	await get_tree().create_timer(hold).timeout
