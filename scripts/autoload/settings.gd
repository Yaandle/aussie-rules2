extends Node

## Persisted user settings — the first genuinely-saved settings this
## project has had (settings_screen.gd was, until this pass, an inert
## "PLACEHOLDER · NOT SAVED" display per its own header comment). Kept
## deliberately small: only the options this session actually wired
## behaviour to, rather than a speculative options schema for rows
## nothing reads yet.
##
## Saved to user://settings.cfg via ConfigFile — the standard, simplest
## persistence path for a handful of scalar options, no reason to reach
## for anything heavier.

const SAVE_PATH := "user://settings.cfg"
const SECTION := "settings"

## THIRD_PERSON/FULL_SIDE, per the design brief's own naming (this
## project's earlier working titles for these were "Broadcast"/"orthodox"
## respectively — kept as the enum's ordinal order so an existing
## user://settings.cfg int value still resolves to the same mode).
enum FullGameCameraMode { THIRD_PERSON, FULL_SIDE }

## THIRD_PERSON is this project's existing third-person chase rig
## (BroadcastCamera's default behaviour). FULL_SIDE is the elevated,
## outside-the-boundary broadcast rig — see BroadcastCamera.Mode.FULL_SIDE.
## kick_to_kick deliberately never reads this: it is single-player
## practice, not a match, and the brief that asked for this option was
## explicit that kick_to_kick "stays the same."
var full_game_camera_mode: FullGameCameraMode = FullGameCameraMode.THIRD_PERSON:
	set(value):
		if full_game_camera_mode == value:
			return
		full_game_camera_mode = value
		camera_mode_changed.emit(value)

## Multiplier on top of whichever camera mode's own baseline framing — see
## BroadcastCamera.zoom's own comment for what it does in each mode.
## Live-apply via camera_zoom_changed, same shape as full_game_camera_mode
## just above (and, like that setting, kick_to_kick never reads it —
## practice mode stays unaffected). First exposed in the Full Game/Career
## pregame screens' CAMERA preview (user ask: "basic ways to adjust the
## camera settings... just start with zoom in/out").
var camera_zoom := Tuning.CAM_ZOOM_DEFAULT:
	set(value):
		value = clampf(value, Tuning.CAM_ZOOM_MIN, Tuning.CAM_ZOOM_MAX)
		if is_equal_approx(camera_zoom, value):
			return
		camera_zoom = value
		camera_zoom_changed.emit(value)

## How high or low the match camera looks down from, as a multiple of the
## default (1.0 = the camera as it always was). See BroadcastCamera.angle for
## what it does in each mode and CameraAngle for the steps. Live-applied via
## camera_angle_changed exactly like camera_zoom above (2026-12-28).
var camera_angle := Tuning.CAM_ANGLE_DEFAULT:
	set(value):
		value = clampf(value, Tuning.CAM_ANGLE_MIN, Tuning.CAM_ANGLE_MAX)
		if is_equal_approx(camera_angle, value):
			return
		camera_angle = value
		camera_angle_changed.emit(value)

## Which ground dressing Full Game, Career and Kick-to-Kick build (task
## board 4B "stadium/field options"). CLASSIC is "Field 1", the park oval
## (scenes/field/park_environment.tscn); it used to mean field.gd's generated
## turf, fence and tree ring, which only the menu backdrops still show.
## OVAL_1 is "Field 2", the bush oval (scenes/field/oval1_environment.tscn).
## REGIONAL is "Field 3", the regional oval with small stands (scenes/field/
## regional_environment.tscn; docs/FIELD_TIERS.md).
## SMALL_STADIUM is "Field 4", the small stadium: one 1,700-seat grandstand with
## a clubhouse, the other side an open hill (scenes/field/small_stadium_environment.tscn).
## The enum names stay as they were. Only the dressing changes — lines,
## goal posts, collision and every Tuning dimension stay identical, so this
## is purely visual. Read at Field._ready(), so it applies from the next
## scene load (the pregame screens are always one load away from a match).
## Ordinal order is the save format: append, never reorder.
enum FieldStyle { CLASSIC, OVAL_1, REGIONAL, SMALL_STADIUM }
var field_style: FieldStyle = FieldStyle.OVAL_1

