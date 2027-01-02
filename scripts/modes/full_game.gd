extends Node3D

## Full Game mode (design doc §7 priority 1): a small-sided match with a
## real clock, quarters, scoring, tackling and AI.
##
## Milestone 1 proved one player's physics felt weighty. This proves the
## same physics holds up as an actual game: Tuning.TEAM_SIZE a side, AI
## (ai_brain.gd) everywhere the human isn't, contests resolved physically
## via PlayerController's tackle handling, goals/behinds detected by
## Field's trigger zones. See docs/RULES_REFERENCE.md for what's a real
## Aussie Rules rule here and what's a deliberate MVP simplification.
##
## Owns the whole match state machine: kickoff formation -> centre bounce
## -> play -> (score -> pause -> re-bounce) | (quarter ends -> next
## quarter or full time). MatchState/GameState hold the data; this drives
## it, all through one pause-timer-and-callback mechanism rather than
## coroutines, so it stays simple to reason about headless.

const PLAYER_SCENE := preload("res://scenes/player/player.tscn")
const STAMINA_BAR := preload("res://scripts/ui/stamina_bar.gd")
const PAUSE_SCREEN_SCENE := preload("res://scenes/ui/pause_screen.tscn")
const MATCH_END_SCREEN_PATH := "res://scenes/ui/match_end_screen.tscn"

const KICKOFF_DEPTH := 30.0     ## m from centre each team lines up at

## Per-team lateral stagger for the full-18 formation spawn. TeamFormation
## is a single mirrored layout, so without this HOME's back line resolves
## to the exact same world points as AWAY's forward line (full-back on
## full-forward, CHB on CHF, …) and the two coincident capsules blow the
## solver up on the first physics tick. Shifting each side ±this along the
## ground line puts paired opponents ~2x this apart — a defender goal-side
## of their opponent, not standing in them. Not an Aussie Rules number; just enough
## clearance that no two bodies ever spawn on one point.
const FORMATION_TEAM_STAGGER := 2.0

@onready var _field: Field = $Field
@onready var _ball: Ball = $Ball
@onready var _camera: BroadcastCamera = $BroadcastCamera
@onready var _hud: DebugHud = $DebugHud
@onready var _scoreboard: Scoreboard = $Scoreboard

var _home_players: Array[PlayerController] = []
var _away_players: Array[PlayerController] = []

## Only populated for a Career match (GameState.career_active) — the
## generated opponent roster for the current fixture, same shape and
## roster-spawn order as CareerProfile.roster. See _spawn_teams().
var _away_roster: Array[Dictionary] = []
## HOME's squad when the match has one (Career, Coach); empty in quick play.
var _home_roster: Array[Dictionary] = []
## CoachSeason.match_setup() for a Coach mode match; {} for every other.
var _coach_match: Dictionary = {}
## Career: the hits your player takes this match (CareerHealth.Load), sent with
## the result so CareerProfile can turn them into health lost and maybe an injury.
var _body_load: CareerHealth.Load = null

## Each team's player whose last disposal was a kick — the only way to
## attribute a goal to a kicker, since Field's own `scored` signal carries
## just (team, is_goal), not who kicked it (see _on_scored). Overwritten
## on every kick, not cleared between them: the ball is "live" between a
## kick and whatever next touches it, and if that's a goal this is still
## the right attribution. Tracked for every match since the cost is one
## dictionary write per kick, but only ever read when GameState.
## career_active (roster_id is empty otherwise, see _on_scored).
var _last_kicker := {Tuning.Team.HOME: null, Tuning.Team.AWAY: null}
var _crosshair: KickCrosshair
var _mark_prompt: MarkPrompt
var _controlled_ring: ControlledPlayerRing
var _stamina_bar := STAMINA_BAR.new()
## The "/ | \" under a player who calls for the ball (6V).
var _call_cue: CallForBallCue
var _goal_kick_prompt: GoalKickPrompt
var _goal_kick_player: PlayerController = null
var _goal_kick_pending := false

## The two ruckmen in the current live ruck contest (set in _release_ruck_
## contest). Cleared the instant a hit-out connects so the on-ballers are
## freed to gather the tap — see _on_hit_out_resolved and
## PlayerController.ruck_contest_locked.
var _ruck_contestants: Array[PlayerController] = []

var _pause_timer := 0.0
var _pause_callback := Callable()
## The free kick's taker and spot during its stoppage (_step_restart_walk), and
## how much longer the stoppage may still wait for them.
var _pause_taker: PlayerController = null
var _pause_spot := Vector3.ZERO
var _pause_wait := 0.0

## Kick after the siren (playtest: "took a mark before the end of the
## quarter but couldn't take the shot"). Set when the clock runs out while
## someone holds the ball under mark/free-kick protection; the quarter then
## waits for that one kick — see _update_after_siren.
var _after_siren_kicker: PlayerController = null
var _after_siren_kicked := false
var _after_siren_flight := 0.0

## Last frame's ball position, tracked every frame the ball is live so the
## exact boundary crossing can be bisected out of it — see
## _check_out_of_bounds(). Reset to invalid across any stoppage, so a stale
## position from before it can never be bisected against a new one.
var _prev_ball_pos := Vector3.ZERO
var _prev_ball_pos_valid := false

## Seconds until "call for the ball" can be used again — see
## Tuning.CALL_FOR_BALL_COOLDOWN. Only ever non-zero in
## Settings.PlayerControlMode.SINGLE_PLAYER, since that's the only mode the
## action is routed in at all.
var _call_for_ball_cooldown := 0.0
## LB-tap switch on defence (6AB): how long LB has been down, whether it
## is down, and whether the right stick flicked while it was (a bump).
var _defence_switch_down := false
var _defence_switch_held := 0.0
var _defence_switch_flicked := false

## FULL_TEAM, a field ball-up or a throw-in: the HOME ruckman the human is about to
## be handed, and the seconds left before it happens. The ruckmen only walk onto the
## spot when the contest begins (_begin_ruck_contest), about 2 s after the whistle,
## so the hand-over waits for that and a beat more (Tuning.RUCK_HANDOVER_DELAY). It
## used to happen at the whistle: playtest 2026-12-28, "when I tackle a player and it
## is ball up it randomly switches player ... pre-emptively switching to ruckman too
## soon". The camera swung to a ruckman standing wherever he had been.
var _ruck_handover_to: PlayerController = null
var _ruck_handover_timer := 0.0

## FULL_TEAM: the human's kicker, kept until their kick has played out
## before control moves on (_on_home_kick_disposed), and how long is left.
var _kick_switch_from: PlayerController = null
var _kick_switch_timer := 0.0

## Switch cycling (pre-Day-5 W3): the HOME roster sorted by distance to the
## ball at the first press of a run, where in it the last press landed, and
## the seconds left before the next press starts a fresh run instead
## (Tuning.SWITCH_CYCLE_WINDOW).
var _switch_cycle_order: Array[PlayerController] = []
var _switch_cycle_index := 0
var _switch_cycle_timer := 0.0
## The switch button (Tab / D-pad left) is held: a right-stick flick (arrow
## key) meanwhile is a directional switch, and the release does nothing
## more. See _on_switch_button.
var _switch_button_down := false
var _switch_button_flicked := false
var _switch_button_lost := 0
## Auto-switch on a kick the human didn't take (Settings.auto_switch): the
## kicked ball's countdown to the hand-over, or < 0 with nothing pending.
var _auto_switch_timer := -1.0
var _auto_switch_reason: StringName = &"teammate_kick"
## FULL on defence: seconds to the next look at who is nearest their carrier.
var _defence_follow_timer := 0.0
## Seconds since the player last switched by hand (button, flick, LB): an
## auto-switch never undoes a pick that fresh (AUTO_SWITCH_MANUAL_GRACE).
var _manual_switch_age := 99.0
## Every hand-over of the human's player, with why (`reason`: &"button",
## &"flick", &"carrier", &"mark", &"own_kick", &"teammate_kick", &"opposition_kick",
## &"defence", &"ruck"). A scratch check counts them per reason (switch_check).
signal human_switched(reason: StringName, previous: PlayerController, next: PlayerController)
## What FullGame has just decided, for MatchRecorder (the AR Analytics export):
## &"quarter_end" {quarter, final}, &"full_time", &"stoppage" {kind: centre_bounce |
## ball_up | out_of_bounds | throw_in}, &"restart" {source: free_kick | kick_in}
## (sent just before the receiver is handed the ball) and &"score" {team, goal}.
## Nothing here listens for it but observers; it changes no play.
signal match_event(kind: StringName, info: Dictionary)
var _match_recorder: MatchRecorder
## Coach mode (docs/COACH_MODE_AUDIT.md section 4): the plan each side plays to,
## HOME then AWAY; null is today's AI. _choose_team_plans fills them unless
## whoever made this match set both and team_plans_given before adding it.
var team_plans: Array[CoachGamePlan] = [null, null]
var team_plans_given := false
## The opposition plays its club's style in a real match. Headless runs (the dev
## checks, their baselines and training) keep today's AI unless they set this,
## as with MatchRecorder.allow_headless.
static var club_styles_in_headless := false
## The small ring under the player a switch press would pick.
var _switch_marker: SwitchTargetMarker


func _ready() -> void:
	GameState.mode = GameState.Mode.FULL_GAME
	_coach_match = CoachSeason.take_match()
	CoachSeason.in_match = not _coach_match.is_empty()
	CoachSeason.played_match = {}
	if not _coach_match.is_empty():
		GameState.career_active = false
	PlayerAnimation.lod_enabled = true   # far players animate at a lower rate
	# Quarter length before reset(), which starts the clock from it: the
	# pregame QUARTER LENGTH card in quick play, the fixed Tuning length in
	# Career (career_pregame_screen.gd has no such card).
	MatchState.quarter_length = Tuning.QUARTER_LENGTH if GameState.career_active \
		else Settings.quarter_length_seconds()
	if not _coach_match.is_empty():
		MatchState.quarter_length = float(_coach_match.quarter_seconds)
	MatchState.reset()

	_field.scored.connect(_on_scored)
	AudioManager.register_field(_field)

	# Full Game is the one mode this option applies to (see Settings'
	# own doc comment on full_game_camera_mode) — read the saved choice
	# now, and keep it live if changed mid-match from a paused settings
	# screen rather than only taking effect on the next match.
	_apply_camera_mode(Settings.full_game_camera_mode)
	Settings.camera_mode_changed.connect(_apply_camera_mode)
	_camera.zoom = Settings.camera_zoom
	Settings.camera_zoom_changed.connect(func(zoom: float) -> void: _camera.zoom = zoom)
	_camera.angle = Settings.camera_angle
	Settings.camera_angle_changed.connect(func(angle: float) -> void: _camera.angle = angle)

	# Created before _spawn_teams() so the very first ControlMode.
	# focus_changed emission (fired synchronously by _spawn_teams()'s
	# initial set_controlled_player() call) has real nodes to bind to
	# rather than needing a separate first-assignment code path.
	_hud.ball = _ball

	_crosshair = KickCrosshair.new()
	add_child(_crosshair)

	_mark_prompt = MarkPrompt.new()
	_mark_prompt.ball = _ball
	add_child(_mark_prompt)

	_goal_kick_prompt = GoalKickPrompt.new()
	add_child(_goal_kick_prompt)

	add_child(_stamina_bar)
	_controlled_ring = ControlledPlayerRing.new()
	# _apply_camera_mode() ran above, before this existed — seed the state
	# it would have set, then it keeps it live on any mid-match change.
	_controlled_ring.active = Settings.full_game_camera_mode \
		== Settings.FullGameCameraMode.FULL_SIDE
	add_child(_controlled_ring)
	_switch_marker = SwitchTargetMarker.new()
	add_child(_switch_marker)
	add_child(PassTargetMarker.new())
	_call_cue = CallForBallCue.new()
	add_child(_call_cue)

	_spawn_teams()
	_start_match()


func _exit_tree() -> void:
	CoachSeason.in_match = false
	PlayerAnimation.lod_enabled = false
	GameState.centre_square_closed = false


func _physics_process(delta: float) -> void:
	if GameState.centre_square_closed and police_centre_square:
		_police_centre_square()
	_check_out_of_bounds()
	_update_kick_switch(delta)
	_update_ruck_handover(delta)
	_update_auto_switch(delta)
	_update_defence_follow(delta)
	_update_switch_input(delta)
	_update_goal_kick()
	# Ticked ahead of the pause gate below, not inside the live-play branch:
	# a call made just before a goal/ball-up shouldn't stay on cooldown for
	# the whole stoppage as well.
	_call_for_ball_cooldown = maxf(0.0, _call_for_ball_cooldown - delta)
	if _defence_switch_down:
		_defence_switch_held += delta
		var stick := Input.get_vector(&"camera_left", &"camera_right", &"camera_down", &"camera_up", 0.0)
		if stick.length() >= Tuning.FLICK_MIN_MAGNITUDE:
			_defence_switch_flicked = true

	if _pause_timer > 0.0:
		_pause_timer = maxf(0.0, _pause_timer - delta)
		_step_restart_walk(delta)
		if _pause_timer <= 0.0 and _pause_callback.is_valid():
			var callback := _pause_callback
			_pause_callback = Callable()
			callback.call()
		return

	if is_instance_valid(_after_siren_kicker):
		_update_after_siren(delta)
		return

	if MatchState.clock_running and MatchState.seconds_remaining <= 0.0:
		var kicker := _after_siren_candidate()
		if kicker != null:
			_begin_after_siren(kicker)
		else:
			_end_quarter()


# ── Kick after the siren ─────────────────────────────────────────────
# A player who took a mark before the siren, inside set-shot range, still takes
# the kick; the quarter ends once that kick is decided. Everything else in play
# stops mattering: only this ball's outcome does. Anything else at the siren (a
# free kick, a kick-in, a mark out of range, a ball in open play) is the end of
# the quarter, there and then. Playtest 2026-12-15: it "keeps coming up", and
# "should ONLY appear if a player has taken a mark and within set shot range".

## Whoever took a mark and is still holding the ball on it inside set-shot range
## (Tuning.GOAL_KICK_MAX_RANGE, the same gate as the goal-kick prompt) at the
## siren, or null. Protection alone is not enough: a free kick, a kick-in's
## goal-square protection and a mark taken out of range all have it. Nor is it
## needed (2026-12-28): the mark's 5 s of protection is spent by a shot lined up
## the way the human does it, so a mark taken before the siren keeps its kick for
## the set-shot clock (PlayerController.holds_set_shot_mark).
func _after_siren_candidate() -> PlayerController:
	for player in _home_players + _away_players:
		if not player.is_carrying():
			continue
		if Tuning.AFTER_SIREN_MARK_ENTITLEMENT:
			if player.holds_set_shot_mark(Tuning.GOAL_KICK_MAX_RANGE):
				return player
		elif player.is_protected() and player.can_take_goal_kick(Tuning.GOAL_KICK_MAX_RANGE):
			return player
	return null


## Clock stays at zero; the kicker gets the full shot clock (the 5s mark
## window may be nearly spent by the siren) and play carries on in PLAY so
## they can walk back, line up and kick.
func _begin_after_siren(kicker: PlayerController) -> void:
	MatchState.clock_running = false
	_after_siren_kicker = kicker
	_after_siren_kicked = false
	_after_siren_flight = 0.0
	kicker.grant_protection(Tuning.SET_SHOT_CLOCK)
	AudioManager.play_whistle()
	_scoreboard.flash("SIREN — KICK AFTER THE SIREN", Tuning.AFTER_SIREN_MAX_FLIGHT)


