class_name CareerButton
extends RefCounted

## The Career screens' flat tile button: an icon and a label on a tan (or
## green, or outlined) card, with real Control focus so a keyboard or pad
## can reach it. The Dashboard grew this as a private builder; the Season
## Summary and the Retirement screen need the same control in more colours,
## so it lives here. (The Dashboard keeps its own copy: its look is the
## reference and nothing here changes it.)
##
## Look by `kind`:
##   TAN     the Dashboard's tile: PANEL fill, dark ink, green stroke on focus
##   GREEN   the primary action (START SEASON, START MATCH): POSITIVE fill,
##           white ink, white stroke on focus
##   GHOST   a secondary or serious action (RETIRE): dark fill, tan outline
##   LOCKED  not built yet: dimmed, a lock icon, still focusable so the pad
##           can land on it and read why, and `on_pressed` still fires
##           (the caller shows "coming soon")
##
## The returned Panel carries its label as meta "label" and its icon as
## meta "icon" so the caller can retitle it (a locked button's flash).

enum Kind { TAN, GREEN, GHOST, LOCKED }

const DEFAULT_SIZE := Vector2(200.0, 48.0)
const ICON_SIZE := 20.0


static func build(text: String, icon_name: StringName, on_pressed: Callable,
		size := DEFAULT_SIZE, kind: Kind = Kind.TAN) -> Panel:
	var panel := Panel.new()
	panel.custom_minimum_size = size
	panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN

	var fill := CareerTheme.PANEL
	var ink := CareerTheme.PANEL_TEXT
	var edge := Color(0.0, 0.0, 0.0, 0.0)
	var edge_width := 0
	var focus_edge := CareerTheme.POSITIVE
	var focus_width := 2
	match kind:
		Kind.GREEN:
			fill = CareerTheme.POSITIVE
			ink = CareerTheme.TEXT
			edge = Color.BLACK
			edge_width = 3
			focus_edge = CareerTheme.TEXT
			focus_width = 3
		Kind.GHOST:
			fill = CareerTheme.BACKGROUND
			ink = CareerTheme.PANEL
			edge = CareerTheme.PANEL
			edge_width = 2
			focus_edge = CareerTheme.TEXT
			focus_width = 3
		Kind.LOCKED:
			fill = CareerTheme.PANEL.darkened(0.45)
			ink = Color(CareerTheme.PANEL_TEXT, 0.62)
			focus_edge = CareerTheme.TEXT_MUTED
	var idle := CareerTheme.panel_style(fill, edge, edge_width)
	var lit := CareerTheme.panel_style(fill.lightened(0.1), focus_edge, focus_width)
	panel.add_theme_stylebox_override(&"panel", idle)
	panel.add_theme_stylebox_override(&"focus", StyleBoxEmpty.new())

	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if kind != Kind.LOCKED \
		else Control.CURSOR_FORBIDDEN
	panel.focus_mode = Control.FOCUS_ALL
	panel.gui_input.connect(func(event: InputEvent) -> void:
		if (event is InputEventMouseButton and event.pressed \
				and event.button_index == MOUSE_BUTTON_LEFT) or event.is_action_pressed(&"confirm"):
			panel.accept_event()
			on_pressed.call())
	panel.mouse_entered.connect(func() -> void:
		panel.add_theme_stylebox_override(&"panel", lit))
	panel.mouse_exited.connect(func() -> void:
		if not panel.has_focus():
			panel.add_theme_stylebox_override(&"panel", idle))
	panel.focus_entered.connect(func() -> void:
		panel.add_theme_stylebox_override(&"panel", lit))
	panel.focus_exited.connect(func() -> void:
		panel.add_theme_stylebox_override(&"panel", idle))

	var row := HBoxContainer.new()
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 14.0
	row.offset_right = -14.0
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override(&"separation", 10)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(row)

	var shown_icon: StringName = &"lock" if kind == Kind.LOCKED else icon_name
	if not shown_icon.is_empty():
		var icon := UIIcon.new()
		icon.icon_name = shown_icon
		icon.custom_minimum_size = Vector2(ICON_SIZE, ICON_SIZE)
		icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		icon.line_colour = ink
		row.add_child(icon)
		panel.set_meta(&"icon", icon)
	var label := CareerTheme.label(text, SoftBrutalist.SIZE_LABEL, ink, SoftBrutalist.WEIGHT_BOLD)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)
	panel.set_meta(&"label", label)
	return panel


## A small tag-style chip you can press: the Season Summary's outcome chips.
## Wraps build() at a chip's size, with `text` upper-cased and tracked.
static func chip(text: String, on_pressed: Callable, good: bool) -> Panel:
	var panel := build(text.to_upper(), &"", on_pressed, Vector2(0.0, 34.0),
		Kind.GREEN if good else Kind.TAN)
	var label: Label = panel.get_meta(&"label")
	# Width from the text: a chip hugs its label (Panel won't size itself).
	var font := label.get_theme_font(&"font")
	var font_size := label.get_theme_font_size(&"font_size")
	var width := font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	panel.custom_minimum_size.x = ceilf(width) + 44.0
	return panel


## Walks focus top-to-bottom through `column` and pins the ends so a pad
## cannot wander off to a control behind an overlay.
static func link_column(column: Array) -> void:
	for i in column.size():
		var control: Control = column[i]
		var above: Control = column[maxi(i - 1, 0)]
		var below: Control = column[mini(i + 1, column.size() - 1)]
		control.focus_neighbor_top = control.get_path_to(above)
		control.focus_neighbor_bottom = control.get_path_to(below)
