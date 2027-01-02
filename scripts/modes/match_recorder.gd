class_name MatchRecorder
extends Node

## Records a Full Game match for the AR Analytics dashboard and exports it as
## one JSON file (format "ar-afl-match", version 1).
##
## Strictly an observer, like HighlightRecorder: it connects to signals the
## match already emits, reads positions, and writes nothing back. The only
## additions elsewhere are small `match_event` emissions in full_game.gd at
## the points where FullGame has already decided what happened (a score, a
## stoppage, a restart, the end of a quarter). Everything else comes from
## PlayerController's own signals.
##
## What is recorded
##  * Frames at 10 Hz of *play time*: seconds accumulated from physics deltas,
##    so a paused game (the pause menu stops physics) adds nothing, and the
##    scoreboard clock, which stops at every whistle, is not used. t starts at
##    0 every quarter. One flat row per frame: [t, ball_x, ball_y, ball_z,
##    then x, y for every body], bodies in the order of `players` (HOME, AWAY,
##    umpires). A body that has left the tree is NaN here and `null` in the file.
##  * Events with the same clock: possession, disposal, tackle, score,
##    stoppage (see _on_* below for exactly where each comes from).
##
## Coordinates (metres, origin at the centre of the ground): world X is x (goal
## to goal), world Z is y (wing to wing), world Y is the ball's height above
## the ground. Viewed from the +Z wing, +x is to the right and +y is towards
## you. Never flipped: HOME attacks +X all match in this game (home_attacks is
## read from the AI brains each quarter anyway, so it stays true if that
## changes).
##
## Saving: samples stay in memory while play runs. At the end of every quarter
## (and at full time) a copy of the closed quarters is handed to a worker
## thread, which builds the JSON and writes it to a temporary file that then
## replaces the real one, so a half-written file never replaces a good one and
## nothing is built on the main thread. Only one write runs at a time; a
## snapshot that arrives meanwhile waits and the newest wins.
##
## Not recorded in the headless dev checks that instantiate full_game.tscn
## (they would write a file each) unless `allow_headless` is set.
##
## Watching a match: write_watch_page puts the file inside a copy of the user's
## dashboard (dashboard/ar-afl-dashboard.html, which can be replaced by a newer
## one at any time) and watch_last opens it in the browser.

const FORMAT := "ar-afl-match"
const VERSION := 1
const GAME := "aussie-rules2"
## The AR Analytics dashboard, the user's own page, kept as they made it. Its
## folder is .gdignore'd, so an exported build would need it added by hand.
const DASHBOARD := "res://dashboard/ar-afl-dashboard.html"
const SAMPLE_INTERVAL := 0.1
## A ruck tap is the source of the next possession for this long, s.
const RUCK_WINDOW := 6.0
## "Contested" when the game has no contest result of its own: an opponent this close, m.
const CONTEST_RADIUS := 2.0

## Where files go. The sim and self-test point it at a plain folder: when Godot
## is launched from the Claude desktop app, a directory created through the
## user:// junction is refused (error 32), while the same folder by its real path works.
static var export_dir := "user://match_exports"
## Set by the headless sim and the self-test: record even with no display.
static var allow_headless := false
## The finished match: set at full time, read by the full-time screens.
static var last_data: Dictionary = {}
## user:// path of the last file written (or being written), "" before any.
static var last_path := ""
static var last_error: int = OK
## True once the full-time screen's Export button has been pressed for this match.
static var user_exported := false

static var _active: ExportJob = null
static var _queued: Dictionary = {}

var _game: Node
var _field: Field
var _ball: Ball
var _bodies: Array[Node3D] = []        ## players then umpires, the order of `players`
var _home: Array[PlayerController] = []
var _away: Array[PlayerController] = []
var _ids := {}                         ## PlayerController -> "home_14"
var _meta := {}
var _path := ""
var _stride := 4

var _quarters: Array[Dictionary] = []
var _recording := false
var _finished := false                 ## full time has been exported
var _quarter_number := 0
var _qt := 0.0
var _acc := 0.0
var _first_sample := false
var _frames := PackedFloat64Array()
var _events: Array[Dictionary] = []

## Possession bookkeeping (see _on_gathered).
var _restart_source := ""
var _ruck_at := -99.0
var _last_disposal := {}               ## {kind, player} of the last kick/handball/bounce
var _flight_kicker: PlayerController = null
var _last_touch: PlayerController = null
var _last_possession := {}             ## {event, player}: lets a mark upgrade its possession