## Ends the quarter once the kick is decided: the kicker plays on or runs
## out the shot clock without kicking; or the kicked ball is gathered or
## marked by anyone, lands, or has been live AFTER_SIREN_MAX_FLIGHT. A
## score or the ball going out ends it through _on_scored /
## _trigger_out_of_bounds / _trigger_out_on_the_full instead.
func _update_after_siren(delta: float) -> void:
	var kicker := _after_siren_kicker
	if not _after_siren_kicked:
		if kicker.is_carrying():
			if not kicker.is_protected():
				_finish_after_siren()
			return
		_after_siren_kicked = true
		return
	_after_siren_flight += delta
	if _ball.is_held or not _ball.is_kick_flight() \
			or _after_siren_flight >= Tuning.AFTER_SIREN_MAX_FLIGHT:
		_finish_after_siren()


func _after_siren_active() -> bool:
	return is_instance_valid(_after_siren_kicker)


func _finish_after_siren() -> void:
	_after_siren_kicker = null
	_after_siren_kicked = false
	_end_quarter()


## FULL_TEAM control (Settings.player_control_mode, the quick-play pregame's
## choice) — never in Career, which is single-player by design: you are
## your created player for the whole match. Every FULL_TEAM-only behaviour
## in this file asks here rather than reading the setting, so a Career
## match can't inherit whatever the quick-play pregame last saved.
func _spectating() -> bool:
	return bool(_coach_match.get("spectate", false))


func _full_team_control() -> bool:
	return not GameState.career_active and not _spectating() \
		and Settings.player_control_mode == Settings.PlayerControlMode.FULL_TEAM


func _apply_camera_mode(setting: Settings.FullGameCameraMode) -> void:
	var full_side := _spectating() or setting == Settings.FullGameCameraMode.FULL_SIDE
	_camera.set_mode(BroadcastCamera.Mode.FULL_SIDE if full_side else BroadcastCamera.Mode.CHASE)
	# The foot ring only earns its keep in the wide view — in CHASE the
	# camera is already sitting behind the controlled player.
	if is_instance_valid(_controlled_ring):
		_controlled_ring.active = full_side


## The two player-control modes (Settings.PlayerControlMode, chosen on the
## Full Game pregame screen) differ here and nowhere else: FULL_TEAM keeps
## switch_player, SINGLE_PLAYER swaps it for call_for_ball. Gated at the
## input site rather than inside each handler so the split is readable in
## one place — which action even exists in which mode is the whole setting.
## Note this is Settings.PlayerControlMode, NOT ControlMode.Scheme: both
## teams stay registered as ControlMode.Scheme.SINGLE_PLAYER regardless,
## exactly as before this pass.
func _unhandled_input(event: InputEvent) -> void:
	if _spectating():
		if event.is_action_pressed(&"pause"):
			_open_pause_menu()
		return
	# Y is only meaningful here after a legal marked catch in range. Outside
	# that context it retains its existing aggressive-mark meaning.
	if event.is_action_pressed(&"goal_kick") and _request_goal_kick():
		return
	if event.is_action(&"switch_player_defence") and not event.is_echo():
		_on_defence_switch_event(event.is_pressed())
	if event.is_action(&"switch_player") and not event.is_echo():
		if _full_team_control():
			_on_switch_button(event.is_pressed())
	elif event.is_action_pressed(&"call_for_ball"):
		if not _full_team_control():
			_call_for_ball()
	elif event.is_action_pressed(&"toggle_control_scheme"):
		# TEAM_COMMAND drives the whole side; Career is one player.
		if not GameState.career_active:
			_toggle_control_scheme()
	elif event.is_action_pressed(&"issue_command"):
		_issue_team_command()
	elif event.is_action_pressed(&"pause"):
		_open_pause_menu()
	elif event.is_action_pressed(&"debug_reset"):
		_reset_ball()


## Central reaction to ControlMode's one signal — every place that used to
## be told "here's the newly controlled/selected player" individually
## (camera, HUD, crosshair, mark-prompt) now just re-binds here instead.
## Only HOME is ever handled: AWAY never gets a focus_changed emission in
## today's modes (nothing ever calls ControlMode.set_controlled_player for
## it), but the guard keeps this correct the day something does, rather
## than silently pointing the human's own camera/UI at an AWAY player.
##
## Camera decision (documented per TASK's request not to silently pick
## one): `previous == null` means this is the very first focus this match
## has ever had — nothing meaningful to move away from — so the camera
## snaps via recenter(). Every subsequent change, whether a switch or a
## TEAM_COMMAND selection change, goes through switch_target(), which snaps
## the focus onto the new player and does a brisk reorient behind them
## (soft-pan feedback: the old easing barely read as a switch at all).
func _on_focus_changed(team: Tuning.Team, previous: PlayerController, next: PlayerController) -> void:
	if team != Tuning.Team.HOME:
		return

	if is_instance_valid(previous) and previous != next:
		previous.camera = null
		previous.camera_rig = null

	if is_instance_valid(next):
		next.camera = _camera.camera()
		next.camera_rig = _camera
		if previous == null:
			_camera.target = next
			_camera.recenter()
		else:
			_camera.switch_target(next)

	_hud.player = next
	_stamina_bar.player = next
	_crosshair.player = next
	_mark_prompt.player = next
	_goal_kick_prompt.player = next
	_controlled_ring.player = next


## Esc used to hard-cut straight to the main menu, discarding a match in
## progress with zero confirmation — PauseScreen already existed fully
## built and simply wasn't wired to anything.
## Pushed as a real paused overlay: PROCESS_MODE_ALWAYS is what lets it
## keep receiving input while get_tree().paused freezes everything else
## (players, ball, this node's own _physics_process) exactly where they are.
func _open_pause_menu() -> void:
	var pause_screen := PAUSE_SCREEN_SCENE.instantiate() as PauseScreen
	pause_screen.process_mode = Node.PROCESS_MODE_ALWAYS
	pause_screen.show_camera_zoom = true
	add_child(pause_screen)
	get_tree().paused = true


# ── Setup ────────────────────────────────────────────────────────────

func _spawn_teams() -> void:
	# Career's own HOME roster is already generated and persisted
	# (CareerProfile.roster); the opponent's isn't — generated here,
	# lazily, from the current fixture's name (seeded off that name and the
	# career's seed, so this is reproducible but never persisted, see
	# roster_generator.gd's own header).
	if GameState.career_active:
		_home_roster = CareerProfile.roster
		_away_roster = CareerProfile.opponent_roster()
	elif not _coach_match.is_empty():
		_home_roster.assign(_coach_match.home_roster)
		_away_roster.assign(_coach_match.away_roster)
		team_plans[Tuning.Team.HOME] = _coach_match.home_plan
		team_plans[Tuning.Team.AWAY] = _coach_match.away_plan
		team_plans_given = true
	if not team_plans_given:
		_choose_team_plans()
	_home_players = _spawn_team(Tuning.Team.HOME, 1.0)
	_away_players = _spawn_team(Tuning.Team.AWAY, -1.0)
	# Before the signal wiring below, so the recorder sees a tackle or a gather
	# before this script's own handlers change the phase (null when headless).
	_match_recorder = MatchRecorder.attach(self, _field, _ball, _home_players, _away_players)

	# ControlMode (control-mode pass) is the single source of truth for
	# "who's driving" from here on — this mode script still builds the
	# actual brains (only it knows the AI config: ball ref, home position,
	# attack direction), but which player is focused, and telling the
	# camera/HUD/crosshair/mark-prompt about it, is centralised in
	# _on_focus_changed() rather than repeated at every call site that
	# used to hand-roll it.
	ControlMode.reset()
	ControlMode.register_team(Tuning.Team.HOME, _home_players, ControlMode.Scheme.SINGLE_PLAYER)
	# AWAY is registered with no human ever assigned (controlled_player
	# stays null) rather than skipped — a router that only knows about
	# teams a human might drive can't answer "is anyone controlling this
	# team" for AWAY at all, and future local-multiplayer needs that
	# question answerable for every team, not just HOME's.
	ControlMode.register_team(Tuning.Team.AWAY, _away_players, ControlMode.Scheme.SINGLE_PLAYER)
	ControlMode.focus_changed.connect(_on_focus_changed)

	_camera.ball = _ball
	# SINGLE_PLAYER position pick (Settings.home_human_slot, chosen on the
	# pregame screen; default 1 = centre) — or in Career, your created
	# player's own slot, so the human is always the body carrying your name
	# and stats. Re-clamped to the live roster so a stale save can't index
	# past the spawned team. _bounce_off() still rucks _home_players[0]
	# regardless — see its comment.
	var human_idx := CareerProfile.player_roster_index() if GameState.career_active \
		else Settings.home_human_slot
	human_idx = clampi(human_idx, 0, _home_players.size() - 1)
	if _spectating():
		# Watching a Coach match: every player stays with the AI, and the
		# side-on camera follows the ball.
		_camera.target = _ball
	else:
		_home_players[human_idx].set_brain(HumanBrain.new())
		ControlMode.set_controlled_player(Tuning.Team.HOME, _home_players[human_idx])
	if not _coach_match.is_empty():
		_apply_rosters()
	elif GameState.career_active:
		_apply_rosters()
		# What this match costs your body (CareerHealth): every fall and knock
		# your player takes, handed to CareerProfile.record_result() at full time.
		_body_load = CareerHealth.Load.new()
		_home_players[human_idx].body_hit.connect(_body_load.add)
	else:
		_apply_character_profile(human_idx)
		_apply_quick_opposition()

	for player in _home_players + _away_players:
		player.field_ball_up_called.connect(_on_field_ball_up)
		player.holding_the_ball_called.connect(_on_holding_the_ball)
		player.run_too_far_called.connect(_on_run_too_far)
		player.infringed.connect(_on_infringed.bind(player))
		player.hit_out_resolved.connect(_on_hit_out_resolved)
		# FULL_TEAM auto-carrier control — jump the human onto whoever HOME
		# wins the ball. ball_gathered covers marks too (_finish_mark_catch
		# routes through _complete_gather), so it's the one "now has it"
		# hook. Bound with the player since the signal only carries the ball.
		player.ball_gathered.connect(_on_ball_gathered.bind(player))
		# Box-score stats, bound with the player
		# itself since neither signal carries a reference to who disposed/
		# marked, only what happened.
		player.ball_disposed.connect(_on_player_disposed.bind(player))
		player.mark_caught.connect(_on_player_marked.bind(player))
		player.tackle_committed.connect(_on_player_tackle_landed.bind(player))


## Quick play only (a Career match uses _apply_rosters below).
## Push the CharacterProfile stats onto HOME. CharacterProfile.apply_all
## picks the scope: every HOME player, or (false) only the pregame
## start-position slot — deliberately fixed to that slot, it does NOT
## follow the controlled player across FULL_TEAM carrier switches (see
## _assign_human_to). From HARD up every HOME player but that slot is also
## boosted with the level (RosterGenerator.quick_home_stats). AWAY is never
## touched.
func _apply_character_profile(start_idx: int) -> void:
	var club := Settings.quick_home_name()
	var boost := Settings.quick_difficulty >= Tuning.QUICK_TEAMMATE_BOOST_FROM
	for i in _home_players.size():
		# Nobody's stats to put on him: leave the body as it spawned.
		if not (CharacterProfile.apply_all or i == start_idx or boost):
			continue
		var stats := RosterGenerator.quick_home_stats(club, Settings.quick_difficulty, i, start_idx)
		_apply_stats(_home_players[i], float(stats["speed"]), float(stats["agility"]),
			float(stats["kick_power"]), float(stats["kick_accuracy"]), float(stats["height"]),
			float(stats["jump"]))


## Quick play only: the opposition at the pregame DIFFICULTY
## (Settings.quick_difficulty). Every AWAY player gets his own random draw of
## the attributes (RosterGenerator.difficulty_squad(), seeded off the club and
## the difficulty, so it's the side the SIDE SELECT squad table showed).
## Before this AWAY always played on the Tuning defaults. The one decision that
## changes with it is shooting (_configure_ai_brain's shot_level); the rest of
## the AI's tactics are the same at every difficulty (the Deep-Q stage to come).
func _apply_quick_opposition() -> void:
	var squad := RosterGenerator.difficulty_squad(Settings.quick_away_name(),
		Settings.quick_difficulty)
	for i in mini(_away_players.size(), squad.size()):
		var entry := squad[i]
		_apply_stats(_away_players[i], float(entry["speed"]), float(entry["agility"]),
			float(entry["kick_power"]), float(entry["kick_accuracy"]), float(entry["height"]),
			float(entry["jump"]))


## Career matches: every player plays to their own roster entry's
## attributes (both teams — RosterGenerator gives every generated player
## real speed/agility/kick/height values). That includes the Career
## player: CareerProfile keeps its roster entry in sync with its current
## levels and position on every save. Before this a Career match ran
## _apply_character_profile like quick play, so the quick-play profile's
## stats went onto HOME (all 18 by default) and the created Career
## player's stats were never used.
func _apply_rosters() -> void:
	for pair: Array in [[_home_players, _home_roster], [_away_players, _away_roster]]:
		var players: Array[PlayerController] = pair[0]
		var roster: Array[Dictionary] = pair[1]
		for i in mini(players.size(), roster.size()):
			var entry := roster[i]
			_apply_stats(players[i],
				float(entry.get("speed", Tuning.CHARACTER_SPEED_DEFAULT)),
				float(entry.get("agility", Tuning.CHARACTER_AGILITY_DEFAULT)),
				float(entry.get("kick_power", Tuning.CHARACTER_KICK_POWER_DEFAULT)),
				float(entry.get("kick_accuracy", Tuning.CHARACTER_KICK_ACCURACY_DEFAULT)),
				float(entry.get("height", Tuning.CHARACTER_HEIGHT_DEFAULT)),
				float(entry.get("jump", Tuning.CHARACTER_JUMP_DEFAULT)))
			# Nothing writes these two into a roster yet (the Coach mode plan);
			# until then every entry gives the neutral level.
			players[i].endurance = float(entry.get("endurance", CoachTuning.DEFAULT_LEVEL))
			players[i].marking = float(entry.get("marking", CoachTuning.DEFAULT_LEVEL))
			# Weight was flavour only until tackles weighed the two players
			# (TackleBalance's mass ratio, the ragdoll's segment masses).
			players[i].body_mass = float(entry.get("weight", Tuning.PLAYER_DEFAULT_MASS_KG))
	if not GameState.career_active:
		return
	# Your body as it is going into the match: below Tuning.CAREER_HEALTH_FIT
	# (or playing through an injury) you run, jump and kick worse.
	var mine := CareerProfile.player_roster_index()
	var scale := CareerHealth.performance_scale(CareerProfile.match_health())
	if scale < 1.0 and mine >= 0 and mine < _home_players.size():
		var player := _home_players[mine]
		player.speed_scale *= scale
		player.agility_scale *= scale
		player.jump_scale *= scale
		player.kick_power_scale *= scale
		player.kick_accuracy *= scale


## Raw stats (the same units CharacterProfile/CareerProfile/roster entries
## store) onto one player, as the scales PlayerController reads.
func _apply_stats(p: PlayerController, speed: float, agility: float, kick_power: float,
		kick_accuracy: float, height: float, jump := Tuning.CHARACTER_JUMP_DEFAULT) -> void:
	p.speed_scale = speed / Tuning.CHARACTER_SPEED_DEFAULT
	p.agility_scale = agility / Tuning.CHARACTER_AGILITY_DEFAULT
	p.jump_scale = jump / Tuning.CHARACTER_JUMP_DEFAULT
	p.kick_power_scale = kick_power
	p.kick_accuracy = kick_accuracy
	(p.get_node("Rig") as Node3D).scale = Vector3.ONE * (height / Tuning.CHARACTER_HEIGHT_DEFAULT)


