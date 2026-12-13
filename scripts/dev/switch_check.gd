extends Node

## Switching check (2026-12-09): the real Full Game, FULL TEAM control, the
## human's own input injected as real events, and every hand-over of the human's
## player counted by WHY it happened (FullGame.human_switched's reason). Built
## for the playtest report "AUTO SWITCH is OFF and it still switches; LB
## switches although I bound SWITCH PLAYER to L3; the right stick moves control
## in 3RD PERSON as well", and for the definitions of OFF / ASSISTED / FULL
## (Settings.AutoSwitch's comment).
##
## Two parts, both against the same running match:
##  1. a timed run (`--seconds`): a human who stands still, a tap of the bound
##     switch button, of D-pad left (rebound away), of LB, and a right-stick
##     flick every 1.5 s, while the AI plays. Every switch is counted by reason
##     and judged against what the mode allows (ALLOWED below).
##  2. `--probe=1`: each policy gate asked directly, per mode (own kick,
##     teammate kick, opposition kick, our gather, our mark, their gather,
##     the stoppage ruck hand), plus the deliberate button + stick chord.
##
##   godot --headless --path . res://scenes/dev/switch_check.tscn --fixed-fps 60 --quit-after 9000 -- \
##       --auto=0 --camera=0 --seconds=60 --stick=1 --lb=1 --button=1 --dpad=1 --bind_l3=1
##   godot --headless --path . res://scenes/dev/switch_check.tscn --fixed-fps 60 --quit-after 3000 -- --probe=1
##
##   --auto=0|1|2     Settings.AutoSwitch (OFF, ASSISTED, FULL)
##   --camera=0|1     3RD PERSON, FULL-SIDE
##   --seconds=N      simulated seconds to play
##   --stick=1        a right-stick flick every 1.5 s (never while the switch button is down)
##   --lb=1           a quick tap of LB (the left shoulder) every 4 s
##   --button=1       a tap of the bound SWITCH PLAYER button every 7 s
##   --dpad=1         a tap of D-pad left every 9 s (the default SWITCH PLAYER binding)
##   --bind_l3=1      SWITCH PLAYER rebound to L3 first (the report's setup)
##
## Exit code 1 if a verdict fails.

const FULL_GAME := "res://scenes/modes/full_game.tscn"

## Reasons each mode may produce on its own. `button` is the human's own press.
const ALLOWED := {
	0: [&"button"],
	1: [&"button", &"carrier", &"mark", &"ruck"],
	2: [&"button", &"carrier", &"mark", &"ruck", &"own_kick", &"teammate_kick", &"opposition_kick", &"defence"],
}

var _game: Node
var _auto := 0
var _camera := 0
var _seconds := 60.0
var _stick := false
var _lb := false
var _button := false
var _dpad := false
var _bind_l3 := false
var _probe := false
var _sim := 0.0
var _counts: Dictionary = {}
var _injected := {"stick": 0, "lb": 0, "button": 0, "dpad": 0}
var _next_stick := 3.9
var _next_lb := 5.0
var _next_button := 8.0
var _next_dpad := 11.0
var _last_button := -9.0
var _release_at := {}
var _stick_actions := [&"camera_right", &"camera_up", &"camera_left", &"camera_down"]
var _stick_step := 0
var _failures := 0


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		var key := arg.get_slice("=", 0)
		var value := arg.get_slice("=", 1)
		match key:
			"--auto": _auto = int(value)
			"--camera": _camera = int(value)
			"--seconds": _seconds = float(value)
			"--stick": _stick = value == "1"
			"--lb": _lb = value == "1"
			"--button": _button = value == "1"
			"--dpad": _dpad = value == "1"
			"--bind_l3": _bind_l3 = value == "1"
			"--probe": _probe = value == "1"
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.FULL_TEAM
	Settings.auto_switch = _auto as Settings.AutoSwitch
	Settings.full_game_camera_mode = _camera as Settings.FullGameCameraMode
	# The pad bindings in the user's own settings.cfg load into a headless run
	# too (the playtester has SWITCH PLAYER on L3), so bind the button this run
	# presses rather than trust whatever is saved. SWITCH ON DEFENCE is left
	# exactly as the project and the saved file have it: unbound.
	Settings.apply_joybind(&"switch_player", _switch_button())
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	_game.connect(&"human_switched", func(reason: StringName, _from: Node, _to: Node) -> void:
		if reason != &"probe":
			_counts[reason] = int(_counts.get(reason, 0)) + 1)
	if _probe:
		set_process(false)
		_run_probes()


