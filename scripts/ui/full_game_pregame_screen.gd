class_name FullGamePregameScreen
extends CanvasLayer

## Full Game pregame settings screen: the step between main_menu.gd's FULL GAME
## card and full_game.tscn. START MATCH here calls SceneWipe.change_scene() on to
## the match.
##
## Why a card row and not another settings_screen.gd list: a pregame screen is a
## small, fixed set of matchday choices you scan once and start, so this borrows
## main_menu.gd's horizontal card row: a cursor that runs across tiles, one tile
## lifted, an icon glyph as the cursor, locked tiles greyed with a padlock. Each
## tile shows a setting's name and current value, so there is no photo shader: the
## tiles are plain RetroWindow parchment panels, like settings/pause/team-list/
## remap.
##
## Two-level cursor. The row spends left/right on moving the cursor, so a card's
## value picker can't also live there:
##   ROW MODE   left/right   move across the 10 cards and the trailing START
##                           MATCH button (11 stops, wraps)
##              accept       open the focused card's picker (no-op on a locked
##                           card; on START MATCH it starts the match)
##              down         jump to START MATCH ("the button is below the
##                           cards", not a value-picker gesture)
##              up           back from START MATCH to the last selected card
##              cancel/pause back to the main menu
##   CARD OPEN  left/right   cycle THAT card's value, live (SettingsScreen.Row.
##                           cycle(), the same instant-apply row used elsewhere)
##              accept / cancel / up   close back to ROW MODE
## Cancel is swallowed by an open card rather than exiting the screen: close the
## picker first, then back out, so a stray B can never drop you out mid-edit.
##
## Mouse: hovering a card or START MATCH moves the cursor there, a left click on a
## card cycles its value one step, and a click on START MATCH starts the match
## (ActionButton normally ignores the mouse; this screen overrides that). START
## MATCH follows character_screen.gd's PLAY row / settings_screen.gd's REMAP
## CONTROLS row convention (one extra index past the real rows), just on a
## horizontal cursor, so it costs no new input binding.
##
## Locked cards: WEATHER is the last inert placeholder (the settings_screen.gd
## SCREEN SHAKE pattern): a fixed value with no on_change, and no Settings field, since inventing persisted state
## nothing consumes is what settings_screen.gd's own header argues against.
##
## Camera preview: the CAMERA card's preview is a live CameraModePreview render
## (see that class), not static screenshots. While the cursor sits on the CAMERA
## card (selected or open, the same trigger as settings_screen.gd's `_index == 2`)
## the shared _readout_strip swaps its MATCH SETUP heading and rows for a CAMERA
## PREVIEW heading plus one ZOOM row (_build_zoom_readout_row), so the one setting
## adjustable here lands at the size and position every other row uses. It always
## reflects Settings.full_game_camera_mode / camera_zoom, the same source the
## CAMERA card reads and writes.

# ── Layout ───────────────────────────────────────────────────────────
# Design resolution is 1280x720 (project.godot [display], canvas_items
# stretch). Bands are laid out in containers the way main_menu.gd's
# rewrite does — the preview band is the only one that expands, so it
# absorbs whatever the fixed bands leave and nothing can grow into the
# footer.

const DESIGN_HEIGHT := 720.0

const SCREEN_MARGIN_X := SoftBrutalist.SPACE_5      ## 40
const SCREEN_MARGIN_Y := SoftBrutalist.SPACE_3      ## 24
const BAND_GAP := int(SoftBrutalist.SPACE_2)        ## 16
const HEADER_HEIGHT := 66.0
const FOOTER_HEIGHT := 24.0

## Ten cards plus nine gaps has to clear the screen's own side margins:
## 10*106 + 9*12 = 1168, against 1280 - 40*2 = 1200 usable. Bigger than
## the old 90x96 to hold the match setup reference's layout: an icon on
## top, a two-line wrapped title ("DEFENSIVE PRESSURE") and a two-line
## wrapped value ("SMALL STADIUM") under it.
const CARD_WIDTH := 106.0
const CARD_HEIGHT := 112.0
const CARD_SEPARATION := 12
const CARD_PAD_X := 6
const CARD_PAD_Y := 9
const CARD_ICON_SIZE := 28.0
const CARD_LOCK_SIZE := 40.0
const CARD_CHEVRON_GAP := 4
## The smallest a card's value is shrunk to so one long word fits (_fit_card_value).
const CARD_VALUE_MIN_SIZE := 10
## One icon per card, in _cards order (match setup reference image).
const CARD_ICONS: Array[StringName] = [&"player_arms", &"camera", &"nodes", &"football",
	&"shield", &"pitch", &"flag", &"bars", &"clock", &"weather"]
## A locked card's padlock sits over its icon and title, as in the reference,
## on top of the greyed card; the icon underneath fades to a ghost.
const LOCKED_ICON_ALPHA := 0.35
## The formation shape badge beside the board ("6-6-6"; see
## FormationWhiteboard.line_counts()) and the rule between the readout
## column and the board.
const BADGE_SIZE := Vector2(92.0, 36.0)
const BADGE_RIGHT_MARGIN := 96.0
const BADGE_FILL := Color("#1F3A2E")
const BADGE_TEXT := Color("#F3EBD9")
const READOUT_DIVIDER_X := 296.0

## What the four fixed bands leave for the preview. Written as the
## subtraction rather than as a measured constant so moving any band's
## height re-derives this instead of silently overlapping it.
const PREVIEW_HEIGHT := DESIGN_HEIGHT - SCREEN_MARGIN_Y * 2.0 - HEADER_HEIGHT \
	- CARD_HEIGHT - ActionButton.HEIGHT - FOOTER_HEIGHT - float(BAND_GAP) * 4.0

## FormationWhiteboard draws itself to a portrait Aussie Rules aspect (Tuning's
## half-width over half-length) fitted to the height it is given, plus its
## own MARGIN inset on every side — so this is the panel width at which
## the board exactly fills the window rather than sitting in a band of
## empty parchment. Same derivation the old TEAM page used for its board panel.
const BOARD_ASPECT := 0.818
const PREVIEW_WIDTH := (PREVIEW_HEIGHT - FormationWhiteboard.MARGIN * 2.0) * BOARD_ASPECT \
	+ FormationWhiteboard.MARGIN * 2.0

## The board is centred in the preview window and sized to the height left
## after its own MARGIN, so the bottom MARGIN band of the window is empty
## parchment. The readout strip is overlaid into exactly that band — it
## costs the board no height, which is why the preview can carry a caption
## at all at this size. Four caption rows (FORMATION / CONTROL / CAMERA /
## POSITION) run a little past that band into the board's own inset — a
## harmless overlap of blank margin, not board content.
## Readout panel — FORMATION / CONTROL / CAMERA / POSITION — now a
## formatted column in the landscape card's own open parchment to the
## board's right (the portrait board is only ~PREVIEW_WIDTH wide inside a
## 900px-wide card, so roughly 280px sits empty there) rather than four
## rows of SIZE_CAPTION text squeezed onto the bottom margin of the board
## itself. READOUT_TITLE_SIZE/ROW_TITLE_SIZE/ROW_VALUE_SIZE step up from
## the old single SIZE_CAPTION throughout, now that the panel has real
## room to hold larger type.
const READOUT_INSET_X := 20.0
const READOUT_PANEL_WIDTH := 236.0
const READOUT_PANEL_HEIGHT := 224.0
const READOUT_ROW_GAP := 16
## The CAMERA row's index in the readout (FORMATION, CONTROL, CAMERA,
## POSITION — see _build_readout).
const READOUT_CAMERA_ROW := 2

## ── Camera preview ───────────────────────────────────────────────────
## The camera preview uses the existing middle preview window rather than
## creating a second window beside the card row. When the CAMERA card is
## selected, the formation whiteboard and its readout are hidden and the
## camera preview occupies the same landscape RetroWindow shell. The card
## row therefore remains completely stationary regardless of the selected
## camera mode.
##
## A real camera's own aspect, not the preview window's own wide/short
## rect — see the AspectRatioContainer this wraps in
## _build_camera_preview_content().
const CAMERA_PREVIEW_ASPECT := 16.0 / 9.0
## Exactly CAMERA_PREVIEW_ASPECT (576/324 = 16/9), not a size nearly filling
## the landscape card the way this used to be — at a wider-than-16:9 frame
## the AspectRatioContainer inside letterboxed the actual render down to
## ~636px and left the rest of the frame showing the RetroWindow panel's
## own parchment fill behind it, which read as a pale box around the
## preview (compounded by a separate SubViewport sizing bug — see
## camera_mode_preview.gd). Sizing the frame to the render's own aspect
## removes that letterbox outright, and smaller still per playtest
## feedback ("remove the white window/box... make the rendering smaller").
const CAMERA_PREVIEW_WIDTH := 576.0
const CAMERA_PREVIEW_HEIGHT := 324.0
## The render's gap to the window's right edge. The window is 900 wide and
## the readout column ends at READOUT_INSET_X + READOUT_PANEL_WIDTH (256),
## which leaves 44 px between the two.
const CAMERA_PREVIEW_RIGHT_MARGIN := 24.0