func _spawn_team(team: Tuning.Team, attack_direction: float) -> Array[PlayerController]:
	var players: Array[PlayerController] = []
	for i in Tuning.TEAM_SIZE:
		var instance := PLAYER_SCENE.instantiate() as PlayerController
		instance.team = team
		# Set before add_child(), so HumanoidRig._ready() builds with
		# the right kit colour the first time round.
		(instance.get_node("Rig") as HumanoidRig).away_kit = team == Tuning.Team.AWAY

		# Position before add_child(), not after. A CharacterBody3D that
		# joins the tree registers its collision body with the physics
		# server at whatever transform it already has — the scene's
		# authored origin — and that registration isn't visible to script
		# as "wrong" but does not retroactively move once add_child()
		# returns: the physics server only picks up a transform set
		# afterward on its next flush, one full physics tick later. With
		# TEAM_SIZE*2 players all instantiated at the origin and moved to
		# their kickoff slot only after add_child(), every one of them sat
		# on top of the ball (also at the origin) for that first tick —
		# eight overlapping capsules and a ball resolved by the solver in
		# one step threw the ball across the map at thousands of m/s
		# before the match even started. Setting the transform first means
		# the body is created already at its slot; there is no origin to
		# flash through.
		# `position`, not `global_position` — the node isn't in the tree
		# yet, so there's no parent transform to resolve a global position
		# against. FullGame itself sits at identity, so the two are the
		# same value once this becomes its child.
		# Spawn on the imminent _reposition_kickoff target (the centre-
		# bounce slot), not the raw formation slot: at 18-a-side roster
		# index 1 (Centre) resolves to world origin, and two capsules plus
		# the ball coincident there for even one physics tick is exactly
		# the solver blow-up described above.
		var formation_slot := _kickoff_slot(i, attack_direction, team)
		instance.position = _centre_bounce_slot(i, attack_direction, team)
		instance.formation_index = i
		# The guernsey number (a model with the kit shader draws it): the
		# Career roster's, else the team slot's.
		var rig := instance.get_node("Rig") as HumanoidRig
		rig.guernsey_number = i + 1
		if not _home_roster.is_empty():
			var roster := _home_roster if team == Tuning.Team.HOME else _away_roster
			rig.guernsey_number = int(roster[i].get("number", i + 1))
			instance.roster_name = roster[i]["name"]
			instance.roster_id = "H%d" % int(roster[i].get("id", i)) if team == Tuning.Team.HOME \
				else "A%d" % i
		add_child(instance)
		AudioManager.register_player(instance)

		instance.set_brain(_configure_ai_brain(AIBrain.new(), team, attack_direction, formation_slot))

		players.append(instance)
	return players


## HOME plays the pregame cards' three tactics, AWAY its club's style.
func _choose_team_plans() -> void:
	team_plans[Tuning.Team.HOME] = CoachGamePlan.from_menu(Settings.home_formation_index,
		Settings.home_ball_movement, Settings.home_defensive_pressure)
	if DisplayServer.get_name() != "headless" or club_styles_in_headless:
		team_plans[Tuning.Team.AWAY] = CoachGamePlan.for_club(CareerProfile.current_fixture()
			if GameState.career_active else Settings.quick_away_name())


## 1 for a side set up attacking, -1 defensive, 0 balanced (or no plan).
func _formation_lean(team: Tuning.Team) -> float:
	var plan := team_plans[team]
	return 0.0 if plan == null else float(plan.team_knobs()["formation"])


## Threads Team Edit's ball-movement/defensive-pressure tactics (formation
## is handled separately, via _kickoff_slot — this is the other half) into
## a freshly-created AIBrain. Used both here and by _switch_human_player()'s
## own hand-back AIBrain, so the two call sites can't drift about which
## settings a HOME player's AI actually gets the moment nobody's driving
## them. AWAY keeps AIBrain's own un-tuned defaults — only the human's own
## team is something Team Edit lets them shape — except in Career, where
## the difficulty tunes AWAY (below).
func _configure_ai_brain(brain: AIBrain, team: Tuning.Team, attack_direction: float,
		home_position: Vector3) -> AIBrain:
	brain.ball = _ball
	brain.home_position = home_position
	brain.attack_direction = attack_direction
	# How keen to shoot, both sides: it's the level of the whole competition.
	# Career has only EASY and HARD; EASY shoots as quick play's NORMAL.
	if GameState.career_active:
		brain.shot_level = Settings.Difficulty.HARD \
			if CareerProfile.difficulty == CareerProfile.DIFFICULTY_HARD else Settings.Difficulty.NORMAL
	else:
		brain.shot_level = Settings.quick_difficulty
	if not _coach_match.is_empty():
		# The coach's plan is the whole of it: not the quick play cards.
		brain.shot_level = Settings.Difficulty.NORMAL
	elif team == Tuning.Team.HOME:
		brain.lateral_bias = Settings.home_lateral_bias()
		brain.press_intensity = Settings.home_press_intensity()
	if team_plans[team] != null:
		team_plans[team].apply_to(brain)
	if team == Tuning.Team.AWAY and GameState.career_active:
		# Career difficulty on the opposition (CareerProfile.ai_press/
		# ai_reaction_scale): how hard they commit to tackles, on top of what
		# their style asks, and how fast they read a loose ball. Their squad's
		# attributes are the other half (CareerProfile.opponent_band()).
		brain.press_intensity *= CareerProfile.ai_press()
		brain.reaction_scale = CareerProfile.ai_reaction_scale()
	return brain


## At the full 18-a-side roster BOTH teams line up in the real
## TeamFormation layout, roster index mapped through
## TeamFormation.ROSTER_ORDER (on-ball unit first). world_position() folds
## in attack_direction, so AWAY's -1.0 mirrors HOME across the centre line
## — which lands HOME's back line on top of AWAY's forward line (see
## FORMATION_TEAM_STAGGER), so each team is also shifted ±that along the
## ground line to keep paired opponents from spawning on one point.
## Below a full roster (reduced-size testing) HOME instead uses whichever
## of Settings.FORMATION_PRESETS the Team List screen last left selected —
## a curated "pick 4 of 18" shape that would collide two HOME players onto
## shared slots at the full 18 — and AWAY/overflow fall back to a plain
## even spread 30 m back, a "not stacked on the centre circle" baseline
## rather than a real formation.
func _kickoff_slot(index: int, attack_direction: float, team: Tuning.Team) -> Vector3:
	var slot := _formation_spot(index, attack_direction, team)
	# An attacking side lines up in front of its opponents, a defensive one
	# behind them (Tuning's COACH TACTICS).
	slot.x += attack_direction * _formation_lean(team) * Tuning.COACH_SIDE_GAP
	return slot


func _formation_spot(index: int, attack_direction: float, team: Tuning.Team) -> Vector3:
	if Tuning.TEAM_SIZE >= TeamFormation.SLOTS.size():
		var slot := TeamFormation.world_position(TeamFormation.roster_slot(index), attack_direction)
		slot.z += attack_direction * FORMATION_TEAM_STAGGER
		return slot
	if team == Tuning.Team.HOME:
		var slots := Settings.home_formation_slots()
		if index < slots.size():
			return TeamFormation.world_position(TeamFormation.SLOTS[slots[index]], attack_direction)
	var spread := Tuning.FIELD_WIDTH * 0.6
	var z := lerpf(-spread * 0.5, spread * 0.5,
		float(index) / maxf(1.0, float(Tuning.TEAM_SIZE - 1)))
	var x := -attack_direction * KICKOFF_DEPTH
	return Vector3(x, 0.0, z)


## Whether this game puts back a player who gets inside the closed centre square
## (_police_centre_square). Tuning.CENTRE_SQUARE_CLOSED, as a variable so a dev
## check can switch it off on its own instance to see the AI alone.
var police_centre_square := Tuning.CENTRE_SQUARE_CLOSED


## The centre-square law while the teams wait for the throw-up: a player who is
## not one of the four on-ballers a side and is inside the square is put back on
## the line, through the nearest edge, and loses the speed that carried him in.
## The AI never gets here (it waits on its slot, AIBrain.centre_hold); this is the
## human's walk and any shove. Roster index is the spawn index (formation_index),
## and 0 to 3 are the ruck, the centre and the two rovers (TeamFormation.ROSTER_ORDER).
func _police_centre_square() -> void:
	var half := Tuning.CENTRE_SQUARE_SIZE * 0.5
	for team_players in [_home_players, _away_players]:
		for i in team_players.size():
			if i < Tuning.CENTRE_SQUARE_ON_BALLERS:
				continue
			var player: PlayerController = team_players[i]
			if not is_instance_valid(player):
				continue
			var p := player.global_position
			var inside_x := half - absf(p.x)
			var inside_z := half - absf(p.z)
			if inside_x <= 0.0 or inside_z <= 0.0:
				continue
			var v := player.velocity
			if inside_x < inside_z:
				var side := signf(p.x) if absf(p.x) > 0.001 \
					else (-1.0 if player.team == Tuning.Team.HOME else 1.0)
				p.x = side * (half + 0.05)
				if v.x * side < 0.0:
					v.x = 0.0
			else:
				var side := signf(p.z) if absf(p.z) > 0.001 else 1.0
				p.z = side * (half + 0.05)
				if v.z * side < 0.0:
					v.z = 0.0
			player.global_position = p
			player.velocity = v


## Real Aussie Rules centre-square law: at a centre bounce a maximum of four players
## per team — the ruck plus three midfielders ("on-ballers") — may be
## inside the 50 m centre square until the ball is bounced; everyone else
## must start outside it. So roster indices 0-3 go on the ruck-contest
## ring at the centre and indices 4+ hold their normal matchday formation
## slot (_kickoff_slot). TeamFormation.ROSTER_ORDER front-loads the four
## slots that sit inside the square (ruck, centre, the two rovers), so
## indices 4+ are outside it by construction.
## The generic KICKOFF_DEPTH spread is still not reused for the ring: a
## bounce needs two rucks planted either side of the exact spot the umpire
## bounces the ball, not a line 30 m back. At TEAM_SIZE 4 the ring is the
## whole team and indices 4+ never occur.
const RUCK_CONTEST_OFFSET := 1.3   ## m either side of centre, ruck vs ruck
const ON_BALLER_RING_RADIUS := 7.0 ## m from centre — outside CENTRE_CIRCLE_OUTER (5m),
                                    ## inside CENTRE_SQUARE_SIZE (50m)
const ON_BALLER_ANGLES_DEG: Array[float] = [-55.0, 0.0, 55.0]

## `index` 0 is the ruck; 1..3 are the three on-ballers ringed around the
## circle; 4+ hold their matchday formation slot (see the comment above).
## `attack_direction` biases each team to its own half so the two teams
## never overlap — sign-symmetric the same way _kickoff_slot's own
## attack_direction split already is.
func _centre_bounce_slot(index: int, attack_direction: float, team: Tuning.Team) -> Vector3:
	if index == 0:
		return Vector3(-attack_direction * RUCK_CONTEST_OFFSET, 0.0, 0.0)
	if index < 4:
		# (index - 1) % size() is defensive — index is always 1..3 here.
		var angle := deg_to_rad(ON_BALLER_ANGLES_DEG[(index - 1) % ON_BALLER_ANGLES_DEG.size()])
		return Vector3(-attack_direction * ON_BALLER_RING_RADIUS * cos(angle), 0.0,
			ON_BALLER_RING_RADIUS * sin(angle))
	return _kickoff_slot(index, attack_direction, team)


## Every centre-bounce moment (kickoff, after a goal, each quarter start)
## also re-anchors each AI's off-ball drift target (AIBrain.home_position)
## to its current MATCHDAY FORMATION slot via _kickoff_slot — the same
## call _spawn_team used to set it initially, just re-run here so it can't
## go stale. Without this, home_position was only ever set once at spawn:
## a formation preset's effect on shape would fade over the match as
## _switch_human_player's own hand-back re-anchors a player to wherever
## they physically were (not their formation slot) each time control
## passes, and nothing ever corrected it back. Re-running it at every
## stoppage means whichever preset is selected keeps shaping the team for
## the whole match, not just the opening bounce.
func _reposition_kickoff() -> void:
	for i in _home_players.size():
		var player := _home_players[i]
		player.global_position = _centre_bounce_slot(i, 1.0, Tuning.Team.HOME)
		var ai := player.brain() as AIBrain
		if ai != null:
			ai.home_position = _kickoff_home_position(i, 1.0, Tuning.Team.HOME)
	for i in _away_players.size():
		var player := _away_players[i]
		player.global_position = _centre_bounce_slot(i, -1.0, Tuning.Team.AWAY)
		var ai := player.brain() as AIBrain
		if ai != null:
			ai.home_position = _kickoff_home_position(i, -1.0, Tuning.Team.AWAY)


## The off-ball drift anchor an AI holds at during (and after) a centre
## bounce. For the three non-ruck on-ballers (roster indices 1-3) it's
## their spot on the ruck-contest ring, NOT their matchday formation slot:
## the on-ball unit's formation slots sit on/beside the exact centre spot,
## so anchoring there walked AIBrain's "hold the line" step straight into
## the middle of the contest (a rover ending up inside the centre circle
## while the ruckmen were still going up). Everyone else keeps their real
## formation slot so a chosen preset still shapes the team all match.
func _kickoff_home_position(index: int, attack_direction: float, team: Tuning.Team) -> Vector3:
	if index >= 1 and index < 4:
		return _centre_bounce_slot(index, attack_direction, team)
	return _kickoff_slot(index, attack_direction, team)


# ── Match flow ───────────────────────────────────────────────────────

func _start_match() -> void:
	MatchState.start_quarter(1)
	_prepare_centre_bounce()


## `delay` is the gap between the reset finishing and the ball actually
## going up — a quarter start uses the standard CENTRE_BOUNCE_DELAY, a
## restart after a goal a longer one (see Tuning.GOAL_RESTART_BOUNCE_DELAY,
## rulebook §3: everyone has just walked back to the middle and the moment
## read as rushed).
## Pin the ball on the turf at `spot` for a stoppage's pre-throw wait —
## every stoppage (centre bounce, field ball-up, boundary throw-in) parks
## the ball while the teams reset, and it was doing that a floating
## 0.4–0.5 m off the ground, so for the two-to-four seconds before the
## umpire picked it up it just hung in mid-air over the spot. A settled
## ball sits on the ground; y is the ball's own semi-minor so it rests on
## the turf rather than half-sunk. Still a hard lock (Ball.lock_at) — a
## dead-ball pause, nobody may collect it — just at a believable height.
func _rest_ball_at(spot: Vector3) -> void:
	_ball.lock_at(Vector3(spot.x, Tuning.BALL_SEMI_MINOR, spot.z))


func _prepare_centre_bounce(delay := Tuning.CENTRE_BOUNCE_DELAY) -> void:
	match_event.emit(&"stoppage", {"kind": &"centre_bounce"})
	GameState.phase = GameState.Phase.CENTRE_BOUNCE
	MatchState.clock_running = false
	_drop_all_balls()
	_reposition_kickoff()
	# Closed once everyone is on his slot, until the toss (_release_ruck_contest).
	GameState.centre_square_closed = Tuning.CENTRE_SQUARE_CLOSED
	_hand_human_the_ruck()
	# Locked, not just placed — nobody may pick it up off the centre circle
	# while the teams are still walking back. Sits on the centre rather than
	# hovering over it; released by the throw-up at the end of the chain
	# (_release_ruck_contest).
	_rest_ball_at(_field.centre())
	_start_pause(delay, _bounce_off)


func _bounce_off() -> void:
	# Roster index 0 of each team is the designated ruck for a centre bounce
	# (TeamFormation.ROSTER_ORDER front-loads the ruck slot, and
	# _centre_bounce_slot plants index 0 on the contest spot) — the same
	# shared contest every stoppage in this file goes through, see
	# _begin_ruck_contest. This stays index 0 regardless of
	# Settings.home_human_slot: pick a non-ruck position and index 0 keeps
	# its AIBrain and rucks; pick slot 0 (or play FULL TEAM, which hands
	# the human the ruckman) and the human rucks in person with RB.
	_begin_ruck_contest(_field.centre(), _home_players[0], _away_players[0])


# ── Ruck contests ────────────────────────────────────────────────────
# Design brief priority 4: one shared mechanic for the centre bounce
# (above), a field ball-up (a tackle inside the prior-opportunity grace —
# the neutral case, RULES_REFERENCE.md §4) and a boundary throw-in (see
# _resume_after_out_of_bounds). They differ only in where the contest
# happens and which two players are nominated into it — never in how the
# contest itself resolves (Tuning's "Ruck contests" section /
# PlayerController._update_ruck_contest own that).

