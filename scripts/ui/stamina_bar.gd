extends CanvasLayer

## The controlled player's stamina, bottom-centre (Tuning's "Stamina"). The
## filled part is what he has; the striped part at the right is what the match
## has taken off him and only a break gives a little back. Out of puff the
## fill turns red and says so: he can only jog until it clears.
##
## Faint while he is completely fresh, so it stays out of the way until it has
## something to say. FullGame hands it the player on every switch; none (a
## tool that drives both sides with the AI) hides it.

const BAR_SIZE := Vector2(240.0, 10.0)
const BOTTOM_MARGIN := 22.0
const LOW := 0.25
const FRESH_ALPHA := 0.45

var player: PlayerController

var _bar: Control


func _ready() -> void:
	_bar = Control.new()
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_bar.offset_left = -BAR_SIZE.x * 0.5
	_bar.offset_right = BAR_SIZE.x * 0.5
	_bar.offset_top = -BOTTOM_MARGIN - BAR_SIZE.y
	_bar.offset_bottom = -BOTTOM_MARGIN
	_bar.draw.connect(_draw_bar)
	add_child(_bar)


func _process(_delta: float) -> void:
	_bar.visible = is_instance_valid(player) and GameState.phase != GameState.Phase.FINISHED
	if not _bar.visible:
		return
	var fresh := player.stamina > 0.999 and player.stamina_cap > 0.999
	_bar.modulate.a = FRESH_ALPHA if fresh else 1.0
	_bar.queue_redraw()


func _draw_bar() -> void:
	# He can be taken away between the redraw being asked for and it happening.
	if not is_instance_valid(player):
		return
	var full := Rect2(Vector2.ZERO, BAR_SIZE)
	_bar.draw_rect(full.grow(2.0), Color(SoftBrutalist.PANEL, 0.85))
	var colour := Color("#8BC896")
	if player.winded:
		colour = Color("#C24A3F")
	elif player.stamina < LOW:
		colour = Color("#F2C230")
	_bar.draw_rect(Rect2(0.0, 0.0, BAR_SIZE.x * player.stamina, BAR_SIZE.y), colour)
	var lost_from := BAR_SIZE.x * player.stamina_cap
	var x := lost_from + 3.0
	while x < BAR_SIZE.x:
		_bar.draw_line(Vector2(x, BAR_SIZE.y), Vector2(minf(x + 4.0, BAR_SIZE.x), 0.0),
			Color(SoftBrutalist.LINE, 0.9), 1.5)
		x += 6.0
	_bar.draw_rect(full.grow(2.0), SoftBrutalist.INK, false, 1.0)
	var label := "OUT OF PUFF" if player.winded else "STAMINA"
	var font := ThemeDB.fallback_font
	var at := Vector2(0.0, -7.0)
	_bar.draw_string_outline(font, at, label, HORIZONTAL_ALIGNMENT_CENTER, BAR_SIZE.x, 12, 4,
		SoftBrutalist.INK)
	_bar.draw_string(font, at, label, HORIZONTAL_ALIGNMENT_CENTER, BAR_SIZE.x, 12,
		SoftBrutalist.PANEL)