## Creates the recorder as a child of `game` (the Full Game root) once its
## players exist. Returns null when recording is off for this run.
static func attach(game: Node, field: Field, ball: Ball, home: Array[PlayerController],
		away: Array[PlayerController]) -> MatchRecorder:
	if DisplayServer.get_name() == "headless" and not allow_headless:
		return null
	last_data = {}
	last_path = ""
	last_error = OK
	user_exported = false
	var recorder := MatchRecorder.new()
	recorder.name = "MatchRecorder"
	game.add_child(recorder)
	recorder._setup(game, field, ball, home, away)
	return recorder


func _setup(game: Node, field: Field, ball: Ball, home: Array[PlayerController],
		away: Array[PlayerController]) -> void:
	_game = game
	_field = field
	_ball = ball
	_home = home
	_away = away
	_build_meta()
	_stride = 4 + 2 * _bodies.size()
	var stamp := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	_path = "%s/match_%s.json" % [export_dir, stamp]
	MatchState.quarter_changed.connect(_open_quarter)
	game.connect(&"match_event", _on_match_event)
	for player in _home + _away:
		player.ball_gathered.connect(_on_gathered.bind(player))
		player.ball_disposed.connect(_on_disposed.bind(player))
		player.mark_caught.connect(_on_marked.bind(player))
		player.holding_the_ball_called.connect(_on_holding_the_ball.bind(player))
		player.field_ball_up_called.connect(_on_field_ball_up)
		player.hit_out_resolved.connect(_on_hit_out)


# ── Who is in the file ───────────────────────────────────────────────

func _build_meta() -> void:
	var home_name := Settings.quick_home_name()
	var away_name := Settings.quick_away_name()
	if GameState.career_active:
		home_name = CareerProfile.team_name
		away_name = CareerProfile.current_fixture()
	var coach: Variant = _game.get("_coach_match")
	if coach is Dictionary and not (coach as Dictionary).is_empty():
		home_name = coach["home_name"]
		away_name = coach["away_name"]
	var home_code := _code_of(home_name, 3)
	var away_code := _code_of(away_name, 3)
	if away_code == home_code:
		away_code = _code_of(away_name, 2) + _code_of(away_name.get_slice(" ", away_name.get_slice_count(" ") - 1), 1)
	var players: Array[Dictionary] = []
	for side: Array in [["home", _home], ["away", _away]]:
		var prefix: String = side[0]
		for player: PlayerController in side[1]:
			var rig := player.get_node_or_null(^"Rig") as HumanoidRig
			var number := rig.guernsey_number if rig != null and rig.guernsey_number > 0 \
				else player.formation_index + 1
			var id := "%s_%d" % [prefix, number]
			var suffix := 2
			while _ids.has(id) or _id_taken(players, id):
				id = "%s_%d_%d" % [prefix, number, suffix]
				suffix += 1
			_ids[player] = id
			_bodies.append(player)
			players.append({
				"id": id, "number": number,
				"name": player.roster_name if player.roster_name != "" else "Player %d" % number,
				"team": prefix, "role": _role_name(player.formation_index),
			})
	var officials := _field.get_node_or_null(^"Umpires") if _field != null else null
	if officials != null:
		var n := 0
		for child in officials.get_children():
			if child is Umpire:
				n += 1
				_bodies.append(child as Node3D)
				players.append({"id": "ump_%d" % n, "number": 0, "name": "Umpire",
					"team": "umpire", "role": ""})
	_meta = {
		"field": {"length": snappedf(2.0 * absf(_field.goal_line_x(1)), 0.1), "width": Tuning.FIELD_WIDTH},
		"teams": {"home": {"code": home_code, "name": home_name, "tactics": _tactics(0)},
			"away": {"code": away_code, "name": away_name, "tactics": _tactics(1)}},
		"quarter_seconds": MatchState.quarter_length,
		"players": players,
	}


## What a side was told to do: its style and the sliders that differ from the
## standard game. Empty for a side with no plan.
func _tactics(team: int) -> Dictionary:
	var plans: Array = _game.get("team_plans")
	var plan: CoachGamePlan = plans[team]
	if plan == null:
		return {}
	var moved := {}
	for param in plan.changed_params():
		moved[param] = snappedf(plan.effective_slider(param), 0.001)
	return {"style": plan.id, "sliders": moved}


static func _id_taken(players: Array[Dictionary], id: String) -> bool:
	for p in players:
		if p.id == id:
			return true
	return false