## The one place every stoppage's bounce/throw-up actually launches from.
## Nominates the two contestants to read RB as a Hit-Out for
## Tuning.RUCK_CONTEST_WINDOW and bounces the ball straight up between
## them — exactly the same physical launch _bounce_off() always used, now
## shared rather than duplicated at each call site.
## Playtest feedback: a ball-up ran too fast to see what had happened — the
## ball simply appeared in the air. There is now a real throw-up in front
## of it: the field umpire walks to the spot and performs the crouch,
## wind-up and toss over Tuning.BALL_UP_THROW_DURATION, and only then does
## the ball actually go up (_release_ruck_contest below). Play stays dead
## for that whole beat.
func _begin_ruck_contest(spot: Vector3, contestant_a: PlayerController,
		contestant_b: PlayerController) -> void:
	GameState.phase = GameState.Phase.STOPPAGE
	MatchState.clock_running = false
	_drop_all_balls()
	# Locked, not just parked: a settled rigid body on the turf is still a
	# ball, and players were gathering it off the ground before it had been
	# thrown up. Ball.is_held() covers the lock, so gathering, marking and
	# hit-outs all refuse until it's released.
	_ball.lock_at(spot + Vector3.UP * 0.4)

	# Only ruckmen ruck (playtest: "if I am in single player control and NOT
	# ruckman I shouldn't go into ruck if I am rover"). Every caller passes
	# roster index 0 of each team, the RUCK slot (TeamFormation.ROSTER_
	# ORDER), so a field ball-up or throw-in no longer drafts the tackler
	# and tackled or whoever was nearest. They're placed either side of the
	# spot the way _centre_bounce_slot places them for a centre bounce (a
	# stoppage cut, like _reposition_kickoff), HOME on its defensive (-X)
	# side.
	contestant_a.global_position = spot + Vector3(-RUCK_CONTEST_OFFSET, 0.0, 0.0)
	contestant_b.global_position = spot + Vector3(RUCK_CONTEST_OFFSET, 0.0, 0.0)
	contestant_a.velocity = Vector3.ZERO
	contestant_b.velocity = Vector3.ZERO
	if Tuning.RUCK_FACE_EACH_OTHER:
		# As at a real ball-up: across the spot at each other, the umpire to one side.
		contestant_a.face_direction(contestant_b.global_position - contestant_a.global_position)
		contestant_b.face_direction(contestant_a.global_position - contestant_b.global_position)
	# Nominated now, at the start of the throw-up, with a window that still
	# runs RUCK_CONTEST_WINDOW past the release: RB pressed during the toss
	# latches (PlayerController._update_ruck_contest) and the Chase camera
	# eases side-on while the umpire throws.
	var release := Tuning.BALL_UP_THROW_DURATION * Umpire.THROW_RELEASE_END
	contestant_a.set_ruck_contestant(true, release + Tuning.RUCK_CONTEST_WINDOW)
	contestant_b.set_ruck_contestant(true, release + Tuning.RUCK_CONTEST_WINDOW)
	_ruck_contestants = [contestant_a, contestant_b]
	# FULL_TEAM: the human takes the HOME ruckman for the contest. A centre bounce
	# did that when it was called (_hand_human_the_ruck, everyone is on his slot at
	# once); a field ball-up and a throw-in do it here, now the ruckmen are on the
	# spot, after a short beat (_update_ruck_handover).
	_begin_ruck_handover(contestant_a if contestant_a.team == Tuning.Team.HOME else contestant_b)

	var umpire := _field.field_umpire()
	if is_instance_valid(umpire):
		# Beside the contest, facing it — not between the two ruckmen.
		var beside := (contestant_a.global_position - contestant_b.global_position) \
			.cross(Vector3.UP)
		beside = beside.normalized() if beside.length_squared() > 0.0001 else Vector3.BACK
		umpire.stand_at(spot + beside * Field.UMPIRE_CENTRE_OFFSET, spot)
		umpire.throw_up(Tuning.BALL_UP_THROW_DURATION)
		# In his hands for the whole performance rather than hovering at the
		# spot in front of him: the ball rides the grip point between the two
		# hands, so it goes down into the crouch and up with the arms.
		var grip := umpire.ball_hold_point()
		if is_instance_valid(grip):
			_ball.lock_to(grip)

	# Released when the arms reach the top of the sweep, not at the end of
	# the whole beat — the last stretch of the clip is him following through
	# and settling back, which happens after the ball has already gone.
	_start_pause(release, _release_ruck_contest.bind(spot, contestant_a, contestant_b))


## The ball actually leaving the umpire's hands — a gentle lob (see
## Tuning.BALL_UP_TOSS_SPEED) between the two ruckmen, not the hard drive
## _bounce_off() once borrowed from BOUNCE_SPEED. The two contestants are
## nominated here rather than at the top of the throw so
## Tuning.RUCK_CONTEST_WINDOW starts when the ball does, instead of burning
## down through the wind-up.
func _release_ruck_contest(spot: Vector3, contestant_a: PlayerController,
		contestant_b: PlayerController) -> void:
	contestant_a.set_ruck_contestant(true)
	contestant_b.set_ruck_contestant(true)
	_ruck_contestants = [contestant_a, contestant_b]
	# Thrown from wherever his hands actually are, arcing to come down at
	# the contest spot — he stands beside it, so a launch straight up would
	# drop the ball beside the two ruckmen rather than between them. Solves
	# the plain projectile for the horizontal speed that covers the gap in
	# the time the toss spends in the air; drag is ignored, which over the
	# metre or so involved is nothing.
	var from := _ball.global_position
	var target := spot + Vector3.UP * 0.4
	var rise := Tuning.BALL_UP_TOSS_SPEED
	var drop := maxf(from.y - target.y, 0.0)
	var flight := (rise + sqrt(rise * rise + 2.0 * Tuning.GRAVITY * drop)) / Tuning.GRAVITY
	var across := Vector3(target.x - from.x, 0.0, target.z - from.z) / maxf(flight, 0.05)
	var toss := across + Vector3.UP * rise
	_ball.reset_at(from)
	_ball.launch(toss.normalized(), toss.length(), Vector3.ZERO, null)
	GameState.centre_square_closed = false   # the ball is up: the square is open
	GameState.phase = GameState.Phase.PLAY
	MatchState.clock_running = true


## FULL_TEAM: put the human on HOME's ruckman. Called the moment a ruck
## stoppage is called (centre bounce — quarter start or after a goal —
## field ball-up, boundary throw-in), not only once the umpire starts the
## throw-up: playtest, "at the end of quarter or score the player control
## stays on the player I have". The whole reset is then watched from the
## ruckman, and RB is live for the contest from its first frame.
func _hand_human_the_ruck(ruckman: PlayerController = null) -> void:
	# AUTO SWITCH OFF: the stoppage hand-over is an automatic switch too.
	if not _auto_switch_at_least(Settings.AutoSwitch.ASSISTED):
		return
	if ruckman == null and not _home_players.is_empty():
		ruckman = _home_players[0]
	_assign_human_to(ruckman, &"ruck")


## The ruckmen have just been put on the spot: hand the human HOME's ruckman now,
## or after Tuning.RUCK_HANDOVER_DELAY so the camera does not lurch on the same
## frame the bodies are placed (and the Jolt same-frame placement race has passed).
## Nothing to wait for when he is the human already (a centre bounce).
func _begin_ruck_handover(ruckman: PlayerController) -> void:
	_ruck_handover_to = null
	if ControlMode.controlled_player(Tuning.Team.HOME) == ruckman:
		return
	if Tuning.RUCK_HANDOVER_DELAY <= 0.0:
		_hand_human_the_ruck(ruckman)
		return
	_ruck_handover_to = ruckman
	_ruck_handover_timer = Tuning.RUCK_HANDOVER_DELAY


func _update_ruck_handover(delta: float) -> void:
	if _ruck_handover_to == null:
		return
	if _ruck_contestants.is_empty() or GameState.phase == GameState.Phase.SCORE \
			or GameState.phase == GameState.Phase.FINISHED:
		_ruck_handover_to = null   # the contest is over or play has moved on
		return
	_ruck_handover_timer -= delta
	if _ruck_handover_timer > 0.0:
		return
	var ruckman := _ruck_handover_to
	_ruck_handover_to = null
	if is_instance_valid(ruckman):
		_hand_human_the_ruck(ruckman)


## A ruckman has palmed the ball away — the contest is over, so drop the
## "only the two ruckmen may gather" lock (PlayerController._ruck_contest_
## locked) immediately rather than making the on-ballers wait out the rest
## of RUCK_CONTEST_WINDOW. A missed hit-out leaves the lock to self-expire.
func _on_hit_out_resolved(player: PlayerController, connected: bool) -> void:
	if not connected:
		return
	MatchState.record_player_stat(player.roster_id, player.roster_name, "hitouts")
	for contestant in _ruck_contestants:
		if is_instance_valid(contestant):
			contestant.set_ruck_contestant(false)
	_ruck_contestants.clear()


## The neutral half of holding-the-ball (RULES_REFERENCE.md §4): tackled
## before PRIOR_OPPORTUNITY_GRACE elapses is nobody's fault, so instead of
## just leaving the tackle's own spill to a free-for-all scramble (the old
## behaviour — this signal previously had no listener at all), it becomes
## a real, brief stoppage at the tackle spot, contested by the two players
## who were already right there. The free-kick half (holding_the_ball_
## called) is a separate, harder problem.
func _on_player_disposed(action: Tuning.Action, player: PlayerController) -> void:
	MatchState.record_disposal(player.team, action)
	if action == Tuning.Action.KICK or action == Tuning.Action.HANDBALL:
		MatchState.record_player_stat(player.roster_id, player.roster_name,
			"kicks" if action == Tuning.Action.KICK else "handballs")
	if action == Tuning.Action.KICK:
		_last_kicker[player.team] = player
	if action == Tuning.Action.KICK:
		_on_home_kick_disposed(player)
		_on_auto_switch_kick(player)
	if player == _goal_kick_player:
		_end_goal_kick()


## AUTO SWITCH FULL: once the human's own kick has left the boot there is nothing
## left to control at the kicker's own feet while the ball is in the air —
## move to whoever on HOME is nearest the kick's predicted landing spot
## (user report: "after I kick it, I should control the player closest to
## the ball's landing trajectory"). Same "control whoever matters" idea
## _on_ball_gathered already applies once someone actually
## gathers the ball, just applied before that gather —
## Ball.predicted_landing_position() is the same simple-projectile estimate
## LandingShadow already shows on screen, so this follows the same cue the
## player can see. Not at the boot, though: playtest 2026-10-28, "I should
## see the player kicking animation complete before it switches". It waits
## out the rest of the kick clip plus Tuning.FULL_TEAM_KICK_SWITCH_HOLD,
## then _update_kick_switch hands over.
##
## Only for the human's own kick — an AI teammate disposing of the ball
## should not drag the human's control away from whatever they're doing —
## and not for a shot at goal (playtest: "this should not happen if the ball
## is going for a score"): you stay on the kicker to watch it go through.
func _on_home_kick_disposed(kicker: PlayerController) -> void:
	if GameState.phase != GameState.Phase.PLAY:
		return
	# FULL only (2026-12-09 playtest: "if I kick the ball just keep controlling
	# the player I have unless my CPU teammate catches it"): ASSISTED stays on
	# the kicker, and the teammate's gather (_on_ball_gathered) hands over.
	if not _auto_switch_at_least(Settings.AutoSwitch.FULL):
		return
	if kicker.team != Tuning.Team.HOME \
			or ControlMode.controlled_player(Tuning.Team.HOME) != kicker:
		return
	var landing := _ball.predicted_drop()
	if _is_shot_at_goal(_ball.global_position, landing, 1):
		return
	_kick_switch_from = kicker
	_kick_switch_timer = Tuning.action_duration(Tuning.Action.KICK) \
		- Tuning.action_contact_time(Tuning.Action.KICK) + Tuning.FULL_TEAM_KICK_SWITCH_HOLD


## The hand-over _on_home_kick_disposed set up: to whoever on HOME is
## nearest where the ball will come down, or where it is if someone has it.
## Dropped if the human has already been moved (a teammate gathered it, a
## manual switch) or play stopped meanwhile.
func _update_kick_switch(delta: float) -> void:
	if _kick_switch_from == null:
		return
	if GameState.phase != GameState.Phase.PLAY or _pause_timer > 0.0:
		_kick_switch_from = null
		return
	_kick_switch_timer -= delta
	if _kick_switch_timer > 0.0:
		return
	var kicker := _kick_switch_from
	_kick_switch_from = null
	if not is_instance_valid(kicker) or ControlMode.controlled_player(Tuning.Team.HOME) != kicker:
		return
	var target := _ball.global_position if _ball.is_held \
		else _ball.predicted_drop(Tuning.AUTO_SWITCH_DROP_HEIGHT)
	_assign_human_to(ControlMode.next_in_roster(Tuning.Team.HOME, kicker, target), &"own_kick")


## Whether a flight from `from` to `landing` crosses the goal line at the
## `direction` end (+1 is HOME's attacking end) between the behind posts —
## a shot at goal, whatever comes of it. Straight-line between the two
## points, which over the length of a kick is close enough to the arc's own
## crossing for a which-side-of-the-post call.
func _is_shot_at_goal(from: Vector3, landing: Vector3, direction: int) -> bool:
	var line_x := _field.goal_line_x(direction)
	if (landing.x - line_x) * float(direction) <= 0.0 or is_equal_approx(landing.x, from.x):
		return false
	var t := clampf((line_x - from.x) / (landing.x - from.x), 0.0, 1.0)
	var cross_z := lerpf(from.z, landing.z, t)
	return absf(cross_z) <= Tuning.GOAL_POST_SEPARATION * 0.5 + Tuning.BEHIND_POST_OFFSET


func _on_player_marked(_tier: Tuning.Action, legal_mark: bool, player: PlayerController) -> void:
	MatchState.record_mark(player.team)
	if legal_mark:
		MatchState.record_player_stat(player.roster_id, player.roster_name, "marks")
	elif player.brain() is HumanBrain and player.last_play_on_reason != "" \
			and player.last_play_on_reason != Ball.REASON_NOT_A_KICK:
		# A take of a kick that isn't a mark is play on: say why, so a "caught
		# it but got tackled" reads as the rule it is (playtest 2026-11-18).
		# Not for a take that was never a kick: a handball to a teammate or a
		# ruck tap is not a mark and never was, and the banner on every one
		# of them was noise (playtest 2026-12-15).
		_scoreboard.flash("PLAY ON — %s" % player.last_play_on_reason, 1.5)
	# Playtest 2026-11-18: a teammate's intercept mark sometimes left control
	# where it was. _on_ball_gathered skips anything outside
	# Phase.PLAY, and a mark can stop play before that fires, so the marker
	# is handed control here as well (same guards, minus the phase).
	# AUTO SWITCH: OFF means the human switches only by pressing the button
	# (playtest 2026-12-07: "I have it off but it still switches").
	if player.team == Tuning.Team.HOME and _auto_switch_at_least(Settings.AutoSwitch.ASSISTED):
		_assign_human_to(player, &"mark")


## Career's per-player TACKLES: PlayerController.tackle_committed fires on
## the tackler only when an on-the-ball tackle connects and holds.
func _on_player_tackle_landed(_is_slide: bool, player: PlayerController) -> void:
	MatchState.record_player_stat(player.roster_id, player.roster_name, "tackles")


