class_name CareerCharacterScreen
extends Node

## Career mode's character creation screen — reached from the main menu's
## CAREER card when there's no career yet, and from the Dashboard's New
## Career. Visually the same "retro windowed console" shell as
## character_screen.gd (reuses CharacterBackdrop/RetroWindow/StatRow/
## ActionButton/UIStyle directly, no duplication of those), but its own
## script/scene: the draft here binds to CareerProfile instead of
## CharacterProfile.
##
## 2026-12-23 pass ("the normal character screen in the main menu looks
## slightly better: better icons, slightly better spacing"): this card now
## has that screen's own anatomy instead of a cousin of it. A tab strip under
## the title (PLAYER, then ATTRIBUTES when editing, then APPEARANCE; Tab / Y or
## a click moves between them) replaces the CUSTOMISE PLAYER button that
## floated on the turf, and the rows are the main screen's StatRows at its
## spacing, with a rule over the footer button and the same hint strip under
## the card. Rows have icons of their own (NAME a figure, POSITION the pitch,
## NUMBER a guernsey, KICKING FOOT a boot, DIFFICULTY rising bars) where
## POSITION, NUMBER and DIFFICULTY used to share one sliders glyph, and the
## attribute bars show the league's cap (squares past it are dots).
##
## docs/CAREER_AUDIT.md Phase 6 (playtest brief): the PLAYER tab asks only for
## NAME, POSITION, NUMBER and KICKING FOOT — no attribute rows, because
## attributes are earned now — then, when creating, DIFFICULTY, Easy or Hard,
## which sets where every attribute starts (CareerProfile.start_level(): one
## square on Easy, none on Hard) and is fixed for the career. HEIGHT is its own
## row when creating (cm, 165-205, fixed for the career), the preview resizes as
## you change it, and it no longer follows POSITION (2026-12-28).
##
## The APPEARANCE tab swaps in that screen's own CUSTOMISE_ROWS (model and kit
## colours, from its SWATCHES) and eases the camera in; leaving it eases back.
## The kit is Career's own (CareerProfile's colour fields), which TeamKit
## already uses in Career matches.
##
## The player stands in the middle of the right third of the screen
## (CharacterBackdrop.subject_screen_x). Creating, that is Field 2, the bush
## oval; editing, it's the ground of the league you're in
## (CharacterBackdrop.follow_career_field).
##
## CONFIRM writes the draft to CareerProfile and calls its start_career()
## (start levels, an 18-player roster with this character spliced into
## their POSITION's slot, a season, persisted), then launches the Career
## Dashboard.
##
## `edit_mode` (Phase 7) makes this the Dashboard's EDIT YOUR PLAYER page —
## the same script on a second scene, so the two can't drift apart. Same
## tabs, plus ATTRIBUTES: the five trainable attributes as bars, where →
## spends one of CareerProfile.upgrades_available on a square (up to
## attribute_cap() for the league) and ← takes back only a square added on
## this visit. Difficulty is fixed once a career starts, so it's in the
## subtitle, read only. SAVE commits: a new POSITION moves your roster entry
## (CareerProfile.set_position(); your height stays), a new
## NUMBER swaps with whoever wore it (set_number()). Leaving without SAVE
## drops the draft. This page replaces the pregame screen's YOUR POSITION.
##
## 2026-12-25 (injuries, player health and recovery): in edit mode the PLAYER tab
## ends with HEALTH (the body's % as a bar, INJURED when there is an injury) and
## a RECOVERY row under it. Enter or a click on either opens the Recovery card
## over this one: the week's treatments (ice bath, massage, physio, injection,
## surgery: CareerHealth.TREATMENTS) with what each costs in hours and gives
## back, the hours left this week, and why one is out of reach. A treatment is
## used the moment it is picked (CareerProfile.treat()), not on SAVE, since the
## hours are spent. The rows are a column under HEALTH rather than a chip beside
## it: the StatRow's bar and value columns leave no room for a button.

## `kind` picks how _nudge()/_activate()/_row_value_text() treat the row:
## "text" (NAME, edited via a hidden LineEdit — see _build_name_edit),
## "role" (cycles TeamFormation.Role), "int" (NUMBER, ±1 clamped 1..99),
## "foot" (two-value LEFT/RIGHT toggle), "difficulty" (EASY/HARD), "attr" (a
## level, spent with upgrades). The APPEARANCE rows are
## CharacterScreen.CUSTOMISE_ROWS ("model" and "swatch" kinds).
const ATTRIBUTE_ROWS := [
	{"key": "speed", "icon": &"speed", "name": "SPEED", "kind": "attr", "format": "%.2f m/s"},
	{"key": "jump", "icon": &"jump", "name": "JUMPING", "kind": "attr", "format": "%.2fx"},
	{"key": "kick_power", "icon": &"kick", "name": "KICKING POWER", "kind": "attr", "format": "%.2fx"},
	{"key": "kick_accuracy", "icon": &"accuracy", "name": "KICKING ACCURACY", "kind": "attr",
		"format": "%.0f%%"},
	{"key": "agility", "icon": &"agility", "name": "AGILITY", "kind": "attr", "format": "%.2fx"},
]

const PLAYER_ROWS := [
	{"key": "player_name", "icon": &"figure", "name": "NAME", "kind": "text", "bar": false},
	{"key": "position", "icon": &"pitch", "name": "POSITION", "kind": "role", "bar": false},
	{"key": "number", "icon": &"jersey", "name": "NUMBER", "kind": "int", "bar": false},
	{"key": "foot", "icon": &"foot", "name": "KICKING FOOT", "kind": "foot", "bar": false},
]
const DIFFICULTY_ROW := {"key": "difficulty", "icon": &"bars", "name": "DIFFICULTY",
	"kind": "difficulty", "bar": false}
## Creating only: how tall you are, fixed for the career. Not an edit-mode row (the
## card is already six rows there), where your height is named in POSITION's caption.
const HEIGHT_ROW := {"key": "height", "icon": &"height", "name": "HEIGHT", "kind": "height",
	"bar": false}

