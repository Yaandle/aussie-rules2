class_name HighlightRecorder
extends Node

## Records a Full Game into a rolling replay buffer and picks out the
## moments worth a highlight. The Highlights autoload adds one of these to
## each Full Game scene once it's ready; it's freed with the match.
##
## Strictly an observer. It connects extra listeners to signals the match
## already emits (Field.scored, PlayerController's mark/tackle/bump/
## disposal/hit-out signals) and reads public state (positions,
## current_action(), is_ragdolled()). It never sets anything on a player,
## the ball or the match, so a match plays exactly the same with it there
## or not.
##
## Sampling (2026-12-31): one frame per 1/RECORD_FPS s of match time, exactly,
## on the physics clock (`meta.sampling` "even"), so frame k plays at k / fps
## with no resampling. Each rendered frame that a sample needs is captured as a
## "key" (where everyone is, how they're posed), and samples are interpolated
## between the two keys around them: at 60 fps and up that's next to nothing,
## below it the missing samples are filled in. A far body's animation LOD skips
## frames, and its pose is then held here, unblended, for playback to fill in
## (HighlightTable.LOD_POSES, meta `lod_poses`). Held poses that nothing filled
## in once had running players frozen in ~70% of frames.
##
## Poses are read inside each Skeleton3D's `skeleton_updated`: since Godot
## 4.3 the skeleton's modifiers (the leg IK, the hands, and the ragdoll's
## PhysicalBoneSimulator3D) apply their poses only for that update and the
## un-modified pose comes back afterwards, so that signal is the one place
## the pose on screen can be read. docs/LESSONS.md's "read a ragdoll's
## position from its bodies, not the skeleton" is the same effect seen from
## a physics frame. Root transforms and the ball are read by a second node that
## processes last (`Tail`), for every body, whether or not its skeleton did.
##
## Detection runs on events; HighlightTable holds every threshold and
## weight. A moment waits until its play-out has been recorded, then its
## window is copied out of the ring into a ReplayClip and handed to the
## Highlights autoload.
##
## Every disposal, mark, tackle, bump, score and siren is also logged with
## its time (`_events`), and a moment's clip carries those that fall inside it
## as `events` ({frame, kind, player}), so the video side can cut and add
## sound on exact frames. A goal or behind records the kick that actually
## scored it (`_flight`: the last kick nobody has gathered since), not the
## scoring team's last kick, which was often an earlier one (2026-11-10).
##
## Full match (docs/HIGHLIGHTS_FULLGAME_PLAN.md, phase 1, 2026-11-16): unless
## HighlightPrefs.full_match() is off, every frame also goes to
## `match.replay` in HighlightPaths.recording_dir() as it's taken, so the
## whole match can be rendered and put on a timeline later, not just the
## moments the ring still held. Same layout as a ReplayClip (its header says
## `frame_count` -1: read to the end), so the video side's reader works on it
## unchanged. When the match ends `match.json` goes beside it: each frame's
## recorder time (evenly spaced since 2026-12-31; older recordings were sampled
## on a timer and a renderer has to resample them), the quarters and gaps
## (`segments`), and every event, not only those near a moment. Each moment
## gets `match_from`, `match_to` and `match_frame`, its place in that file:
## clip frame k is full-match frame match_from + k, byte for byte. Writing a
## frame is one buffered file write of ~9 KB (~540 KB/s) and no extra
## capture: the frame is packed for the ring anyway.

signal moment_detected(moment: Dictionary)
## The full-match recording is closed: `info` is {replay, json, frames, fps}
## (absolute paths), or empty when nothing was recorded.
signal full_match_closed(info: Dictionary)

const FIELD_SCENE := "res://scenes/modes/full_game.tscn"

var _game: Node
var _ball: Ball
var _field: Field
var _players: Array[PlayerController] = []
var _bodies: Array[Dictionary] = []
var _meta := {}

## The ring: frames and the recorder time each was taken at.
var _ring: Array[PackedByteArray] = []
var _ring_times := PackedFloat64Array()
var _ring_head := 0
var _ring_count := 0
## Each ring slot's full-match frame number.
var _ring_index := PackedInt64Array()

# Full-match recording (see the header). `_full` is null when it's off or the
# file couldn't be opened.
var _full: FileAccess = null
var _full_dir := ""
## Frames committed so far: the full-match number the next frame gets.
var _frame_index := 0
var _full_times := PackedFloat64Array()
var _full_quarters := PackedByteArray()
## Every event of the match, {t, kind, player}; `_events` only keeps the last
## BUFFER_SECONDS.
var _full_events: Array[Dictionary] = []
var _full_closed := false
## Total time spent writing frames to disk, microseconds (for the check).
var write_usec := 0

var _t := 0.0
## Physics ticks since the match was attached: the recording's clock (_t is
## this in seconds).
var _ticks := 0
## Whether this rendered frame is being captured as a key.
var _capture_due := false
## The next sample's place on the physics clock, ticks; -1 before the first.
var _next_sample := -1.0
## The last two keys' match-wide state: {tick, time (ticks, with the fraction
## of a tick this render is ahead), clock, quarter, scores, ball_pos, ball_rot}.
## Each body keeps its own half of both.
var _key := {}
var _previous_key := {}
## Time spent capturing and writing frames, microseconds (highlight_perf).
var cost_usec := 0
## A body that moved further than this between two keys was put there (a set
## play's line-up), and the ball this far further than a kick goes: neither is
## interpolated.
const TELEPORT := 3.0
const BALL_TELEPORT := 8.0
## Ball heights kept for a mark's catch height, seconds.
const BALL_HEIGHT_MEMORY := 0.4


## Runs after every other node's _process, so it reads where bodies ended up.
class Tail extends Node:
	var recorder: HighlightRecorder

	func _process(_delta: float) -> void:
		recorder._capture_transforms()
## Ball height over the last few frames, for a mark's catch height.
var _ball_heights: Array[float] = []

var _pending: Array[Dictionary] = []
## Rolling log of what happened and when: {t, kind, player (index or -1)}.
var _events: Array[Dictionary] = []
var _evaluating: Array[Dictionary] = []
var _next_id := 1