## First `count` letters of the club's first word, upper case ("Brookfield Hawks" -> "BRO").
static func _code_of(club: String, count: int) -> String:
	var letters := ""
	for ch in club.to_upper():
		if ch >= "A" and ch <= "Z":
			letters += ch
	if letters == "":
		return "TEAM".substr(0, count)
	return letters.substr(0, count)


## The four position groups the dashboard knows, from the formation slot.
static func _role_name(formation_index: int) -> String:
	if formation_index < 0:
		return "Player"
	var slot := TeamFormation.roster_slot(formation_index)
	if int(slot["role"]) == TeamFormation.Role.RUCK:
		return "Ruck"
	match int(slot["line"]):
		TeamFormation.Line.BACK, TeamFormation.Line.HALF_BACK:
			return "Defender"
		TeamFormation.Line.HALF_FORWARD, TeamFormation.Line.FORWARD:
			return "Forward"
	return "Midfielder"


# ── Quarters and samples ─────────────────────────────────────────────

func _open_quarter(number: int) -> void:
	if _recording:
		_close_quarter()
	_quarter_number = number
	_qt = 0.0
	_acc = 0.0
	_first_sample = true
	_frames = PackedFloat64Array()
	_events = []
	_restart_source = ""
	_ruck_at = -99.0
	_last_disposal = {}
	_flight_kicker = null
	_last_possession = {}
	_recording = true


func _close_quarter() -> void:
	_recording = false
	_quarters.append({
		"number": _quarter_number, "home_attacks": _home_attack_direction(),
		"frames": _frames, "events": _events,
	})
	_frames = PackedFloat64Array()
	_events = []


## Which way HOME kicks this quarter: the AI brains know (a human's brain
## doesn't), so ask the first one that does.
func _home_attack_direction() -> int:
	for player in _home:
		var brain := player.brain() as AIBrain
		if brain != null:
			return 1 if brain.attack_direction >= 0.0 else -1
	return 1


func _physics_process(delta: float) -> void:
	if not _recording:
		return
	# The first sample waits for the first physics tick after the quarter opens,
	# so the reset FullGame does for a centre bounce is already in it.
	if _first_sample:
		_first_sample = false
		_qt = 0.0
		_acc = 0.0
		_sample()
		return
	_qt += delta
	_acc += delta
	if _acc >= SAMPLE_INTERVAL - 0.0001:
		_acc -= SAMPLE_INTERVAL
		_sample()


func _sample() -> void:
	var row := PackedFloat64Array()
	row.resize(_stride)
	row[0] = _qt
	var ball := _ball.global_position
	row[1] = ball.x
	row[2] = ball.z
	row[3] = maxf(ball.y - Tuning.BALL_SEMI_MINOR, 0.0)
	for i in _bodies.size():
		var body := _bodies[i]
		var k := 4 + 2 * i
		if is_instance_valid(body) and body.is_inside_tree():
			var p := body.global_position
			row[k] = p.x
			row[k + 1] = p.z
		else:
			row[k] = NAN
			row[k + 1] = NAN
	_frames.append_array(row)


func _event(type: String, fields: Dictionary) -> Dictionary:
	var e := {"t": _qt, "type": type}
	e.merge(fields)
	_events.append(e)
	return e


func _id_of(player: PlayerController) -> Variant:
	return _ids.get(player) if is_instance_valid(player) and _ids.has(player) else null


func _team_key(team: Tuning.Team) -> String:
	return "home" if team == Tuning.Team.HOME else "away"


# ── Events from FullGame ─────────────────────────────────────────────

## FullGame.match_event(kind, info): the decisions only FullGame makes.
func _on_match_event(kind: StringName, info: Dictionary) -> void:
	match kind:
		&"quarter_end":
			if not _recording:
				return
			_close_quarter()
			# The last quarter is saved by full_time right behind it.
			if not bool(info.get("final", false)):
				request_export(_snapshot(), _path)
		&"full_time":
			if _recording:
				_close_quarter()
			_finished = true
			last_data = _snapshot()
			last_path = _path
			request_export(last_data, _path)
		&"stoppage":
			if not _recording:
				return
			_event("stoppage", {"kind": String(info.kind)})
			_clear_play_state()
		&"restart":
			_restart_source = String(info.source)
		&"score":
			if _recording:
				_on_scored(info.team, bool(info.goal))
			elif not _quarters.is_empty():
				_late_score(info.team, bool(info.goal))