## false (default): right-click holds kick stance/aim (like a gamepad's
## LT), left-click fires the kick (like RT). true: swapped, for players
## who expect the opposite convention (e.g. left-click-to-aim shooter
## muscle memory). Applied by rewriting the InputMap's mouse bindings on
## `kick_stance`/`kick_execute` — see _apply_mouse_kick_binding() — rather
## than branching in HumanBrain, so every existing
## `Input.is_action_pressed(&"kick_stance")`-style read elsewhere in the
## project keeps working unchanged regardless of which physical button is
## currently bound to which action.
var mouse_kick_swapped := false:
	set(value):
		if mouse_kick_swapped == value:
			return
		mouse_kick_swapped = value
		_apply_mouse_kick_binding()
		mouse_kick_binding_changed.emit(value)

## Matchday formation (Team Edit expansion, polish-pass brief): which 4 of
## TeamFormation's 18 named Aussie Rules slots the HOME side actually lines up in
## for Full Game, replacing the flat even-spread _kickoff_slot() used
## unconditionally before this. Indices into TeamFormation.SLOTS — each
## preset a plausible, curated 4-a-side shape (one from the back/centre/
## forward lines plus a ruck, weighted toward attack, or weighted toward
## defence) rather than a free "any 4 of 18" picker, which stays in scope
## for a future pass. AWAY keeps the old generic spread — only the side
## the human plays as is worth letting them shape.
const FORMATION_PRESETS := [
	{"name": "BALANCED", "slots": [3, 7, 9, 15]},     # CHB, C, CHF, RK
	{"name": "ATTACKING", "slots": [7, 9, 12, 17]},   # C, CHF, FF, ROV
	{"name": "DEFENSIVE", "slots": [0, 3, 7, 15]},    # FB, CHB, C, RK
]

## Full Game pregame setting (Player Control Mode card): whether the human
## drives exactly one on-field player for the whole match (SINGLE_PLAYER —
## full_game.gd wires a "call for the ball" action instead of switch_player
## in this mode) or can freely switch which HOME player they're directly
## driving while AIBrain runs everyone else (FULL_TEAM — this project's
## original, already-built switch_player/ControlMode.next_in_roster
## behaviour). Defaults to FULL_TEAM so an existing save/session's behaviour
## doesn't silently change underneath a returning player. Not to be confused
## with ControlMode.Scheme, which is a different, already-shipped axis
## (direct single-focus control vs. direct-drive-plus-command-orders) that
## this new setting doesn't touch.
enum PlayerControlMode { SINGLE_PLAYER, FULL_TEAM }

var player_control_mode: PlayerControlMode = PlayerControlMode.FULL_TEAM:
	set(value):
		player_control_mode = value as PlayerControlMode


## FULL_TEAM automatic switching: what moves control without a button press
## (FullGame._auto_switch_at_least gates every one of them; defined by the
## 2026-12-09 playtest report, "define what each one means").
##  OFF: control never moves by itself. Only the SWITCH PLAYER button does
##    (and the right stick while that button is held), nothing else: not a
##    gather, a mark, a kick, a stoppage, or a stick movement.
##  ASSISTED (default): OFFENCE only. Control is always on our ball carrier:
##    onto a HOME player the moment they gather or mark the ball, so a handball
##    or a kick that a teammate catches hands control to them. Your own kick
##    does NOT move control: you stay on the kicker until a teammate has the
##    ball. Nothing happens on defence (switch by hand), and at a stoppage
##    (centre bounce, ball-up, throw-in) control goes to the ruckman.
##  FULL: everything ASSISTED does, and it also moves control ahead of the
##    ball, on offence and defence. After a kick (yours, an AI teammate's or
##    the opposition's) to the player best placed to receive or contest it, the
##    one nearest where it will come down, unless you are already the one.
##    On defence, while the opposition has the ball, to the player nearest
##    their carrier, and to the player nearest a loose ball. Never within a
##    couple of seconds of a switch you made yourself, and never mid-action.
## Append only: the saved value is the index.
enum AutoSwitch { OFF, ASSISTED, FULL }

var auto_switch: AutoSwitch = AutoSwitch.ASSISTED:
	set(value):
		auto_switch = clampi(value, 0, AutoSwitch.size() - 1) as AutoSwitch


var home_formation_index := 0:
	set(value):
		home_formation_index = clampi(value, 0, FORMATION_PRESETS.size() - 1)


## Full Game pregame setting (YOUR POSITION card): which HOME roster slot
## the human drives for the whole match in Settings.PlayerControlMode.
## SINGLE_PLAYER (and the body they start on in FULL_TEAM). Index into the
## spawned HOME roster, which maps onto TeamFormation.ROSTER_ORDER — 0 is
## the ruck (also the AI centre-bounce ruck contestant, full_game.gd
## _bounce_off), 1 the centre, and so on. Defaults to 1 (centre — an
## on-baller always near the ball) rather than 0 so a fresh single-player
## match doesn't hand the human the ruck, which HumanBrain can't actively
## palm. Clamped to the roster size so a stale save can't over-index.
var home_human_slot := 1:
	set(value):
		home_human_slot = clampi(value, 0, Tuning.TEAM_SIZE - 1)