const TITLE_TEXT := "FULL GAME"
## Lifted from main_menu.gd's own FULL GAME Entry subtitle, so the card
## you picked and the screen it opens say the same thing.
const SUBTITLE_TEXT := "18-a-side, real clock, quarters, scoring"
const START_TEXT := "START MATCH"

const MATCH_SCENE := "res://scenes/modes/full_game.tscn"
## Back goes to the team select, the step before this one since the TEAM
## page was folded into it (2026-11-26: FULL GAME -> team select -> here ->
## match).
const MENU_SCENE := "res://scenes/ui/side_select_screen.tscn"

## Selection animation, matching main_menu.gd's card row: a back-out
## overshoot on the scale (a plain ease never reads as a "pop", see that
## file's CARD_POP_TRANS comment) and a cubic ease on the hard offset
## shadow growing underneath.
const CARD_ANIM_DURATION := 0.18
const CARD_POP_TRANS := Tween.TRANS_BACK
const CARD_POP_EASE := Tween.EASE_OUT
const CARD_SHADOW_TRANS := Tween.TRANS_CUBIC
const CARD_SHADOW_EASE := Tween.EASE_OUT
const CARD_SELECTED_SCALE := 1.06
## Smaller than RetroWindow.SHADOW_OFFSET's 7px card-scale slab — these
## are small tiles, and the idle-to-selected growth is what sells the lift.
const CARD_SHADOW_OFFSET_IDLE := Vector2(4.0, 4.0)
const CARD_SHADOW_OFFSET_SELECTED := Vector2(9.0, 9.0)

## Index of the CAMERA card within _cards — fixed by the literal array
## built in _ready(), named here rather than left as a bare "1" everywhere
## the camera preview needs to know which card triggers it.
const CAMERA_CARD_INDEX := 1

## Index of the YOUR POSITION card — locked whenever PLAYER CONTROL is FULL TEAM.
const YOUR_POSITION_CARD_INDEX := 5

## Index of the DEFENSIVE PRESSURE card. While the cursor is on it the board
## shows the opposition's 18 outlined dots and the marking links (playtest
## 2026-11-26: "when I am changing the defensive pressure it should show
## the opponents dots to help visualise how the players adjust relative to
## their player"). Pressure pulls your markers toward or away from their
## mirrored opponent (FormationWhiteboard.PRESSURE_GAP), which only reads
## with the opponent drawn. Off on every other card, so the board stays as
## clean as it was.
const DEFENSIVE_PRESSURE_CARD_INDEX := 4


## One setting tile. `row` is SettingsScreen.Row — the project's
## established cycling-value shape, reused rather than re-declared
## (settings_screen.gd owns it). `locked` is what
## separates the four inert placeholder cards from the five real ones: a
## locked card has a single-option Row with no on_change (settings_
## screen.gd's SCREEN SHAKE pattern) AND never opens a picker at all.
class Card:
	var row: SettingsScreen.Row
	var locked: bool

	var frame: Control
	var shadow: Panel
	var body: Panel
	var title_label: Label
	var value_label: Label
	var glyph: UIIcon
	var lock_icon: UIIcon
	var chevron_left: Label
	var chevron_right: Label

	func _init(p_row: SettingsScreen.Row, p_locked := false) -> void:
		row = p_row
		locked = p_locked


var _cards: Array[Card] = []

## 0.._cards.size()-1 selects a card; _cards.size() is the trailing START
## MATCH stop (see this file's header).
var _index := 0

## Last card _index pointed at before jumping to the trailing START MATCH
## stop — restored by _leave_start() so "up" from START MATCH is a real
## inverse of "down" into it, not a reset to card 0.
var _last_card_index := 0

## True while one functional card's value picker is open — the second
## level of the cursor. Never true for a locked card or for START MATCH.
var _open := false

## Latched while a SceneWipe is in flight, same guard every other screen
## in this project uses, so a second Enter during the wipe can't queue a
## second scene change.
var _busy := false

var _whiteboard: FormationWhiteboard
var _shape_badge: PanelContainer
var _shape_label: Label
var _readout_values: Array[Label] = []
var _start_button: ActionButton
var _start_band: Control
var _hints: DeviceHintBar

var _card_row: HBoxContainer

## The live camera preview lives inside the existing middle preview
## window, toggled as a single camera-preview state rather than sliding a
## second window beside the card row.
var _camera_preview_container: Control
var _camera_preview_live: CameraModePreview
## True while the camera options (zoom, for now) hold the cursor: entered with
## up from the CAMERA card, so a controller can change the preview's zoom.
var _cam_adjust := false

## The shared readout strip (MATCH SETUP / CAMERA PREVIEW — see
## _build_readout()'s own header) and the pieces _set_camera_preview_
## active() swaps between its two states.
var _readout_strip: VBoxContainer
var _readout_backing: Panel
var _readout_title: Label
var _readout_row_columns: Array[VBoxContainer] = []
var _zoom_readout_column: VBoxContainer
var _zoom_value_label: Label
var _zoom_chevron_left: Control
var _zoom_chevron_right: Control
var _zoom_row_mouse_over := false
## CAMERA ANGLE's readout row beside ZOOM's (2026-12-28), built the same way.
var _angle_readout_column: VBoxContainer
var _angle_value_label: Label
var _angle_chevron_left: Control
var _angle_chevron_right: Control
var _angle_row_mouse_over := false
## Which camera option holds the cursor while `_cam_adjust` is on.
const CAM_ROW_ZOOM := 0
const CAM_ROW_ANGLE := 1
var _cam_row := CAM_ROW_ZOOM


func _ready() -> void:
	# A menu, not the match: full_game.tscn sets its own mode/phase when it
	# actually loads.
	GameState.phase = GameState.Phase.MENU
	# Defensive: reached this screen without going through career_pregame_
	# screen.gd (the only place that sets this true), so this is definitely
	# a quick-play match — guards against a stale true left over from a
	# Career match that was quit out of before reaching full time, which
	# would otherwise make full_game.gd try to spawn from an empty/stale
	# Career roster on the very next quick-play match.
	GameState.career_active = false

	_cards = [
		Card.new(SettingsScreen.Row.new("PLAYER CONTROL",
			["1 PLAYER", "FULL TEAM"], Settings.player_control_mode,
			_set_player_control)),
		Card.new(SettingsScreen.Row.new("CAMERA",
			["3RD PERSON", "FULL-SIDE"], Settings.full_game_camera_mode,
			_set_camera_mode)),
		Card.new(SettingsScreen.Row.new("FORMATION",
			_formation_options(), Settings.home_formation_index, _set_formation)),
		Card.new(SettingsScreen.Row.new("BALL MOVEMENT",
			["CORRIDOR", "MUTUAL", "BOUNDARY"], Settings.home_ball_movement,
			_set_ball_movement)),
		Card.new(SettingsScreen.Row.new("DEFENSIVE PRESSURE",
			["LOOSE", "BALANCED", "TIGHT"], Settings.home_defensive_pressure,
			_set_defensive_pressure)),
		Card.new(SettingsScreen.Row.new("YOUR POSITION",
			_your_position_options(), Settings.home_human_slot, _set_your_position)),
		# FIELD was the inert VENUE card (playtest 2026-10-30: "add a field-
		# select option to the full-game pregame screen"). Same setting as
		# Settings' FIELD row; it applies on the match load. The names drop
		# that row's "FIELD N ·": the card is titled FIELD, and with it
		# "SMALL STADIUM" ran to three lines and out of the card.
		Card.new(SettingsScreen.Row.new("FIELD",
			["PARK", "BUSH", "REGIONAL", "SMALL STADIUM"], Settings.field_style, _set_field_style)),
		# DIFFICULTY and QUARTER LENGTH were inert placeholders until
		# 2026-12-20. DIFFICULTY only sets the opposition's attributes for
		# now (Settings.quick_difficulty, RosterGenerator.difficulty_squad());
		# QUARTER LENGTH is Tuning.QUARTER_LENGTH_OPTIONS. Both apply on the
		# match load.
		Card.new(SettingsScreen.Row.new("DIFFICULTY",
			Settings.DIFFICULTY_NAMES, Settings.quick_difficulty, _set_difficulty)),
		Card.new(SettingsScreen.Row.new("QUARTER LENGTH",
			Settings.quarter_length_names(), Settings.quarter_length_index,
			_set_quarter_length)),
		# Still an inert placeholder — see this file's header.
		Card.new(SettingsScreen.Row.new("WEATHER", ["CLEAR"]), true),
	]

	_update_your_position_lock()
	_build()
	# _refresh() drives the preview too, so there is no separate seeding
	# call — one path keeps the cards and the window from ever disagreeing.
	_refresh()