## A stoppage ends whatever the last disposal, tap or restart was leading to.
func _clear_play_state() -> void:
	_restart_source = ""
	_ruck_at = -99.0
	_last_disposal = {}
	_flight_kicker = null
	_last_possession = {}


## A goal goes to the scoring team's kicker of the ball that went through (the
## last kick nobody has gathered since), a behind likewise. A behind with no
## such kick, or one the other side kicked through, is a rushed behind: no
## player, the point to the team that got it. A goal nobody kicked (carried
## through) is put down to the scoring team's last player to touch it.
func _on_scored(team: Tuning.Team, is_goal: bool) -> void:
	var scorer: PlayerController = null
	if is_instance_valid(_flight_kicker) and _flight_kicker.team == team:
		scorer = _flight_kicker
	elif is_goal and is_instance_valid(_last_touch) and _last_touch.team == team:
		scorer = _last_touch
	_event("score", {"team": _team_key(team), "kind": "goal" if is_goal else "behind",
		"player": _id_of(scorer)})
	_clear_play_state()


## A ball already in the air at the siren can still go through during the break
## (FullGame counts it: the phase is STOPPAGE, not SCORE). It belongs to the
## quarter that just ended, so it goes on the end of that one and the file is
## written again, rather than the match score and the file disagreeing.
func _late_score(team: Tuning.Team, is_goal: bool) -> void:
	var last: Dictionary = _quarters[-1]
	var scorer: PlayerController = null
	if is_instance_valid(_flight_kicker) and _flight_kicker.team == team:
		scorer = _flight_kicker
	var frames: PackedFloat64Array = last.frames
	var t: float = frames[frames.size() - _stride] if frames.size() >= _stride else 0.0
	for e: Dictionary in last.events:
		t = maxf(t, float(e.t))
	last.events.append({"t": maxf(t, _qt), "type": "score", "team": _team_key(team),
		"kind": "goal" if is_goal else "behind", "player": _id_of(scorer)})
	if _finished:
		last_data = _snapshot()
		request_export(last_data, _path)
	else:
		request_export(_snapshot(), _path)


# ── Events from the players ──────────────────────────────────────────

## The ball comes to a player: a mark, a pickup, a handball taken, a ruck tap
## taken, a free kick or a kick-in. A mark is the same call followed by
## mark_caught (PlayerController._finish_mark_catch), which _on_marked then
## folds in as this event's source, so it is one event, not two.
func _on_gathered(_ball_ref: Ball, player: PlayerController) -> void:
	if not _recording:
		return
	# Taking your own bounce back is the same possession, not a new one.
	if _last_disposal.get("kind") == "bounce" and _last_disposal.get("player") == player:
		_last_disposal = {}
		return
	var source := "ground"
	var contested := _opponent_near(player)
	if _restart_source != "":
		source = _restart_source
		contested = false
	elif _qt - _ruck_at <= RUCK_WINDOW:
		source = "ruck"
	elif _last_disposal.get("kind") == "handball" \
			and (_last_disposal.get("player") as PlayerController).team == player.team:
		source = "handball"
	_restart_source = ""
	_ruck_at = -99.0
	_last_disposal = {}
	_flight_kicker = null
	_last_touch = player
	var e := _event("possession", {"player": _id_of(player), "source": source, "contested": contested})
	_last_possession = {"event": e, "player": player}


func _on_marked(_tier: Tuning.Action, legal_mark: bool, player: PlayerController) -> void:
	if not _recording or not legal_mark or _last_possession.get("player") != player:
		return
	var e: Dictionary = _last_possession.event
	e["source"] = "mark"
	# The game's own contest result: more than one player went for the ball.
	e["contested"] = int(player.last_mark_contest.get("contestants", 1)) > 1


func _on_disposed(action: Tuning.Action, player: PlayerController) -> void:
	if not _recording:
		return
	match action:
		Tuning.Action.KICK:
			_event("disposal", {"player": _id_of(player), "kind": "kick"})
			_flight_kicker = player
			_last_disposal = {"kind": "kick", "player": player}
		Tuning.Action.HANDBALL:
			_event("disposal", {"player": _id_of(player), "kind": "handball"})
			_flight_kicker = null
			_last_disposal = {"kind": "handball", "player": player}
		Tuning.Action.BOUNCE:
			_flight_kicker = null
			_last_disposal = {"kind": "bounce", "player": player}
		_:
			return
	_last_touch = player
	_ruck_at = -99.0
	_last_possession = {}