## Y (the goal_kick action) can be pressed as soon as a legal mark is taken. If the player is
## still completing their automatic walk-back, the request waits for that
## movement rather than interrupting it, then performs the short camera
## sweep into the existing LT/RT kick controls.
func _request_goal_kick() -> bool:
	if GameState.phase != GameState.Phase.PLAY or _goal_kick_player != null:
		return false
	var player := ControlMode.controlled_player(Tuning.Team.HOME)
	if not is_instance_valid(player) or not player.can_take_goal_kick(Tuning.GOAL_KICK_MAX_RANGE):
		return false
	_goal_kick_player = player
	_goal_kick_pending = true
	if Tuning.GOAL_KICK_STARTS_SET_SHOT_CLOCK:
		player.begin_set_shot_clock()   # lining up isn't cut short by the 5 s mark protection
	return true


func _update_goal_kick() -> void:
	if not is_instance_valid(_goal_kick_player):
		_end_goal_kick()
		return
	if not _goal_kick_player.can_take_goal_kick(Tuning.GOAL_KICK_MAX_RANGE):
		_end_goal_kick()
		return
	if _goal_kick_pending and not _goal_kick_player.is_retreating_from_mark():
		_goal_kick_pending = false
		_camera.begin_goal_kick()
		_goal_kick_prompt.active = true


func _end_goal_kick() -> void:
	_goal_kick_pending = false
	_goal_kick_player = null
	if is_instance_valid(_goal_kick_prompt):
		_goal_kick_prompt.active = false
	if is_instance_valid(_camera):
		_camera.end_goal_kick()


func _on_field_ball_up(tackler: PlayerController, tackled: PlayerController) -> void:
	if GameState.phase != GameState.Phase.PLAY:
		return
	if _after_siren_active():
		return   # only the kick after the siren matters now
	MatchState.record_tackle(tackler.team)
	match_event.emit(&"stoppage", {"kind": &"ball_up"})
	var spot := tackled.global_position
	MatchState.clock_running = false
	GameState.phase = GameState.Phase.STOPPAGE
	_scoreboard.flash("BALL UP", Tuning.CENTRE_BOUNCE_DELAY)
	AudioManager.play_whistle()
	# Freeze the ball at the stoppage spot immediately, same shape
	# _prepare_centre_bounce() already uses (reposition/settle before the
	# pause, not after) — otherwise the ball would keep tumbling from the
	# tackle's own spill impulse for the whole pause, and whoever it rolls
	# to would have a scramble, not a ball-up. Rests on the turf, not
	# hovering over the spot.
	_rest_ball_at(spot)
	# Each team's ruckman contests it, not the tackler and tackled (see
	# _begin_ruck_contest). The human is handed HOME's ruckman there, once he is
	# on the spot, not at the whistle (Tuning.RUCK_HANDOVER_DELAY).
	if Tuning.RUCK_HANDOVER_DELAY < 0.0:
		_hand_human_the_ruck()
	_start_pause(Tuning.CENTRE_BOUNCE_DELAY,
		_begin_ruck_contest.bind(spot, _home_players[0], _away_players[0]))


## The free-kick half of holding-the-ball (RULES_REFERENCE.md §4, design
## brief priority 8). The *ruling* already fires correctly
## (PlayerController._get_tackled) — nothing consumed it before this pass.
## Deliberately minimal, reusing exactly what the protected kick-in already
## reuses (give_possession/grant_protection): no separate set-shot
## apparatus (aiming for goal on a shot clock, opponents actually retreating
## a real distance) exists in this project, so this stops at "the tackler
## gets the ball back where the infringement happened, protected long
## enough to dispose of it" — the same primitive an earlier pass on this
## project explicitly flagged as the natural next step here.
func _on_holding_the_ball(tackler: PlayerController) -> void:
	if GameState.phase != GameState.Phase.PLAY:
		return
	if _after_siren_active():
		return   # only the kick after the siren matters now
	MatchState.record_tackle(tackler.team)
	var spot := tackler.global_position
	MatchState.clock_running = false
	GameState.phase = GameState.Phase.STOPPAGE
	_scoreboard.flash("HOLDING THE BALL — FREE KICK", Tuning.CENTRE_BOUNCE_DELAY)
	AudioManager.play_whistle()
	_dead_ball_at(spot)
	_start_pause(Tuning.CENTRE_BOUNCE_DELAY, _award_free_kick.bind(spot, tackler), tackler, spot)


## The whistle's gone, so nobody may play the ball until the free kick is
## taken: dropped and locked resting where the kick will be taken, the
## same dead ball _on_infringed already had. Holding-the-ball and
## running-too-far used to leave it live for the whole pause — the tackle's
## spill rolled free, players gathered it and tackled each other, and those
## tackles' own rulings were thrown away (the phase was already STOPPAGE),
## so the ball just spilled again with nothing called. A 60 s headless
## match had 4 such tackles in 15.
func _dead_ball_at(spot: Vector3) -> void:
	_drop_all_balls()
	_rest_ball_at(spot)


func _award_free_kick(spot: Vector3, tackler: PlayerController) -> void:
	_award_possession_at(spot, tackler)


## The 15 m run rule (RULES_REFERENCE.md §1: "Bounce every 15m while
## running" — BOUNCE_INTERVAL, a real Aussie Rules law, not a P1 feel number).
## PlayerController tracks the carry distance and fires run_too_far_called
## the instant it passes 15 m with no bounce. Same handling as
## _on_holding_the_ball: whistle, brief stoppage, free kick to the nearest
## opponent at the spot, reusing _award_possession_at's shared possession +
## protection tail. AIBrain bounces well before 15 m
## (Tuning.AI_BOUNCE_AT_FRACTION), so in practice this only catches a human
## who didn't bounce.
func _on_run_too_far(carrier: PlayerController) -> void:
	if GameState.phase != GameState.Phase.PLAY:
		return
	if _after_siren_active():
		return   # only the kick after the siren matters now
	var opponents := _away_players if carrier.team == Tuning.Team.HOME else _home_players
	var receiver := _nearest_player(opponents, carrier.global_position)
	if receiver == null:
		return
	var spot := carrier.global_position
	MatchState.clock_running = false
	GameState.phase = GameState.Phase.STOPPAGE
	_scoreboard.flash("RUNNING TOO FAR — FREE KICK", Tuning.CENTRE_BOUNCE_DELAY)
	AudioManager.play_whistle()
	_dead_ball_at(spot)
	_start_pause(Tuning.CENTRE_BOUNCE_DELAY, _award_possession_at.bind(spot, receiver),
		receiver, spot)


## A tackle or bump that wasn't allowed (PlayerController.infringed):
## `fouled` gets a free kick where they stand — or, for a hit on a player
## holding the ball under protection, a 50 m penalty: the mark moves 50 m
## toward the goal `fouled`'s team attacks, stopping just short of the goal
## line (_fifty_metre_spot). Same stoppage shape as holding the ball.
func _on_infringed(fouled: PlayerController, fifty: bool, offender: PlayerController) -> void:
	if GameState.phase != GameState.Phase.PLAY:
		return
	if _after_siren_active():
		return   # only the kick after the siren matters now
	var spot := fouled.global_position
	if fifty:
		spot = _fifty_metre_spot(spot, fouled.team)
	MatchState.clock_running = false
	GameState.phase = GameState.Phase.STOPPAGE
	_scoreboard.flash("50 METRE PENALTY" if fifty else "FREE KICK — OFF THE BALL",
		Tuning.INFRINGEMENT_PAUSE_DURATION)
	AudioManager.play_whistle()
	# Dead ball for the pause, resting where the kick will be taken, while
	# the hit itself plays out (the fouled player may be ragdolling).
	_dead_ball_at(spot)
	_start_pause(Tuning.INFRINGEMENT_PAUSE_DURATION, _award_infringement.bind(spot, fouled),
		fouled, spot)


func _award_infringement(spot: Vector3, fouled: PlayerController) -> void:
	fouled.global_position = Vector3(spot.x, fouled.global_position.y, spot.z)
	_award_possession_at(spot, fouled)


## `from` moved Tuning.FIFTY_METRE_PENALTY toward the goal `team` attacks
## (HOME +X, AWAY -X), no closer than FIFTY_METRE_GOAL_LINE_SETBACK to the
## goal line, and pulled back inside the boundary if the move took it out
## (a mark near the wing moved toward a goal at the narrow end).
func _fifty_metre_spot(from: Vector3, team: Tuning.Team) -> Vector3:
	var direction := 1 if team == Tuning.Team.HOME else -1
	var limit := _field.goal_line_x(direction) - float(direction) * Tuning.FIFTY_METRE_GOAL_LINE_SETBACK
	var x := from.x + float(direction) * Tuning.FIFTY_METRE_PENALTY
	if (x - limit) * float(direction) > 0.0:
		x = limit
	var spot := Vector3(x, 0.0, from.z)
	if not _field.is_inside_oval(spot, 2.0):
		spot = _throw_in_point(spot)
		spot.y = 0.0
	return spot


## Shared tail of every "possession + immunity at a spot" restart (free
## kick, protected kick-in, out on the full).
## This exact give_possession()/grant_protection() triad is the one
## established pattern, instead of a parallel state machine per restart type.
## MARK_HOLD_DURATION is reused rather than a new invented threshold: the
## same duration a legal mark protects its taker for is "safe to take your
## time with the footy in hand" everywhere in this project, not just marks.
## `retreat` walks the receiver back off the spot exactly as a legal mark
## does (_finish_mark_catch chains the same call) — a free kick reads like
## a mark and should back away for its run-up the same way. The goal-square
## kick-in is the one caller that passes false: it's already on the line.
func _award_possession_at(spot: Vector3, receiver: PlayerController, retreat := true,
		source: StringName = &"free_kick") -> void:
	_drop_all_balls()
	_ball.reset_at(spot + Vector3.UP * 0.3)
	if retreat:
		# 6AG-c (playtest: the man on the mark "lands a little off the
		# point"): the kick is taken FROM the spot, so the taker starts on
		# it. Holding the ball named the tackler where he stood at the
		# whistle, and the tackle carried on through the pause; running too
		# far names whoever was nearest, often metres away. Either way he
		# took the ball wherever he'd ended up and walked back from there,
		# while the man on the mark went to the real spot, so the two were
		# off the same line. _award_infringement and out on the full
		# already placed theirs; this covers every free kick in one place.
		receiver.global_position = Vector3(spot.x, receiver.global_position.y, spot.z)
	match_event.emit(&"restart", {"source": source})
	receiver.give_possession(_ball)
	receiver.grant_protection(Tuning.MARK_HOLD_DURATION)
	receiver.release_stand_the_mark()   # the walk onto the spot is over
	if retreat:
		# 6X: a man on the mark for a free kick too, on its exact spot and
		# facing the kicker. Not for the goal-square kick-in (retreat false):
		# the kicker never walks off the line, so nobody could get onto it.
		receiver.apply_stand_the_mark(spot)
		receiver.begin_mark_retreat()
	GameState.phase = GameState.Phase.PLAY
	MatchState.clock_running = true


## Every stoppage (bounce/ball-up/free-kick/out-of-bounds/reset) clears
## whoever's currently holding the ball first — was the same five-line loop
## copy-pasted at each call site.
func _drop_all_balls() -> void:
	for player in _home_players + _away_players:
		player.drop_ball()


func _nearest_player(players: Array[PlayerController], spot: Vector3) -> PlayerController:
	var best: PlayerController = null
	var best_dist := INF
	for player in players:
		var dist := player.global_position.distance_to(spot)
		if dist < best_dist:
			best_dist = dist
			best = player
	return best


func _on_scored(team: Tuning.Team, is_goal: bool) -> void:
	if GameState.phase == GameState.Phase.SCORE:
		return   # the ball can clip the trigger again while it settles
	MatchState.clock_running = false
	MatchState.score(team, is_goal)
	match_event.emit(&"score", {"team": team, "goal": is_goal})
	# Goals and behinds go to the scoring team's last kicker. Field's
	# `scored` doesn't say who touched it last, so a rushed behind is
	# credited to that kicker too — an AFL box score credits it to nobody.
	var kicker: PlayerController = _last_kicker.get(team)
	if is_instance_valid(kicker):
		MatchState.record_player_stat(kicker.roster_id, kicker.roster_name,
			"goals" if is_goal else "behinds")
	GameState.phase = GameState.Phase.SCORE
	# Dead from the moment it's a score — nobody may gather it during the
	# celebration — but NOT frozen where it is: a hard lock_at() here
	# snapped the ball to a dead stop on the goal line mid-flight. set_
	# unplayable() keeps is_held true (no gather/mark, and _check_out_of_
	# bounds ignores it) while letting it fly on through the posts under
	# its own physics, the way a real one does. The restart repositions it
	# (a centre bounce's _rest_ball_at, a kick-in's reset_at), both of
	# which clear the flag.
	_ball.set_unplayable(true)
	var label := "GOAL" if is_goal else "BEHIND"
	_scoreboard.flash("%s! %s" % [label, _team_name(team)], Tuning.SCORE_PAUSE_DURATION)
	_camera.punch(Tuning.CAM_PUNCH_KICK)
	# A kick after the siren: the score counts, then the quarter is over —
	# no restart.
	if _after_siren_active():
		_after_siren_kicker = null
		_start_pause(Tuning.SCORE_PAUSE_DURATION, _end_quarter)
		return
	# Aussie Rules restarts a GOAL with a centre bounce; a BEHIND restarts with a
	# protected kick-in by the team that conceded it (design brief
	# priority 5) — not another centre bounce, which is what every score
	# used to get here regardless of which it was.
	if is_goal:
		_start_pause(Tuning.SCORE_PAUSE_DURATION,
			_prepare_centre_bounce.bind(Tuning.GOAL_RESTART_BOUNCE_DELAY))
	else:
		_start_pause(Tuning.SCORE_PAUSE_DURATION, _prepare_kick_in.bind(team))


## Protected kick-in (design brief priority 5): the team that just conceded
## the behind gets the ball back from inside their own goal square, immune
## to being tackled until they play on — reuses PlayerController's existing
## _protected_timer/is_protected() and give_possession() directly rather
## than a parallel state machine. `scoring_team` is who was credited with
## the behind; the kick-in goes to the other side, from the goal square at
## the same end (the one they were just defending).
func _prepare_kick_in(scoring_team: Tuning.Team) -> void:
	GameState.phase = GameState.Phase.STOPPAGE
	var defending_team := Tuning.Team.AWAY if scoring_team == Tuning.Team.HOME else Tuning.Team.HOME
	var direction := 1 if scoring_team == Tuning.Team.HOME else -1
	var defenders := _home_players if defending_team == Tuning.Team.HOME else _away_players
	var square_centre := Vector3(
		_field.goal_line_x(direction) - float(direction) * Tuning.GOAL_SQUARE_DEPTH * 0.5,
		0.0, 0.0)

	var kicker := _nearest_player(defenders, square_centre)
	kicker.global_position = square_centre
	# No walk-back: a kick-in is already on the goal line.
	_award_possession_at(square_centre, kicker, false, &"kick_in")


func _end_quarter() -> void:
	MatchState.clock_running = false
	match_event.emit(&"quarter_end", {"quarter": MatchState.quarter,
		"final": MatchState.quarter >= Tuning.QUARTERS_PER_MATCH})
	if MatchState.quarter >= Tuning.QUARTERS_PER_MATCH:
		_finish_match()
		return
	GameState.phase = GameState.Phase.STOPPAGE
	_scoreboard.flash("END OF QUARTER %d" % MatchState.quarter, Tuning.QUARTER_BREAK_DURATION)
	AudioManager.play_whistle()
	_start_pause(Tuning.QUARTER_BREAK_DURATION, _next_quarter)


func _next_quarter() -> void:
	MatchState.start_quarter(MatchState.quarter + 1)
	for p: PlayerController in _home_players + _away_players:
		p.rest_at_break()
	_prepare_centre_bounce()