## The currently-selected preset's slot indices into TeamFormation.SLOTS —
## the one thing FullGame._kickoff_slot() and the pregame screen's whiteboard
## highlight both actually need, so neither has to know the preset table's
## own shape. Display names live in the pregame screen's FORMATION card
## (same convention settings_screen.gd's rows already use), not here.
func home_formation_slots() -> Array:
	return FORMATION_PRESETS[home_formation_index]["slots"]


## Ball movement preference (Team Edit expansion): where the HOME side
## prefers to move the ball up the field. Consumed by AIBrain._lateral_
## target_z() — a carrying AI's own disposal aim, and an off-ball
## teammate's support run, both lean toward the boundary by the matching
## fraction below rather than each having its own independently-tuned
## number. CORRIDOR keeps play dead through the middle; BOUNDARY commits
## hard to whichever wing a player already happens to be nearer to;
## MUTUAL (default) is a middling blend of both — not "no preference",
## an actual third choice, same as the formation presets above are three
## real shapes rather than "off plus two options".
enum BallMovementPreference { CORRIDOR, MUTUAL, BOUNDARY }

const BALL_MOVEMENT_BIAS := {
	BallMovementPreference.CORRIDOR: 0.05,
	BallMovementPreference.MUTUAL: 0.40,
	BallMovementPreference.BOUNDARY: 0.85,
}

var home_ball_movement: BallMovementPreference = BallMovementPreference.MUTUAL:
	set(value):
		home_ball_movement = value as BallMovementPreference


func home_lateral_bias() -> float:
	return BALL_MOVEMENT_BIAS[home_ball_movement]


## Defensive pressure (Team Edit expansion): how tightly the HOME side
## marks the ball carrier when defending. Consumed by AIBrain._think_
## defend() — scales both the chase gait closing on the carrier and the
## distance a defender commits to an actual tackle attempt from, together,
## rather than as two separately-invented numbers. TIGHT closes and
## commits earlier/from further out; LOOSE holds off longer on both;
## BALANCED (default) is this project's original, un-tuned _think_defend
## behaviour (multiplier 1.0) — not a new baseline, the existing one.
enum DefensivePressure { LOOSE, BALANCED, TIGHT }

const DEFENSIVE_PRESSURE_INTENSITY := {
	DefensivePressure.LOOSE: 0.65,
	DefensivePressure.BALANCED: 1.0,
	DefensivePressure.TIGHT: 1.3,
}

var home_defensive_pressure: DefensivePressure = DefensivePressure.BALANCED:
	set(value):
		home_defensive_pressure = value as DefensivePressure


func home_press_intensity() -> float:
	return DEFENSIVE_PRESSURE_INTENSITY[home_defensive_pressure]


## Master SFX volume, 0..1 — read directly by AudioManager on every
## playback (no signal needed the way full_game_camera_mode's live-apply
## does: AudioManager only ever reads this at the moment a sound actually
## plays, so there's nothing to push a change into ahead of time). Default
## 1.0 (audio on) rather than SettingsScreen.Row's own index-0 default —
## see settings_screen.gd's MASTER VOLUME row, which now seeds its cursor
## from this value instead of always starting at "MUTE".
var master_volume := 1.0:
	set(value):
		master_volume = clampf(value, 0.0, 1.0)


## Display (2026-12-14): window mode, vertical sync and a graphics quality
## preset. The Settings screen had no way to leave the 1600x900 window, turn
## vsync off, or ease a weak GPU. Each is applied the moment it changes and
## again at startup (apply_display, from _ready), and saved with the rest.
## The defaults are what the project shipped with (windowed, vsync on, HIGH =
## project.godot's own 4x MSAA and shadow filter at full render scale), so a
## save from before these existed loads as it always looked. Ordinal order is
## the save format: append, never reorder.
enum DisplayMode { WINDOWED, FULLSCREEN }
enum VSyncMode { OFF, ON, ADAPTIVE }
enum GraphicsQuality { LOW, MEDIUM, HIGH }

var display_mode: DisplayMode = DisplayMode.WINDOWED:
	set(value):
		display_mode = value
		apply_display()
var vsync_mode: VSyncMode = VSyncMode.ON:
	set(value):
		vsync_mode = value
		apply_display()