# Match context the detector keeps for itself.
var _active_kick := {}
var _last_kick := {}           ## team -> kick dict
var _set_shot_player: PlayerController = null
var _chain_team: Tuning.Team = Tuning.Team.NONE
var _chain_count := 0
## The last kick anyone took that nobody has gathered since: the kick a score
## is credited to. A handball, bounce or gather puts it out.
var _flight := {}
## The last player to kick, handball, bounce, gather or mark the ball
## ({player, kind, t}): who a score with no kick in flight (carried or
## handballed through, or a rush) is put down to (moment `last_touch`).
var _last_touch := {}
## Each team's goals and behinds as of the last score this recorder counted.
## Field's `scored` can fire twice for one score (the ball clips the trigger
## again while it settles; FullGame ignores the second, it runs first), and
## the recorder used to make a second moment of it with a score_before one
## goal too high (2026-11-24 audit). A score is real only if MatchState's
## count moved.
var _score_counts := {}
## The passage of play the chain above is part of (general play).
var _chain_bounces := 0
var _chain_start_t := 0.0
var _chain_start_x := 0.0
var _chain_last_t := 0.0
var _chain_last_x := 0.0
var _chain_last_player: PlayerController = null
var _siren_latched := false
var _team_names := {}


## `game` is the Full Game scene root, already ready (its players spawned).
func setup(game: Node) -> void:
	_game = game
	_ball = game.get_tree().get_first_node_in_group(&"ball") as Ball
	for node in game.find_children("*", "Field", true, false):
		_field = node as Field
		break
	for node in game.find_children("*", "PlayerController", true, false):
		_players.append(node as PlayerController)
	# HOME first, then AWAY, each in spawn order: the order FullGame built
	# them, so "#n" in a caption is that player's roster slot.
	_players.sort_custom(func(a: PlayerController, b: PlayerController) -> bool:
		return int(a.team) < int(b.team))

	if GameState.career_active:
		_team_names = {Tuning.Team.HOME: CareerProfile.team_name, Tuning.Team.AWAY: CareerProfile.current_fixture()}
	else:
		_team_names = {Tuning.Team.HOME: "Home", Tuning.Team.AWAY: "Away"}

	for team: Tuning.Team in [Tuning.Team.HOME, Tuning.Team.AWAY]:
		_score_counts[team] = {"goals": int(MatchState.goals[team]), "behinds": int(MatchState.behinds[team])}
	_build_body_table()
	var frames := int(ceil(HighlightTable.BUFFER_SECONDS * HighlightTable.RECORD_FPS))
	_ring.resize(frames)
	_ring_times.resize(frames)
	_ring_index.resize(frames)
	_connect_events()
	# Ahead of the players, to say before they animate whether this frame is a
	# key; the tail after them.
	process_priority = -1000
	process_physics_priority = -1000
	var tail := Tail.new()
	tail.recorder = self
	tail.process_priority = 1000
	add_child(tail)
	if HighlightPrefs.full_match():
		_open_full()


func team_name(team: Tuning.Team) -> String:
	return String(_team_names.get(team, "Home" if team == Tuning.Team.HOME else "Away"))


func _build_body_table() -> void:
	var metas: Array = []
	var counts := {Tuning.Team.HOME: 0, Tuning.Team.AWAY: 0}
	for player in _players:
		var rig := player.get_node_or_null(^"Rig") as HumanoidRig
		counts[player.team] += 1
		# The player's own guernsey number where the spawn set one, so the
		# replay's body wears it too; else the order within the team.
		var number: int = rig.guernsey_number if rig.guernsey_number > 0 else counts[player.team]
		var kit: Dictionary = rig._resolved_kit()
		var kit_html := {}
		for slot: String in ["jersey", "shorts", "socks", "boot", "skin"]:
			kit_html[slot] = (kit[slot] as Color).to_html()
		metas.append({
			"kind": "player", "team": int(player.team), "number": number,
			"name": _player_name(player, number),
			"model": rig.selected_model() if rig.is_imported() else "procedural",
			"kit": kit_html, "away_kit": rig.away_kit,
			"scale": rig.global_transform.basis.get_scale().x,
		})
		_add_body(player, rig, metas[-1])
	var officials := _field.get_node_or_null(^"Umpires") if _field != null else null
	if officials != null:
		for i in officials.get_child_count():
			var umpire := officials.get_child(i) as Umpire
			if umpire == null:
				continue
			var rig: HumanoidRig = null
			for child in umpire.get_children():
				if child is HumanoidRig:
					rig = child
			if rig == null:
				continue
			metas.append({"kind": "umpire", "slot": i, "role": int(umpire.role), "scale": 1.0})
			_add_body(umpire, rig, metas[-1])
	_meta = {
		"fps": HighlightTable.RECORD_FPS,
		"sampling": "even",
		"lod_poses": HighlightTable.LOD_POSES,
		"bodies": metas,
		"teams": {"home": team_name(Tuning.Team.HOME), "away": team_name(Tuning.Team.AWAY)},
		"field_style": int(Settings.field_style) if "field_style" in Settings else 0,
	}


func _add_body(owner: Node3D, rig: HumanoidRig, meta: Dictionary) -> void:
	var skeleton := rig.skeleton()
	var pos_bones := PackedInt32Array()
	for b in skeleton.get_bone_count():
		var parent := skeleton.get_bone_parent(b)
		if parent == -1 or skeleton.get_bone_parent(parent) == -1:
			pos_bones.append(b)
	meta["bones"] = skeleton.get_bone_count()
	meta["pos_bones"] = Array(pos_bones)
	var index := _bodies.size()
	_bodies.append({
		"owner": owner, "rig": rig, "skeleton": skeleton, "pos_bones": pos_bones,
		"xform": rig.global_transform, "previous_xform": rig.global_transform,
		"rots": _rest_rotations(skeleton), "pos": _rest_positions(skeleton, pos_bones),
		"previous_rots": _rest_rotations(skeleton), "previous_pos": _rest_positions(skeleton, pos_bones),
	})
	skeleton.skeleton_updated.connect(_on_skeleton_updated.bind(index))


func _rest_rotations(skeleton: Skeleton3D) -> Array[Quaternion]:
	var out: Array[Quaternion] = []
	for b in skeleton.get_bone_count():
		out.append(skeleton.get_bone_pose_rotation(b))
	return out


func _rest_positions(skeleton: Skeleton3D, pos_bones: PackedInt32Array) -> Array[Vector3]:
	var out: Array[Vector3] = []
	for b in pos_bones:
		out.append(skeleton.get_bone_pose_position(b))
	return out


func _player_name(player: PlayerController, number: int) -> String:
	if player.roster_name != "":
		return player.roster_name
	return "%s #%d" % [team_name(player.team), number]


func _name_of(player: PlayerController) -> String:
	var i := _players.find(player)
	return String(_meta.bodies[i].name) if i >= 0 else "A player"


# ── Recording ───────────────────────────────────────────────────────