## Edit mode only, after the rows above: the body, and the way into the Recovery card.
const HEALTH_ROW := {"key": "health", "icon": &"health", "name": "HEALTH", "kind": "health", "bar": true}
const RECOVERY_ROW := {"key": "recovery", "icon": &"physio", "name": "RECOVERY", "kind": "recovery",
	"bar": false}

enum Tab { PLAYER, ATTRIBUTES, APPEARANCE }
const TAB_NAMES := {Tab.PLAYER: "PLAYER", Tab.ATTRIBUTES: "ATTRIBUTES", Tab.APPEARANCE: "APPEARANCE"}

const TITLE := "CREATE YOUR PLAYER"
const EDIT_TITLE := "EDIT YOUR PLAYER"
const ACTION_TEXT := "CONFIRM — START CAREER"
const EDIT_ACTION_TEXT := "SAVE — BACK TO DASHBOARD"
const DEFAULT_NAME := "PLAYER"
const NAME_MAX_LENGTH := 20

# ── Geometry, in design-resolution px (1280x720) ─────────────────────
# The main CHARACTER screen's own numbers (character_screen.gd), with the
# subtitle line this card carries added to the header.
const CARD_LEFT := 40.0
const CARD_TOP := 40.0
const CARD_PAD := 24.0
const TAB_TOP := 104.0           ## card-relative, under the title, its rule and the subtitle
const TAB_HEIGHT := 30.0
const TAB_PAD_X := 14.0
const TAB_GAP := 6.0
const STAT_TOP := TAB_TOP + TAB_HEIGHT + 16.0   ## card-relative
const ROW_SEPARATION := 6
## The longest list is APPEARANCE's six rows; every tab keeps that many slots
## so the card doesn't change height as you move between them.
const ROW_SLOTS := 6
const CAPTION_HEIGHT := 40.0
const CAPTION_GAP := 10.0
const BUTTON_GAP := 18.0         ## caption to the rule, and the rule to the button
const CAPTION_TOP := STAT_TOP + ROW_SLOTS * StatRow.HEIGHT + (ROW_SLOTS - 1) * ROW_SEPARATION + CAPTION_GAP
const BUTTON_TOP := CAPTION_TOP + CAPTION_HEIGHT + BUTTON_GAP
const CARD_WIDTH := StatRow.WIDTH + StatRow.ARROW_GAP + StatRow.ARROW_SIZE + CARD_PAD * 2.0
const CARD_HEIGHT := BUTTON_TOP + ActionButton.HEIGHT + CARD_PAD

## The hint strip under the card, clear of its hard shadow.
const HINTS_TOP := CARD_TOP + CARD_HEIGHT + RetroWindow.SHADOW_OFFSET.y + 12.0
const HINTS_PAD := Vector2(12.0, 6.0)


## The Edit Player page (see the header). Set on that scene's root.
@export var edit_mode := false

@onready var _ui: Control = $Overlay/UI
@onready var _backdrop: CharacterBackdrop = $CharacterBackdrop

var _draft := {}
var _model_ids: Array[String] = ["procedural"]
var _rows: Array[StatRow] = []   ## pool, ROW_SLOTS long
var _tab_panels: Array[Panel] = []
var _tabs: Array[int] = []       ## Tab values on show, in order
var _tab := Tab.PLAYER
var _caption: Label
var _base_levels := {}   ## levels on arrival — ← can't go below these
var _upgrades_left := 0
var _play: ActionButton
var _hints: DeviceHintBar
var _hint_strip: Control
var _name_edit: LineEdit
var _selected := 0
var _busy := false   ## true while a wipe is in flight — input is inert
var _editing_name := false   ## true while _name_edit holds keyboard focus

# The Recovery card (edit mode): a second card laid over the first.
var _recovery_open := false
var _recovery_holder: Control
var _rec_rows: Array[StatRow] = []
var _rec_selected := 0
var _rec_message := ""
var _rec_subtitle: Label
var _rec_caption: Label
var _rec_hours: HoursBar
var _rec_hours_label: Label
var _rec_done: ActionButton


func _ready() -> void:
	_model_ids.append_array(HumanoidRig.CHARACTER_MODELS.keys())
	_tabs.assign([Tab.PLAYER, Tab.ATTRIBUTES, Tab.APPEARANCE] if edit_mode
		else [Tab.PLAYER, Tab.APPEARANCE])
	_draft = {
		"player_name": CareerProfile.player_name,
		"position": int(CareerProfile.position),
		"height": CareerProfile.player_height() if edit_mode else Tuning.CHARACTER_HEIGHT_DEFAULT,
		"number": CareerProfile.number,
		"foot": CareerProfile.foot,
		"difficulty": CareerProfile.difficulty,
		"model_id": CareerProfile.model_id,
		"skin_color": CareerProfile.skin_color,
		"jersey_color": CareerProfile.jersey_color,
		"shorts_color": CareerProfile.shorts_color,
		"boot_color": CareerProfile.boot_color,
		"socks_color": CareerProfile.socks_color,
	}
	if edit_mode:
		for key: String in CareerProfile.ATTRIBUTE_RANGES:
			_draft[key] = CareerProfile.level(key)
			_base_levels[key] = CareerProfile.level(key)
		_upgrades_left = CareerProfile.upgrades_available
	_build()
	_sync_backdrop_height()
	_backdrop.set_model(_draft["model_id"])
	_apply_kit_preview()
	_apply_row_mode()
	_refresh()


func _draft_height() -> float:
	return float(_draft["height"])


func _sync_backdrop_height() -> void:
	_backdrop.set_height_scale(_draft_height() / Tuning.CHARACTER_HEIGHT_DEFAULT)