var graphics_quality: GraphicsQuality = GraphicsQuality.HIGH:
	set(value):
		graphics_quality = value
		apply_display()

## Per GraphicsQuality: 3D MSAA, the 3D render scale (the HUD and menus are 2D
## and stay sharp), and the soft-shadow filter (RenderingServer.ShadowQuality:
## 1 very low, 2 low, 3 medium). HIGH is the project's own numbers. A render
## scale under 1.0 is upscaled with FSR rather than a blurry bilinear stretch.
const QUALITY_PRESETS := [
	{"msaa": Viewport.MSAA_DISABLED, "scale": 0.75, "shadow_filter": 1},
	{"msaa": Viewport.MSAA_2X, "scale": 1.0, "shadow_filter": 2},
	{"msaa": Viewport.MSAA_4X, "scale": 1.0, "shadow_filter": 3},
]


## Pushes display_mode, vsync_mode and graphics_quality into the engine. Does
## nothing before the autoload is in the tree or on the headless display (the
## dev checks), where there is no window to set.
func apply_display() -> void:
	if not is_inside_tree() or DisplayServer.get_name() == "headless":
		return
	var mode := DisplayServer.WINDOW_MODE_FULLSCREEN if display_mode == DisplayMode.FULLSCREEN \
		else DisplayServer.WINDOW_MODE_WINDOWED
	if DisplayServer.window_get_mode() != mode:
		DisplayServer.window_set_mode(mode)
	DisplayServer.window_set_vsync_mode([DisplayServer.VSYNC_DISABLED, DisplayServer.VSYNC_ENABLED,
		DisplayServer.VSYNC_ADAPTIVE][vsync_mode])
	var preset: Dictionary = QUALITY_PRESETS[graphics_quality]
	var window := get_window()
	window.msaa_3d = preset["msaa"]
	window.scaling_3d_scale = preset["scale"]
	window.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if preset["scale"] < 1.0 \
		else Viewport.SCALING_3D_MODE_BILINEAR
	RenderingServer.directional_soft_shadow_filter_set_quality(preset["shadow_filter"])


## Keyboard remaps (see RemapScreen): action name -> physical keycode, holding only entries a
## player has actually changed — an action with no entry here keeps
## whatever project.godot's own [input] section already bound it to.
## InputMap is the live source of truth from the moment this loads, same
## "rewrite the InputMap directly, don't branch in the code that reads
## Input" pattern _apply_mouse_kick_binding() below already established for
## the mouse-kick swap.
var keybind_overrides: Dictionary = {}

## Quick-play sides (6AC, playtest 2026-11-11: FULL GAME gets a side
## select, your team and the opposition). Club names from
## quick_team_names(); "" means "not picked yet", which reads as the first
## two names. Display only: they name the scoreboard and the TEAM page's
## squad, and nothing about how a side plays changes with the club.
var quick_home_team := ""
var quick_away_team := ""
const QUICK_TEAM_COUNT := 12

## Quick-play difficulty (the FULL GAME pregame DIFFICULTY card). It sets how
## good the opposition's players are (FullGame gives every AWAY player
## RosterGenerator.difficulty_squad()'s random attributes in place of the
## Tuning defaults, see Tuning.QUICK_DIFFICULTY_OFFSETS), from HARD up lifts
## your teammates the same way (RosterGenerator.quick_home_stats), and sets how
## keen every CPU player, both sides, is to shoot (AIBrain.shot_level). It is
## the base the Deep-Q stage builds on, when difficulty will also mean how the
## AI moves the ball. Career has its own (CareerProfile.difficulty).
## Ordinal order is the save format: append, never reorder.
enum Difficulty { EASY, NORMAL, HARD, ELITE }
const DIFFICULTY_NAMES: Array[String] = ["EASY", "NORMAL", "HARD", "ELITE"]
var quick_difficulty: Difficulty = Difficulty.NORMAL

## Index into Tuning.QUARTER_LENGTH_OPTIONS (the FULL GAME pregame QUARTER
## LENGTH card). Quick play only; Career keeps Tuning.QUARTER_LENGTH. Saved as
## seconds ("quarter_length_seconds"), because the table has grown (3 MIN,
## 2026-12-29) and an index saved before that would now name another length.
var quarter_length_index := 0


func quarter_length_seconds() -> float:
	return Tuning.QUARTER_LENGTH_OPTIONS[clampi(quarter_length_index, 0,
		Tuning.QUARTER_LENGTH_OPTIONS.size() - 1)]