## Used to flash "FULL TIME" forever with no way onward — MatchEndScreen
## already existed fully built and simply wasn't wired to anything. Holds the scoreboard flash for a beat so the
## result actually registers, then hands off to the real screen, which
## reads the same MatchState.scoreline() fresh in its own _ready() — untouched
## by anything in between, since nothing resets MatchState until a new match
## starts.
func _finish_match() -> void:
	GameState.phase = GameState.Phase.FINISHED
	match_event.emit(&"full_time", {})
	_scoreboard.flash("FULL TIME   %s - %s" % [
		MatchState.scoreline(Tuning.Team.HOME), MatchState.scoreline(Tuning.Team.AWAY)],
		Tuning.MATCH_END_FLASH_DURATION)
	AudioManager.play_full_time()
	_start_pause(Tuning.MATCH_END_FLASH_DURATION, _show_match_end_screen)


## Career's own full-time screen reads MatchState fresh, same as
## MatchEndScreen does — the only thing done here is advancing the season
## (CareerProfile.record_result()) before handing off, so the Dashboard
## afterward already sees the incremented games_played. GameState.
## career_active itself is left set until career_match_end_screen.gd's
## RETURN TO MENU clears it — see that file and GameState.gd's own header
## note on why the clear lives there, not here.
func _show_match_end_screen() -> void:
	if not _coach_match.is_empty() and CoachSeason.current != null:
		CoachSeason.current.record_played({
			"home_score": MatchState.scoreline(Tuning.Team.HOME),
			"away_score": MatchState.scoreline(Tuning.Team.AWAY),
			"home_points": MatchState.points(Tuning.Team.HOME),
			"away_points": MatchState.points(Tuning.Team.AWAY),
		})
		CoachSeason.played_match = {"home_name": _coach_match.home_name,
			"away_name": _coach_match.away_name}
		SceneWipe.change_scene(MATCH_END_SCREEN_PATH)
		return
	if GameState.career_active:
		# Snapshot the result into the save before advancing the fixture, so
		# the full-time screen and the Dashboard's VIEW STATS read the same
		# persisted copy (current_fixture() still names this opponent here).
		CareerProfile.record_result({
			"opponent": CareerProfile.current_fixture(),
			"home_score": MatchState.scoreline(Tuning.Team.HOME),
			"away_score": MatchState.scoreline(Tuning.Team.AWAY),
			"home_points": MatchState.points(Tuning.Team.HOME),
			"away_points": MatchState.points(Tuning.Team.AWAY),
			"goals": MatchState.top_goalkickers(CareerMatchEndScreen.LEADERBOARD_SIZE),
			"disposals": MatchState.top_disposals(CareerMatchEndScreen.LEADERBOARD_SIZE),
			"player_stats": _home_player_stats(),
			"opponent_stats": _away_player_stats(),
			"body_load": _body_load.to_dict() if _body_load != null else {},
		})
		SceneWipe.change_scene("res://scenes/ui/career_match_end_screen.tscn")
		return
	SceneWipe.change_scene(MATCH_END_SCREEN_PATH)


## Every HOME player's box score for the season stats, keyed by Career
## roster id — all 18, zeros included, since everyone who played gets the
## game (there's no interchange bench to sit on yet).
func _home_player_stats() -> Dictionary:
	var stats := {}
	for i in mini(_home_players.size(), CareerProfile.roster.size()):
		var player := _home_players[i]
		var row := {}
		for stat: String in MatchState.PLAYER_STATS:
			row[stat] = MatchState.player_stat(player.roster_id, stat)
		stats[int(CareerProfile.roster[i].get("id", i))] = row
	return stats


## The opposition's box score for the league stats, keyed by their roster slot
## (their ids are "A<slot>", see _spawn_team): what they really did, so the
## league's stats for your opponent that round aren't made up.
func _away_player_stats() -> Dictionary:
	var stats := {}
	for i in _away_players.size():
		var row := {}
		for stat: String in MatchState.PLAYER_STATS:
			row[stat] = MatchState.player_stat(_away_players[i].roster_id, stat)
		stats[i] = row
	return stats


func _team_name(team: Tuning.Team) -> String:
	if not _coach_match.is_empty():
		return String(_coach_match.home_name if team == Tuning.Team.HOME
			else _coach_match.away_name).to_upper()
	if not GameState.career_active:
		# Quick play's sides (6AC). Career keeps HOME / AWAY here as before.
		var club := Settings.quick_home_name() if team == Tuning.Team.HOME \
			else Settings.quick_away_name()
		return club.to_upper()
	return "HOME" if team == Tuning.Team.HOME else "AWAY"


func _start_pause(duration: float, on_complete: Callable, taker: PlayerController = null,
		spot := Vector3.ZERO) -> void:
	_pause_timer = duration
	_pause_callback = on_complete
	_pause_taker = taker
	_pause_spot = spot
	_pause_wait = Tuning.RESTART_WAIT_MAX if taker != null else 0.0


## The free kick's taker gets up and walks to the spot during the stoppage
## (playtest 2027-01-02: "get up then walk over") instead of being placed on it
## when it is awarded. The stoppage waits for them, RESTART_WAIT_MAX past its
## usual length at most. A spot further than RESTART_WALK_MAX (a 50 m penalty)
## is not walked to: the award places them there, once they are up.
func _step_restart_walk(delta: float) -> void:
	if not is_instance_valid(_pause_taker):
		return
	var to_spot := _pause_spot - _pause_taker.global_position
	to_spot.y = 0.0
	var gap := to_spot.length()
	var up := _pause_taker.is_on_own_feet()
	var walking := gap <= Tuning.RESTART_WALK_MAX and gap > Tuning.MARK_STAND_ARRIVE_RADIUS
	if up and walking:
		_pause_taker.stand_the_mark(0.2, _pause_spot)
	if (walking or not up) and _pause_wait > 0.0 and _pause_timer <= delta:
		_pause_wait -= delta
		_pause_timer = delta * 2.0


# ── Ball out of bounds ───────────────────────────────────────────────
# A real (if simplified) boundary throw-in: no separate umpire/possession
# model (design doc scope for this milestone, see RULES_REFERENCE.md —
# there is no "deliberate out of bounds" free kick either, since that
# needs the same adjudication apparatus holding-the-ball's ruling is
# already waiting on, per an earlier session's note), but the moment now
# actually stops play rather than the ball just quietly sliding back in
# under everyone's feet mid-contest with zero signal that anything
# happened — same STOPPAGE phase / pause-and-callback shape every other
# dead-ball moment in this file already uses (goals, quarter breaks),
# not a bespoke third mechanism.

func _check_out_of_bounds() -> void:
	# Mid-pause (this stoppage, a goal, a quarter break) the ball is either
	# already being handled or about to be reset elsewhere — re-entering
	# here would re-trigger on the same still-out-of-bounds position every
	# remaining frame of the pause.
	if _pause_timer > 0.0 or _ball.is_held:
		_prev_ball_pos_valid = false
		return
	var pos := _ball.global_position

	# Catches a ball that has fallen through geometry or been knocked clean
	# off the ground slab's finite extent. Checked first and unconditionally
	# — a ball in freefall past the edge of the world is technically also
	# "out of bounds", but there is no sane crossing point to throw it in
	# from, so it wants the full reset rather than the boundary handling
	# below.
	if pos.y < Tuning.BALL_LOST_BELOW \
			or absf(pos.x) > Tuning.FIELD_HALF_LENGTH + Field.SURROUND_MARGIN \
			or absf(pos.z) > Tuning.FIELD_HALF_WIDTH + Field.SURROUND_MARGIN:
		_reset_ball()
		_prev_ball_pos_valid = false
		return

	# Rulebook §7's decision tree, in the order it's written: the ball
	# leaving play is one call, made the instant it happens; *then* the
	# reason it left decides which restart follows. This used to be two
	# unrelated tests — an every-frame airborne watch for out on the full,
	# and a rolled-out case gated on _ball.is_settled(), i.e. one that only
	# fired once the ball had come to a complete stop somewhere past the
	# line. That's why it worked on obvious kicks and missed a ball rolling
	# or bouncing out in general play: play carried on, sometimes for
	# several seconds, while the ball was already out.
	if not _prev_ball_pos_valid:
		_prev_ball_pos = pos
		_prev_ball_pos_valid = true
		return
	if _is_in_play(pos):
		_prev_ball_pos = pos
		return

	# Out. Bisect the segment between last frame's (in-play) and this
	# frame's (out) position rather than just taking whichever frame
	# happened to land outside — at up to ~24 m/s plus carried momentum a
	# single frame's overshoot is small but not free, and this only ever
	# runs on the one frame a crossing is detected.
	var crossing := pos
	if _is_in_play(_prev_ball_pos):
		crossing = _bisect_boundary_crossing(_prev_ball_pos, pos)
	elif not _ball.is_settled():
		# Already out with no crossing ever observed — the ball was placed
		# or knocked out across a frame this check was skipped. Fall back
		# to waiting for it to stop and using where it came to rest, which
		# is what every rolled-out ball used to get, so it can't sit out of
		# bounds indefinitely with play carrying on around it.
		return
	_prev_ball_pos_valid = false
	# "Is it out on the full?" — only a live, untouched KICK still in the
	# air qualifies (Ball.is_kick_flight() is cleared on landing and on
	# knock()). A handball/bounce/hit-out/spoiled deflection that sails out
	# isn't out on the full under the real rule; it's a throw-in like any
	# other ball out of bounds.
	if _ball.is_airborne() and _ball.is_kick_flight():
		_trigger_out_on_the_full(crossing, _ball.kick_team())
	else:
		_trigger_out_of_bounds(crossing)


## Rulebook §7's "fully rolled over the boundary line" — the ball is out
## when no part of it is still over the line, not when its centre crosses.
## The oval test is expanded by the ball's own longest radius (treating it
## as a sphere of BALL_SEMI_MAJOR, which is the conservative read: it keeps
## a ball that's still fractionally touching the line in play). One
## definition, shared by the crossing test and the bisection that follows
## it, so the two can't disagree about where the line is.
func _is_in_play(pos: Vector3) -> bool:
	return _field.is_inside_oval(pos, -Tuning.BALL_SEMI_MAJOR)


func _bisect_boundary_crossing(inside_pos: Vector3, outside_pos: Vector3) -> Vector3:
	var a := inside_pos
	var b := outside_pos
	for i in 8:
		var mid := (a + b) * 0.5
		if _is_in_play(mid):
			a = mid
		else:
			b = mid
	return (a + b) * 0.5


## Free kick to `receiving_team` from the crossing point — reuses exactly
## the same give_possession()/grant_protection() triad the protected kick-in
## and the holding-the-ball free kick already reuse from each other, per
## this project's own established pattern for "possession + immunity at a
## spot". `kicking_team` is read from Ball.kick_team()
## at the instant of crossing, since the ball's own _carrier reference has
## long since been cleared by RELEASE_GRACE for anything but a very short kick.
func _trigger_out_on_the_full(pos: Vector3, kicking_team: Tuning.Team) -> void:
	if _after_siren_active():
		_finish_after_siren()   # out after the siren: nothing to restart
		return
	if kicking_team == Tuning.Team.NONE:
		# Shouldn't happen — _check_out_of_bounds only calls this while
		# Ball.is_kick_flight() is true, which always sets a real team.
		# Falling back to the neutral stoppage rather than awarding a free
		# kick to nobody in particular if it ever does.
		_trigger_out_of_bounds(pos)
		return
	var receiving_team := Tuning.Team.AWAY if kicking_team == Tuning.Team.HOME else Tuning.Team.HOME
	var defenders := _home_players if receiving_team == Tuning.Team.HOME else _away_players
	var spot := _throw_in_point(pos)

	match_event.emit(&"stoppage", {"kind": &"out_of_bounds"})
	MatchState.clock_running = false
	GameState.phase = GameState.Phase.STOPPAGE
	_scoreboard.flash("OUT ON THE FULL", Tuning.OUT_OF_BOUNDS_PAUSE_DURATION)
	AudioManager.play_whistle()
	# Dead from the crossing, but (Tuning.OUT_OF_BOUNDS_BALL_COASTS) let it finish
	# its flight: playtest 2026-12-23, "the ball still won't roll out of bounds, it
	# just freezes". Unplayable keeps it ungatherable and out of the boundary
	# watch, as after a goal; the restart repositions it (_award_out_on_the_full).
	if Tuning.OUT_OF_BOUNDS_BALL_COASTS:
		_ball.set_unplayable(true)
	else:
		_ball.lock_at(spot + Vector3.UP * 0.5)
	var taker := _nearest_player(defenders, spot)
	_start_pause(Tuning.OUT_OF_BOUNDS_PAUSE_DURATION,
		_award_out_on_the_full.bind(spot, taker), taker, spot)


func _award_out_on_the_full(spot: Vector3, kicker: PlayerController) -> void:
	_award_possession_at(spot, kicker)


## Pulls a boundary-ish point back to just inside the boundary line, along
## the same radial the old silent version used. Shared by two callers now:
## the settled-out-of-bounds case below (a ball that rolled well past the
## line) and _trigger_out_on_the_full's bisected crossing point (already
## almost exactly on the line) — the same radial normalise-and-rescale
## works regardless of how far out the input point actually is.
func _throw_in_point(pos: Vector3) -> Vector3:
	var radial := sqrt(pow(pos.x / Tuning.FIELD_HALF_LENGTH, 2.0)
		+ pow(pos.z / Tuning.FIELD_HALF_WIDTH, 2.0))
	var scale := 0.97 / maxf(radial, 0.001)
	return Vector3(pos.x * scale, 0.3, pos.z * scale)


func _trigger_out_of_bounds(pos: Vector3) -> void:
	if _after_siren_active():
		_finish_after_siren()
		return
	var throw_in_point := _throw_in_point(pos)
	# Brought back to the line and held there for the pause, the same
	# "settle before the pause, not after" shape out on the full uses —
	# it stops the ball rolling on into the fence, and stops anyone
	# collecting it out of bounds while play is dead. Rests on the turf
	# rather than hovering just inside the line.
	if Tuning.OUT_OF_BOUNDS_BALL_COASTS:
		# Keeps rolling under its own physics for the pause (ungatherable);
		# the throw-in's ruck contest puts it back at the line.
		_ball.set_unplayable(true)
	else:
		_rest_ball_at(throw_in_point)
	match_event.emit(&"stoppage", {"kind": &"out_of_bounds"})
	MatchState.clock_running = false
	GameState.phase = GameState.Phase.STOPPAGE
	_scoreboard.flash("OUT OF BOUNDS", Tuning.OUT_OF_BOUNDS_PAUSE_DURATION)
	AudioManager.play_whistle()
	if Tuning.RUCK_HANDOVER_DELAY < 0.0:
		_hand_human_the_ruck()   # else _begin_ruck_contest, once the ruckmen are on the spot
	_start_pause(Tuning.OUT_OF_BOUNDS_PAUSE_DURATION,
		_resume_after_out_of_bounds.bind(throw_in_point))


## Boundary throw-in, through the same shared contest as the centre bounce
## and a field ball-up (design brief priority 4/6) — "nearest player per
## side" for who contests it, per Prototype 1's own throw-in/ball-up model
## (see this project's memory of P1's contest_minigame.py approach).
func _resume_after_out_of_bounds(throw_in_point: Vector3) -> void:
	match_event.emit(&"stoppage", {"kind": &"throw_in"})
	_drop_all_balls()
	_begin_ruck_contest(throw_in_point, _home_players[0], _away_players[0])


## Manual safety net (bound to "debug_reset", same key as the milestone-1
## sandbox's R) — brings the ball back to the centre if it ever ends up
## somewhere _check_out_of_bounds can't reason about.
func _reset_ball() -> void:
	_drop_all_balls()
	_ball.reset_at(_field.centre())


# ── Human control ────────────────────────────────────────────────────