func _unhandled_input(event: InputEvent) -> void:
	if _busy:
		return
	if _editing_name:
		# 2026-12-28 playtest: "I couldn't get across to the Appearance tab on
		# controller". NAME is the first row, so A on a pad was the first thing
		# anyone pressed, and it handed the keyboard to the hidden LineEdit, which
		# ignores a pad: nothing could leave (the tabs, CONFIRM and even B were all
		# shut off). A press on a pad, or Esc / Start, now finishes the edit.
		if _is_pad_press(event) or event.is_action_pressed(&"pause") \
				or event.is_action_pressed(&"ui_cancel"):
			_name_edit.release_focus()
			get_viewport().set_input_as_handled()
		return
	if _recovery_open:
		_recovery_input(event)
		return
	var tab_step := _tab_step(event)
	if tab_step != 0:
		_set_tab(_tabs[(_tabs.find(_tab) + tab_step + _tabs.size()) % _tabs.size()])
	elif _tab != Tab.PLAYER and event.is_action_pressed(&"decline"):
		# B inside ATTRIBUTES / APPEARANCE steps back to PLAYER rather than
		# leaving the screen (the main screen's Customise panel does the same).
		_set_tab(Tab.PLAYER)
	elif event.is_action_pressed(&"move_forward") or event.is_action_pressed(&"ui_up"):
		_move(-1)
	elif event.is_action_pressed(&"move_back") or event.is_action_pressed(&"ui_down"):
		_move(1)
	elif event.is_action_pressed(&"move_left") or event.is_action_pressed(&"ui_left"):
		_nudge(-1)
	elif event.is_action_pressed(&"move_right") or event.is_action_pressed(&"ui_right"):
		_nudge(1)
	elif event.is_action_pressed(&"ui_accept") or event.is_action_pressed(&"confirm"):
		_activate()
	elif event.is_action_pressed(&"pause") or event.is_action_pressed(&"character_menu") \
			or event.is_action_pressed(&"decline"):
		_exit_to_menu()


## +1 / -1 for the next / previous tab, 0 for anything else. Y and Tab go on
## to the next one, the CHARACTER screen's own tab keys, read raw for the same
## reason it gives (character_screen.gd); the shoulders (RB / LB) were added
## 2026-12-28 so a pad has the same pair of tab buttons every other pad UI does.
func _tab_step(event: InputEvent) -> int:
	if event is InputEventJoypadButton and event.is_pressed():
		match (event as InputEventJoypadButton).button_index:
			JOY_BUTTON_Y, JOY_BUTTON_RIGHT_SHOULDER:
				return 1
			JOY_BUTTON_LEFT_SHOULDER:
				return -1
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.is_pressed() and not key.echo and key.physical_keycode == KEY_TAB:
			return -1 if key.shift_pressed else 1
	return 0


## Any pad button press: what finishes a name edit, since a pad can't type.
func _is_pad_press(event: InputEvent) -> bool:
	if event is InputEventJoypadButton:
		return event.is_pressed()
	if event is InputEventJoypadMotion:
		return absf((event as InputEventJoypadMotion).axis_value) > 0.6
	return false


# ── Cursor ───────────────────────────────────────────────────────────

func _active_rows() -> Array:
	match _tab:
		Tab.ATTRIBUTES:
			return ATTRIBUTE_ROWS
		Tab.APPEARANCE:
			return CharacterScreen.CUSTOMISE_ROWS
	var rows: Array = PLAYER_ROWS.duplicate()
	if edit_mode:
		rows.append(HEALTH_ROW)
		rows.append(RECOVERY_ROW)
	else:
		rows.append(HEIGHT_ROW)
		rows.append(DIFFICULTY_ROW)
	return rows


func _confirm_index() -> int:
	return _active_rows().size()


func _row_count() -> int:
	return _confirm_index() + 1


func _move(step: int) -> void:
	_selected = (_selected + step + _row_count()) % _row_count()
	_refresh()


func _nudge(direction: int) -> void:
	var rows := _active_rows()
	if _selected >= rows.size():
		return
	var row: Dictionary = rows[_selected]
	match row.get("kind", ""):
		"attr":
			_spend(String(row["key"]), direction)
			return
		"difficulty":
			_draft["difficulty"] = CareerProfile.DIFFICULTY_HARD \
				if _draft["difficulty"] == CareerProfile.DIFFICULTY_EASY else CareerProfile.DIFFICULTY_EASY
		"role":
			var count: int = TeamFormation.Role.size()
			_draft["position"] = (_draft["position"] + direction + count) % count
		"height":
			_draft["height"] = clampf(float(_draft["height"]) + direction * Tuning.CHARACTER_HEIGHT_STEP,
				Tuning.CHARACTER_HEIGHT_MIN, Tuning.CHARACTER_HEIGHT_MAX)
			_sync_backdrop_height()
		"int":
			_draft["number"] = clampi(_draft["number"] + direction, 1, 99)
		"foot":
			_draft["foot"] = CareerProfile.FOOT_LEFT if _draft["foot"] == CareerProfile.FOOT_RIGHT \
				else CareerProfile.FOOT_RIGHT
		"model":
			_cycle_model(direction)
		"swatch":
			_cycle_swatch(row["key"], direction)
		_:
			return   # NAME is edited via Enter (_activate), not A/D
	_refresh()


## → one square on `key` for an upgrade, up to the league's cap; ← gives
## back only squares added since the page opened.
func _spend(key: String, direction: int) -> void:
	var level: int = _draft[key]
	if direction > 0 and _upgrades_left > 0 and level < CareerProfile.attribute_cap():
		_draft[key] = level + 1
		_upgrades_left -= 1
	elif direction < 0 and level > int(_base_levels[key]):
		_draft[key] = level - 1
		_upgrades_left += 1
	else:
		return
	_refresh()


func _activate() -> void:
	if _selected == _confirm_index():
		_confirm()
		return
	var rows := _active_rows()
	if _selected >= rows.size():
		return
	var kind: String = rows[_selected].get("kind", "")
	if kind == "text":
		_name_edit.grab_focus()
	elif kind == "health" or kind == "recovery":
		_open_recovery()