## Read straight off Settings.FORMATION_PRESETS rather than hardcoded, so
## this card can never drift from settings.gd's own preset table if a
## fourth shape is added there.
func _formation_options() -> Array[String]:
	var options: Array[String] = []
	for preset: Dictionary in Settings.FORMATION_PRESETS:
		options.append(String(preset["name"]))
	return options


## One entry per HOME roster slot: "<n> <label>" (1-based roster index +
## the TeamFormation short label), so repeated labels (two BPs, two wings,
## …) still read distinctly and the number doubles as the roster-index
## cue. Static — every slot 0..TEAM_SIZE-1 is a real player at 18-a-side —
## so unlike a formation-preset-derived list it never has to rebuild when
## another card changes. Slot 0 is the AI centre-bounce ruck (full_game.gd
## _bounce_off); it's offered anyway — human-as-ruck is allowed, it just
## can't actively palm a hit-out. Only consumed in SINGLE_PLAYER mode; the
## card always shows (FULL TEAM ignores home_human_slot).
func _your_position_options() -> Array[String]:
	var options: Array[String] = []
	for i in Tuning.TEAM_SIZE:
		options.append("%d %s" % [i + 1, String(TeamFormation.roster_slot(i)["label"])])
	return options


# ── Input ────────────────────────────────────────────────────────────

func _unhandled_input(event: InputEvent) -> void:
	if _busy:
		return

	# Camera options (2026-12-07 playtest: the preview's zoom couldn't be
	# changed from a controller): up from the CAMERA card steps into them,
	# left/right changes the value, A / B steps back out. ZOOM and ANGLE are the
	# two options (2026-12-28): up / down moves between them, and down from
	# ANGLE or up from ZOOM steps back out; movement will join them as a row.
	if _cam_adjust:
		var down := event.is_action_pressed(&"move_back") or event.is_action_pressed(&"ui_down")
		var up := event.is_action_pressed(&"move_forward") or event.is_action_pressed(&"ui_up")
		if event.is_action_pressed(&"move_left") or event.is_action_pressed(&"ui_left"):
			_step_camera_option(-1)
		elif event.is_action_pressed(&"move_right") or event.is_action_pressed(&"ui_right"):
			_step_camera_option(1)
		elif down and _cam_row == CAM_ROW_ZOOM:
			_cam_row = CAM_ROW_ANGLE
			_refresh()
		elif up and _cam_row == CAM_ROW_ANGLE:
			_cam_row = CAM_ROW_ZOOM
			_refresh()
		elif event.is_action_pressed(&"ui_accept") or event.is_action_pressed(&"confirm") \
				or event.is_action_pressed(&"ui_cancel") or event.is_action_pressed(&"decline") \
				or event.is_action_pressed(&"pause") or down or up:
			_cam_adjust = false
			_refresh()
		return

	# Level two: a card is open, so left/right belongs to its value picker
	# rather than to the row cursor, and cancel closes the picker instead
	# of leaving the screen.
	if _open:
		if event.is_action_pressed(&"move_left") or event.is_action_pressed(&"ui_left"):
			_cycle(-1)
		elif event.is_action_pressed(&"move_right") or event.is_action_pressed(&"ui_right"):
			_cycle(1)
		elif event.is_action_pressed(&"ui_accept") or event.is_action_pressed(&"confirm") \
				or event.is_action_pressed(&"ui_cancel") or event.is_action_pressed(&"decline") \
				or event.is_action_pressed(&"pause") \
				or event.is_action_pressed(&"move_forward") or event.is_action_pressed(&"ui_up"):
			_close_card()
		return

	# Level one: the row cursor. Same left/right pair main_menu.gd's _move()
	# listens on; up/down are spent moving to/from the trailing START MATCH
	# stop instead of main_menu.gd's up/down-as-left/right aliases, since
	# this screen has something real sitting below the row to navigate to.
	if event.is_action_pressed(&"move_left") or event.is_action_pressed(&"ui_left"):
		_move(-1)
	elif event.is_action_pressed(&"move_right") or event.is_action_pressed(&"ui_right"):
		_move(1)
	elif event.is_action_pressed(&"ui_accept") or event.is_action_pressed(&"confirm"):
		_activate()
	elif event.is_action_pressed(&"move_back") or event.is_action_pressed(&"ui_down"):
		_go_to_start()
	elif event.is_action_pressed(&"move_forward") or event.is_action_pressed(&"ui_up"):
		_leave_start()
	elif event.is_action_pressed(&"pause") or event.is_action_pressed(&"ui_cancel") \
			or event.is_action_pressed(&"decline"):
		_back()


## Cards plus the trailing START MATCH stop.
func _stop_count() -> int:
	return _cards.size() + 1


func _move(step: int) -> void:
	_index = (_index + step + _stop_count()) % _stop_count()
	if _index < _cards.size():
		_last_card_index = _index
	_refresh()


## Down, from anywhere in the row (a card or already at START MATCH):
## jump straight to the trailing stop. Idempotent so mashing down never
## does anything surprising once you're there.
func _go_to_start() -> void:
	_index = _cards.size()
	_refresh()


## Up, from START MATCH only: back to whichever card sent you there. A
## no-op from inside the card row — there's nothing above it to go to.
func _leave_start() -> void:
	if _index == CAMERA_CARD_INDEX:
		_cam_adjust = true
		_cam_row = CAM_ROW_ZOOM
		_refresh()
		return
	if _index != _cards.size():
		return
	_index = _last_card_index
	_refresh()


func _activate() -> void:
	if _index == _cards.size():
		_start_match()
		return
	# Locked card: a deliberate no-op, exactly like main_menu.gd's
	# _select() on a locked mode entry.
	_open_card()


func _open_card() -> void:
	if _index >= _cards.size():
		return
	if _cards[_index].locked:
		return
	_open = true
	_refresh()


func _close_card() -> void:
	_open = false
	_refresh()


## Instant-apply, like every other cycling row in this project:
## Row.cycle() calls the on_change below, which writes straight into
## Settings and persists, and _refresh() then redraws the card and the
## preview from the value that is already live.
func _cycle(step: int) -> void:
	if _index >= _cards.size():
		return
	_cards[_index].row.cycle(step)
	_refresh()


## Hovering a card moves the row cursor to it, same as arrowing over —
## closes any open picker first, since the mouse never opens one (a click
## changes the value directly instead, see _on_card_input()).
func _on_card_hovered(index: int) -> void:
	_cam_adjust = false
	_index = index
	_last_card_index = index
	_open = false
	_refresh()


## A click is the mouse's whole interaction with a card: no open/close
## step, just "this click changed the value by one", locked cards
## excepted (selecting one is still fine, changing it is not).
func _on_card_input(event: InputEvent, index: int) -> void:
	if not (event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_LEFT):
		return
	_index = index
	_last_card_index = index
	_open = false
	if not _cards[index].locked:
		_cards[index].row.cycle(1)
	_refresh()


func _start_match() -> void:
	if _busy:
		return
	_busy = true
	Settings.save()
	SceneWipe.change_scene(MATCH_SCENE)


func _back() -> void:
	if _busy:
		return
	_busy = true
	Settings.save()
	SceneWipe.change_scene(MENU_SCENE)


# ── Setting writes ───────────────────────────────────────────────────
# Each writes its Settings field and saves immediately, so a value is
# persisted the moment it is chosen rather than only on the way out —
# this screen has two exits (START MATCH and back) and one of them hands
# straight over to a match that reads these same fields.

func _set_player_control(index: int) -> void:
	Settings.player_control_mode = index as Settings.PlayerControlMode
	Settings.save()
	_update_your_position_lock()


func _update_your_position_lock() -> void:
	if _cards.size() <= YOUR_POSITION_CARD_INDEX:
		return
	_cards[YOUR_POSITION_CARD_INDEX].locked = \
		Settings.player_control_mode != Settings.PlayerControlMode.SINGLE_PLAYER


func _set_camera_mode(index: int) -> void:
	Settings.full_game_camera_mode = index as Settings.FullGameCameraMode
	Settings.save()


func _set_formation(index: int) -> void:
	Settings.home_formation_index = index
	Settings.save()


func _set_your_position(index: int) -> void:
	Settings.home_human_slot = index
	Settings.save()


func _set_ball_movement(index: int) -> void:
	Settings.home_ball_movement = index as Settings.BallMovementPreference
	Settings.save()


func _set_field_style(index: int) -> void:
	Settings.field_style = index as Settings.FieldStyle
	Settings.save()


func _set_difficulty(index: int) -> void:
	Settings.quick_difficulty = index as Settings.Difficulty
	Settings.save()