func _on_skeleton_updated(index: int) -> void:
	# With the LOD on, take every pose that is drawn: a far body's may be drawn
	# on a frame between two keys.
	if not _capture_due and not HighlightTable.LOD_POSES:
		return
	var t0 := Time.get_ticks_usec()
	var body := _bodies[index]
	var skeleton: Skeleton3D = body.skeleton
	var rots: Array[Quaternion] = body.rots
	for b in rots.size():
		rots[b] = skeleton.get_bone_pose_rotation(b)
	var pos: Array[Vector3] = body.pos
	var pos_bones: PackedInt32Array = body.pos_bones
	for k in pos_bones.size():
		pos[k] = skeleton.get_bone_pose_position(pos_bones[k])
	cost_usec += Time.get_ticks_usec() - t0


## The rest of this frame's key (from Tail). The poses follow, from each
## skeleton's update at the end of the frame.
func _capture_transforms() -> void:
	if not _capture_due:
		return
	var t0 := Time.get_ticks_usec()
	for body in _bodies:
		body.xform = (body.rig as Node3D).global_transform
	var ball_xform := _ball.global_transform if is_instance_valid(_ball) else Transform3D.IDENTITY
	_key = {
		"tick": float(_ticks), "time": float(_ticks) + Engine.get_physics_interpolation_fraction(),
		"clock": MatchState.seconds_remaining, "quarter": MatchState.quarter,
		"scores": [MatchState.goals[Tuning.Team.HOME], MatchState.behinds[Tuning.Team.HOME],
			MatchState.goals[Tuning.Team.AWAY], MatchState.behinds[Tuning.Team.AWAY]],
		"ball_pos": ball_xform.origin, "ball_rot": ball_xform.basis.get_rotation_quaternion(),
	}
	cost_usec += Time.get_ticks_usec() - t0


func _physics_process(_delta: float) -> void:
	_ticks += 1
	_t = float(_ticks) / float(Engine.physics_ticks_per_second)


func _process(_delta: float) -> void:
	# The last frame's key is whole now (its skeletons updated after it).
	if _capture_due:
		_commit_key()
		_capture_due = false
	var now := float(_ticks) + Engine.get_physics_interpolation_fraction()
	# A key is wanted a little before a sample falls due too, so there is one
	# just behind it to interpolate from.
	_capture_due = _next_sample < 0.0 or now >= _next_sample - 0.6 * _ticks_per_sample()
	# The old way: every body animates on a captured frame, LOD or not.
	PlayerAnimation.record_frame = _capture_due and not HighlightTable.LOD_POSES
	_update_evaluations()
	_update_pending()


static func _ticks_per_sample() -> float:
	return float(Engine.physics_ticks_per_second) / float(HighlightTable.RECORD_FPS)


## Writes every sample the new key has reached, then keeps it as the one the
## next key is interpolated from.
func _commit_key() -> void:
	if _key.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	if _previous_key.is_empty():
		_previous_key = _key
		_keep_bodies()
		_next_sample = float(_key.tick)
	while _next_sample <= float(_key.time) + 0.001:
		_write_sample(_next_sample)
		_next_sample += _ticks_per_sample()
	_previous_key = _key
	_key = {}
	_keep_bodies()
	cost_usec += Time.get_ticks_usec() - t0


func _keep_bodies() -> void:
	for body in _bodies:
		body.previous_xform = body.xform
		(body.previous_rots as Array).assign(body.rots)
		(body.previous_pos as Array).assign(body.pos)


## One frame of the recording, at `sample` on the physics clock, between the
## previous key and the new one. Positions are exact on the tick; poses belong
## to the render time, a fraction of a tick later.
func _write_sample(sample: float) -> void:
	var from := _previous_key
	var to := _key
	var by_tick := _share(sample, float(from.tick), float(to.tick))
	var by_time := _share(sample, float(from.time), float(to.time))
	var after := to if by_tick >= 1.0 else from
	var buf := StreamPeerBuffer.new()
	var same_quarter: bool = from.quarter == to.quarter
	buf.put_float(lerpf(from.clock, to.clock, by_tick) if same_quarter else float(after.clock))
	buf.put_u8(after.quarter)
	for score: int in after.scores:
		buf.put_u8(score)
	var ball_w := by_tick
	if (from.ball_pos as Vector3).distance_to(to.ball_pos) > BALL_TELEPORT:
		ball_w = 1.0 if by_tick >= 1.0 else 0.0
	var ball_pos := (from.ball_pos as Vector3).lerp(to.ball_pos, ball_w)
	ReplayClip.put_vec3(buf, ball_pos)
	ReplayClip.put_quat(buf, (from.ball_rot as Quaternion).slerp(to.ball_rot, ball_w))
	for body in _bodies:
		var a: Transform3D = body.previous_xform
		var b: Transform3D = body.xform
		var root_w := by_tick
		var pose_w := by_time
		if a.origin.distance_to(b.origin) > TELEPORT:
			root_w = 1.0 if by_tick >= 1.0 else 0.0
			pose_w = root_w
		ReplayClip.put_vec3(buf, a.origin.lerp(b.origin, root_w))
		ReplayClip.put_quat(buf, a.basis.get_rotation_quaternion().slerp(b.basis.get_rotation_quaternion(), root_w))
		var rots: Array[Quaternion] = body.rots
		var old_rots: Array[Quaternion] = body.previous_rots
		var pos: Array[Vector3] = body.pos
		var old_pos: Array[Vector3] = body.previous_pos
		if HighlightTable.LOD_POSES:
			# The nearer key's pose, untouched: a held pose has to stay the same
			# bytes for playback to find it.
			if pose_w < 0.5:
				rots = old_rots
				pos = old_pos
			pose_w = 1.0
		if pose_w >= 0.999:
			for q: Quaternion in rots:
				ReplayClip.put_quat(buf, q)
			for p: Vector3 in pos:
				ReplayClip.put_vec3(buf, p)
		else:
			for i in rots.size():
				ReplayClip.put_quat(buf, old_rots[i].slerp(rots[i], pose_w))
			for i in pos.size():
				ReplayClip.put_vec3(buf, old_pos[i].lerp(pos[i], pose_w))
	var time := sample / float(Engine.physics_ticks_per_second)
	_ring[_ring_head] = buf.data_array
	_ring_times[_ring_head] = time
	_ring_index[_ring_head] = _frame_index
	if _full != null:
		var w0 := Time.get_ticks_usec()
		_full.store_32(buf.data_array.size())
		_full.store_buffer(buf.data_array)
		if _frame_index % HighlightTable.RECORD_FPS == 0:
			_touch_lock(_full_dir)
		_full_times.append(time)
		_full_quarters.append(int(after.quarter))
		write_usec += Time.get_ticks_usec() - w0
	_frame_index += 1
	_ring_head = (_ring_head + 1) % _ring.size()
	_ring_count = mini(_ring_count + 1, _ring.size())

	_ball_heights.append(ball_pos.y)
	if _ball_heights.size() > int(BALL_HEIGHT_MEMORY * HighlightTable.RECORD_FPS):
		_ball_heights.pop_front()


