class_name ExportToast
extends PanelContainer

## A small notice in the top-left corner that comes and goes by itself: "MATCH
## DATA EXPORTED". Added to a screen with ExportToast.show_on(); frees itself.

const HOLD := 2.0
const FADE := 0.4


static func show_on(screen: Node, text: String) -> void:
	var layer := CanvasLayer.new()
	layer.layer = 100
	screen.add_child(layer)
	var toast := ExportToast.new()
	toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toast.position = Vector2(16.0, 16.0)
	toast.add_theme_stylebox_override(&"panel", SoftBrutalist.panel_style(Color(0.1, 0.1, 0.1, 0.88)))
	var label := SoftBrutalist.label(text, SoftBrutalist.SIZE_CAPTION, Color.WHITE,
		SoftBrutalist.WEIGHT_BOLD, SoftBrutalist.TRACK_LABEL)
	toast.add_child(label)
	layer.add_child(toast)
	toast.modulate.a = 0.0
	var tween := toast.create_tween()
	tween.tween_property(toast, "modulate:a", 1.0, FADE)
	tween.tween_interval(HOLD)
	tween.tween_property(toast, "modulate:a", 0.0, FADE)
	tween.tween_callback(layer.queue_free)