func _process(delta: float) -> void:
	_sim += delta
	for key in _release_at.keys():
		if _sim >= float(_release_at[key]):
			_release(key)
			_release_at.erase(key)
	if _stick and _sim >= _next_stick and _sim - _last_button > 0.6:
		_next_stick += 1.5
		var action: StringName = _stick_actions[_stick_step % 4]
		_stick_step += 1
		Input.action_press(action, 1.0)
		_release_at[action] = _sim + 0.2
		_injected.stick += 1
	if _lb and _sim >= _next_lb:
		_next_lb += 4.0
		_joy_button(JOY_BUTTON_LEFT_SHOULDER, true)
		_release_at[&"lb"] = _sim + 0.1
		_injected.lb += 1
	if _button and _sim >= _next_button:
		_next_button += 7.0
		_last_button = _sim
		_joy_button(_switch_button(), true)
		_release_at[&"button"] = _sim + 0.1
		_injected.button += 1
	if _dpad and _sim >= _next_dpad:
		_next_dpad += 9.0
		_joy_button(JOY_BUTTON_DPAD_LEFT, true)
		_release_at[&"dpad"] = _sim + 0.1
		_injected.dpad += 1
	if _sim >= _seconds:
		_report()


func _switch_button() -> JoyButton:
	return JOY_BUTTON_LEFT_STICK if _bind_l3 else JOY_BUTTON_DPAD_LEFT


func _release(key: Variant) -> void:
	match key:
		&"lb": _joy_button(JOY_BUTTON_LEFT_SHOULDER, false)
		&"button": _joy_button(_switch_button(), false)
		&"dpad": _joy_button(JOY_BUTTON_DPAD_LEFT, false)
		_: Input.action_release(key)