static func _share(at: float, from: float, to: float) -> float:
	return clampf((at - from) / (to - from), 0.0, 1.0) if to > from else 1.0


## Frames recorded between `from` and `to` (recorder time), oldest first.
## `times`, if given, gets each frame's recorder time; `indexes` its
## full-match frame number.
func _window(from: float, to: float, times: PackedFloat64Array = PackedFloat64Array(),
		indexes: PackedInt64Array = PackedInt64Array()) -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	var size := _ring.size()
	var oldest := (_ring_head - _ring_count + size) % size
	for k in _ring_count:
		var i := (oldest + k) % size
		var t := _ring_times[i]
		if t >= from and t <= to:
			out.append(_ring[i])
			times.append(t)
			indexes.append(_ring_index[i])
	return out


## Index of the frame (in a window whose times are `times`) nearest `t`.
static func _nearest_frame(times: PackedFloat64Array, t: float) -> int:
	var best := 0
	var best_d := INF
	for i in times.size():
		var d := absf(times[i] - t)
		if d < best_d:
			best_d = d
			best = i
	return best


func _update_pending() -> void:
	for i in range(_pending.size() - 1, -1, -1):
		var moment := _pending[i]
		if _t >= float(moment._t_event) + float(moment.out):
			_pending.remove_at(i)
			_finish(moment)


## Copies the moment's window out of the ring and hands it on. Called early
## (cut short) when the match ends before a play-out has run.
func _finish(moment: Dictionary) -> void:
	var t_event: float = moment._t_event
	var times := PackedFloat64Array()
	var indexes := PackedInt64Array()
	var frames := _window(t_event - float(moment.lead), t_event + float(moment.out), times, indexes)
	if frames.is_empty():
		return
	var clip := ReplayClip.new()
	clip.meta = _meta.duplicate(true)
	clip.frames = frames
	# Which frame is the moment itself, for the camera and the scrub bar.
	var event_frame := _nearest_frame(times, t_event)
	clip.meta["event_frame"] = event_frame
	if _full_dir != "":
		# Where this clip sits in match.replay (contiguous: clip frame k is
		# full frame match_from + k).
		moment["match_from"] = int(indexes[0])
		moment["match_to"] = int(indexes[indexes.size() - 1])
		moment["match_frame"] = int(indexes[event_frame])
	clip.meta["focus"] = moment.focus
	clip.meta["type"] = moment.type
	clip.meta["attack_dir"] = moment.attack_dir
	# What happened, on which clip frame.
	var events: Array = []
	var slack := 0.5 / HighlightTable.RECORD_FPS
	for ev in _events:
		var te: float = ev.t
		if te < times[0] - slack or te > times[times.size() - 1] + slack:
			continue
		var who := int(ev.player)
		events.append({"frame": _nearest_frame(times, te), "kind": ev.kind,
			"player": String(_meta.bodies[who].name) if who >= 0 else ""})
	moment["events"] = events
	clip.meta["events"] = events
	if moment.has("_t_kick"):
		# A scoring kick from before the clip began is pinned to its first
		# frame; the lead-in is stretched to reach it, so that's rare.
		moment["kick_frame"] = _nearest_frame(times, float(moment._t_kick))
		clip.meta["kick_frame"] = moment.kick_frame
		moment.erase("_t_kick")
	if moment.has("_t_touch"):
		moment["last_touch_frame"] = _nearest_frame(times, float(moment._t_touch)) \
			if float(moment._t_touch) >= times[0] else null
		moment.erase("_t_touch")
	moment.clip = clip
	moment.duration_s = clip.duration()
	moment.erase("_t_event")
	moment_detected.emit(moment)


## The match is over (or the scene is going): cut every waiting moment
## with whatever play-out it got.
func flush() -> void:
	for moment in _evaluating:
		_score_evaluation(moment)
	_evaluating.clear()
	_end_chain()
	if _capture_due:
		_commit_key()
		_capture_due = false
	PlayerAnimation.record_frame = false
	for moment in _pending:
		moment.out = maxf(0.0, _t - float(moment._t_event))
		_finish(moment)
	_pending.clear()
	_close_full()


func _exit_tree() -> void:
	flush()


# ── Full-match recording ───────────────────────────────────────────

const LOCK_FILE := "recording.lock"
const LOCK_STALE_S := 10.0


func _touch_lock(dir: String) -> void:
	var lock := FileAccess.open(dir.path_join(LOCK_FILE), FileAccess.WRITE)
	if lock != null:
		lock.store_string(str(Time.get_unix_time_from_system()))
		lock.close()


func _open_full() -> void:
	var dir := HighlightPaths.recording_dir()
	# One game records the match at a time. Two processes opening match.replay
	# truncate and overwrite each other, which left a real match's recording
	# with a hole of zeros (2026-12-11: a dev run started while a match was
	# being played). A second game keeps its moments but skips the full match.
	# The lock is a heartbeat (refreshed every couple of seconds while
	# recording): a lock more than LOCK_STALE_S old is a game that died.
	if FileAccess.file_exists(dir.path_join(LOCK_FILE)) \
			and Time.get_unix_time_from_system() - float(FileAccess.get_modified_time(dir.path_join(LOCK_FILE))) < LOCK_STALE_S:
		push_warning("HighlightRecorder: another game is recording the match; this run records moments only")
		return
	_touch_lock(dir)
	var path := dir.path_join(HighlightPaths.MATCH_REPLAY)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_warning("HighlightRecorder: can't write %s (%s); recording moments only" %
			[path, error_string(FileAccess.get_open_error())])
		return
	# A match.json left from the last match would describe the wrong file.
	DirAccess.remove_absolute(dir.path_join(HighlightPaths.MATCH_JSON))
	var header := _meta.duplicate(true)
	header["version"] = ReplayClip.VERSION
	header["frame_count"] = -1
	header["full_match"] = true
	file.store_var(header)
	_full = file
	_full_dir = dir