## SINGLE_PLAYER's own hand-off (design brief's "must stay solid"): brain
## construction stays here (only this mode script knows AI config), but
## who's now focused is reported to ControlMode, which is what fans out to
## camera/HUD/crosshair/mark-prompt via _on_focus_changed() — see that
## function for the camera pan-vs-snap decision.
##
## In TEAM_COMMAND this key instead cycles which teammate is selected
## (directly human-driven) — same physical button, same "move on to the
## next body" meaning, just within the other scheme's own bookkeeping.
##
## Only reached at all in Settings.PlayerControlMode.FULL_TEAM (see
## _unhandled_input) — Settings.PlayerControlMode.SINGLE_PLAYER leaves the
## human on whichever body _spawn_teams() started them on for the whole
## match and gets _call_for_ball() instead.
##
## FULL_TEAM: the switch goes straight to the HOME player nearest the ball
## (ControlMode.next_in_roster with a reference point) rather than spawn-
## array order. It no longer suppresses auto-carrier control afterwards —
## a switch is now itself just "get me to the ball", the same intent
## _on_ball_gathered serves, so there is nothing to protect from
## it.
##
## Cycling (pre-Day-5 W3): a press within Tuning.SWITCH_CYCLE_WINDOW of the
## last one walks on down the HOME list sorted by distance to the ball (the
## order frozen at the run's first press, so players moving meanwhile can't
## bounce you back and forth). One press still never drags you off the ball:
## if you're already the nearest it does nothing, and the second press is
## what takes you to the second nearest. Not while you carry the ball (that
## would hand it to the AI), and never mid-action or mid-ragdoll
## (_can_switch_now).
func _switch_human_player(reason: StringName = &"button") -> void:
	if ControlMode.scheme_for(Tuning.Team.HOME) == ControlMode.Scheme.TEAM_COMMAND:
		_cycle_team_command_selection()
		return

	var previous := ControlMode.controlled_player(Tuning.Team.HOME)
	if not _can_switch_now(previous) or (is_instance_valid(previous) and previous.is_carrying()):
		return
	var next: PlayerController = null
	if _switch_cycle_timer > 0.0 and _switch_cycle_order.size() > 1:
		_switch_cycle_index = (_switch_cycle_index + 1) % _switch_cycle_order.size()
		next = _switch_cycle_order[_switch_cycle_index]
	else:
		_switch_cycle_order = _home_by_distance(_ball.global_position)
		_switch_cycle_index = 0
		# Already the nearest (the man on the mark at the opposition's free
		# kick, say): the first press goes to the next nearest instead of
		# doing nothing (playtest 2026-11-18).
		if _switch_cycle_order.size() > 1 and _switch_cycle_order[0] == previous:
			_switch_cycle_index = 1
		next = _switch_cycle_order[_switch_cycle_index] if not _switch_cycle_order.is_empty() else previous
	_switch_cycle_timer = Tuning.SWITCH_CYCLE_WINDOW
	if next == previous or not _can_take_control(next):
		return
	_manual_switch_age = 0.0
	_assign_human_to(next, reason)


## HOME, nearest `point` first, on the ground plane.
func _home_by_distance(point: Vector3) -> Array[PlayerController]:
	var order: Array[PlayerController] = []
	for player in _home_players:
		if is_instance_valid(player):
			order.append(player)
	var flat := Vector3(point.x, 0.0, point.z)
	order.sort_custom(func(a: PlayerController, b: PlayerController) -> bool:
		return Vector3(a.global_position.x, 0.0, a.global_position.z).distance_squared_to(flat) \
			< Vector3(b.global_position.x, 0.0, b.global_position.z).distance_squared_to(flat))
	return order


## Whether control may leave `player` now (plan W3: "never switch mid-action
## or mid-ragdoll"). A mark attempt, tackle, kick or any other action clip,
## a held A, a kick stance, a ruck contest or a ragdoll all keep you where
## you are: handing that body an AIBrain mid-way would cut the action off
## (the AI never ragdolls, see PlayerRagdoll).
func _can_switch_now(player: PlayerController) -> bool:
	if not is_instance_valid(player):
		return true
	# Stoppages (a free kick, a set shot) don't block a switch: playtest
	# 2026-11-18, "when the opposition has a free kick I can't swap".
	return not player.is_ragdolled() \
		and player.current_action() == Tuning.Action.NONE \
		and not player.is_kick_aiming() \
		and not player.is_mark_readying() \
		and player.committed_mark_tier() == Tuning.Action.NONE \
		and not player.is_ruck_contestant()


## Whether `player` can be handed the HumanBrain: not down on the turf.
func _can_take_control(player: PlayerController) -> bool:
	return is_instance_valid(player) and not player.is_ragdolled()


## The switch button (Tab / D-pad left). Acts on the release: a tap is the
## nearest / cycle switch above; held, a right-stick flick (an arrow key)
## switches to the teammate that way instead and the release then does
## nothing (_update_switch_input). Acting on the release costs a tap's
## length of latency (~0.1 s) and is what lets the one button carry both.
func _on_switch_button(pressed: bool) -> void:
	if pressed:
		_switch_button_down = true
		_switch_button_flicked = false
		_set_camera_look_hold(true)
		return
	if not _switch_button_down:
		return
	_switch_button_down = false
	_set_camera_look_hold(false)
	if not _switch_button_flicked:
		_switch_human_player()


## While the switch button is held the right stick is the switch's, not the
## camera's (CHASE orbits on it). FULL_SIDE doesn't read the stick anyway.
func _set_camera_look_hold(on: bool) -> void:
	if is_instance_valid(_camera):
		_camera.hold_look = on


## Right-stick flick switching, each physics tick (InputManager updates
## flick_vector() on its own physics tick, before this node's).
##
## How it shares the right stick (plan W3): in CHASE the stick orbits the
## camera, so a bare flick is a camera move and only a flick while the
## switch button is held switches (the camera holds still meanwhile). Since
## 2026-12-09 that is true in FULL_SIDE as well (playtest: the stick moved
## control in both cameras); Tuning.SWITCH_BARE_FLICK restores the bare flick
## in FULL_SIDE. The stick keeps its other jobs first: kick aim (in stance),
## the ruck tap's aim, and LB + flick (bump), none of which can switch here.
## On a keyboard the arrow keys are the stick and a tap is a flick
## (InputManager.flick_vector), so Tab + arrow.
func _update_switch_input(delta: float) -> void:
	_switch_cycle_timer = maxf(0.0, _switch_cycle_timer - delta)
	_manual_switch_age += delta
	# A release this node never saw (the pause menu took it) mustn't leave
	# the camera holding its look. A few ticks' grace: the polled state can
	# run a tick ahead of the release event reaching _unhandled_input.
	if _switch_button_down and not Input.is_action_pressed(&"switch_player"):
		_switch_button_lost += 1
		if _switch_button_lost > 3:
			_switch_button_down = false
			_set_camera_look_hold(false)
	else:
		_switch_button_lost = 0
	_update_switch_marker()
	if not _full_team_control() \
			or ControlMode.scheme_for(Tuning.Team.HOME) != ControlMode.Scheme.SINGLE_PLAYER:
		return
	var flick := InputManager.flick_vector()
	if flick == Vector2.ZERO:
		return
	if _defence_switch_down or Input.is_action_pressed(&"bump_stance"):
		return   # LB + flick is a bump
	# The stick switches only while the SWITCH PLAYER button is held (a
	# directional switch). A bare flick used to switch in FULL_SIDE with AUTO
	# SWITCH on; playtest 2026-12-08 and 2026-12-09: any stick movement moved
	# control, in both cameras. Tuning.SWITCH_BARE_FLICK brings it back.
	var bare := Tuning.SWITCH_BARE_FLICK and _camera.mode == BroadcastCamera.Mode.FULL_SIDE \
		and Settings.auto_switch != Settings.AutoSwitch.OFF
	var on_defence := Tuning.SWITCH_DEFENCE_FLICK and _camera.mode == BroadcastCamera.Mode.FULL_SIDE \
		and MatchState.possession == Tuning.Team.AWAY
	if not (_switch_button_down or bare or on_defence):
		return
	var current := ControlMode.controlled_player(Tuning.Team.HOME)
	if not is_instance_valid(current) or current.is_carrying() or not _can_switch_now(current):
		return
	if _switch_button_down:
		_switch_button_flicked = true
	var next := _teammate_toward(current, _flick_world_direction(flick))
	if next != null:
		_manual_switch_age = 0.0
		_assign_human_to(next, &"flick")
		_switch_cycle_timer = 0.0


## The stick's (x, y) as a direction on the field, relative to the camera,
## the way PlayerController._flick_world_direction reads a bump's flick.
func _flick_world_direction(flick: Vector2) -> Vector3:
	var forward := Vector3.FORWARD
	var cam := _camera.camera()
	if is_instance_valid(cam):
		var flat := -cam.global_transform.basis.z
		flat.y = 0.0
		if flat.length_squared() > 0.000001:
			forward = flat.normalized()
	var right := Vector3(-forward.z, 0.0, forward.x)
	var dir := right * flick.x + forward * flick.y
	return dir.normalized() if dir.length_squared() > 0.0001 else forward


## The HOME teammate most nearly along `direction` from `from`: inside
## Tuning.SWITCH_FLICK_CONE_DEG and SWITCH_FLICK_MAX_RANGE, lowest
## distance x (1 + SWITCH_FLICK_ANGLE_WEIGHT x radians off the line). Null
## if nobody is that way.
func _teammate_toward(from: PlayerController, direction: Vector3) -> PlayerController:
	var best: PlayerController = null
	var best_cost := INF
	var cone := deg_to_rad(Tuning.SWITCH_FLICK_CONE_DEG)
	for player in _home_players:
		if player == from or not _can_take_control(player):
			continue
		var offset := player.global_position - from.global_position
		offset.y = 0.0
		var dist := offset.length()
		if dist < 0.5 or dist > Tuning.SWITCH_FLICK_MAX_RANGE:
			continue
		var angle := direction.angle_to(offset / dist)
		if angle > cone:
			continue
		var cost := dist * (1.0 + Tuning.SWITCH_FLICK_ANGLE_WEIGHT * angle)
		if cost < best_cost:
			best_cost = cost
			best = player
	return best


## Who a press of the switch button would go to now, for the marker: the
## next in a running cycle, else the nearest to the ball, else (you are the
## nearest) the second nearest, which a double press reaches. Null when a
## press would do nothing at all (you carry it, you're mid-action).
func _switch_preview() -> PlayerController:
	if not _full_team_control() or GameState.phase != GameState.Phase.PLAY \
			or ControlMode.scheme_for(Tuning.Team.HOME) != ControlMode.Scheme.SINGLE_PLAYER:
		return null
	var current := ControlMode.controlled_player(Tuning.Team.HOME)
	if not is_instance_valid(current) or current.is_carrying() or not _can_switch_now(current):
		return null
	if _switch_cycle_timer > 0.0 and _switch_cycle_order.size() > 1:
		return _switch_cycle_order[(_switch_cycle_index + 1) % _switch_cycle_order.size()]
	var order := _home_by_distance(_ball.global_position)
	if order.is_empty():
		return null
	if order[0] != current:
		return order[0]
	return order[1] if order.size() > 1 else null


func _update_switch_marker() -> void:
	if is_instance_valid(_switch_marker):
		_switch_marker.player = _switch_preview()


# ── Auto-switch on a kick the human didn't take ───────────────────────

## Starts the countdown to an auto-switch for a kick by `kicker` (anyone but
## the human: their own kick has _on_home_kick_disposed). FULL only, for the
## opposition's kicks and an AI teammate's alike. The human isn't the carrier
## by construction (someone else just kicked it).
func _on_auto_switch_kick(kicker: PlayerController) -> void:
	_auto_switch_timer = -1.0
	if GameState.phase != GameState.Phase.PLAY:
		return
	var human := ControlMode.controlled_player(Tuning.Team.HOME)
	if kicker == human:
		return
	# FULL only: ASSISTED follows our ball carrier and nothing else.
	if not _auto_switch_at_least(Settings.AutoSwitch.FULL):
		return
	_auto_switch_reason = &"teammate_kick" if kicker.team == Tuning.Team.HOME else &"opposition_kick"
	_auto_switch_timer = Tuning.AUTO_SWITCH_DELAY_FULL


## Counts the pending auto-switch down, then hands control to the HOME player
## nearest Ball.predicted_landing_position() (the drop LandingShadow draws),
## unless the human is already contesting it: within
## AUTO_SWITCH_CONTEST_RADIUS of the drop, or no more than
## AUTO_SWITCH_KEEP_MARGIN further than that player. Dropped when the kick
## stops being one (gathered, marked, spoiled, landed) or play stops. Waits,
## rather than drops, while the human is mid-action or ragdolled.
func _update_auto_switch(delta: float) -> void:
	if _auto_switch_timer < 0.0:
		return
	if GameState.phase != GameState.Phase.PLAY or _pause_timer > 0.0 \
			or _ball.is_held or not _ball.is_kick_flight():
		_auto_switch_timer = -1.0
		return
	_auto_switch_timer -= delta
	if _auto_switch_timer > 0.0:
		return
	var human := ControlMode.controlled_player(Tuning.Team.HOME)
	if not _can_switch_now(human):
		_auto_switch_timer = 0.0   # try again next tick
		return
	_auto_switch_timer = -1.0
	# Never undo a pick the player just made by hand.
	if _manual_switch_age < Tuning.AUTO_SWITCH_MANUAL_GRACE:
		return
	var target := auto_switch_target(human, _ball.predicted_drop(Tuning.AUTO_SWITCH_DROP_HEIGHT))
	if target != null and target != human:
		_assign_human_to(target, _auto_switch_reason)


## Who the auto-switch would hand to for a drop at `landing`, or `human` to
## stay. Public so a scratch check can read the pick without a kick.
##
## 2026-11-26 playtest: "I'm controlling the player closest to the marking
## contest, then it switches back to the player near the opponent that
## kicked it". The drop it used ignored drag (Ball.predicted_drop now, the
## shadow's estimate, at hand height), and nothing protected a player the
## human was already steering at the ball. Now the human also stays when
## they are running for it (stick held, moving within
## AUTO_SWITCH_RUN_CONE_DEG of the drop) and no more than
## AUTO_SWITCH_RUNNING_MARGIN further than the best.
func auto_switch_target(human: PlayerController, landing: Vector3) -> PlayerController:
	var flat := Vector3(landing.x, 0.0, landing.z)
	var best: PlayerController = null
	var best_d := INF
	for player in _home_players:
		if not _can_take_control(player):
			continue
		var d := Vector3(player.global_position.x, 0.0, player.global_position.z).distance_to(flat)
		if d < best_d:
			best_d = d
			best = player
	if best == null or not is_instance_valid(human):
		return best
	var human_d := Vector3(human.global_position.x, 0.0, human.global_position.z).distance_to(flat)
	if human_d <= Tuning.AUTO_SWITCH_CONTEST_RADIUS \
			or human_d <= best_d + Tuning.AUTO_SWITCH_KEEP_MARGIN:
		return human
	var run := Vector3(human.velocity.x, 0.0, human.velocity.z)
	var to_drop := flat - Vector3(human.global_position.x, 0.0, human.global_position.z)
	if human.brain() is HumanBrain and InputManager.get_move_vector().length() > 0.3 \
			and run.length() > 2.0 and run.angle_to(to_drop) < deg_to_rad(Tuning.AUTO_SWITCH_RUN_CONE_DEG) \
			and human_d <= best_d + Tuning.AUTO_SWITCH_RUNNING_MARGIN:
		return human
	return best


## The SWITCH ON DEFENCE action (6AB; bound to LB until 2026-12-09, now
## unbound by default: playtest, "I bound SWITCH PLAYER to L3 and LB still
## changes player"; bind it on the CONTROLLER remap tab to get it back). Not an
## `is_action_pressed` switch like switch_player, because LB was also bump
## stance (hold + flick): it fires on release, only for a short tap with no
## flick, and only while HOME isn't carrying (a loose ball counts as defence:
## you want the nearest player to it). FULL_TEAM only, same as switch_player.
func _on_defence_switch_event(pressed: bool) -> void:
	if pressed:
		_defence_switch_down = true
		_defence_switch_held = 0.0
		_defence_switch_flicked = false
		return
	if not _defence_switch_down:
		return
	_defence_switch_down = false
	if _defence_switch_flicked or _defence_switch_held > Tuning.DEFENCE_SWITCH_TAP_MAX:
		return
	if not _full_team_control():
		return
	var carrier := _ball.holder() as PlayerController
	if carrier != null and carrier.team == Tuning.Team.HOME:
		return
	_switch_human_player(&"defence_tap")