## A tackle that held the carrier up: the holding-the-ball call and the
## neutral ball-up are the two rulings PlayerController._get_tackled makes, and
## both name the tackler and the tackled. A tackle the carrier broke makes
## neither, so it is not recorded. These listeners run before FullGame's, which
## flips the phase to STOPPAGE, so PLAY here is "live ball".
func _on_holding_the_ball(tackler: PlayerController, tackled: PlayerController) -> void:
	_record_tackle(tackler, tackled)


func _on_field_ball_up(tackler: PlayerController, tackled: PlayerController) -> void:
	_record_tackle(tackler, tackled)


func _record_tackle(tackler: PlayerController, tackled: PlayerController) -> void:
	if not _recording or GameState.phase != GameState.Phase.PLAY:
		return
	if _game.call("_after_siren_active"):
		return   # FullGame ignores a tackle in the after-the-siren kick too
	_event("tackle", {"player": _id_of(tackler), "target": _id_of(tackled)})


func _on_hit_out(_player: PlayerController, connected: bool) -> void:
	if connected and _recording:
		_ruck_at = _qt


func _opponent_near(player: PlayerController) -> bool:
	var opponents := _away if player.team == Tuning.Team.HOME else _home
	var here := player.global_position
	for other in opponents:
		if is_instance_valid(other) and Vector2(other.global_position.x - here.x,
				other.global_position.z - here.z).length() <= CONTEST_RADIUS:
			return true
	return false


# ── Export ───────────────────────────────────────────────────────────

## A copy of everything closed so far, safe to hand to the worker thread.
func _snapshot() -> Dictionary:
	var meta := _meta.duplicate(true)
	meta["recorded_at"] = Time.get_datetime_string_from_system()
	return {"meta": meta, "quarters": _quarters.duplicate(true)}


static func absolute_folder() -> String:
	return ProjectSettings.globalize_path(export_dir)


static func absolute_path() -> String:
	return ProjectSettings.globalize_path(last_path) if last_path != "" else ""


## The last file as "match_exports/match_<stamp>.json": what the screens show, so
## no drive letter or user name is ever on screen.
static func relative_path() -> String:
	return export_dir.get_file().path_join(last_path.get_file()) if last_path != "" else ""


## True when a finished match is in memory for the full-time screen to export.
static func has_match() -> bool:
	return not last_data.is_empty()


## The Export button: saves the finished match again, to the same file.
static func export_last() -> void:
	if last_data.is_empty() or last_path == "":
		return
	user_exported = true
	var snapshot := last_data.duplicate(true)
	snapshot.meta["recorded_at"] = Time.get_datetime_string_from_system()
	request_export(snapshot, last_path)


## The Open folder button.
static func open_folder() -> Error:
	DirAccess.make_dir_recursive_absolute(absolute_folder())
	return OS.shell_open(absolute_folder())


## Makes a copy of the dashboard with the match inside it, beside the match
## file, and returns its path ("" if it could not). A page opened from a folder
## may not read the file next to it, so the match travels in the page, and the
## added script hands it to the dashboard's own file input, as choosing the file
## would. The dashboard needs no change for it.
static func write_watch_page(match_path: String) -> String:
	var page := FileAccess.get_file_as_string(DASHBOARD)
	var data := FileAccess.get_file_as_string(match_path)
	var end := page.rfind("</body>")
	if data == "" or end < 0:
		return ""
	var added := """<script id="ar-match" type="application/json">%s</script>
<script>(()=>{const t=new DataTransfer(),f=document.getElementById('file');t.items.add(new File([document.getElementById('ar-match').textContent],'%s',{type:'application/json'}));f.files=t.files;f.dispatchEvent(new Event('change'))})()</script>
""" % [data.replace("</", "<\\/"), match_path.get_file().validate_filename()]
	var out := match_path.get_basename() + ".html"
	var file := FileAccess.open(out, FileAccess.WRITE)
	if file == null:
		return ""
	file.store_string(page.insert(end, added))
	return out if file.get_error() == OK else ""


## Opens the finished match in the dashboard, in the default browser. Waits for
## a write still in flight: well under a second, on the full-time screen.
static func watch_last() -> Error:
	wait_idle()
	if last_path == "" or last_error != OK:
		return ERR_DOES_NOT_EXIST
	var page := write_watch_page(absolute_path())
	return OS.shell_open(page) if page != "" else ERR_CANT_CREATE