## Closes match.replay and writes match.json. Once only (the generator
## flushes, then _exit_tree flushes again).
func _close_full() -> void:
	if _full_closed:
		return
	_full_closed = true
	if _full == null:
		full_match_closed.emit({})
		return
	_full.close()
	_full = null
	DirAccess.remove_absolute(_full_dir.path_join(LOCK_FILE))
	var frames := _full_times.size()
	var events: Array = []
	for ev in _full_events:
		var who := int(ev.player)
		var entry := {"frame": _full_frame_at(float(ev.t)), "t": snappedf(float(ev.t), 0.001),
			"kind": ev.kind, "player": String(_meta.bodies[who].name) if who >= 0 else ""}
		if who >= 0:
			entry["team"] = "home" if int(_meta.bodies[who].team) == int(Tuning.Team.HOME) else "away"
		# Added 2026-11-24 (fields only): goals/behinds carry the kick
		# (kicker, kick_frame, kick_distance, set_shot, method, last_touch),
		# marks carry contested.
		var extra: Dictionary = ev.get("extra", {})
		for key: String in extra:
			if key.ends_with("_t"):
				entry[key.trim_suffix("_t") + "_frame"] = _full_frame_at(float(extra[key])) if extra[key] != null else null
			else:
				entry[key] = extra[key]
		events.append(entry)
	var times: Array = []
	for t in _full_times:
		times.append(snappedf(t, 0.0001))
	var doc := {
		"format": "aussie-rules-2-match", "version": 1,
		"fps": HighlightTable.RECORD_FPS,
		"replay": HighlightPaths.MATCH_REPLAY,
		"frame_count": frames,
		"duration_s": snappedf(_full_times[frames - 1] - _full_times[0], 0.001) if frames > 0 else 0.0,
		"segments": _segments(),
		"events": events,
		"frame_times": times,
		"full_time": _full_time_stats(),
		"time_convention": TIME_CONVENTION,
	}
	var json := FileAccess.open(_full_dir.path_join(HighlightPaths.MATCH_JSON), FileAccess.WRITE)
	if json != null:
		json.store_string(JSON.stringify(doc, "  ", false))
		json.close()
	full_match_closed.emit({
		"replay": _full_dir.path_join(HighlightPaths.MATCH_REPLAY),
		"json": _full_dir.path_join(HighlightPaths.MATCH_JSON),
		"frames": frames, "fps": HighlightTable.RECORD_FPS,
	})


const TIME_CONVENTION := "quarter_elapsed_s and game_clock count UP from 0 at the bounce; quarter_left_s and game_clock_left count DOWN (time left in the quarter, the way a broadcast shows it). Quarter length: full_time.quarter_length_s."


## The team box score exactly as the FULL TIME screen shows it: the same
## MatchState dictionaries MatchEndScreen reads (one source of truth). Its
## `marks` counts every take, legal or not (full_game.gd records one per
## mark_caught), so it is higher than the legal `mark` events in `events`;
## `event_counts` has those, so the two can be told apart.
func _full_time_stats() -> Dictionary:
	var out := {"source": "MatchState (the FULL TIME screen)", "quarter": MatchState.quarter,
		"quarter_length_s": MatchState.quarter_length}
	for side: String in ["home", "away"]:
		var team := Tuning.Team.HOME if side == "home" else Tuning.Team.AWAY
		out[side] = {"name": team_name(team), "goals": int(MatchState.goals[team]),
			"behinds": int(MatchState.behinds[team]), "points": MatchState.points(team),
			"score": MatchState.scoreline(team), "kicks": int(MatchState.kicks[team]),
			"handballs": int(MatchState.handballs[team]),
			"disposals": int(MatchState.kicks[team]) + int(MatchState.handballs[team]),
			"marks": int(MatchState.marks[team]), "tackles": int(MatchState.tackles[team])}
	var counts := {}
	for ev in _full_events:
		var who := int(ev.player)
		var side := "none"
		if who >= 0:
			side = "home" if int(_meta.bodies[who].team) == int(Tuning.Team.HOME) else "away"
		var row: Dictionary = counts.get(String(ev.kind), {"home": 0, "away": 0, "none": 0})
		row[side] = int(row[side]) + 1
		counts[String(ev.kind)] = row
	out["event_counts"] = counts
	return out


## The full-match frame nearest recorder time `t`.
func _full_frame_at(t: float) -> int:
	var n := _full_times.size()
	if n == 0:
		return 0
	var i := _full_times.bsearch(t)
	if i >= n:
		return n - 1
	if i > 0 and absf(_full_times[i - 1] - t) <= absf(_full_times[i] - t):
		return i - 1
	return i


## A new segment starts when the quarter changes or the recorder stopped for
## more than this many frame steps (the game was paused).
const SEGMENT_GAP := 2.5


## Runs of frames in one quarter with no gap: {quarter, from, to, t_from,
## t_to}, frames inclusive. Dead time inside a segment (a break with the
## clock stopped, the wait after a score) is phase 2's to find: it reads the
## clock from each frame's header.
func _segments() -> Array:
	var out: Array = []
	var n := _full_times.size()
	if n == 0:
		return out
	var step := 1.0 / HighlightTable.RECORD_FPS
	var start := 0
	for i in range(1, n + 1):
		var split := i == n or _full_quarters[i] != _full_quarters[i - 1] \
			or _full_times[i] - _full_times[i - 1] > step * SEGMENT_GAP
		if split:
			out.append({"quarter": int(_full_quarters[start]), "from": start, "to": i - 1,
				"t_from": snappedf(_full_times[start], 0.001), "t_to": snappedf(_full_times[i - 1], 0.001)})
			start = i
	return out


# ── Events ──────────────────────────────────────────────────────────

func _connect_events() -> void:
	if _field != null:
		_field.scored.connect(_on_scored)
	MatchState.clock_changed.connect(_on_clock)
	for player in _players:
		player.ball_disposed.connect(_on_disposed.bind(player))
		player.ball_gathered.connect(_on_gathered.bind(player))
		player.mark_caught.connect(_on_marked.bind(player))
		player.tackle_committed.connect(_on_tackle.bind(player))
		player.bump_landed.connect(_on_bump)
		player.hit_out_resolved.connect(_on_hit_out)
		player.holding_the_ball_called.connect(_on_holding_the_ball.bind(player))


## Adds to the rolling log; what a moment's clip lists as `events`.
func _log(kind: String, player: PlayerController = null, extra := {}) -> void:
	_events.append({"t": _t, "kind": kind, "player": _players.find(player) if player != null else -1})
	if not extra.is_empty():
		_events[-1]["extra"] = extra
	if _full != null:
		_full_events.append(_events[-1])
	while not _events.is_empty() and _t - float(_events[0].t) > HighlightTable.BUFFER_SECONDS:
		_events.pop_front()


func _on_clock(seconds: float) -> void:
	if seconds <= 0.0 and not _siren_latched:
		_siren_latched = true
		_log("siren")
	elif seconds > 0.0:
		_siren_latched = false