func _joy_button(index: int, pressed: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = index as JoyButton
	event.pressed = pressed
	Input.parse_input_event(event)


func _report() -> void:
	set_process(false)
	var parts: Array[String] = []
	for reason in _counts:
		parts.append("%s=%d" % [reason, _counts[reason]])
	parts.sort()
	print("SWITCH_CHECK auto=%s camera=%s seconds=%d bound_l3=%s | injected stick=%d lb=%d button=%d dpad=%d | switches: %s" % [
		["OFF", "ASSISTED", "FULL"][_auto], ["3RD PERSON", "FULL-SIDE"][_camera], int(_seconds),
		str(_bind_l3), _injected.stick, _injected.lb, _injected.button, _injected.dpad,
		", ".join(parts) if not parts.is_empty() else "none"])
	# Verdicts: nothing the mode does not allow, and the button did what it should.
	var stray: Array[String] = []
	for reason in _counts:
		# A bare flick on defence in FULL-SIDE is allowed in every mode (SWITCH_DEFENCE_FLICK).
		if not (ALLOWED[_auto] as Array).has(reason) and not (reason == &"flick" and _camera == 1):
			stray.append("%s=%d" % [reason, _counts[reason]])
	_verdict("only what %s allows" % ["OFF", "ASSISTED", "FULL"][_auto], stray.is_empty(),
		"stray: %s" % ", ".join(stray) if not stray.is_empty() else "none")
	if _button:
		var presses := int(_counts.get(&"button", 0))
		_verdict("the bound switch button switches (and only it)",
			presses >= 1 and presses <= _injected.button + (0 if _bind_l3 else _injected.dpad),
			"%d switches from %d presses" % [presses, _injected.button])
	if _dpad and _bind_l3 and not _button:
		# D-pad left no longer switches once SWITCH PLAYER is on L3.
		_verdict("D-pad left does nothing once SWITCH PLAYER is on L3",
			int(_counts.get(&"button", 0)) == 0, "%d switches from %d D-pad taps" % [int(_counts.get(&"button", 0)), _injected.dpad])
	print("switch_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


# ── The policy gates, asked directly ─────────────────────────────────

func _run_probes() -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame
	GameState.phase = GameState.Phase.PLAY
	var ball: Ball = _game.get("_ball")
	var home: Array = _game.get("_home_players")
	var away: Array = _game.get("_away_players")
	var base: PlayerController = ControlMode.controlled_player(Tuning.Team.HOME)
	var mate: PlayerController = home[(home.find(base) + 4) % home.size()]
	var far_away: PlayerController = away[0]
	for p: PlayerController in away:
		if p.global_position.distance_to(base.global_position) > far_away.global_position.distance_to(base.global_position):
			far_away = p
	var names := ["OFF", "ASSISTED", "FULL"]
	# What each gate should do, by mode (index = Settings.AutoSwitch).
	var expect := {
		"own kick: control follows it": [false, false, true],
		"teammate kick: control follows it": [false, false, true],
		"opposition kick: control follows it": [false, false, true],
		"our gather: control goes to the carrier": [false, true, true],
		"our mark: control goes to the marker": [false, true, true],
		"their gather: control goes to our nearest": [false, false, true],
		"stoppage: control goes to the ruckman": [false, true, true],
	}
	for mode in 3:
		Settings.auto_switch = mode as Settings.AutoSwitch
		var got := {}
		# Own kick: the follow-up is queued by _on_home_kick_disposed.
		_game.call("_assign_human_to", base, &"probe")
		_game.set("_kick_switch_from", null)
		ball.global_position = base.global_position + Vector3(0.0, 1.0, 0.0)
		_game.call("_on_home_kick_disposed", base)
		got["own kick: control follows it"] = _game.get("_kick_switch_from") != null
		_game.set("_kick_switch_from", null)
		# Someone else's kick: a timer is started.
		_game.set("_auto_switch_timer", -1.0)
		_game.call("_on_auto_switch_kick", mate)
		got["teammate kick: control follows it"] = float(_game.get("_auto_switch_timer")) >= 0.0
		_game.set("_auto_switch_timer", -1.0)
		_game.call("_on_auto_switch_kick", far_away)
		got["opposition kick: control follows it"] = float(_game.get("_auto_switch_timer")) >= 0.0
		_game.set("_auto_switch_timer", -1.0)
		# Our gather.
		_game.call("_assign_human_to", base, &"probe")
		_game.call("_on_ball_gathered", ball, mate)
		got["our gather: control goes to the carrier"] = ControlMode.controlled_player(Tuning.Team.HOME) == mate
		# Our mark.
		_game.call("_assign_human_to", base, &"probe")
		_game.call("_on_player_marked", Tuning.Action.MARK_SAFE, true, mate)
		got["our mark: control goes to the marker"] = ControlMode.controlled_player(Tuning.Team.HOME) == mate
		# Their gather, with a teammate of ours standing next to their carrier.
		_game.call("_assign_human_to", base, &"probe")
		var spot := far_away.global_position
		var mate_at := mate.global_position
		mate.global_position = spot + Vector3(2.0, 0.0, 0.0)
		_game.set("_manual_switch_age", 99.0)
		_game.call("_on_ball_gathered", ball, far_away)
		got["their gather: control goes to our nearest"] = ControlMode.controlled_player(Tuning.Team.HOME) == mate
		mate.global_position = mate_at
		# Stoppage.
		_game.call("_assign_human_to", base, &"probe")
		var ruck: PlayerController = home[0] if home[0] != base else home[1]
		_game.call("_hand_human_the_ruck", ruck)
		got["stoppage: control goes to the ruckman"] = ControlMode.controlled_player(Tuning.Team.HOME) == ruck
		for key in expect:
			var want: bool = expect[key][mode]
			_verdict("%s: %s" % [names[mode], key], got[key] == want,
				"%s (should be %s)" % [str(got[key]), str(want)])
	# The deliberate chord: the switch button held and the right stick flicked
	# switches by direction, in either camera, whatever AUTO SWITCH says.
	Settings.auto_switch = Settings.AutoSwitch.OFF
	_game.call("_assign_human_to", base, &"probe")
	_game.set("_manual_switch_age", 99.0)
	var switched := false
	for action in _stick_actions:
		_counts.clear()
		_joy_button(_switch_button(), true)
		for i in 3:
			await get_tree().physics_frame
		Input.action_press(action, 1.0)
		var saw_flick := false
		for i in 3:
			await get_tree().physics_frame
			saw_flick = saw_flick or InputManager.flick_vector() != Vector2.ZERO
		print("    chord %s: button_down=%s flick_seen=%s can_switch_now=%s carrying=%s gameplay_input=%s" % [
			action, str(_game.get("_switch_button_down")), str(saw_flick),
			str(_game.call("_can_switch_now", ControlMode.controlled_player(Tuning.Team.HOME))),
			str(ControlMode.controlled_player(Tuning.Team.HOME).is_carrying()),
			str(InputManager.gameplay_input_enabled)])
		Input.action_release(action)
		for i in 2:
			await get_tree().physics_frame
		_joy_button(_switch_button(), false)
		for i in 4:
			await get_tree().physics_frame
		if int(_counts.get(&"flick", 0)) > 0:
			switched = true
			break
	_verdict("button held + right stick flick switches by direction", switched, "flick switch seen: %s" % str(switched))
	# And a bare flick, either camera, switches nothing.
	for cam in 2:
		_game.call("_apply_camera_mode", cam as Settings.FullGameCameraMode)
		for mode in 3:
			Settings.auto_switch = mode as Settings.AutoSwitch
			_counts.clear()
			_game.call("_assign_human_to", base, &"probe")
			for action in _stick_actions:
				MatchState.possession = Tuning.Team.NONE   # defence is the one place a bare flick switches
				Input.action_press(action, 1.0)
				for i in 4:
					await get_tree().physics_frame
				Input.action_release(action)
				for i in 8:
					await get_tree().physics_frame
			_verdict("a bare right-stick flick switches nothing (%s, %s)" % [["3RD PERSON", "FULL-SIDE"][cam], names[mode]],
				int(_counts.get(&"flick", 0)) == 0, "flick switches: %d" % int(_counts.get(&"flick", 0)))
	# On defence (the opposition has the ball) a bare flick switches in FULL-SIDE only.
	for cam in 2:
		_game.call("_apply_camera_mode", cam as Settings.FullGameCameraMode)
		Settings.auto_switch = Settings.AutoSwitch.OFF
		MatchState.possession = Tuning.Team.AWAY
		_counts.clear()
		_game.call("_assign_human_to", base, &"probe")
		for action in _stick_actions:
			Input.action_press(action, 1.0)
			for i in 4:
				await get_tree().physics_frame
			Input.action_release(action)
			for i in 8:
				await get_tree().physics_frame
		var got := int(_counts.get(&"flick", 0))
		_verdict("a bare flick on defence switches in FULL-SIDE only (%s)" % ["3RD PERSON", "FULL-SIDE"][cam],
			(got > 0) == (cam == 1), "flick switches: %d" % got)
	MatchState.possession = Tuning.Team.NONE
	# LB: no default switch any more.
	var pad_events := 0
	for event in InputMap.action_get_events(&"switch_player_defence"):
		if event is InputEventJoypadButton or event is InputEventJoypadMotion:
			pad_events += 1
	_verdict("SWITCH ON DEFENCE has no controller binding by default", pad_events == 0, "%d pad events" % pad_events)
	_counts.clear()
	_game.call("_assign_human_to", base, &"probe")
	for i in 6:
		_joy_button(JOY_BUTTON_LEFT_SHOULDER, true)
		for j in 5:
			await get_tree().physics_frame
		_joy_button(JOY_BUTTON_LEFT_SHOULDER, false)
		for j in 20:
			await get_tree().physics_frame
	_verdict("a tap of LB switches nothing by default", int(_counts.get(&"defence_tap", 0)) == 0,
		"%d switches from 6 taps" % int(_counts.get(&"defence_tap", 0)))
	print("switch_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


func _verdict(name: String, ok: bool, detail: String) -> void:
	if not ok:
		_failures += 1
	print("  [%s] %s: %s" % ["ok" if ok else "FAIL", name, detail])