func _set_quarter_length(index: int) -> void:
	Settings.quarter_length_index = index
	Settings.save()


func _set_defensive_pressure(index: int) -> void:
	Settings.home_defensive_pressure = index as Settings.DefensivePressure
	Settings.save()


# ── Build ────────────────────────────────────────────────────────────

func _build() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	# The oval behind the panels (match setup reference image), from
	# menu_backdrop.tscn in its still mode: the Settings field, one held
	# framing rather than the main menu's montage.
	root.add_child(_build_field_backdrop())

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override(&"margin_left", int(SCREEN_MARGIN_X))
	margin.add_theme_constant_override(&"margin_right", int(SCREEN_MARGIN_X))
	margin.add_theme_constant_override(&"margin_top", int(SCREEN_MARGIN_Y))
	margin.add_theme_constant_override(&"margin_bottom", int(SCREEN_MARGIN_Y))
	root.add_child(margin)

	var bands := VBoxContainer.new()
	bands.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bands.add_theme_constant_override(&"separation", BAND_GAP)
	margin.add_child(bands)

	_build_header(bands)
	_build_preview(bands)
	_build_card_row(bands)
	_build_start_band(bands)
	_build_footer(bands)


func _build_field_backdrop() -> SubViewportContainer:
	var container := SubViewportContainer.new()
	container.set_anchors_preset(Control.PRESET_FULL_RECT)
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	container.stretch = true
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	viewport.handle_input_locally = false
	container.add_child(viewport)
	var backdrop := (load("res://scenes/ui/menu_backdrop.tscn") as PackedScene).instantiate() \
		as MenuBackdrop
	backdrop.still = true
	viewport.add_child(backdrop)
	return container


func _build_header(parent: Control) -> void:
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.custom_minimum_size.y = HEADER_HEIGHT
	column.alignment = BoxContainer.ALIGNMENT_BEGIN
	column.add_theme_constant_override(&"separation", int(SoftBrutalist.SPACE_1))
	parent.add_child(column)

	# Top-left, not centred like main_menu.gd's own header: this screen
	# already has a centred object (the preview window), and a centred
	# title stacked directly over it reads as one column of centred things
	# with the card row hanging off the bottom.
	column.add_child(SoftBrutalist.label(TITLE_TEXT, SoftBrutalist.SIZE_DISPLAY,
		RetroWindow.BORDER, SoftBrutalist.WEIGHT_HEAVY, SoftBrutalist.TRACK_DISPLAY))
	# Darker than MUTED: it sits on the oval's sky now, not cream paper.
	column.add_child(SoftBrutalist.label(SUBTITLE_TEXT, SoftBrutalist.SIZE_BODY,
		Color(RetroWindow.BORDER, 0.8), SoftBrutalist.WEIGHT_BOLD, SoftBrutalist.TRACK_LABEL))


## The preview window: a RetroWindow shell holding a live
## FormationWhiteboard (the project's existing tactics board — the same
## component the old TEAM page staged, driven by the same three
## Settings dials) plus an overlaid readout strip.
##
## The board alone can only reflect three of the five real settings —
## it moves its 18 markers for FORMATION, BALL MOVEMENT and DEFENSIVE
## PRESSURE, but it has no concept of
## who is holding the controller or where the camera is. Rather than
## teach it two settings that have nothing to do with formation geometry
## (it is a pure formation-geometry component), the two
## remaining settings are shown in the readout strip below the board, and
## FORMATION is echoed there as well so its change is unambiguous rather
## than "some dots moved a bit".
## The preview band is a full-width landscape RetroWindow card (the landscape
## panel IS the card, not a border over a portrait one). The formation
## whiteboard sits portrait-sized and centred inside it. The readout strip
## is a formatted column docked to the card's right edge, in the open
## parchment beside the (narrower) portrait board — see READOUT_PANEL_*.
##
## This band is the formation whiteboard preview and is untouched by the
## camera preview added below — the camera preview is a separate window
## that slides in beside the card row instead.
func _build_preview(parent: Control) -> void:
	var band := HBoxContainer.new()
	band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	band.size_flags_vertical = Control.SIZE_EXPAND_FILL
	band.alignment = BoxContainer.ALIGNMENT_CENTER
	parent.add_child(band)

	# Landscape card — fixed width, centred; slightly inset from the screen edges.
	var wrapper := Control.new()
	wrapper.custom_minimum_size = Vector2(900.0, PREVIEW_HEIGHT)
	wrapper.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	wrapper.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	wrapper.mouse_filter = Control.MOUSE_FILTER_IGNORE
	band.add_child(wrapper)

	var shadow := Panel.new()
	shadow.set_anchors_preset(Control.PRESET_FULL_RECT)
	shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shadow_style := StyleBoxFlat.new()
	shadow_style.bg_color = RetroWindow.SHADOW
	shadow_style.set_corner_radius_all(RetroWindow.RADIUS)
	shadow.add_theme_stylebox_override(&"panel", shadow_style)
	shadow.offset_left = 6; shadow.offset_right = 6
	shadow.offset_top  = 6; shadow.offset_bottom = 6
	wrapper.add_child(shadow)

	var body := Panel.new()
	body.set_anchors_preset(Control.PRESET_FULL_RECT)
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_theme_stylebox_override(&"panel", RetroWindow.panel_style())
	wrapper.add_child(body)

	# Portrait-sized holder, centred in the landscape card. The whiteboard
	# fills it; the readout strip overlays its bottom edge (same as before).
	var board_holder := Control.new()
	board_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board_holder.set_anchors_preset(Control.PRESET_CENTER)
	board_holder.offset_left   = -PREVIEW_WIDTH * 0.5
	board_holder.offset_right  =  PREVIEW_WIDTH * 0.5
	board_holder.offset_top    = -PREVIEW_HEIGHT * 0.5
	board_holder.offset_bottom =  PREVIEW_HEIGHT * 0.5
	body.add_child(board_holder)

	_whiteboard = FormationWhiteboard.new()
	_whiteboard.set_anchors_preset(Control.PRESET_FULL_RECT)
	_whiteboard.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_whiteboard.show_defend_caption = true
	board_holder.add_child(_whiteboard)

	_build_shape_badge(body)

	# Live preview built first, readout strip second — Control siblings
	# draw in child order, and the readout (MATCH SETUP / CAMERA PREVIEW)
	# has to land on top of the live render the same way it already sits
	# on top of the formation whiteboard beneath it.
	_build_camera_preview_content(body)
	_build_readout(body)

## Dark pill to the board's right naming the shape it draws ("6-6-6"),
## filled from FormationWhiteboard.line_counts() in _sync_preview(). Hidden
## with the board while the camera preview has the window.
func _build_shape_badge(parent: Control) -> void:
	_shape_badge = PanelContainer.new()
	_shape_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shape_badge.anchor_left = 1.0
	_shape_badge.anchor_right = 1.0
	_shape_badge.anchor_top = 0.5
	_shape_badge.anchor_bottom = 0.5
	_shape_badge.offset_right = -BADGE_RIGHT_MARGIN
	_shape_badge.offset_left = -BADGE_RIGHT_MARGIN - BADGE_SIZE.x
	_shape_badge.offset_top = -BADGE_SIZE.y * 0.5
	_shape_badge.offset_bottom = BADGE_SIZE.y * 0.5
	var style := StyleBoxFlat.new()
	style.bg_color = BADGE_FILL
	style.set_corner_radius_all(6)
	_shape_badge.add_theme_stylebox_override(&"panel", style)
	parent.add_child(_shape_badge)

	_shape_label = SoftBrutalist.label("", SoftBrutalist.SIZE_HEADING, BADGE_TEXT,
		SoftBrutalist.WEIGHT_HEAVY, SoftBrutalist.TRACK_LABEL)
	_shape_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_shape_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_shape_badge.add_child(_shape_label)