## The option closest to `seconds` (the table is short and sorted; an unknown
## length lands on its nearest neighbour rather than on the default).
static func quarter_index_for_seconds(seconds: float) -> int:
	var best := 0
	for i in Tuning.QUARTER_LENGTH_OPTIONS.size():
		if absf(Tuning.QUARTER_LENGTH_OPTIONS[i] - seconds) < absf(Tuning.QUARTER_LENGTH_OPTIONS[best] - seconds):
			best = i
	return best


## The index to use for a settings file: its saved seconds if it has them, else
## its old saved index read against the table as it was before 3 MIN existed
## (`saved_seconds` < 0 means the key was not there).
static func quarter_index_from_save(saved_seconds: float, legacy_index: int) -> int:
	if saved_seconds > 0.0:
		return quarter_index_for_seconds(saved_seconds)
	var legacy := Tuning.QUARTER_LENGTH_OPTIONS_LEGACY
	return quarter_index_for_seconds(legacy[clampi(legacy_index, 0, legacy.size() - 1)])


## "2 MIN", "3 MIN", ... for the card, from the Tuning table.
static func quarter_length_names() -> Array[String]:
	var names: Array[String] = []
	for seconds: float in Tuning.QUARTER_LENGTH_OPTIONS:
		names.append("%d MIN" % int(round(seconds / 60.0)))
	return names

## Controller remaps (6AB: the Remap screen's CONTROLLER tab), the gamepad
## twin of keybind_overrides: action name -> pad input code, only for
## actions a player has changed. Code 0-20 is a JoyButton index; 100 + n is
## trigger axis n pulled (JOY_AXIS_TRIGGER_LEFT/RIGHT). One int, not an
## event, so it saves as plainly as the keyboard dict does. Unlike the
## keyboard tab there's no "last one wins" clearing: on a pad one button
## doing different things in different situations (A marks, calls, confirms)
## is the design, so a shared button is allowed.
var joybind_overrides: Dictionary = {}
const JOY_AXIS_CODE_BASE := 100


## HUD options (playtest 2026-10-30: "add HUD options to Settings"). One
## table rather than a var per option, because the HUD Style screen
## (hud_style_screen.gd) builds its rows straight from it and every option
## is the same shape: a short list of choices stored as the chosen index.
## Consumers read hud_index() and map the index to whatever they need (a
## colour from HUD_COLOURS, a width), and listen to hud_changed to apply it
## live. Saved in its own [hud] section, so a new key here needs nothing
## else to persist: a missing key just reads its default.
## Append options to a list, never reorder: the saved value is the index.
const HUD_OPTIONS := {
	&"scoreboard": {"label": "SCOREBOARD", "options": ["OFF", "ON"], "default": 0},
	&"scoreboard_style": {"label": "STYLE", "options": ["CARD", "7-SEG BOARD"], "default": 0},
	&"umpire_banner": {"label": "UMPIRE BANNER", "options": ["OFF", "ON"], "default": 1},
	&"trajectory": {"label": "BALL TRAJECTORY", "options": ["OFF", "ON"], "default": 1},
	&"trajectory_colour": {"label": "COLOUR",
		"options": ["GREEN", "WHITE", "YELLOW", "ORANGE", "CYAN", "PINK"], "default": 0},
	&"trajectory_pattern": {"label": "LINE", "options": ["DOTTED", "DASHED", "SOLID"], "default": 0},
	&"trajectory_thickness": {"label": "THICKNESS", "options": ["THIN", "MEDIUM", "THICK"], "default": 1},
	&"ring": {"label": "PLAYER RING", "options": ["OFF", "FULL-SIDE ONLY", "ALWAYS"], "default": 1},
	&"ring_colour": {"label": "COLOUR",
		"options": ["BLUE", "WHITE", "YELLOW", "GREEN", "ORANGE", "PINK"], "default": 0},
	&"ring_style": {"label": "LINE", "options": ["SOLID", "DASHED"], "default": 0},
	&"ring_size": {"label": "SIZE", "options": ["SMALL", "MEDIUM", "LARGE"], "default": 1},
	&"ring_thickness": {"label": "THICKNESS", "options": ["THIN", "MEDIUM", "THICK"], "default": 1},
	&"mark_cue_letter": {"label": "MARK CUE (A / X / Y)", "options": ["OFF", "ON"], "default": 1},
	&"mark_cue_ring": {"label": "TIMING RING", "options": ["OFF", "ON"], "default": 1},
	&"mark_assist": {"label": "TIMING ASSIST", "options": ["OFF", "ON"], "default": 0},
	&"ball_drop": {"label": "BALL DROP ICON", "options": ["OFF", "CHEVRON", "RING"], "default": 1},
	&"ball_drop_colour": {"label": "COLOUR",
		"options": ["DEFAULT", "WHITE", "YELLOW", "GREEN", "ORANGE", "PINK"], "default": 0},
	&"ball_drop_size": {"label": "SIZE", "options": ["SMALL", "MEDIUM", "LARGE"], "default": 1},
	&"pass_target": {"label": "PASS TARGET", "options": ["OFF", "ON"], "default": 1},
	&"pass_target_colour": {"label": "COLOUR",
		"options": ["YELLOW", "WHITE", "GREEN", "ORANGE", "CYAN", "PINK"], "default": 0},
}