# ── Tabs ─────────────────────────────────────────────────────────────

func _set_tab(tab: int) -> void:
	if tab == _tab:
		return
	var was_appearance := _tab == Tab.APPEARANCE
	_tab = tab as Tab
	if _tab == Tab.APPEARANCE:
		_backdrop.zoom_in()
	elif was_appearance:
		_backdrop.zoom_out()
	_selected = 0
	_style_tabs()
	_apply_row_mode()
	_refresh()


## Two or three chips under the title: the active one solid ink with
## parchment text, the others a hairline outline with muted text. Panels, not
## Buttons, for the reason ActionButton gives: the row cursor owns "current".
func _build_tabs(card_panel: Panel) -> void:
	var x := CARD_PAD
	for tab: int in _tabs:
		var chip := Panel.new()
		chip.mouse_filter = Control.MOUSE_FILTER_STOP
		chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		var label := UIStyle.label(String(TAB_NAMES[tab]), UIStyle.SIZE_LABEL, UIStyle.TEXT_PRIMARY,
			UIStyle.WEIGHT_BOLD, UIStyle.TRACK_LABEL)
		label.name = "Label"
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.add_child(label)
		label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var width := label.get_minimum_size().x + TAB_PAD_X * 2.0
		chip.position = Vector2(x, TAB_TOP)
		chip.size = Vector2(width, TAB_HEIGHT)
		chip.gui_input.connect(_on_tab_gui_input.bind(tab))
		card_panel.add_child(chip)
		_tab_panels.append(chip)
		x += width + TAB_GAP
	_style_tabs()


func _style_tabs() -> void:
	for i in _tab_panels.size():
		var active := _tabs[i] == _tab
		var style := StyleBoxFlat.new()
		style.bg_color = UIStyle.TEXT_PRIMARY if active else Color(RetroWindow.PANEL, 0.0)
		style.border_color = UIStyle.TEXT_PRIMARY if active else Color(UIStyle.TEXT_PRIMARY, 0.35)
		style.set_border_width_all(2)
		style.set_corner_radius_all(RetroWindow.RADIUS)
		_tab_panels[i].add_theme_stylebox_override(&"panel", style)
		(_tab_panels[i].get_node("Label") as Label).add_theme_color_override(&"font_color",
			RetroWindow.PANEL if active else UIStyle.TEXT_MUTED)


func _on_tab_gui_input(event: InputEvent, tab: int) -> void:
	if _busy or _editing_name:
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_set_tab(tab)


## The shared StatRow pool shows whichever list is active and hides the
## rest. NAME is edited via Enter (grabs _name_edit), not A/D, so it's the
## one row without the left/right arrow cue.
func _apply_row_mode() -> void:
	var rows := _active_rows()
	for i in _rows.size():
		_rows[i].visible = i < rows.size()
		if i < rows.size():
			var entry: Dictionary = rows[i]
			var kind: String = entry.get("kind", "")
			_rows[i].configure(entry["icon"], entry["name"], false, entry.get("bar", true),
				not kind in ["text", "health", "recovery"])
			# The two body rows open the Recovery card on a click.
			var clickable := kind == "health" or kind == "recovery"
			_rows[i].mouse_filter = Control.MOUSE_FILTER_STOP if clickable else Control.MOUSE_FILTER_IGNORE
			_rows[i].mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if clickable \
				else Control.CURSOR_ARROW


# ── Customise ────────────────────────────────────────────────────────

func _cycle_model(direction: int) -> void:
	var idx := _model_ids.find(_draft["model_id"])
	idx = (idx + direction + _model_ids.size()) % _model_ids.size()
	_draft["model_id"] = _model_ids[idx]
	_backdrop.set_model(_draft["model_id"])
	_apply_kit_preview()   # set_model() rebuilt the rig — reapply the kit draft to it


## Index of `key`'s draft colour within CharacterScreen.SWATCHES[key], 0
## if unset or not in the list — the same fallback character_screen.gd's
## own _swatch_index() has.
func _swatch_index(key: String) -> int:
	var hex: String = _draft[key]
	if hex.is_empty():
		return 0
	var palette: Array = CharacterScreen.SWATCHES[key]
	for i in palette.size():
		if ("#" + (palette[i]["color"] as Color).to_html(false)).to_lower() == hex.to_lower():
			return i
	return 0


func _cycle_swatch(key: String, direction: int) -> void:
	var palette: Array = CharacterScreen.SWATCHES[key]
	var idx := (_swatch_index(key) + direction + palette.size()) % palette.size()
	_draft[key] = "#" + (palette[idx]["color"] as Color).to_html(false)
	_apply_kit_preview()


func _resolved_hex(hex: String) -> Color:
	return Color(hex) if not hex.is_empty() else Color(0.0, 0.0, 0.0, 0.0)


func _apply_kit_preview() -> void:
	_backdrop.set_kit_colors(_resolved_hex(_draft["skin_color"]),
		_resolved_hex(_draft["jersey_color"]), _resolved_hex(_draft["shorts_color"]),
		_resolved_hex(_draft["boot_color"]), _resolved_hex(_draft["socks_color"]))


# ── Confirm / leave ──────────────────────────────────────────────────

func _confirm() -> void:
	if edit_mode:
		_save_and_return()
	else:
		_confirm_and_create()


## Edit mode's SAVE: identity, kit and the spent upgrades onto
## CareerProfile. Position and number go through the setters that keep the
## roster right (they swap with the teammate in the way).
func _save_and_return() -> void:
	if _busy:
		return
	_busy = true
	var player_name: String = _draft["player_name"]
	CareerProfile.player_name = player_name if not player_name.strip_edges().is_empty() \
		else CareerProfile.player_name
	CareerProfile.foot = _draft["foot"]
	for key: String in CareerProfile.ATTRIBUTE_RANGES:
		CareerProfile.set_level(key, _draft[key])
	CareerProfile.upgrades_available = _upgrades_left
	_write_kit()
	CareerProfile.set_position(_draft["position"])
	CareerProfile.set_number(_draft["number"])   # saves
	SceneWipe.change_scene("res://scenes/ui/career_dashboard_screen.tscn")