func _on_disposed(action: Tuning.Action, player: PlayerController) -> void:
	var kind := ""
	match action:
		Tuning.Action.KICK:
			kind = "kick"
		Tuning.Action.HANDBALL:
			kind = "handball"
		Tuning.Action.BOUNCE:
			kind = "bounce"
		_:
			return
	_log(kind, player)
	_last_touch = {"player": player, "kind": kind, "t": _t}
	_note_passage(action, player)
	if action != Tuning.Action.KICK:
		_flight = {}
		return
	_end_kick()
	var kick := {
		"player": player, "team": player.team, "t": _t,
		# Where the ball left the boot, not where the player stood.
		"from": _ball.global_position if is_instance_valid(_ball) else player.global_position,
		"set_shot": player == _set_shot_player or player.is_protected(),
		"scored": false,
	}
	_set_shot_player = null
	_active_kick = kick
	_last_kick[player.team] = kick
	_flight = kick


func _on_gathered(_ball_ref: Ball, player: PlayerController) -> void:
	_last_touch = {"player": player, "kind": "gather", "t": _t}
	if _active_kick.get("player") != player or _t - float(_active_kick.get("t", 0.0)) > 0.3:
		_end_kick()
		_flight = {}
	if _set_shot_player != null and _set_shot_player != player:
		_set_shot_player = null
	if _chain_team != Tuning.Team.NONE and player.team != _chain_team:
		_end_chain()
	for ev in _evaluating:
		if ev.type == "ruck" and int(ev.team) == int(player.team) \
				and _t - float(ev._t_event) <= HighlightTable.RUCK_ADVANTAGE_WINDOW:
			ev.facts["to_advantage"] = true


# ── General play ────────────────────────────────────────────────────

## Notes a disposal in the passage this team is on, starting a new one when
## the ball changes sides or has been dead too long.
func _note_passage(action: Tuning.Action, player: PlayerController) -> void:
	if player.team != _chain_team or _t - _chain_last_t > HighlightTable.GENERAL_MAX_GAP:
		_end_chain()
		_chain_team = player.team
		_chain_start_t = _t
		_chain_start_x = player.global_position.x
	if action == Tuning.Action.BOUNCE:
		_chain_bounces += 1
	else:
		_chain_count += 1
	_chain_last_t = _t
	_chain_last_x = player.global_position.x
	_chain_last_player = player


## Closes the passage: if it was long enough it becomes a general-play
## moment (never for one that ended in a score, which has its own moment:
## _on_scored resets the chain without calling this).
func _end_chain() -> void:
	if _chain_team == Tuning.Team.NONE:
		return
	var team := _chain_team
	var disposals := _chain_count
	var bounces := _chain_bounces
	var last := _chain_last_player
	var t_start := _chain_start_t
	var t_last := _chain_last_t
	var direction := 1.0 if team == Tuning.Team.HOME else -1.0
	var metres := maxf(0.0, direction * (_chain_last_x - _chain_start_x))
	_reset_chain()
	if last == null or (disposals < HighlightTable.GENERAL_MIN_DISPOSALS and bounces < HighlightTable.GENERAL_MIN_BOUNCES):
		return
	var score := HighlightTable.GENERAL_PER_BOUNCE * bounces + HighlightTable.GENERAL_PER_METRE * metres
	if disposals >= HighlightTable.GENERAL_MIN_DISPOSALS:
		score += HighlightTable.GENERAL_PER_DISPOSAL * (disposals - HighlightTable.GENERAL_MIN_DISPOSALS + 1)
	score = minf(score, HighlightTable.GENERAL_CAP)
	var moment := _new_moment("general", t_last, score, [last], ["carrier"], {
		"player": _name_of(last), "team": team_name(team),
		"disposals": disposals, "bounces": bounces, "metres": metres,
	})
	if moment.is_empty():
		return
	moment.lead = clampf(t_last - t_start + HighlightTable.GENERAL_RUNUP, float(moment.lead),
		HighlightTable.GENERAL_MAX_LEAD)
	moment.focus = [_players.find(last)]
	moment.attack_dir = direction
	_queue(moment)


func _reset_chain() -> void:
	_chain_team = Tuning.Team.NONE
	_chain_count = 0
	_chain_bounces = 0
	_chain_last_player = null


## The kick in the air has come down (gathered, landed or scored): if it
## went far enough and didn't score, it's a long-kick moment.
func _end_kick() -> void:
	if _active_kick.is_empty() or not is_instance_valid(_ball):
		_active_kick = {}
		return
	var kick := _active_kick
	_active_kick = {}
	if kick.scored:
		return
	var from: Vector3 = kick.from
	var to := _ball.global_position
	var dist := Vector2(to.x - from.x, to.z - from.z).length()
	if dist < HighlightTable.LONG_KICK_FROM:
		return
	var player: PlayerController = kick.player
	var score := HighlightTable.LONG_KICK_PER_METRE * (dist - HighlightTable.LONG_KICK_FROM)
	var moment := _new_moment("long_kick", float(kick.t), score, [player], ["kicker"],
		{"player": _name_of(player), "distance": dist})
	if moment.is_empty():
		return
	moment.out = maxf(float(moment.out), _t - float(kick.t) + 1.0)
	_queue(moment)