## The colour each *_colour option's name stands for. GREEN is the kick
## line's old colour and BLUE the ring's, so the defaults look unchanged.
const HUD_COLOURS := {
	"GREEN": Color("#8BC896"),
	"BLUE": Color("#5A8EF1"),
	"WHITE": Color("#F4F1EA"),
	"YELLOW": Color("#F2C230"),
	"ORANGE": Color("#FF6A2B"),
	"CYAN": Color("#3FD6E0"),
	"PINK": Color("#F25FA8"),
}

var _hud := {}

signal hud_changed(key: StringName)


func hud_index(key: StringName) -> int:
	var spec: Dictionary = HUD_OPTIONS[key]
	return clampi(int(_hud.get(key, spec.default)), 0, (spec.options as Array).size() - 1)


func hud_on(key: StringName) -> bool:
	return hud_index(key) != 0


## The option's name ("DASHED"), for a consumer that matches on it.
func hud_choice(key: StringName) -> String:
	return String((HUD_OPTIONS[key].options as Array)[hud_index(key)])


func hud_colour(key: StringName) -> Color:
	return HUD_COLOURS.get(hud_choice(key), Color.WHITE)


func set_hud(key: StringName, index: int) -> void:
	var spec: Dictionary = HUD_OPTIONS[key]
	index = posmod(index, (spec.options as Array).size())
	if hud_index(key) == index:
		return
	_hud[key] = index
	hud_changed.emit(key)


signal camera_mode_changed(mode: FullGameCameraMode)
signal camera_zoom_changed(zoom: float)
signal camera_angle_changed(angle: float)
signal mouse_kick_binding_changed(swapped: bool)


func _ready() -> void:
	_load()
	apply_display()
	_apply_mouse_kick_binding()
	for action in keybind_overrides.keys():
		_apply_keybind_to_inputmap(StringName(action), int(keybind_overrides[action]))
	for action in joybind_overrides.keys():
		_apply_joybind_to_inputmap(StringName(action), int(joybind_overrides[action]))


func _load() -> void:
	var config := ConfigFile.new()
	if config.load(SAVE_PATH) != OK:
		return   # no save file yet — defaults above stand
	full_game_camera_mode = config.get_value(SECTION, "full_game_camera_mode",
		full_game_camera_mode) as FullGameCameraMode
	camera_zoom = config.get_value(SECTION, "camera_zoom", camera_zoom) as float
	camera_angle = config.get_value(SECTION, "camera_angle", camera_angle) as float
	mouse_kick_swapped = config.get_value(SECTION, "mouse_kick_swapped",
		mouse_kick_swapped) as bool
	player_control_mode = config.get_value(SECTION, "player_control_mode",
		player_control_mode) as PlayerControlMode
	auto_switch = int(config.get_value(SECTION, "auto_switch", auto_switch)) as AutoSwitch
	home_formation_index = config.get_value(SECTION, "home_formation_index",
		home_formation_index) as int
	home_human_slot = config.get_value(SECTION, "home_human_slot",
		home_human_slot) as int
	home_ball_movement = config.get_value(SECTION, "home_ball_movement",
		home_ball_movement) as BallMovementPreference
	home_defensive_pressure = config.get_value(SECTION, "home_defensive_pressure",
		home_defensive_pressure) as DefensivePressure
	master_volume = config.get_value(SECTION, "master_volume", master_volume) as float
	field_style = clampi(config.get_value(SECTION, "field_style", field_style) as int,
		0, FieldStyle.size() - 1) as FieldStyle
	display_mode = clampi(int(config.get_value(SECTION, "display_mode", display_mode)),
		0, DisplayMode.size() - 1) as DisplayMode
	vsync_mode = clampi(int(config.get_value(SECTION, "vsync_mode", vsync_mode)),
		0, VSyncMode.size() - 1) as VSyncMode
	graphics_quality = clampi(int(config.get_value(SECTION, "graphics_quality", graphics_quality)),
		0, GraphicsQuality.size() - 1) as GraphicsQuality
	# Loaded as a plain dict here, not applied to the InputMap yet — _ready()
	# does that once, after this returns, via _apply_keybind_to_inputmap()
	# for every entry (keeping "read the save data" and "mutate the live
	# InputMap" as two separate steps, same split every apply_keybind()
	# caller already goes through).
	keybind_overrides = config.get_value(SECTION, "keybind_overrides", {}) as Dictionary
	joybind_overrides = config.get_value(SECTION, "joybind_overrides", {}) as Dictionary
	quick_home_team = config.get_value(SECTION, "quick_home_team", "") as String
	quick_away_team = config.get_value(SECTION, "quick_away_team", "") as String
	quick_difficulty = clampi(int(config.get_value(SECTION, "quick_difficulty", quick_difficulty)),
		0, Difficulty.size() - 1) as Difficulty
	quarter_length_index = quarter_index_from_save(
		float(config.get_value(SECTION, "quarter_length_seconds", -1.0)),
		int(config.get_value(SECTION, "quarter_length_index", 0)))
	if config.has_section(HUD_SECTION):
		for key: StringName in HUD_OPTIONS:
			if config.has_section_key(HUD_SECTION, key):
				_hud[key] = int(config.get_value(HUD_SECTION, key))