## Live render fills the window (CameraModePreview — see its own header
## for why this replaced the old static fullside.png/3rdperson.png
## screenshots). The CAMERA PREVIEW heading and its ZOOM control live in
## the shared _readout_strip now (see _build_readout()/_set_camera_
## preview_active()), not a separate header built here — user ask: "make
## the 'Camera preview' header the same size and position as the 'Match
## setup'... have the single zoom option in similar position as the
## [FORMATION/CONTROL/etc rows]".
func _build_camera_preview_content(parent: Control) -> void:
	# Right of the readout column, not centred under it (playtest
	# 2026-10-29: "the camera preview settings still look bad"). Centred,
	# the 576-wide render ran ~90 px under the CAMERA PREVIEW / ZOOM column.
	_camera_preview_container = Control.new()
	_camera_preview_container.anchor_left = 1.0
	_camera_preview_container.anchor_right = 1.0
	_camera_preview_container.anchor_top = 0.5
	_camera_preview_container.anchor_bottom = 0.5
	_camera_preview_container.offset_right = -CAMERA_PREVIEW_RIGHT_MARGIN
	_camera_preview_container.offset_left = -CAMERA_PREVIEW_RIGHT_MARGIN - CAMERA_PREVIEW_WIDTH
	_camera_preview_container.offset_top = -CAMERA_PREVIEW_HEIGHT * 0.5
	_camera_preview_container.offset_bottom = CAMERA_PREVIEW_HEIGHT * 0.5
	_camera_preview_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_camera_preview_container.visible = false
	parent.add_child(_camera_preview_container)

	var cam_style := StyleBoxFlat.new()
	cam_style.bg_color = Color(RetroWindow.PANEL, 0.0)
	cam_style.border_color = RetroWindow.BORDER
	cam_style.set_border_width_all(2)
	cam_style.set_corner_radius_all(RetroWindow.RADIUS)
	var frame := Panel.new()
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_theme_stylebox_override(&"panel", cam_style)
	_camera_preview_container.add_child(frame)

	# AspectRatioContainer, not a plain full-rect fill — user report: "scale
	# the resolution but maintain aspect ratio, make it a little smaller".
	# Letterboxes to CAMERA_PREVIEW_ASPECT and centres within the frame,
	# rather than stretching the render to fit the frame's own wide/short
	# rect.
	var aspect := AspectRatioContainer.new()
	aspect.set_anchors_preset(Control.PRESET_FULL_RECT)
	aspect.offset_left = 2.0
	aspect.offset_top = 2.0
	aspect.offset_right = -2.0
	aspect.offset_bottom = -2.0
	aspect.ratio = CAMERA_PREVIEW_ASPECT
	aspect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(aspect)

	_camera_preview_live = CameraModePreview.new()
	_camera_preview_live.set_anchors_preset(Control.PRESET_FULL_RECT)
	aspect.add_child(_camera_preview_live)


## A formatted column — title, rule, four label/value rows — docked to the
## card's left edge (see READOUT_PANEL_* above). Parented to the window's
## front Panel rather than to the MarginContainer the board fills, and
## positioned by anchors rather than sorted into any container's layout, so
## it sits beside the board instead of being squeezed under it.
##
## Also carries the CAMERA PREVIEW heading and its ZOOM row — this one
## strip is reused wholesale rather than building a second one, so the
## live preview's own heading/adjustable-value naturally lands at the same
## size and position as MATCH SETUP's (user ask: "make the 'Camera
## preview' header the same size and position as the 'Match setup'...
## have the single zoom option in similar position as the [other rows]").
## _set_camera_preview_active() swaps the title text and which rows are
## visible; nothing here differs between the two states except that.
func _build_readout(panel: Control) -> void:
	# A faint backing, CAMERA PREVIEW state only — MATCH SETUP reads fine
	# straight over the whiteboard's own parchment card same as always, but
	# the live render's grass can run dark right under the same text, so
	# this gives it the contrast back without touching the normal case.
	# Same faint-overlay idea DebugHud's own panel already uses over the
	# 3D view, not a new visual language.
	_readout_backing = Panel.new()
	_readout_backing.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_readout_backing.offset_left = READOUT_INSET_X - 10.0
	_readout_backing.offset_right = READOUT_INSET_X + READOUT_PANEL_WIDTH + 10.0
	_readout_backing.offset_top = READOUT_INSET_X - 8.0
	_readout_backing.offset_bottom = READOUT_INSET_X + READOUT_PANEL_HEIGHT + 8.0
	_readout_backing.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_readout_backing.add_theme_stylebox_override(&"panel",
		SoftBrutalist.panel_style(Color(SoftBrutalist.PANEL, 0.55), SoftBrutalist.RADIUS_MD,
			Color(RetroWindow.BORDER, 0.3)))
	_readout_backing.visible = false
	panel.add_child(_readout_backing)

	var strip := VBoxContainer.new()
	_readout_strip = strip
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strip.alignment = BoxContainer.ALIGNMENT_BEGIN
	strip.set_anchors_preset(Control.PRESET_TOP_LEFT)
	strip.offset_left = READOUT_INSET_X
	strip.offset_right = READOUT_INSET_X + READOUT_PANEL_WIDTH
	strip.offset_top = READOUT_INSET_X
	strip.offset_bottom = READOUT_INSET_X + READOUT_PANEL_HEIGHT
	strip.add_theme_constant_override(&"separation", READOUT_ROW_GAP)
	panel.add_child(strip)

	_readout_title = SoftBrutalist.label("MATCH SETUP", SoftBrutalist.SIZE_HEADING,
		RetroWindow.BORDER, SoftBrutalist.WEIGHT_HEAVY, SoftBrutalist.TRACK_TITLE)
	strip.add_child(_readout_title)

	var divider := ColorRect.new()
	divider.color = RetroWindow.BORDER
	divider.custom_minimum_size = Vector2(0.0, 1.0)
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strip.add_child(divider)

	# Vertical rule closing the readout column off from the board, starting
	# under the heading (match setup reference image).
	var column_rule := ColorRect.new()
	column_rule.color = Color(RetroWindow.BORDER, 0.55)
	column_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column_rule.set_anchors_preset(Control.PRESET_TOP_LEFT)
	column_rule.offset_left = READOUT_DIVIDER_X
	column_rule.offset_right = READOUT_DIVIDER_X + 1.0
	column_rule.offset_top = READOUT_INSET_X + 64.0
	column_rule.offset_bottom = READOUT_INSET_X + READOUT_PANEL_HEIGHT + 8.0
	panel.add_child(column_rule)

	for title: String in ["FORMATION", "CONTROL", "CAMERA", "POSITION"]:
		var row_parts := _build_readout_row(strip, title)
		_readout_row_columns.append(row_parts[0] as VBoxContainer)
		_readout_values.append(row_parts[1] as Label)

	var zoom_parts := _build_zoom_readout_row(strip, "ZOOM", CAM_ROW_ZOOM)
	_zoom_readout_column = zoom_parts[0] as VBoxContainer
	_zoom_value_label = zoom_parts[1] as Label
	_zoom_chevron_left = zoom_parts[2] as Control
	_zoom_chevron_right = zoom_parts[3] as Control
	_zoom_readout_column.visible = false
	var angle_parts := _build_zoom_readout_row(strip, "ANGLE", CAM_ROW_ANGLE)
	_angle_readout_column = angle_parts[0] as VBoxContainer
	_angle_value_label = angle_parts[1] as Label
	_angle_chevron_left = angle_parts[2] as Control
	_angle_chevron_right = angle_parts[3] as Control
	_angle_readout_column.visible = false


## Returns [column, value_label] — an Array rather than a second out-param,
## since GDScript has no tuple/struct return; destructured by both callers
## above via `a, b = _build_...()`.
func _build_readout_row(parent: Control, title: String) -> Array:
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override(&"separation", 1)
	parent.add_child(column)

	var title_label := SoftBrutalist.label(title, SoftBrutalist.SIZE_LABEL,
		SoftBrutalist.MUTED, SoftBrutalist.WEIGHT_BOLD, SoftBrutalist.TRACK_LABEL)
	column.add_child(title_label)

	var value_label := SoftBrutalist.label("", SoftBrutalist.SIZE_BODY,
		RetroWindow.ACCENT, SoftBrutalist.WEIGHT_BOLD, SoftBrutalist.TRACK_NONE)
	column.add_child(value_label)
	return [column, value_label]


## Same title-above-value shape _build_readout_row() gives every other
## row, except the value is flanked by two clickable chevrons instead of
## being read-only — the one setting adjustable directly in this preview.
## The chevrons stay invisible until the row is hovered (mouse) or either
## one holds keyboard/gamepad focus, same "only show it on hover" rule
## _refresh()'s own card chevrons now follow (user ask: "remove the
## arrows from the options... unless that card is on hover"), and both
## chevrons are real focusable Controls (not mouse-only) so Tab/D-pad
## navigation and `confirm` can reach them too — see
## _build_zoom_arrow()/_on_zoom_row_focus_changed().
func _build_zoom_readout_row(parent: Control, title: String, cam_row: int) -> Array:
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override(&"separation", 1)
	parent.add_child(column)

	column.add_child(SoftBrutalist.label(title, SoftBrutalist.SIZE_LABEL,
		SoftBrutalist.MUTED, SoftBrutalist.WEIGHT_BOLD, SoftBrutalist.TRACK_LABEL))

	var row := HBoxContainer.new()
	# PASS, not IGNORE/STOP: the row itself only wants mouse_entered/exited
	# for the hover reveal below, not to intercept clicks the two chevron
	# Controls (each their own STOP) need to receive directly.
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_theme_constant_override(&"separation", 6)
	row.mouse_entered.connect(_on_zoom_row_mouse.bind(true, cam_row))
	row.mouse_exited.connect(_on_zoom_row_mouse.bind(false, cam_row))
	column.add_child(row)

	var chevron_left := _build_zoom_arrow("‹", -1, cam_row)
	row.add_child(chevron_left)
	var value := SoftBrutalist.label("", SoftBrutalist.SIZE_BODY,
		RetroWindow.ACCENT, SoftBrutalist.WEIGHT_BOLD, SoftBrutalist.TRACK_NONE)
	row.add_child(value)
	var chevron_right := _build_zoom_arrow("›", 1, cam_row)
	row.add_child(chevron_right)

	return [column, value, chevron_left, chevron_right]