func _on_scored(team: Tuning.Team, is_goal: bool) -> void:
	if not is_instance_valid(_ball):
		return
	# FullGame's handler runs first (it connected in its _ready): a real
	# score has moved MatchState's count, a re-trigger has not.
	var counted: Dictionary = _score_counts.get(team, {"goals": 0, "behinds": 0})
	if int(MatchState.goals[team]) == int(counted.goals) and int(MatchState.behinds[team]) == int(counted.behinds):
		return
	var team_goals_before := int(counted.goals)
	var team_behinds_before := int(counted.behinds)
	_score_counts[team] = {"goals": int(MatchState.goals[team]), "behinds": int(MatchState.behinds[team])}
	# The kick that scored: the last one nobody gathered, whoever took it.
	# (The scoring team's last kick was often an earlier one: the ball had
	# been gathered, handballed, carried or turned over since.)
	var kick: Dictionary = _flight
	_flight = {}
	var kicker: PlayerController = kick.get("player") if not kick.is_empty() else null
	if not kick.is_empty():
		kick.scored = true
	_active_kick = {}
	var direction := 1 if team == Tuning.Team.HOME else -1
	# Metres the ball travelled over the ground from the boot to the line.
	var dist := 0.0
	if kicker != null:
		var from: Vector3 = kick.from
		var to := _ball.global_position
		dist = Vector2(to.x - from.x, to.z - from.z).length()
	# A defender's kick through his own goal counts for the other side.
	var own_goal := kicker != null and kicker.team != team
	# FullGame's _on_scored ran first (it connected in _ready), so the
	# score already counts this one.
	var other := Tuning.Team.AWAY if team == Tuning.Team.HOME else Tuning.Team.HOME
	var value := MatchState.GOAL_POINTS if is_goal else MatchState.BEHIND_POINTS
	var own_after := MatchState.points(team)
	var other_pts := MatchState.points(other)
	var own_before := own_after - value
	var facts := {
		"player": _name_of(kicker) if kicker != null else ("The ball" if is_goal else "A rushed behind"),
		"distance": dist,
		"on_the_run": kicker != null and not own_goal and not bool(kick.get("set_shot", false)),
		"after_siren": MatchState.seconds_remaining <= 0.0,
		"go_ahead": own_before < other_pts and own_after >= other_pts,
		"chain": _chain_count if _chain_team == team else 0,
		"margin_after": absi(own_after - other_pts),
	}
	if own_goal:
		facts["own_goal"] = true
	if kicker == null:
		facts["no_kick"] = true
	var type := "goal" if is_goal else "behind"
	var score := 0.0
	if is_goal:
		if not own_goal:
			score += HighlightTable.GOAL_PER_METRE * maxf(0.0, dist - HighlightTable.GOAL_DISTANCE_FREE)
		if facts.on_the_run:
			score += HighlightTable.GOAL_ON_THE_RUN
		if facts.after_siren:
			score += HighlightTable.GOAL_AFTER_SIREN
		if facts.go_ahead:
			score += HighlightTable.GOAL_GO_AHEAD
		if int(facts.margin_after) <= HighlightTable.GOAL_CLOSE_MARGIN:
			score += HighlightTable.GOAL_CLOSE_BONUS
		score += minf(HighlightTable.CHAIN_CAP,
			HighlightTable.CHAIN_PER_DISPOSAL * maxi(0, int(facts.chain) - HighlightTable.CHAIN_FREE))
	# How it went through, and who touched it last: a score with no kick in
	# flight was carried or handballed through, or rushed.
	var touch: PlayerController = _last_touch.get("player") if not _last_touch.is_empty() else null
	var method := "kick"
	if kicker == null:
		match String(_last_touch.get("kind", "")):
			"handball":
				method = "handball"
			"gather", "mark", "bounce":
				method = "carried"
			_:
				method = "unknown"
	var extra := {"kicker": _name_of(kicker) if kicker != null else null,
		"kick_t": float(kick.t) if kicker != null else null,
		"kick_distance": snappedf(dist, 0.1) if kicker != null else null,
		"set_shot": bool(kick.get("set_shot", false)) if kicker != null else null,
		"method": method,
		"last_touch": _name_of(touch) if is_instance_valid(touch) else null}
	var players: Array = [kicker] if kicker != null else []
	var moment := _new_moment(type, _t, score, players, ["kicker"], facts)
	# The passage that ended in the score has its goal clip already.
	_reset_chain()
	_log(type, kicker, extra)
	if moment.is_empty():
		return
	var points_before := {team: own_before, other: other_pts}
	var goals_before := {team: team_goals_before, other: MatchState.goals[other]}
	var behinds_before := {team: team_behinds_before, other: MatchState.behinds[other]}
	points_before[team] = team_goals_before * MatchState.GOAL_POINTS + team_behinds_before * MatchState.BEHIND_POINTS
	moment["set_shot"] = extra.set_shot
	moment["score_method"] = method
	moment["last_touch"] = extra.last_touch
	if is_instance_valid(touch):
		moment["_t_touch"] = float(_last_touch.t)
	moment.score_before = _scoreline(goals_before, behinds_before, points_before)
	if kicker != null:
		moment.lead = clampf(_t - float(kick.t) + HighlightTable.GOAL_KICK_RUNUP,
			float(moment.lead), HighlightTable.GOAL_MAX_LEAD)
		moment["_t_kick"] = float(kick.t)
		moment["kicker"] = _name_of(kicker)
		moment["kick_distance"] = snappedf(dist, 0.1)
	else:
		moment["kicker"] = null
		moment["kick_distance"] = null
		moment["kick_frame"] = null
	moment.focus = [_players.find(kicker)] if kicker != null else []
	moment.attack_dir = float(direction)
	_queue(moment)


func _on_marked(tier: Tuning.Action, legal_mark: bool, player: PlayerController) -> void:
	if not legal_mark:
		return
	_last_touch = {"player": player, "kind": "mark", "t": _t}
	_set_shot_player = player
	_end_kick()
	_flight = {}
	var opponent := _nearest_opponent(player)
	var contested := opponent != null \
		and opponent.global_position.distance_to(player.global_position) <= HighlightTable.MARK_CONTEST_RADIUS
	var catch_height := 0.0
	for h in _ball_heights:
		catch_height = maxf(catch_height, h)
	var high := catch_height > HighlightTable.MARK_HIGH_FROM
	var direction := 1.0 if player.team == Tuning.Team.HOME else -1.0
	var inside_50 := _field != null and Vector2(_field.goal_line_x(int(direction)) - player.global_position.x,
		player.global_position.z).length() < Tuning.SCORING_ARC_RADIUS
	var score := 0.0
	if contested:
		score += HighlightTable.MARK_CONTESTED
	if tier == Tuning.Action.MARK_AGGRESSIVE:
		score += HighlightTable.MARK_AGGRESSIVE_TIER
	elif tier == Tuning.Action.MARK_RUNNING:
		score += HighlightTable.MARK_RUNNING_TIER
	if high:
		score += HighlightTable.MARK_HIGH_PER_METRE * (catch_height - HighlightTable.MARK_HIGH_FROM)
	if inside_50:
		score += HighlightTable.MARK_INSIDE_50
	_log("mark", player, {"contested": contested})
	var players: Array = [player]
	var roles: Array = ["marker"]
	if contested:
		players.append(opponent)
		roles.append("opponent")
	var moment := _new_moment("mark", _t, score, players, roles, {
		"player": _name_of(player), "opponent": _name_of(opponent) if opponent != null else "",
		"contested": contested, "high": high, "catch_height": catch_height, "inside_50": inside_50,
		"tier": ["safe", "running", "aggressive"][clampi(tier - Tuning.Action.MARK_SAFE, 0, 2)],
	})
	if not moment.is_empty():
		moment["contested"] = contested
		_queue(moment)


func _on_tackle(is_slide: bool, tackler: PlayerController) -> void:
	_log("tackle", tackler)
	var tackled := _nearest_opponent(tackler)
	_evaluating.append({
		"type": "tackle", "_t_event": _t, "tackler": tackler, "tackled": tackled,
		"speed": tackler.velocity.length(), "is_slide": is_slide,
		"facts": {"kind": "slide" if is_slide else "lunge"},
	})


func _on_holding_the_ball(_tackler: PlayerController, tackled: PlayerController) -> void:
	for ev in _evaluating:
		if ev.type == "tackle" and ev.tackled == tackled:
			ev.facts["holding_the_ball"] = true