const HUD_SECTION := "hud"


func save() -> void:
	var config := ConfigFile.new()
	config.set_value(SECTION, "full_game_camera_mode", full_game_camera_mode)
	config.set_value(SECTION, "camera_zoom", camera_zoom)
	config.set_value(SECTION, "camera_angle", camera_angle)
	config.set_value(SECTION, "mouse_kick_swapped", mouse_kick_swapped)
	config.set_value(SECTION, "player_control_mode", player_control_mode)
	config.set_value(SECTION, "auto_switch", auto_switch)
	config.set_value(SECTION, "home_formation_index", home_formation_index)
	config.set_value(SECTION, "home_human_slot", home_human_slot)
	config.set_value(SECTION, "home_ball_movement", home_ball_movement)
	config.set_value(SECTION, "home_defensive_pressure", home_defensive_pressure)
	config.set_value(SECTION, "master_volume", master_volume)
	config.set_value(SECTION, "field_style", field_style)
	config.set_value(SECTION, "display_mode", display_mode)
	config.set_value(SECTION, "vsync_mode", vsync_mode)
	config.set_value(SECTION, "graphics_quality", graphics_quality)
	config.set_value(SECTION, "keybind_overrides", keybind_overrides)
	config.set_value(SECTION, "joybind_overrides", joybind_overrides)
	config.set_value(SECTION, "quick_home_team", quick_home_team)
	config.set_value(SECTION, "quick_away_team", quick_away_team)
	config.set_value(SECTION, "quick_difficulty", quick_difficulty)
	config.set_value(SECTION, "quarter_length_seconds", quarter_length_seconds())
	for key: StringName in HUD_OPTIONS:
		config.set_value(HUD_SECTION, key, hud_index(key))
	config.save(SAVE_PATH)


## Removes whichever mouse button is currently on each action and puts
## the correct one back — the InputMap (not the project.godot defaults
## baked in at build time) is the live source of truth for what a click
## does from here on. Idempotent: safe to call every time either setting
## changes, or once at startup with nothing changed yet.
func _apply_mouse_kick_binding() -> void:
	var stance_button := MOUSE_BUTTON_LEFT if mouse_kick_swapped else MOUSE_BUTTON_RIGHT
	var execute_button := MOUSE_BUTTON_RIGHT if mouse_kick_swapped else MOUSE_BUTTON_LEFT
	_rebind_mouse_button(&"kick_stance", stance_button)
	_rebind_mouse_button(&"kick_execute", execute_button)


func _rebind_mouse_button(action: StringName, button_index: MouseButton) -> void:
	for event in InputMap.action_get_events(action):
		if event is InputEventMouseButton:
			InputMap.action_erase_event(action, event)
	var new_event := InputEventMouseButton.new()
	new_event.button_index = button_index
	InputMap.action_add_event(action, new_event)


# ── Keyboard remaps (RemapScreen) ────────────────────────────────────
# Conflict resolution (deciding which OTHER action loses this key) is
# RemapScreen's job, since it's the one that knows the full remappable
# set to scan — these three are the primitive InputMap mutation +
# persistence-bookkeeping calls it's built on, kept here so every live
# setting in this project persists through the same one place.