## One clickable-or-confirmable chevron. Real Control focus (FOCUS_ALL),
## unlike every other hand-built control in this screen (see action_
## button.gd's own header on why those stay mouse/cursor-only) — this is
## the one control here with no existing row-cursor equivalent to drive
## it from, so it needs Godot's own focus traversal to be gamepad/keyboard
## reachable at all (user ask: "improve the accessibility... for mouse and
## keyboard... and controller"). The default focus stylebox is suppressed
## since the reveal-on-focus behaviour below is this control's whole
## visible state already.
func _build_zoom_arrow(glyph: String, step: int, cam_row: int) -> Control:
	var hit := Control.new()
	hit.custom_minimum_size = Vector2(28.0, 28.0)
	hit.mouse_filter = Control.MOUSE_FILTER_STOP
	hit.focus_mode = Control.FOCUS_ALL
	hit.add_theme_stylebox_override(&"focus", StyleBoxEmpty.new())
	hit.modulate.a = 0.0
	hit.gui_input.connect(_on_zoom_arrow_input.bind(step, cam_row))
	hit.focus_entered.connect(_on_zoom_row_focus_changed)
	hit.focus_exited.connect(_on_zoom_row_focus_changed)

	var label := SoftBrutalist.label(glyph, SoftBrutalist.SIZE_BODY, RetroWindow.BORDER,
		SoftBrutalist.WEIGHT_BOLD, SoftBrutalist.TRACK_NONE)
	label.set_anchors_preset(Control.PRESET_FULL_RECT)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hit.add_child(label)
	return hit


func _on_zoom_row_mouse(over: bool, cam_row: int) -> void:
	if cam_row == CAM_ROW_ANGLE:
		_angle_row_mouse_over = over
	else:
		_zoom_row_mouse_over = over
	_update_zoom_arrows_visible()


func _on_zoom_row_focus_changed() -> void:
	_update_zoom_arrows_visible()


func _update_zoom_arrows_visible() -> void:
	_show_chevrons(_zoom_chevron_left, _zoom_chevron_right,
		_zoom_row_mouse_over or (_cam_adjust and _cam_row == CAM_ROW_ZOOM))
	_show_chevrons(_angle_chevron_left, _angle_chevron_right,
		_angle_row_mouse_over or (_cam_adjust and _cam_row == CAM_ROW_ANGLE))


func _show_chevrons(left: Control, right: Control, active: bool) -> void:
	var show_now := active \
		or (is_instance_valid(left) and left.has_focus()) \
		or (is_instance_valid(right) and right.has_focus())
	var target_alpha := 1.0 if show_now else 0.0
	if is_instance_valid(left):
		left.modulate.a = target_alpha
	if is_instance_valid(right):
		right.modulate.a = target_alpha


func _on_zoom_arrow_input(event: InputEvent, step: int, cam_row: int) -> void:
	var clicked: bool = event is InputEventMouseButton and event.pressed \
		and event.button_index == MOUSE_BUTTON_LEFT
	# Control.gui_input also receives key/joypad input once the control has
	# focus — see career_dashboard_screen.gd's _on_next_game_gui_input()
	# for the same "confirm activates a focused control" shape.
	if not (clicked or event.is_action_pressed(&"confirm")):
		return
	if cam_row == CAM_ROW_ANGLE:
		_step_angle(step)
	else:
		_step_zoom(step)


## One notch of the preview's zoom (the chevrons, and left / right while the
## camera options are open), saved and shown at once.
func _step_zoom(step: int) -> void:
	Settings.camera_zoom = CameraZoom.stepped(Settings.camera_zoom, step)
	Settings.save()
	_sync_camera_preview()


## One notch of the preview's angle, the same way.
func _step_angle(step: int) -> void:
	Settings.camera_angle = CameraAngle.stepped(Settings.camera_angle, step)
	Settings.save()
	_sync_camera_preview()


## Left / right while the camera options are open: whichever has the cursor.
func _step_camera_option(step: int) -> void:
	if _cam_row == CAM_ROW_ANGLE:
		_step_angle(step)
	else:
		_step_zoom(step)


func _build_card_row(parent: Control) -> void:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.custom_minimum_size.y = CARD_HEIGHT
	# Cards are shrink-sized, so without this they bunch against the row's
	# left edge instead of sitting centred under the preview window.
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override(&"separation", CARD_SEPARATION)
	parent.add_child(row)
	# Kept so the camera preview can slide this exact container left as a
	# unit (see this file's header) — individual cards never move for the
	# camera preview, only for their own selection pop in _animate_card().
	_card_row = row

	for i in _cards.size():
		_build_card(_cards[i], i)
		row.add_child(_cards[i].frame)


func _build_card(card: Card, index: int) -> void:
	var frame := Control.new()
	frame.custom_minimum_size = Vector2(CARD_WIDTH, CARD_HEIGHT)
	frame.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	frame.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	# STOP, not IGNORE: this card has to be the one thing under the mouse
	# that actually receives the click (see _on_card_input()) — every
	# descendant built below stays IGNORE, so none of them steal the
	# event, and it falls through to frame the way main_menu.gd's own
	# mouse-only footer actions rely on the same fall-through.
	frame.mouse_filter = Control.MOUSE_FILTER_STOP
	frame.mouse_entered.connect(_on_card_hovered.bind(index))
	frame.gui_input.connect(_on_card_input.bind(index))
	card.frame = frame

	# Hard offset shadow, added first so everything after it draws on top.
	# RetroWindow's dusty teal rather than main_menu.gd's black — these
	# tiles sit on the paper backdrop with the retro shell family, not over
	# a photo montage.
	var shadow := Panel.new()
	shadow.set_anchors_preset(Control.PRESET_FULL_RECT)
	shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shadow_style := StyleBoxFlat.new()
	shadow_style.bg_color = RetroWindow.SHADOW
	shadow_style.set_corner_radius_all(RetroWindow.RADIUS)
	shadow.add_theme_stylebox_override(&"panel", shadow_style)
	_set_shadow_offset(shadow, CARD_SHADOW_OFFSET_IDLE)
	frame.add_child(shadow)
	card.shadow = shadow

	var body := Panel.new()
	body.set_anchors_preset(Control.PRESET_FULL_RECT)
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(body)
	card.body = body

	var inset := MarginContainer.new()
	inset.set_anchors_preset(Control.PRESET_FULL_RECT)
	inset.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inset.add_theme_constant_override(&"margin_left", CARD_PAD_X)
	inset.add_theme_constant_override(&"margin_right", CARD_PAD_X)
	inset.add_theme_constant_override(&"margin_top", CARD_PAD_Y)
	inset.add_theme_constant_override(&"margin_bottom", CARD_PAD_Y)
	body.add_child(inset)

	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override(&"separation", 4)
	inset.add_child(column)

	# Icon on top, then the setting's name, then its value — the match
	# setup reference image's tile. No arrow under the value any more: the
	# orange border shows the cursor, and the chevrons beside the value
	# appear only while the card's picker is open.
	card.glyph = UIIcon.new()
	card.glyph.icon_name = CARD_ICONS[index] if index < CARD_ICONS.size() else &"gear"
	card.glyph.custom_minimum_size = Vector2(CARD_ICON_SIZE, CARD_ICON_SIZE)
	card.glyph.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	card.glyph.line_width = 2.0
	column.add_child(card.glyph)

	# Titles wrap rather than clip — "DEFENSIVE PRESSURE" does not fit a
	# tile on one line at any readable size, and a card row where one label
	# is silently truncated is worse than one where it takes two lines.
	card.title_label = SoftBrutalist.label(card.row.title, SoftBrutalist.SIZE_CAPTION,
		RetroWindow.BORDER, SoftBrutalist.WEIGHT_BOLD, SoftBrutalist.TRACK_NONE)
	card.title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	card.title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(card.title_label)

	var spacer := Control.new()
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(spacer)

	# The chevrons are always in the layout and only change alpha (see
	# _refresh()), so opening a card never nudges the value sideways.
	var value_row := HBoxContainer.new()
	value_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	value_row.alignment = BoxContainer.ALIGNMENT_CENTER
	value_row.add_theme_constant_override(&"separation", CARD_CHEVRON_GAP)
	column.add_child(value_row)

	card.chevron_left = SoftBrutalist.label("‹", SoftBrutalist.SIZE_BODY,
		RetroWindow.ACCENT, SoftBrutalist.WEIGHT_HEAVY, SoftBrutalist.TRACK_NONE)
	card.chevron_left.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	value_row.add_child(card.chevron_left)

	card.value_label = SoftBrutalist.label(card.row.value(), SoftBrutalist.SIZE_LABEL,
		RetroWindow.ACCENT, SoftBrutalist.WEIGHT_BOLD, SoftBrutalist.TRACK_NONE)
	card.value_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	card.value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	card.value_label.custom_minimum_size.x = CARD_WIDTH - CARD_PAD_X * 2.0 - 24.0
	value_row.add_child(card.value_label)

	card.chevron_right = SoftBrutalist.label("›", SoftBrutalist.SIZE_BODY,
		RetroWindow.ACCENT, SoftBrutalist.WEIGHT_HEAVY, SoftBrutalist.TRACK_NONE)
	card.chevron_right.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	value_row.add_child(card.chevron_right)

	# Padlock over the icon and title of a locked card (match setup
	# reference image). Always built: YOUR POSITION locks and unlocks with
	# PLAYER CONTROL, so _refresh() just toggles it.
	card.lock_icon = UIIcon.new()
	card.lock_icon.icon_name = &"lock"
	card.lock_icon.line_width = 2.2
	card.lock_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.lock_icon.anchor_left = 0.5
	card.lock_icon.anchor_right = 0.5
	card.lock_icon.offset_left = -CARD_LOCK_SIZE * 0.5
	card.lock_icon.offset_right = CARD_LOCK_SIZE * 0.5
	card.lock_icon.offset_top = CARD_PAD_Y + CARD_ICON_SIZE * 0.5
	card.lock_icon.offset_bottom = CARD_PAD_Y + CARD_ICON_SIZE * 0.5 + CARD_LOCK_SIZE
	body.add_child(card.lock_icon)

	# The card's pixel size comes from the layout, and the selection pop
	# has to scale about the card's middle rather than its top-left corner.
	frame.resized.connect(func() -> void:
		frame.pivot_offset = frame.size * 0.5)