func _on_bump(bumper: PlayerController, carrier: PlayerController, clean: bool) -> void:
	_log("bump", bumper)
	_evaluating.append({
		"type": "bump", "_t_event": _t, "tackler": bumper, "tackled": carrier,
		"speed": bumper.velocity.length(), "facts": {"clean": clean},
	})


func _on_hit_out(player: PlayerController, connected: bool) -> void:
	if not connected:
		return
	_evaluating.append({
		"type": "ruck", "_t_event": _t, "tackler": player, "tackled": null, "team": int(player.team),
		"facts": {},
	})


## Outcomes that show up just after the event (a sling, a ragdoll, a free
## kick, a gather off a hit-out) are watched for a short window, then the
## moment is scored.
func _update_evaluations() -> void:
	if _chain_team != Tuning.Team.NONE and _t - _chain_last_t > HighlightTable.GENERAL_MAX_GAP:
		_end_chain()
	for i in range(_evaluating.size() - 1, -1, -1):
		var ev := _evaluating[i]
		var tackled: PlayerController = ev.tackled
		if is_instance_valid(tackled):
			match tackled.current_action():
				Tuning.Action.TACKLE_SLING:
					ev.facts["kind"] = "sling"
				Tuning.Action.TACKLE_TAKEDOWN:
					if ev.facts.get("kind") != "sling":
						ev.facts["kind"] = "takedown"
			if tackled.is_ragdolled():
				ev.facts["ragdoll"] = true
		var window := HighlightTable.RUCK_ADVANTAGE_WINDOW if ev.type == "ruck" \
			else HighlightTable.TACKLE_OUTCOME_WINDOW
		if _t - float(ev._t_event) >= window:
			_evaluating.remove_at(i)
			_score_evaluation(ev)


func _score_evaluation(ev: Dictionary) -> void:
	var actor: PlayerController = ev.tackler
	var target: PlayerController = ev.tackled
	var facts: Dictionary = ev.facts
	facts["player"] = _name_of(actor)
	if target != null:
		facts["opponent"] = _name_of(target)
	var score := 0.0
	var roles: Array = []
	match String(ev.type):
		"tackle":
			match String(facts.get("kind", "")):
				"sling":
					score += HighlightTable.TACKLE_SLING
				"takedown":
					score += HighlightTable.TACKLE_TAKEDOWN
			if facts.get("ragdoll", false):
				score += HighlightTable.TACKLE_RAGDOLL
			if facts.get("holding_the_ball", false):
				score += HighlightTable.TACKLE_HOLDING_THE_BALL
			score += HighlightTable.TACKLE_PER_MS * maxf(0.0, float(ev.speed) - HighlightTable.TACKLE_SPEED_FREE)
			facts["speed"] = ev.speed
			roles = ["tackler", "tackled"]
		"bump":
			if facts.get("clean", false):
				score += HighlightTable.BUMP_CLEAN
			if facts.get("ragdoll", false):
				score += HighlightTable.BUMP_RAGDOLL
			roles = ["bumper", "bumped"]
		"ruck":
			if facts.get("to_advantage", false):
				score += HighlightTable.RUCK_TO_ADVANTAGE
			roles = ["ruckman"]
	var players: Array = [actor]
	if target != null:
		players.append(target)
	var moment := _new_moment(String(ev.type), float(ev._t_event), score, players, roles, facts)
	if not moment.is_empty():
		_queue(moment)


# ── Moments ─────────────────────────────────────────────────────────

## A new moment dictionary, or {} if its type is off or it scores under
## HighlightTable.MIN_SCORE. `score` is the bonuses; the base is added here.
func _new_moment(type: String, t_event: float, score: float, players: Array, roles: Array,
		facts: Dictionary) -> Dictionary:
	var spec: Dictionary = HighlightTable.TYPES.get(type, {})
	if spec.is_empty() or not spec.enabled:
		return {}
	var human := ControlMode.controlled_player(Tuning.Team.HOME)
	var involves_human := human != null and players.has(human)
	var total := float(spec.base) + score + (HighlightTable.HUMAN_BONUS if involves_human else 0.0)
	if total < HighlightTable.MIN_SCORE:
		return {}
	var player_rows: Array = []
	var focus: Array = []
	for i in players.size():
		var p: PlayerController = players[i]
		if p == null:
			continue
		player_rows.append({"name": _name_of(p), "team": team_name(p.team),
			"side": "home" if p.team == Tuning.Team.HOME else "away",
			"role": roles[i] if i < roles.size() else "", "human": p == human})
		focus.append(_players.find(p))
	var now := _scoreline(MatchState.goals, MatchState.behinds,
		{Tuning.Team.HOME: MatchState.points(Tuning.Team.HOME), Tuning.Team.AWAY: MatchState.points(Tuning.Team.AWAY)})
	var elapsed := MatchState.quarter_length - clampf(MatchState.seconds_remaining, 0.0, MatchState.quarter_length)
	var moment := {
		"id": _next_id, "type": type, "label": String(spec.label),
		"_t_event": t_event, "lead": float(spec.lead), "out": float(spec.out),
		"highlight_score": snappedf(total, 0.1), "human": involves_human,
		"quarter": MatchState.quarter, "quarter_elapsed_s": snappedf(elapsed, 0.1),
		"match_time_s": snappedf((MatchState.quarter - 1) * MatchState.quarter_length + elapsed, 0.1),
		"players": player_rows, "focus": focus, "facts": facts,
		"attack_dir": 1.0 if players.is_empty() or players[0] == null 			or (players[0] as PlayerController).team == Tuning.Team.HOME else -1.0,
		"score_before": now, "score_after": now, "keep": false,
	}
	_next_id += 1
	return moment


func _queue(moment: Dictionary) -> void:
	for key: String in moment.facts:
		var v: Variant = moment.facts[key]
		if v is float:
			moment.facts[key] = snappedf(v, 0.1)
	moment.caption = HighlightTable.caption(moment)
	_pending.append(moment)


func _scoreline(goals: Dictionary, behinds: Dictionary, points: Dictionary) -> Dictionary:
	var out := {}
	for team: Tuning.Team in [Tuning.Team.HOME, Tuning.Team.AWAY]:
		var key := "home" if team == Tuning.Team.HOME else "away"
		out[key] = "%d.%d (%d)" % [goals[team], behinds[team], points[team]]
		out[key + "_points"] = points[team]
	return out


func _nearest_opponent(player: PlayerController) -> PlayerController:
	var best: PlayerController = null
	var best_d := INF
	for other in _players:
		if other.team == player.team:
			continue
		var d := other.global_position.distance_squared_to(player.global_position)
		if d < best_d:
			best_d = d
			best = other
	return best