## Writes the draft to CareerProfile, starts the career (start levels,
## roster, season, save — see CareerProfile.start_career()), and launches
## the Dashboard. An empty NAME falls back to DEFAULT_NAME rather than
## blocking — no validation-dialog machinery exists on this screen, and a
## lean fallback beats building one just for this.
func _confirm_and_create() -> void:
	if _busy:
		return
	_busy = true
	var player_name: String = _draft["player_name"]
	if player_name.strip_edges().is_empty():
		player_name = DEFAULT_NAME
	CareerProfile.player_name = player_name
	CareerProfile.position = _draft["position"]
	CareerProfile.height = float(_draft["height"])
	CareerProfile.number = _draft["number"]
	CareerProfile.foot = _draft["foot"]
	CareerProfile.difficulty = _draft["difficulty"]
	_write_kit()
	CareerProfile.start_career()
	SceneWipe.change_scene("res://scenes/ui/career_dashboard_screen.tscn")


func _write_kit() -> void:
	CareerProfile.model_id = _draft["model_id"]
	for key in ["skin_color", "jersey_color", "shorts_color", "boot_color", "socks_color"]:
		CareerProfile.set(key, _draft[key])


## Back to the Dashboard when a career is already in progress (you came
## here from its New Career, and backing out keeps that career), to the
## retirement screen when it's over, else the main menu.
func _exit_to_menu() -> void:
	if _busy:
		return
	_busy = true
	var scene := "res://scenes/ui/main_menu.tscn"
	if CareerProfile.has_career():
		scene = "res://scenes/ui/career_retirement_screen.tscn" if CareerProfile.retired \
			else "res://scenes/ui/career_dashboard_screen.tscn"
	SceneWipe.change_scene(scene)


# ── Build ────────────────────────────────────────────────────────────

func _build() -> void:
	var card_panel := RetroWindow.shell(_ui, Vector2(CARD_WIDTH, CARD_HEIGHT))
	(card_panel.get_parent() as Control).position = Vector2(CARD_LEFT, CARD_TOP)

	var header := VBoxContainer.new()
	header.position = Vector2(CARD_PAD, CARD_PAD)
	header.add_theme_constant_override(&"separation", 2)
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(UIStyle.label(_title(), UIStyle.SIZE_TITLE, UIStyle.TEXT_PRIMARY,
		UIStyle.WEIGHT_HEAVY, UIStyle.TRACK_TITLE))
	var underline := Panel.new()
	underline.custom_minimum_size = Vector2(56.0, 4.0)
	underline.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var underline_style := StyleBoxFlat.new()
	underline_style.bg_color = RetroWindow.ACCENT
	underline.add_theme_stylebox_override(&"panel", underline_style)
	header.add_child(underline)
	header.add_child(UIStyle.label(_subtitle(), UIStyle.SIZE_SUBTITLE, UIStyle.TEXT_MUTED,
		UIStyle.WEIGHT_REGULAR, UIStyle.TRACK_SUBTITLE))
	card_panel.add_child(header)

	_build_tabs(card_panel)

	var list := VBoxContainer.new()
	list.position = Vector2(CARD_PAD, STAT_TOP)
	list.add_theme_constant_override(&"separation", ROW_SEPARATION)
	list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card_panel.add_child(list)
	for slot in ROW_SLOTS:
		var row := StatRow.new()
		list.add_child(row)
		_rows.append(row)
		row.gui_input.connect(_on_row_gui_input.bind(slot))

	# One line under the rows saying what the cursor's row (or the tab) means:
	# the difficulty's terms, how many upgrades are left, what a position
	# change does. Two lines of room, so it never moves the footer.
	_caption = UIStyle.label("", UIStyle.SIZE_SUBTITLE, UIStyle.TEXT_MUTED,
		UIStyle.WEIGHT_REGULAR, 0)
	_caption.position = Vector2(CARD_PAD, CAPTION_TOP)
	_caption.size = Vector2(StatRow.WIDTH, CAPTION_HEIGHT)
	_caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card_panel.add_child(_caption)

	# A hairline over the footer, so the button reads as the card's action
	# rather than one more row.
	var rule := ColorRect.new()
	rule.color = Color(UIStyle.TEXT_PRIMARY, 0.18)
	rule.position = Vector2(CARD_PAD, BUTTON_TOP - BUTTON_GAP * 0.5 - 1.0)
	rule.size = Vector2(CARD_WIDTH - CARD_PAD * 2.0, 2.0)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card_panel.add_child(rule)

	_play = ActionButton.new(EDIT_ACTION_TEXT if edit_mode else ACTION_TEXT)
	_play.mouse_filter = Control.MOUSE_FILTER_STOP
	_play.gui_input.connect(_on_play_gui_input)
	_play.position = Vector2(CARD_PAD, BUTTON_TOP)
	card_panel.add_child(_play)

	_build_hints()
	_build_name_edit()
	if edit_mode:
		_build_recovery_card()


func _title() -> String:
	return EDIT_TITLE if edit_mode else TITLE


## Edit mode shows the career's fixed difficulty here.
func _subtitle() -> String:
	if not edit_mode:
		return "NEW CAREER · STARTS IN %s" % CareerSeason.league_name(0)
	return "%s CAREER · %s · SEASON %d" % [CareerProfile.DIFFICULTY_NAMES[CareerProfile.difficulty],
		CareerSeason.league_name(CareerProfile.league_index), CareerProfile.season_index + 1]