## ActionButton measures its own width in _ready() and is positioned by
## hand (character_screen.gd stages it the same way) rather than sized by
## a container, so the band holding it is a plain Control — a Container
## would re-sort the button back to its own content box every layout pass
## — and the button is re-centred whenever either rect changes.
func _build_start_band(parent: Control) -> void:
	_start_band = Control.new()
	_start_band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_start_band.custom_minimum_size.y = ActionButton.HEIGHT
	parent.add_child(_start_band)

	_start_button = ActionButton.new(START_TEXT)
	# ActionButton ignores the mouse by design (see its own header) since
	# every other screen that uses it drives it purely from the row
	# cursor — this is the one screen where START MATCH also has to be a
	# real click target, so that default is overridden here rather than
	# in the shared component.
	_start_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_start_button.mouse_entered.connect(_on_start_hovered)
	_start_button.gui_input.connect(_on_start_input)
	_start_band.add_child(_start_button)

	_start_band.resized.connect(_centre_start_button)
	_start_button.resized.connect(_centre_start_button)
	_centre_start_button()


func _on_start_hovered() -> void:
	_go_to_start()


func _on_start_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_LEFT:
		_start_match()


func _centre_start_button() -> void:
	if not is_instance_valid(_start_button) or not is_instance_valid(_start_band):
		return
	_start_button.position = Vector2(
		maxf((_start_band.size.x - _start_button.size.x) * 0.5, 0.0), 0.0)


func _build_footer(parent: Control) -> void:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.custom_minimum_size.y = FOOTER_HEIGHT
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	parent.add_child(row)

	_hints = DeviceHintBar.new()
	# Dark ink, not the default grey: the legend sits on the oval's grass.
	_hints.label_colour = RetroWindow.BORDER
	_hints.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_hints)


## The legend reflects the mode the cursor is actually in — an open card,
## a locked card, a functional card, or the START MATCH stop all offer
## genuinely different things, and one combined run-on legend would be
## telling the player about three states they are not in. Per-device rather than one "Enter / A" string that never
## actually swaps with the last-used device.
func _hints_for_state() -> Dictionary:
	if _cam_adjust:
		var option := "Angle" if _cam_row == CAM_ROW_ANGLE else "Zoom"
		return {
			InputManager.Device.KEYBOARD: [
				{"keys": "← / →", "label": option},
				{"keys": "↑ / ↓", "label": "Zoom / angle"},
				{"keys": "Enter / Esc", "label": "Done"},
			],
			InputManager.Device.GAMEPAD: [
				{"keys": "D-Pad ↔", "label": option},
				{"keys": "D-Pad ↕", "label": "Zoom / angle"},
				{"keys": "A / B", "label": "Done"},
			],
		}
	if _open:
		return {
			InputManager.Device.KEYBOARD: [
				{"keys": "← / →", "label": "Change"},
				{"keys": "Enter / Esc", "label": "Close"},
			],
			InputManager.Device.GAMEPAD: [
				{"keys": "D-Pad ↔", "label": "Change"},
				{"keys": "A / B", "label": "Close"},
			],
		}
	if _index == _cards.size():
		return {
			InputManager.Device.KEYBOARD: [
				{"keys": "← / →", "label": "Choose"},
				{"keys": "Enter", "label": "Start match"},
				{"keys": "↑", "label": "Back to cards"},
				{"keys": "Esc", "label": "Back to team"},
			],
			InputManager.Device.GAMEPAD: [
				{"keys": "D-Pad ↔", "label": "Choose"},
				{"keys": "A", "label": "Start match"},
				{"keys": "D-Pad ↑", "label": "Back to cards"},
				{"keys": "B", "label": "Back to team"},
			],
		}
	if _cards[_index].locked:
		return {
			InputManager.Device.KEYBOARD: [
				{"keys": "← / →", "label": "Choose"},
				{"keys": "—", "label": "Not built yet"},
				{"keys": "↓", "label": "Start match"},
				{"keys": "Esc", "label": "Back to team"},
			],
			InputManager.Device.GAMEPAD: [
				{"keys": "D-Pad ↔", "label": "Choose"},
				{"keys": "—", "label": "Not built yet"},
				{"keys": "D-Pad ↓", "label": "Start match"},
				{"keys": "B", "label": "Back to team"},
			],
		}
	var sets := {
		InputManager.Device.KEYBOARD: [
			{"keys": "← / →", "label": "Choose"},
			{"keys": "Enter", "label": "Open"},
			{"keys": "↓", "label": "Start match"},
			{"keys": "Esc", "label": "Back to team"},
		],
		InputManager.Device.GAMEPAD: [
			{"keys": "D-Pad ↔", "label": "Choose"},
			{"keys": "A", "label": "Open"},
			{"keys": "D-Pad ↓", "label": "Start match"},
			{"keys": "B", "label": "Back to team"},
		],
	}
	if _index == CAMERA_CARD_INDEX:
		(sets[InputManager.Device.KEYBOARD] as Array).append({"keys": "↑", "label": "Zoom / angle"})
		(sets[InputManager.Device.GAMEPAD] as Array).append({"keys": "D-Pad ↑", "label": "Zoom / angle"})
	return sets


# ── Refresh ──────────────────────────────────────────────────────────

## A card's value wraps at its spaces ("SMALL STADIUM" takes two lines), but
## a single word wider than the label was chopped mid-letter: FORMATION's
## "ATTACKING" showed as "ATTACKIN" over "G" at 1280x720. So the value steps
## its size down from SIZE_LABEL until its longest word fits the wrap width,
## and stops at CARD_VALUE_MIN_SIZE (a word that still doesn't fit wraps as
## before rather than going unreadably small).
func _fit_card_value(label: Label) -> void:
	var font := label.get_theme_font(&"font")
	var size := SoftBrutalist.SIZE_LABEL
	while size > CARD_VALUE_MIN_SIZE:
		var widest := 0.0
		for word in label.text.split(" ", false):
			widest = maxf(widest, font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x)
		if widest <= label.custom_minimum_size.x:
			break
		size -= 1
	label.add_theme_font_size_override(&"font_size", size)