func apply_keybind(action: StringName, physical_keycode: int) -> void:
	keybind_overrides[action] = physical_keycode
	_apply_keybind_to_inputmap(action, physical_keycode)


## Removes a keyboard binding entirely (no fallback to whatever
## project.godot originally had — InputMap.action_erase_event() doesn't
## remember that once erased) — used when a rebind elsewhere takes this
## action's key away from it. Gamepad/mouse events on the same action are
## untouched.
func clear_keyboard_binding(action: StringName) -> void:
	keybind_overrides.erase(action)
	_erase_keyboard_event(action)


## KEY_NONE if `action` has no keyboard event bound at all (cleared, or
## never had one). Reads the live InputMap, not just keybind_overrides, so
## this reports correctly for an action's original project.godot default
## too, not only ones a player has actually remapped.
func keyboard_keycode(action: StringName) -> int:
	if not InputMap.has_action(action):
		return KEY_NONE
	for event in InputMap.action_get_events(action):
		if event is InputEventKey:
			return (event as InputEventKey).physical_keycode
	return KEY_NONE


func _apply_keybind_to_inputmap(action: StringName, physical_keycode: int) -> void:
	_erase_keyboard_event(action)
	var event := InputEventKey.new()
	event.physical_keycode = physical_keycode
	InputMap.action_add_event(action, event)


func _erase_keyboard_event(action: StringName) -> void:
	if not InputMap.has_action(action):
		return
	for event in InputMap.action_get_events(action):
		if event is InputEventKey:
			InputMap.action_erase_event(action, event)


# ── Controller remaps (RemapScreen's CONTROLLER tab, 6AB) ────────────

func apply_joybind(action: StringName, code: int) -> void:
	joybind_overrides[action] = code
	_apply_joybind_to_inputmap(action, code)


## The pad code (see joybind_overrides) of the first gamepad button or
## trigger on `action`, or -1 if it has none. Stick directions (axes 0-3)
## aren't reported: they're movement/camera, which the remap screen leaves
## alone.
func joypad_code(action: StringName) -> int:
	if not InputMap.has_action(action):
		return -1
	for event in InputMap.action_get_events(action):
		if event is InputEventJoypadButton:
			return int((event as InputEventJoypadButton).button_index)
		if event is InputEventJoypadMotion:
			var axis := int((event as InputEventJoypadMotion).axis)
			if axis == JOY_AXIS_TRIGGER_LEFT or axis == JOY_AXIS_TRIGGER_RIGHT:
				return JOY_AXIS_CODE_BASE + axis
	return -1


## Replaces every gamepad button and trigger event on `action` with the
## one `code` names. Stick-axis events stay (none of the remappable actions
## has one, but a future one shouldn't lose its stick to a button rebind).
func _apply_joybind_to_inputmap(action: StringName, code: int) -> void:
	if not InputMap.has_action(action):
		return
	for event in InputMap.action_get_events(action):
		if event is InputEventJoypadButton:
			InputMap.action_erase_event(action, event)
		elif event is InputEventJoypadMotion:
			var axis := int((event as InputEventJoypadMotion).axis)
			if axis == JOY_AXIS_TRIGGER_LEFT or axis == JOY_AXIS_TRIGGER_RIGHT:
				InputMap.action_erase_event(action, event)
	if code >= JOY_AXIS_CODE_BASE:
		var motion := InputEventJoypadMotion.new()
		motion.axis = (code - JOY_AXIS_CODE_BASE) as JoyAxis
		motion.axis_value = 1.0
		InputMap.action_add_event(action, motion)
	else:
		var button := InputEventJoypadButton.new()
		button.button_index = code as JoyButton
		InputMap.action_add_event(action, button)


# ── Quick-play sides (SideSelectScreen, 6AC) ─────────────────────────

## The clubs quick play picks from: RosterGenerator's "{Suburb} {Mascot}"
## names on a fixed salt, so the list is the same every visit.
static func quick_team_names() -> Array[String]:
	return RosterGenerator.generate_team_names(QUICK_TEAM_COUNT, 0)


func quick_home_name() -> String:
	var names := quick_team_names()
	return quick_home_team if quick_home_team in names else names[0]


func quick_away_name() -> String:
	var names := quick_team_names()
	if quick_away_team in names and quick_away_team != quick_home_name():
		return quick_away_team
	return names[1] if names[0] == quick_home_name() else names[0]