## The control legend under the card (character_screen.gd's own: no strip
## behind it, the key chips stand on the field, the labels take the border
## colour to read on grass).
func _build_hints() -> void:
	_hint_strip = Control.new()
	_hint_strip.position = Vector2(CARD_LEFT, HINTS_TOP)
	_hint_strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(_hint_strip)

	_hints = DeviceHintBar.new()
	_hints.label_colour = RetroWindow.BORDER
	_hints.position = HINTS_PAD
	_hint_strip.add_child(_hints)
	_hints.minimum_size_changed.connect(_fit_hint_strip)
	_set_hints(false)
	_fit_hint_strip.call_deferred()


## The strip's keys: the page's own, or the Recovery card's (no tabs or adjusting there).
func _set_hints(recovery: bool) -> void:
	if not is_instance_valid(_hints):
		return
	if _editing_name:
		_hints.set_hint_sets({
			InputManager.Device.KEYBOARD: [
				{"keys": "Type", "label": "Your name"},
				{"keys": "Enter / Esc", "label": "Done"},
			],
			InputManager.Device.GAMEPAD: [
				{"keys": "Keyboard", "label": "Type your name"},
				{"keys": "A / B", "label": "Done"},
			],
		})
		return
	if recovery:
		_hints.set_hint_sets({
			InputManager.Device.KEYBOARD: [
				{"keys": "W / S", "label": "Select"},
				{"keys": "Enter", "label": "Use"},
				{"keys": "Esc", "label": "Back"},
			],
			InputManager.Device.GAMEPAD: [
				{"keys": "D-Pad ↕", "label": "Select"},
				{"keys": "A", "label": "Use"},
				{"keys": "B", "label": "Back"},
			],
		})
		return
	_hints.set_hint_sets({
		InputManager.Device.KEYBOARD: [
			{"keys": "W / S", "label": "Select"},
			{"keys": "A / D", "label": "Adjust"},
			{"keys": "Tab", "label": "Switch tab"},
			{"keys": "Enter", "label": "Edit / Confirm"},
			{"keys": "Esc", "label": "Back"},
		],
		InputManager.Device.GAMEPAD: [
			{"keys": "D-Pad ↕", "label": "Select"},
			{"keys": "D-Pad ↔", "label": "Adjust"},
			{"keys": "LB / RB", "label": "Switch tab"},
			{"keys": "A", "label": "Edit / Confirm"},
			{"keys": "B", "label": "Back"},
		],
	})


func _fit_hint_strip() -> void:
	var needed := _hints.get_combined_minimum_size()
	_hints.size = needed
	_hint_strip.size = needed + HINTS_PAD * 2.0


## A LineEdit that's never actually seen — invisible (alpha 0) and
## MOUSE_FILTER_IGNORE, so it's never a click target, but it can still be
## grab_focus()'d programmatically from _activate() to capture real text
## input while the NAME row is selected. The NAME StatRow's own value
## column shows the live text instead (see _row_value_text).
func _build_name_edit() -> void:
	_name_edit = LineEdit.new()
	_name_edit.text = _draft["player_name"]
	_name_edit.max_length = NAME_MAX_LENGTH
	_name_edit.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_name_edit.size = Vector2(1.0, 1.0)
	_name_edit.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_name_edit.text_changed.connect(func(new_text: String) -> void:
		_draft["player_name"] = new_text
		_refresh())
	_name_edit.text_submitted.connect(func(_new_text: String) -> void: _name_edit.release_focus())
	_name_edit.focus_entered.connect(func() -> void:
		_editing_name = true
		_set_hints(false))
	_name_edit.focus_exited.connect(func() -> void:
		_editing_name = false
		_set_hints(false))
	_ui.add_child(_name_edit)


func _on_play_gui_input(event: InputEvent) -> void:
	if _busy:
		return
	if event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_LEFT:
		_selected = _confirm_index()
		_confirm()


# ── Refresh ──────────────────────────────────────────────────────────

func _refresh() -> void:
	var rows := _active_rows()
	var cap := CareerProfile.attribute_cap()
	for i in rows.size():
		var entry: Dictionary = rows[i]
		var filled := 0
		var row_cap := StatRow.SEGMENTS
		if entry.get("kind", "") == "attr":
			filled = int(_draft[entry["key"]])
			row_cap = cap
		elif entry.get("kind", "") == "health":
			filled = roundi(CareerProfile.health / CareerHealth.MAX_HEALTH * StatRow.SEGMENTS)
		_rows[i].set_state(i == _selected, filled, _row_value_text(entry), row_cap)
	_play.set_selected(_selected == _confirm_index())
	_caption.text = _caption_text()


## What the line under the rows says, by tab (and by row on PLAYER).
func _caption_text() -> String:
	match _tab:
		Tab.ATTRIBUTES:
			return "%d upgrade%s to spend  ·  squares past %d unlock as you move up (max %d in %s)." % [
				_upgrades_left, "" if _upgrades_left == 1 else "s", CareerProfile.attribute_cap(),
				CareerProfile.attribute_cap(), CareerSeason.league_name(CareerProfile.league_index)]
		Tab.APPEARANCE:
			return "Your kit and look, worn in every match you play."
	var rows := _active_rows()
	var kind: String = rows[_selected].get("kind", "") if _selected < rows.size() else ""
	if kind == "difficulty":
		return _difficulty_caption_text()
	if kind == "role":
		if edit_mode:
			return "Your height stays %.0f cm whatever you play. Picking one swaps you with whoever plays it." \
				% _draft_height()
		return "You start the career there. Your height is set on its own row below."
	if kind == "height":
		return "How tall you are. It is fixed for the career, whatever position you play."
	if kind == "int":
		return "Whoever wears the number you pick gets yours."
	if kind == "text":
		return "Enter, or A on a pad, to type a name."
	if kind == "foot":
		return "The foot you kick off."
	if kind == "health":
		return _health_caption_text()
	if kind == "recovery":
		return "Enter opens Recovery: ice bath, massage, physio, injection, surgery. %d of %d hours left this week." \
			% [CareerProfile.recovery_hours_left, Tuning.CAREER_RECOVERY_HOURS]
	return ""