## One line for the screen: what is happening to the file and where it is.
static func status_line() -> String:
	poll()
	if is_busy():
		return "SAVING…"
	if last_error != OK:
		return "SAVE FAILED: %s" % error_string(last_error)
	if last_path == "":
		return ""
	return ("SAVED: " if user_exported else "AUTO-SAVED: ") + relative_path()


static func is_busy() -> bool:
	return _active != null or not _queued.is_empty()


## Starts a write, or queues it behind the one in flight (the newest queued wins).
static func request_export(snapshot: Dictionary, path: String) -> void:
	last_path = path
	if _active != null:
		_queued = {"snapshot": snapshot, "path": path}
		return
	_start_job(snapshot, path)


static func _start_job(snapshot: Dictionary, path: String) -> void:
	_active = ExportJob.new()
	_active.snapshot = snapshot
	_active.path = path
	_active.task_id = WorkerThreadPool.add_task(_active.run, false, "match export")


## Collects a finished write and starts the queued one. Cheap; called by the
## recorder every frame and by the screens that show the status.
static func poll() -> void:
	if _active == null or not WorkerThreadPool.is_task_completed(_active.task_id):
		return
	WorkerThreadPool.wait_for_task_completion(_active.task_id)
	last_error = _active.error
	_active = null
	if not _queued.is_empty():
		var next := _queued
		_queued = {}
		_start_job(next.snapshot, next.path)


## Blocks until every write has landed (never during play).
static func wait_idle() -> void:
	while is_busy():
		poll()
		OS.delay_msec(5)


func _process(_delta: float) -> void:
	poll()


## One write on the worker thread.
class ExportJob extends RefCounted:
	var snapshot: Dictionary
	var path := ""
	var task_id := -1
	var error: int = OK

	func run() -> void:
		error = MatchRecorder.write_export(snapshot, path)


## Builds the JSON and replaces `path` with it via a temporary file. Runs on a
## worker thread; touches nothing but its arguments.
static func write_export(snapshot: Dictionary, path: String) -> int:
	var json := build_json(snapshot)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var tmp := path + ".tmp"
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(json)
	var err := file.get_error()
	file.close()
	if err != OK:
		return err
	return DirAccess.rename_absolute(tmp, path)


## The file's text. Frames are written by hand (two decimals, no trailing
## zeros, null for a missing body): a million numbers through JSON.stringify
## would be slower and print float noise like 12.399999618.
static func build_json(snapshot: Dictionary) -> String:
	var meta: Dictionary = snapshot.meta
	var players: Array = meta.players
	var stride := 4 + 2 * players.size()
	var head := JSON.stringify({
		"format": FORMAT, "version": VERSION, "game": GAME, "recorded_at": meta.recorded_at,
		"field": meta.field, "teams": meta.teams, "players": players,
	})
	var out := PackedStringArray([head.substr(0, head.length() - 1), ',"quarters":['])
	var score := {"home": {"goals": 0, "behinds": 0}, "away": {"goals": 0, "behinds": 0}}
	var quarters: Array = snapshot.quarters
	for qi in quarters.size():
		var q: Dictionary = quarters[qi]
		var frames: PackedFloat64Array = q.frames
		out.append("%s{\"number\":%d,\"home_attacks\":%d,\"frames\":[\n" % ["," if qi > 0 else "", q.number, q.home_attacks])
		var rows := PackedStringArray()
		for base in range(0, frames.size(), stride):
			var cells := PackedStringArray()
			for k in stride:
				cells.append(_num(frames[base + k]))
			rows.append("[" + ",".join(cells) + "]")
		out.append(",\n".join(rows))
		out.append("],\"events\":[\n")
		var lines := PackedStringArray()
		for e: Dictionary in q.events:
			lines.append(_event_json(e))
			if e.type == "score":
				score[e.team]["goals" if e.kind == "goal" else "behinds"] += 1
		out.append(",\n".join(lines))
		out.append("]}")
	out.append("],\"final_score\":" + JSON.stringify(score) + "}\n")
	return "".join(out)


static func _num(v: float) -> String:
	if is_nan(v):
		return "null"
	if absf(v) < 0.005:
		return "0"
	var s := "%.2f" % v
	return s.rstrip("0").rstrip(".")


static func _event_json(e: Dictionary) -> String:
	var rest := e.duplicate()
	rest.erase("t")
	var body := JSON.stringify(rest)
	return "{\"t\":%s,%s" % [_num(float(e.t)), body.substr(1)]