## Move the one HumanBrain onto `next`, hand the old body a fresh AI brain,
## and tell ControlMode. Shared by _switch_human_player (manual) and
## _on_ball_gathered (auto-carrier) so the two can't drift on how
## a hand-off is actually done.
func _assign_human_to(next: PlayerController, reason: StringName = &"unspecified") -> void:
	var previous := ControlMode.controlled_player(Tuning.Team.HOME)
	if next == previous or not is_instance_valid(next):
		return
	if is_instance_valid(previous):
		previous.set_brain(_configure_ai_brain(
			AIBrain.new(), Tuning.Team.HOME, 1.0, previous.global_position))
	next.set_brain(HumanBrain.new())
	ControlMode.set_controlled_player(Tuning.Team.HOME, next)
	human_switched.emit(reason, previous, next)
	# CharacterProfile stats are NOT moved here — _apply_character_profile
	# bound them to the pregame start slot (or all of HOME) at spawn, and
	# that binding is deliberately fixed regardless of who you're driving.


## Every gather and mark (ball_gathered covers both: _finish_mark_catch
## routes through _complete_gather), by anyone, in open play. HOME gathers it
## (ASSISTED and FULL): the human is put straight onto the carrier, so you
## control whoever has the ball without hunting for the switch button, with no
## post-switch suppression window (a manual switch is itself just "get me to
## the ball"). The opposition gathers it (FULL only): to our nearest player to
## them. Only in the SINGLE_PLAYER scheme: TEAM_COMMAND has its own selection
## model.
func _on_ball_gathered(_ball_ref: Ball, carrier: PlayerController) -> void:
	if GameState.phase != GameState.Phase.PLAY:
		return
	if carrier.team == Tuning.Team.HOME:
		# Offence, ASSISTED and FULL: control is always on our ball carrier.
		if _auto_switch_at_least(Settings.AutoSwitch.ASSISTED):
			_assign_human_to(carrier, &"carrier")
	elif _auto_switch_at_least(Settings.AutoSwitch.FULL):
		# Defence, FULL: the opposition has it, so to whoever is nearest them.
		_switch_to_nearest_defender(carrier.global_position)


## What AUTO SWITCH allows (Settings.AutoSwitch's own comment is the
## definition): true when automatic switching is on at `mode` or above, in a
## match where it applies at all: FULL TEAM control on the one-player scheme.
## OFF is 0, so every automatic hand-over starts with this and none of them
## can run under OFF. Pressing the switch button (or a bound SWITCH ON DEFENCE)
## is not automatic and never asks.
func _auto_switch_at_least(mode: Settings.AutoSwitch) -> bool:
	return _full_team_control() 		and ControlMode.scheme_for(Tuning.Team.HOME) == ControlMode.Scheme.SINGLE_PLAYER 		and Settings.auto_switch >= mode


## FULL on defence: the HOME player nearest `point` (the opposition's carrier,
## or the loose ball), or the human's own player if nobody is more than
## Tuning.AUTO_SWITCH_DEFENCE_MARGIN closer than them. Null if there is no one.
func _defender_for(point: Vector3, human: PlayerController) -> PlayerController:
	var flat := Vector3(point.x, 0.0, point.z)
	var best: PlayerController = null
	var best_d := INF
	for player in _home_players:
		if not _can_take_control(player):
			continue
		var d := Vector3(player.global_position.x, 0.0, player.global_position.z).distance_to(flat)
		if d < best_d:
			best_d = d
			best = player
	if best == null or not is_instance_valid(human) or not _can_take_control(human):
		return best
	var human_d := Vector3(human.global_position.x, 0.0, human.global_position.z).distance_to(flat)
	return human if human_d <= best_d + Tuning.AUTO_SWITCH_DEFENCE_MARGIN else best


## Moves the human onto `_defender_for(point)` if it isn't them, when they are
## free to leave: not carrying, not mid-action (_can_switch_now), and not just
## after a hand-picked switch (AUTO_SWITCH_MANUAL_GRACE).
func _switch_to_nearest_defender(point: Vector3) -> void:
	var human := ControlMode.controlled_player(Tuning.Team.HOME)
	if is_instance_valid(human) and (human.is_carrying() or not _can_switch_now(human)):
		return
	if _manual_switch_age < Tuning.AUTO_SWITCH_MANUAL_GRACE:
		return
	var target := _defender_for(point, human)
	if target != null and target != human:
		_assign_human_to(target, &"defence")


## FULL on defence, between gathers: every AUTO_SWITCH_DEFENCE_INTERVAL, while
## the opposition holds the ball or it is loose in play, keep the human on
## the nearest player to it (_switch_to_nearest_defender's margin stops it
## trading between two defenders at about the same distance). A ball in the
## air is the kick-follow's (_update_auto_switch), and our own carrier is the
## gather's.
func _update_defence_follow(delta: float) -> void:
	if not _auto_switch_at_least(Settings.AutoSwitch.FULL):
		return
	_defence_follow_timer -= delta
	if _defence_follow_timer > 0.0:
		return
	_defence_follow_timer = Tuning.AUTO_SWITCH_DEFENCE_INTERVAL
	if GameState.phase != GameState.Phase.PLAY or _pause_timer > 0.0 or _ball.is_kick_flight():
		return
	var carrier := _ball.holder() as PlayerController
	if carrier != null and carrier.team == Tuning.Team.HOME:
		return
	_switch_to_nearest_defender(carrier.global_position if carrier != null else _ball.global_position)


# ── Call for the ball (SINGLE_PLAYER player-control mode) ────────────
# Settings.PlayerControlMode.SINGLE_PLAYER locks the human to one body for
# the whole match, which takes switch_player's escape hatch away: when a
# teammate has the footy there is otherwise nothing at all the human can do
# to influence what happens to it. This is that mode's replacement — lead
# into space, shout for it, and the carrier may or may not give it to you.
# Not an Aussie Rules rule (see Tuning's CALL_FOR_BALL_* block), and deliberately a
# request rather than a command: a guaranteed handball would make the AI a
# ball-delivery service and every contest optional.

## No-ops (silently, no cooldown burned) whenever there's nothing to ask
## for: ball loose, AWAY has it, or the human is already the carrier. That
## last case is not a special case worth feedback — the answer to "give me
## the ball" when you're holding it is nothing. Deliberately no toast/
## prompt/SFX on any of these: this project has no general-purpose player-
## feedback channel to reuse (AudioManager's only public cues are the
## umpire's whistle and full time, both of which would read as an actual
## umpiring decision here), and inventing one is UI scope this pass doesn't
## own.
func _call_for_ball() -> void:
	if GameState.phase != GameState.Phase.PLAY or _call_for_ball_cooldown > 0.0:
		return
	var caller := ControlMode.controlled_player(Tuning.Team.HOME)
	if not is_instance_valid(caller) or caller.is_carrying():
		return
	var carrier := _ball.holder() as PlayerController
	if carrier == null or carrier == caller or carrier.team != Tuning.Team.HOME:
		return
	# The carrier is a real HOME teammate, so the shout happens and costs its
	# cooldown from here on, whether or not it works — including the
	# out-of-range case below, which is a call that simply couldn't be heard
	# rather than one that was never made.
	_call_for_ball_cooldown = Tuning.CALL_FOR_BALL_COOLDOWN
	# Placeholder visible feedback for the call itself (user report: "A to
	# call for ball... should be more visibly working" — a real animation
	# can replace this flash later, see ControlledPlayerRing.flash()'s own
	# comment). Fires whether or not the carrier actually gives it up,
	# same as the cooldown above: the shout happened either way.
	if is_instance_valid(_controlled_ring):
		_controlled_ring.flash()
	if is_instance_valid(_call_cue):
		_call_cue.show_for(caller)

	if caller.global_position.distance_to(carrier.global_position) > Tuning.CALL_FOR_BALL_RANGE:
		return
	# Only an AI-run teammate can be asked. A human-driven carrier can't be
	# (there's only one human body in this mode, and it's the caller), but
	# the cast keeps this correct rather than crashing the day local
	# multiplayer puts a second HumanBrain on the field.
	var carrier_ai := carrier.brain() as AIBrain
	if carrier_ai == null:
		return
	if randf() >= _call_for_ball_success_chance(carrier, caller):
		return   # refused — the carrier just plays on under its own judgement
	carrier_ai.request_handball_to(caller)


## 0..1 chance that `carrier` actually gives it up when `caller` shouts.
## Three factors, all measured off geometry that already exists in this
## match rather than off any invented per-player rating — there is no
## per-teammate stat data in this project to weigh (CharacterProfile is a
## single global profile describing the human's own body, and every AI
## PlayerController is spawned from one identical scene with identical
## Tuning-driven physics), so a "teammate rating" term would be fabricated.
##
## 1. PRESSURE on the carrier — nearest AWAY player's distance to them,
##    against Tuning.AI_PRESSURE_RADIUS. Pressure RAISES the chance, and
##    that direction is chosen to agree with the AI this mechanic is asking
##    a favour of: AIBrain._think_carrying already treats an opponent inside
##    AI_PRESSURE_RADIUS as the trigger to offload immediately (it handballs
##    on its own at that point). A carrier who is already looking to get rid
##    of it takes the option being offered; one running free would rather
##    back itself and shoot, so the call has to be more persuasive. The
##    opposite reading ("too rattled to risk it") would have the mechanic
##    fight the existing state machine instead of reinforcing it, and would
##    make the call useless in exactly the situation a teammate leading into
##    space is most valuable.
## 2. OPENNESS of the caller — nearest AWAY player's distance to THEM.
##    Rewards actually leading into space; a caller with a defender draped
##    on them is a bad option and the carrier treats it as one. Fully open
##    at twice AI_PRESSURE_RADIUS (i.e. at double the range at which the AI
##    itself considers a player pressured), covered at zero.
## 3. RANGE — caller-to-carrier distance against Tuning.CALL_FOR_BALL_RANGE,
##    a mild tax across the band rather than a second cliff; the hard cliff
##    is _call_for_ball()'s own range refusal above.
func _call_for_ball_success_chance(carrier: PlayerController, caller: PlayerController) -> float:
	var pressure := 1.0 - clampf(
		_nearest_opponent_distance(_away_players, carrier.global_position)
		/ Tuning.AI_PRESSURE_RADIUS, 0.0, 1.0)
	var openness := clampf(
		_nearest_opponent_distance(_away_players, caller.global_position)
		/ (Tuning.AI_PRESSURE_RADIUS * 2.0), 0.0, 1.0)
	var reach := clampf(
		carrier.global_position.distance_to(caller.global_position)
		/ Tuning.CALL_FOR_BALL_RANGE, 0.0, 1.0)

	return clampf(
		Tuning.CALL_FOR_BALL_BASE_CHANCE
		+ Tuning.CALL_FOR_BALL_PRESSURE_BONUS * pressure
		+ Tuning.CALL_FOR_BALL_OPENNESS_BONUS * openness
		- Tuning.CALL_FOR_BALL_RANGE_PENALTY * reach,
		Tuning.CALL_FOR_BALL_MIN_CHANCE, Tuning.CALL_FOR_BALL_MAX_CHANCE)


## INF when `players` is empty, so an absent opponent reads as "no pressure
## at all" through the clamps above rather than as zero distance (maximum
## pressure), which is what a plain 0.0 fallback would have meant.
func _nearest_opponent_distance(players: Array[PlayerController], spot: Vector3) -> float:
	var nearest := _nearest_player(players, spot)
	return INF if nearest == null else nearest.global_position.distance_to(spot)


## Debug/prototyping entry point for ControlMode.Scheme.TEAM_COMMAND —
## proves the routing works, per TASK's scope (full command UI/UX is
## explicitly not this pass's job). Swaps HOME between the two schemes,
## keeping whichever player is currently focused as the new scheme's
## starting selection/controlled player so the swap itself never leaves
## anyone mid-air: the same player who had the human's input a moment ago
## still does, just under the other scheme's bookkeeping.
func _toggle_control_scheme() -> void:
	var current_focus := ControlMode.focus_player(Tuning.Team.HOME)
	var next_scheme := ControlMode.Scheme.TEAM_COMMAND \
		if ControlMode.scheme_for(Tuning.Team.HOME) == ControlMode.Scheme.SINGLE_PLAYER \
		else ControlMode.Scheme.SINGLE_PLAYER

	# Give every other HOME player a fresh, mode-appropriate AI brain before
	# switching — TEAM_COMMAND's teammates need CommandBrain (to be able to
	# receive an order), SINGLE_PLAYER's need plain AIBrain, and the brain
	# a player was holding under the *other* scheme is the wrong type
	# either way (a CommandBrain sitting around during SINGLE_PLAYER would
	# just behave like AIBrain since nothing ever issues it a command, but
	# leaving it in place is misleading state to debug later).
	for player in _home_players:
		if player == current_focus:
			continue
		var brain: AIBrain = CommandBrain.new() if next_scheme == ControlMode.Scheme.TEAM_COMMAND \
			else AIBrain.new()
		_configure_ai_brain(brain, Tuning.Team.HOME, 1.0, player.global_position)
		player.set_brain(brain)

	ControlMode.set_scheme(Tuning.Team.HOME, next_scheme)
	current_focus.set_brain(HumanBrain.new())
	if next_scheme == ControlMode.Scheme.TEAM_COMMAND:
		ControlMode.set_selected_player(Tuning.Team.HOME, current_focus)
	else:
		ControlMode.set_controlled_player(Tuning.Team.HOME, current_focus)


func _cycle_team_command_selection() -> void:
	var previous := ControlMode.selected_player(Tuning.Team.HOME)
	var next := ControlMode.next_in_roster(Tuning.Team.HOME, previous)
	if next == previous:
		return

	# The player losing the human's direct input becomes commandable again
	# rather than plain AI — that's the whole point of TEAM_COMMAND over
	# SINGLE_PLAYER, and it must happen on every hand-off, not just the
	# first one, or a few switches in most of the team quietly reverts to
	# uncommandable AIBrain.
	var cmd := CommandBrain.new()
	_configure_ai_brain(cmd, Tuning.Team.HOME, 1.0, previous.global_position)
	previous.set_brain(cmd)

	next.set_brain(HumanBrain.new())
	ControlMode.set_selected_player(Tuning.Team.HOME, next)


## TEAM_COMMAND's minimal "move here/lead here" order (design brief:
## "likely via a selected-player + issued-command model"). No reticle/UI
## exists yet (out of scope — Agent 1's territory), so the target point is
## derived from the selected player's own facing rather than anything
## aimed: a fixed lead distance straight ahead of them. Good enough to
## prove CommandBrain actually picks up and clears an external order; a
## real aimable target is follow-up work once there's a UI pass to carry it.
func _issue_team_command() -> void:
	if ControlMode.scheme_for(Tuning.Team.HOME) != ControlMode.Scheme.TEAM_COMMAND:
		return
	var selected := ControlMode.selected_player(Tuning.Team.HOME)
	if not is_instance_valid(selected):
		return
	var receiver := _nearest_commandable_teammate(selected)
	if receiver == null:
		return

	var forward := -selected.global_transform.basis.z
	var lead_point := selected.global_position + forward * Tuning.COMMAND_LEAD_DISTANCE
	(receiver.brain() as CommandBrain).issue_command(lead_point)


func _nearest_commandable_teammate(from: PlayerController) -> PlayerController:
	var best: PlayerController = null
	var best_dist := INF
	for player in _home_players:
		if player == from or not (player.brain() is CommandBrain):
			continue
		var dist := from.global_position.distance_to(player.global_position)
		if dist < best_dist:
			best_dist = dist
			best = player
	return best