## What the HEALTH row means right now: the word for the %, what it costs on the
## field, and an injury.
func _health_caption_text() -> String:
	var health := CareerProfile.health
	var text := "%s." % CareerHealth.label(health)
	var slower := 1.0 - CareerHealth.performance_scale(CareerProfile.match_health())
	if slower > 0.005:
		text += " A worn body plays about %.0f%% slower." % (slower * 100.0)
	else:
		text += " Playing at full strength."
	var injury := CareerProfile.injury
	if not injury.is_empty():
		var out := int(injury.get("games_out", 0))
		text = "%s: %s, out %d more game%s." % [String(CareerHealth.SEVERITY_NAMES[int(injury["severity"])]),
			String(injury["name"]).to_lower(), out, "" if out == 1 else "s"] \
			+ (" Numbed for this round." if CareerProfile.played_hurt else "")
	return text


func _difficulty_caption_text() -> String:
	if _draft["difficulty"] == CareerProfile.DIFFICULTY_HARD:
		return "Hard: attributes start at the minimum · %d upgrades a match · tougher opposition." \
			% Tuning.CAREER_UPGRADES_PER_GAME_HARD
	return "Easy: attributes start on one square · %d upgrades a match · softer opposition." \
		% Tuning.CAREER_UPGRADES_PER_GAME_EASY


func _row_value_text(entry: Dictionary) -> String:
	var key: String = entry["key"]
	match entry.get("kind", ""):
		"text":
			var text: String = _draft[key]
			return text if not text.is_empty() else "—"
		"role":
			# The roster table's short labels (W R, HBF L, RK...): the full
			# role name overran the value column.
			var label := ""
			for slot: Dictionary in TeamFormation.SLOTS:
				if int(slot["role"]) == int(_draft[key]):
					label = TeamFormation.position_label(slot)
			return label
		"height":
			return "%.0f cm" % _draft_height()
		"int":
			return "#%d" % _draft[key]
		"foot":
			return _draft[key]
		"difficulty":
			return CareerProfile.DIFFICULTY_NAMES[_draft["difficulty"]]
		"health":
			return "INJURED" if not CareerProfile.injury.is_empty() else "%.0f%%" % CareerProfile.health
		"recovery":
			return "%d HRS" % CareerProfile.recovery_hours_left
		"attr":
			var value := CareerProfile.level_value(key, _draft[key])
			return (entry["format"] as String) % (value * 100.0 if key == "kick_accuracy" else value)
		"model":
			return (_draft[key] as String).to_upper()
		"swatch":
			return CharacterScreen.SWATCHES[key][_swatch_index(key)]["name"]
	return ""


# ── Recovery card ────────────────────────────────────────────────────

## A row of the first card was clicked: HEALTH and RECOVERY open the card.
func _on_row_gui_input(event: InputEvent, slot: int) -> void:
	if _busy or _editing_name or _recovery_open:
		return
	if not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
		return
	var rows := _active_rows()
	if slot >= rows.size():
		return
	var kind: String = rows[slot].get("kind", "")
	if kind == "health" or kind == "recovery":
		_selected = slot
		_refresh()
		_open_recovery()


## The week's hours as squares: the ones still to spend filled.
class HoursBar extends Control:
	const BOX := Vector2(16.0, 12.0)
	const STEP := 22.0
	var total := 6:
		set(value):
			total = value
			custom_minimum_size = Vector2(total * STEP, BOX.y + 4.0)
			queue_redraw()
	var left := 6:
		set(value):
			left = value
			queue_redraw()

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size = Vector2(total * STEP, BOX.y + 4.0)

	func _draw() -> void:
		for i in total:
			var rect := Rect2(i * STEP, 2.0, BOX.x, BOX.y)
			if i < left:
				draw_rect(rect, UIStyle.SEGMENT_FILL, true)
			else:
				draw_rect(Rect2(rect.position + Vector2(0.5, 0.5), rect.size - Vector2.ONE),
					UIStyle.SEGMENT_EMPTY, false, 1.5)