func _refresh() -> void:
	for i in _cards.size():
		var card := _cards[i]
		var selected := i == _index
		var open := selected and _open

		card.value_label.text = card.row.value()
		_fit_card_value(card.value_label)

		card.body.add_theme_stylebox_override(&"panel", _card_style(card, selected, open))
		card.title_label.add_theme_color_override(&"font_color",
			SoftBrutalist.MUTED if card.locked else RetroWindow.BORDER)
		card.value_label.add_theme_color_override(&"font_color",
			SoftBrutalist.MUTED if card.locked else RetroWindow.ACCENT)
		card.glyph.line_colour = _glyph_colour(card, selected)
		card.glyph.modulate.a = LOCKED_ICON_ALPHA if card.locked else 1.0
		card.lock_icon.visible = card.locked
		card.lock_icon.line_colour = Color(RetroWindow.BORDER, 0.75)

		# Alpha rather than `visible`, so the value row never reflows — see
		# _build_card(). Only while the picker is open now: the match setup
		# reference has no arrows on the tiles, and the orange border
		# already marks the card under the cursor.
		var chevron_alpha := 1.0 if open else 0.0
		card.chevron_left.modulate.a = chevron_alpha
		card.chevron_right.modulate.a = chevron_alpha

		# The cursor "lifts" a locked card too (shadow and scale follow the
		# cursor, not unlocked-ness) — same split main_menu.gd draws between
		# its `selected` and `live` flags, so a locked tile still shows you
		# where you are without pretending to be actionable.
		var lifted := selected or open
		_animate_card(card, lifted)

	_start_button.set_selected(_index == _cards.size())
	_hints.set_hint_sets(_hints_for_state())
	_sync_preview()

		# The middle preview switches between the formation board and the
	# camera preview when the CAMERA card owns the cursor.
	_set_camera_preview_active(_index == CAMERA_CARD_INDEX)
	_sync_camera_preview()
	_update_zoom_arrows_visible()


func _card_style(card: Card, selected: bool, open: bool) -> StyleBoxFlat:
	if card.locked:
		# Constant regardless of the cursor: flatter and quieter, the
		# disabled pairing from the shared palette.
		return RetroWindow.panel_style(SoftBrutalist.DISABLED_BG, SoftBrutalist.DISABLED_BORDER)
	if open:
		# The same accent wash RetroWindow.row_style() gives a selected
		# list row — "this control has the input right now", one step past
		# merely being under the cursor.
		return RetroWindow.panel_style(RetroWindow.ACCENT.lightened(0.78), RetroWindow.ACCENT)
	if selected:
		return RetroWindow.panel_style(RetroWindow.PANEL, RetroWindow.ACCENT)
	return RetroWindow.panel_style()


func _glyph_colour(card: Card, _selected: bool) -> Color:
	if card.locked:
		return SoftBrutalist.DISABLED_BORDER
	return RetroWindow.BORDER


func _animate_card(card: Card, lifted: bool) -> void:
	var target_scale := CARD_SELECTED_SCALE if lifted else 1.0
	var target_offset := CARD_SHADOW_OFFSET_SELECTED if lifted else CARD_SHADOW_OFFSET_IDLE
	if is_equal_approx(card.frame.scale.x, target_scale) \
			and is_equal_approx(card.shadow.offset_left, target_offset.x):
		return

	var tween := card.frame.create_tween()
	tween.set_parallel(true)
	tween.tween_property(card.frame, "scale", Vector2.ONE * target_scale,
		CARD_ANIM_DURATION).set_trans(CARD_POP_TRANS).set_ease(CARD_POP_EASE)
	for property: String in ["offset_left", "offset_right"]:
		tween.tween_property(card.shadow, property, target_offset.x,
			CARD_ANIM_DURATION).set_trans(CARD_SHADOW_TRANS).set_ease(CARD_SHADOW_EASE)
	for property: String in ["offset_top", "offset_bottom"]:
		tween.tween_property(card.shadow, property, target_offset.y,
			CARD_ANIM_DURATION).set_trans(CARD_SHADOW_TRANS).set_ease(CARD_SHADOW_EASE)


## Shifts a full-rect-anchored shadow down-right without resizing it —
## offset_right/offset_bottom add rather than negate, so all four edges
## move by the same amount (RetroWindow._build() moves its own shadow the
## same way).
func _set_shadow_offset(shadow: Panel, offset: Vector2) -> void:
	shadow.offset_left = offset.x
	shadow.offset_right = offset.x
	shadow.offset_top = offset.y
	shadow.offset_bottom = offset.y

func _set_camera_preview_active(active: bool) -> void:
	if not is_instance_valid(_camera_preview_container):
		return

	if _camera_preview_container.visible == active:
		return

	_camera_preview_container.visible = active

	if is_instance_valid(_whiteboard):
		_whiteboard.visible = not active
	if is_instance_valid(_shape_badge):
		_shape_badge.visible = not active

	# The readout strip itself stays visible either way now — only its
	# title text and which rows it shows change, so CAMERA PREVIEW/ZOOM
	# land at the exact size and position MATCH SETUP's own heading/rows
	# already use (see _build_readout()'s own header). The CAMERA row stays
	# up with ZOOM, so the column names the mode being shown. The faint
	# backing stays off: it was there for the text over the render's grass,
	# and the render now sits beside the column instead.
	if is_instance_valid(_readout_backing):
		_readout_backing.visible = false

	if is_instance_valid(_readout_title):
		_readout_title.text = "CAMERA PREVIEW" if active else "MATCH SETUP"
	for i in _readout_row_columns.size():
		_readout_row_columns[i].visible = not active or i == READOUT_CAMERA_ROW
	if is_instance_valid(_zoom_readout_column):
		_zoom_readout_column.visible = active
	if is_instance_valid(_angle_readout_column):
		_angle_readout_column.visible = active


## Highlights whichever field panel matches Settings.full_game_camera_mode
## right now, so the preview reflects the live value the instant CAMERA's
## own cycle() writes it — no separate signal needed since _refresh()
## already runs on every cycle.
func _sync_camera_preview() -> void:
	if not is_instance_valid(_camera_preview_live):
		return
	var full_side := Settings.full_game_camera_mode == Settings.FullGameCameraMode.FULL_SIDE
	_camera_preview_live.mode = BroadcastCamera.Mode.FULL_SIDE if full_side \
		else BroadcastCamera.Mode.CHASE
	_camera_preview_live.zoom = Settings.camera_zoom
	_camera_preview_live.angle = Settings.camera_angle
	if is_instance_valid(_zoom_value_label):
		_zoom_value_label.text = CameraZoom.label(Settings.camera_zoom)
	if is_instance_valid(_angle_value_label):
		_angle_value_label.text = CameraAngle.label(Settings.camera_angle)


## Pushes the live settings into the preview window. All three board dials
## are set every time even when only one changed — cheap (see
## FormationWhiteboard._retarget()) and it keeps every caller from having
## to know which of them the board actually reacts to, same as
## the old TEAM page's _sync_whiteboard() did.
func _sync_preview() -> void:
	if is_instance_valid(_whiteboard):
		_whiteboard.show_opposition = _index == DEFENSIVE_PRESSURE_CARD_INDEX
		_whiteboard.formation_index = Settings.home_formation_index
		_whiteboard.ball_movement = Settings.home_ball_movement
		_whiteboard.defensive_pressure = Settings.home_defensive_pressure
		# Settings.home_human_slot is a ROSTER index (YOUR POSITION's own
		# "<n> <label>" numbering), not a TeamFormation.SLOTS index —
		# FormationWhiteboard.highlighted_slot expects the latter, and the
		# two only agree for slot 0 by coincidence of TeamFormation.
		# ROSTER_ORDER's own ordering. Resolving through ROSTER_ORDER is
		# what TeamFormation.roster_slot() already does internally; this is
		# the same lookup, kept here rather than added to TeamFormation
		# since only the ring needs a raw SLOTS index, not a slot dict.
		_whiteboard.highlighted_slot = TeamFormation.ROSTER_ORDER[Settings.home_human_slot] \
			if Settings.player_control_mode == Settings.PlayerControlMode.SINGLE_PLAYER \
			else -1

	if is_instance_valid(_whiteboard) and is_instance_valid(_shape_label):
		var counts := _whiteboard.line_counts()
		_shape_label.text = "%d-%d-%d" % [counts[0], counts[1], counts[2]]

	if _readout_values.size() < 4:
		return
	_readout_values[0].text = String(
		Settings.FORMATION_PRESETS[Settings.home_formation_index]["name"])
	# Phrased as what the player is holding rather than repeating the
	# card's own "SINGLE PLAYER"/"FULL TEAM" wording verbatim — the card
	# says which mode is set, the preview says what that means on the park.
	_readout_values[1].text = "ONE PLAYER" \
		if Settings.player_control_mode == Settings.PlayerControlMode.SINGLE_PLAYER \
		else "WHOLE TEAM"
	_readout_values[2].text = "3RD PERSON" \
		if Settings.full_game_camera_mode == Settings.FullGameCameraMode.THIRD_PERSON \
		else "FULL-SIDE"
	# Same "<n> <label>" form the YOUR POSITION card uses. Only bites in
	# ONE PLAYER mode, but shown regardless — the card is too.
	_readout_values[3].text = "%d %s" % [Settings.home_human_slot + 1,
		String(TeamFormation.roster_slot(Settings.home_human_slot)["label"])]