## The Recovery card, built once and kept hidden: the same shell, header, row
## pool, caption and footer as the first card, so it lands exactly over it.
func _build_recovery_card() -> void:
	var panel := RetroWindow.shell(_ui, Vector2(CARD_WIDTH, CARD_HEIGHT))
	_recovery_holder = panel.get_parent() as Control
	_recovery_holder.position = Vector2(CARD_LEFT, CARD_TOP)
	_recovery_holder.visible = false

	var header := VBoxContainer.new()
	header.position = Vector2(CARD_PAD, CARD_PAD)
	header.add_theme_constant_override(&"separation", 2)
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(UIStyle.label("RECOVERY", UIStyle.SIZE_TITLE, UIStyle.TEXT_PRIMARY,
		UIStyle.WEIGHT_HEAVY, UIStyle.TRACK_TITLE))
	var underline := Panel.new()
	underline.custom_minimum_size = Vector2(56.0, 4.0)
	underline.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var underline_style := StyleBoxFlat.new()
	underline_style.bg_color = RetroWindow.ACCENT
	underline.add_theme_stylebox_override(&"panel", underline_style)
	header.add_child(underline)
	_rec_subtitle = UIStyle.label("", UIStyle.SIZE_SUBTITLE, UIStyle.TEXT_MUTED,
		UIStyle.WEIGHT_REGULAR, UIStyle.TRACK_SUBTITLE)
	header.add_child(_rec_subtitle)
	panel.add_child(header)

	# Where the tabs sit on the first card: this week's hours.
	var hours_row := HBoxContainer.new()
	hours_row.position = Vector2(CARD_PAD, TAB_TOP + 4.0)
	hours_row.add_theme_constant_override(&"separation", 16)
	hours_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rec_hours = HoursBar.new()
	_rec_hours.total = Tuning.CAREER_RECOVERY_HOURS
	hours_row.add_child(_rec_hours)
	_rec_hours_label = UIStyle.label("", UIStyle.SIZE_LABEL, UIStyle.TEXT_PRIMARY, UIStyle.WEIGHT_BOLD,
		UIStyle.TRACK_LABEL)
	hours_row.add_child(_rec_hours_label)
	panel.add_child(hours_row)

	var list := VBoxContainer.new()
	list.position = Vector2(CARD_PAD, STAT_TOP)
	list.add_theme_constant_override(&"separation", ROW_SEPARATION)
	list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(list)
	for index in CareerHealth.TREATMENTS.size():
		var row := StatRow.new()
		list.add_child(row)
		row.mouse_filter = Control.MOUSE_FILTER_STOP
		row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		row.gui_input.connect(_on_recovery_row_gui_input.bind(index))
		_rec_rows.append(row)

	_rec_caption = UIStyle.label("", UIStyle.SIZE_SUBTITLE, UIStyle.TEXT_MUTED, UIStyle.WEIGHT_REGULAR, 0)
	_rec_caption.position = Vector2(CARD_PAD, CAPTION_TOP)
	_rec_caption.size = Vector2(StatRow.WIDTH, CAPTION_HEIGHT)
	_rec_caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_rec_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(_rec_caption)

	var rule := ColorRect.new()
	rule.color = Color(UIStyle.TEXT_PRIMARY, 0.18)
	rule.position = Vector2(CARD_PAD, BUTTON_TOP - BUTTON_GAP * 0.5 - 1.0)
	rule.size = Vector2(CARD_WIDTH - CARD_PAD * 2.0, 2.0)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(rule)

	_rec_done = ActionButton.new("DONE — BACK TO PLAYER")
	_rec_done.mouse_filter = Control.MOUSE_FILTER_STOP
	_rec_done.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			_close_recovery())
	_rec_done.position = Vector2(CARD_PAD, BUTTON_TOP)
	panel.add_child(_rec_done)


func _open_recovery() -> void:
	if not is_instance_valid(_recovery_holder):
		return
	_recovery_open = true
	_rec_selected = 0
	_rec_message = ""
	_recovery_holder.visible = true
	_set_hints(true)
	_refresh_recovery()


func _close_recovery() -> void:
	_recovery_open = false
	_recovery_holder.visible = false
	_set_hints(false)
	_refresh()   # HEALTH and RECOVERY moved under it


func _recovery_input(event: InputEvent) -> void:
	var count := CareerHealth.TREATMENTS.size() + 1   # + DONE
	if event.is_action_pressed(&"move_forward") or event.is_action_pressed(&"ui_up"):
		_rec_selected = (_rec_selected - 1 + count) % count
		_rec_message = ""
		_refresh_recovery()
	elif event.is_action_pressed(&"move_back") or event.is_action_pressed(&"ui_down"):
		_rec_selected = (_rec_selected + 1) % count
		_rec_message = ""
		_refresh_recovery()
	elif event.is_action_pressed(&"ui_accept") or event.is_action_pressed(&"confirm"):
		_recovery_activate()
	elif event.is_action_pressed(&"pause") or event.is_action_pressed(&"character_menu") \
			or event.is_action_pressed(&"decline"):
		_close_recovery()


func _on_recovery_row_gui_input(event: InputEvent, index: int) -> void:
	if not _recovery_open:
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_rec_selected = index
		_recovery_activate()


## Uses the treatment under the cursor (or closes, on DONE).
func _recovery_activate() -> void:
	if _rec_selected >= CareerHealth.TREATMENTS.size():
		_close_recovery()
		return
	var result: Dictionary = CareerProfile.treat(String(CareerHealth.TREATMENTS[_rec_selected]["id"]))
	_rec_message = String(result["text"])
	_refresh_recovery()


func _refresh_recovery() -> void:
	var menu := CareerProfile.recovery_menu()
	for i in _rec_rows.size():
		var item: Dictionary = menu[i]
		var entry: Dictionary = item["treatment"]
		var blocked := not String(item["reason"]).is_empty()
		_rec_rows[i].configure(entry["icon"], entry["name"], blocked, true, false)
		var hours := int(entry["hours"])
		_rec_rows[i].set_state(i == _rec_selected, hours, "%d HR%s" % [hours, "" if hours == 1 else "S"])
	_rec_done.set_selected(_rec_selected == CareerHealth.TREATMENTS.size())
	_rec_hours.left = CareerProfile.recovery_hours_left
	_rec_hours_label.text = "%d OF %d HOURS LEFT THIS WEEK" % [CareerProfile.recovery_hours_left,
		Tuning.CAREER_RECOVERY_HOURS]
	_rec_subtitle.text = _recovery_subtitle()
	_rec_caption.text = _recovery_caption(menu)


func _recovery_subtitle() -> String:
	var text := "HEALTH %.0f%% · %s" % [CareerProfile.health, CareerHealth.label(CareerProfile.health)]
	var injury := CareerProfile.injury
	if not injury.is_empty():
		var out := int(injury.get("games_out", 0))
		text += " · %s, OUT %d GAME%s" % [String(injury["name"]).to_upper(), out, "" if out == 1 else "S"]
	return text


## The last thing done, or what the row under the cursor does (or why it can't).
func _recovery_caption(menu: Array[Dictionary]) -> String:
	if not _rec_message.is_empty():
		return _rec_message
	if _rec_selected >= menu.size():
		return "Treatments work the moment you pick them. The hours come back after your next round."
	var item: Dictionary = menu[_rec_selected]
	var entry: Dictionary = item["treatment"]
	var effect := CareerHealth.effect_text(entry, int(item["used"]), CareerProfile.injury)
	if not String(item["reason"]).is_empty():
		return "%s%s" % [item["reason"], " — %s" % effect if not effect.is_empty() else ""]
	return "%s (%s)" % [entry["blurb"], effect] if int(item["used"]) > 0 else String(entry["blurb"])
