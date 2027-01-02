class_name ReplayClip
extends RefCounted

## One highlight's recorded footage: what every body on the ground looked
## like, HighlightTable.RECORD_FPS times a second, for a few seconds either side
## of the moment.
## Not a re-simulation. Jolt contacts, ragdolls and AI timing don't replay
## bit-identically over a match (docs/LESSONS.md), so the recorder saves
## poses, and playback writes them onto puppet rigs (ReplayStage).
##
## `meta` describes the bodies once (model, kit, scale, bone count, which
## bones carry a position as well as a rotation); each frame is a packed
## byte buffer:
##
##   header   clock f32 (seconds left in the quarter), quarter u8,
##            home goals u8, home behinds u8, away goals u8, away behinds u8
##   ball     position 3×f32, rotation 4×i16
##   body ×N  root position 3×f32, root rotation 4×i16,
##            bone rotations bones×4×i16, positioned bones pos_bones×3×f32
##
## Rotations are unit quaternions stored as int16 (×32767): about 1e-4
## rad of error, well under anything visible. A .replay file is
## `store_var(meta)` then each frame as `store_32(size)` + bytes.
##
## Older recordings (no `meta.sampling`, 2026-12-31): 30 fps in name, sampled
## unevenly (`times`, from match.json), and a body its animation LOD skipped has
## the same bytes for several frames. `keys_around` finds the real keys either
## side of such a stretch for ReplayStage to interpolate between.

const VERSION := 1
const QUAT_SCALE := 32767.0

var meta: Dictionary = {}
var frames: Array[PackedByteArray] = []
## Each frame's recorded time (s), for a recording that wasn't sampled evenly
## and whose match.json says when each frame was taken. Empty: frame i is at
## i / fps.
var times := PackedFloat64Array()
## keys_around()'s last answer per body.
var _spans := {}
## pose_keys()'s, the same.
var _pose_spans := {}


func frame_count() -> int:
	return frames.size()


func fps() -> float:
	return float(meta.get("fps", HighlightTable.RECORD_FPS))


func duration() -> float:
	return maxf(0.0, time_of(frames.size() - 1))


## Sampled on an exact grid, every body fresh: nothing to fill or resample.
func even() -> bool:
	return String(meta.get("sampling", "")) == "even"


## Seconds from the first frame to frame `index`.
func time_of(index: int) -> float:
	if times.size() != frames.size() or times.is_empty():
		return float(index) / fps()
	return times[clampi(index, 0, times.size() - 1)] - times[0]


## The (fractional) frame at `t` seconds from the first.
func frame_at(t: float) -> float:
	var last := float(maxi(frames.size() - 1, 0))
	if times.size() != frames.size() or times.is_empty():
		return clampf(t * fps(), 0.0, last)
	var at := times[0] + t
	var i := times.bsearch(at, false) - 1
	if i < 0:
		return 0.0
	if i >= times.size() - 1:
		return last
	var span := times[i + 1] - times[i]
	return float(i) + (clampf((at - times[i]) / span, 0.0, 1.0) if span > 0.0 else 0.0)


## The frames to pose body `body` from when showing somewhere between frame
## `index` and the next: normally those two. In a stale stretch (the same bytes
## frame after frame), the frame where it began and the first that differs.
## Identical for longer than STALE_FILL_MAX_S is a body standing still.
func keys_around(index: int, body: int) -> Vector2i:
	var last := frames.size() - 1
	var next := mini(index + 1, last)
	if even():
		return Vector2i(index, next)
	# Every frame of a filled stretch has the same answer.
	var held: Vector2i = _spans.get(body, Vector2i(-1, -1))
	if index >= held.x and index < held.y:
		return held
	var most := ceili(HighlightTable.STALE_FILL_MAX_S * fps()) + 1
	var left := index
	while left > 0 and index - left < most and _same_body(left - 1, left, body):
		left -= 1
	var right := next
	while right < last and right - index < most and _same_body(right, index, body):
		right += 1
	var span := time_of(right) - time_of(left)
	var moved := body_position(left, body).distance_to(body_position(right, body))
	if span > HighlightTable.STALE_FILL_MAX_S or (moved > HighlightRecorder.TELEPORT
			and moved > span * HighlightTable.STALE_FILL_TOP_SPEED):
		return Vector2i(index, next)
	_spans[body] = Vector2i(left, right)
	return Vector2i(left, right)


## The frames to take body `body`'s bones from at frame `index`. Where it stands
## is fresh in every frame of an even recording, but a far body's bones are
## only as fresh as its animation LOD drew them (meta `lod_poses`): a held pose
## is blended from where the hold began to the first frame that differs. Any
## other recording answers as keys_around does.
func pose_keys(index: int, body: int) -> Vector2i:
	if not bool(meta.get("lod_poses", false)):
		return keys_around(index, body)
	var last := frames.size() - 1
	var next := mini(index + 1, last)
	var held: Vector2i = _pose_spans.get(body, Vector2i(-1, -1))
	if index >= held.x and index < held.y:
		return held
	var most := ceili(HighlightTable.LOD_FILL_MAX_S * fps()) + 1
	var left := index
	while left > 0 and index - left < most and _same_pose(left - 1, left, body):
		left -= 1
	var right := next
	while right < last and right - index < most and _same_pose(right, index, body):
		right += 1
	var span := time_of(right) - time_of(left)
	if span > HighlightTable.LOD_FILL_MAX_S \
			or body_position(left, body).distance_to(body_position(right, body)) > HighlightRecorder.TELEPORT:
		return Vector2i(index, next)
	_pose_spans[body] = Vector2i(left, right)
	return Vector2i(left, right)


## The bones alone: a body's block starts with where it is (3×f32) and which way
## it faces (4×i16).
func _same_pose(a: int, b: int, body: int) -> bool:
	var at := _offset_of(body)
	var end := at + _body_size(body)
	return frames[a].slice(at + 20, end) == frames[b].slice(at + 20, end)


func _same_body(a: int, b: int, body: int) -> bool:
	var at := _offset_of(body)
	var end := at + _body_size(body)
	return frames[a].slice(at, end) == frames[b].slice(at, end)


func _body_size(body: int) -> int:
	var entry: Dictionary = meta.bodies[body]
	return 12 + 8 + int(entry.bones) * 8 + (entry.pos_bones as Array).size() * 12


## Where body `body` is shown in frame `index` (its position, or in a stale
## stretch the place between the keys either side).
func position_at(index: int, body: int) -> Vector3:
	var i := clampi(index, 0, frames.size() - 1)
	var keys := keys_around(i, body)
	if keys.x == i:
		return body_position(i, body)
	var span := time_of(keys.y) - time_of(keys.x)
	var w := clampf((time_of(i) - time_of(keys.x)) / span, 0.0, 1.0) if span > 0.0 else 0.0
	return body_position(keys.x, body).lerp(body_position(keys.y, body), w)


func save(path: String) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	var header := meta.duplicate(true)
	header["version"] = VERSION
	header["frame_count"] = frames.size()
	file.store_var(header)
	for frame in frames:
		file.store_32(frame.size())
		file.store_buffer(frame)
	file.close()
	return OK


static func load_file(path: String) -> ReplayClip:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return null
	var clip := ReplayClip.new()
	clip.meta = file.get_var()
	var count := int(clip.meta.get("frame_count", 0))
	if count < 0:
		# A full-match recording, written as it played: frames to the end.
		while file.get_position() + 4 <= file.get_length():
			clip.frames.append(file.get_buffer(file.get_32()))
	else:
		for i in count:
			clip.frames.append(file.get_buffer(file.get_32()))
	file.close()
	return clip


# ── Packing helpers (shared by the recorder and the stage) ──────────

static func put_vec3(buf: StreamPeerBuffer, v: Vector3) -> void:
	buf.put_float(v.x)
	buf.put_float(v.y)
	buf.put_float(v.z)


static func get_vec3(buf: StreamPeerBuffer) -> Vector3:
	var x := buf.get_float()
	var y := buf.get_float()
	return Vector3(x, y, buf.get_float())


static func put_quat(buf: StreamPeerBuffer, q: Quaternion) -> void:
	# One hemisphere, so interpolating two frames never takes the long way.
	if q.w < 0.0:
		q = -q
	buf.put_16(int(round(clampf(q.x, -1.0, 1.0) * QUAT_SCALE)))
	buf.put_16(int(round(clampf(q.y, -1.0, 1.0) * QUAT_SCALE)))
	buf.put_16(int(round(clampf(q.z, -1.0, 1.0) * QUAT_SCALE)))
	buf.put_16(int(round(clampf(q.w, -1.0, 1.0) * QUAT_SCALE)))


static func get_quat(buf: StreamPeerBuffer) -> Quaternion:
	var x := buf.get_16() / QUAT_SCALE
	var y := buf.get_16() / QUAT_SCALE
	var z := buf.get_16() / QUAT_SCALE
	var q := Quaternion(x, y, z, buf.get_16() / QUAT_SCALE)
	return q.normalized() if q.length_squared() > 0.0001 else Quaternion.IDENTITY


## Cheap reads straight from a frame's bytes, for code that wants one body's
## position or the ball every frame of a clip (the third-person camera, the
## goal camera's hold) without decoding all ~40 skeletons.
const HEADER_BYTES := 9            ## clock f32 + quarter, 4 score bytes
const BALL_BYTES := 20             ## position 3×f32 + rotation 4×i16

var _body_offsets := PackedInt32Array()


func _offset_of(body: int) -> int:
	if _body_offsets.is_empty():
		var at := HEADER_BYTES + BALL_BYTES
		for entry: Dictionary in meta.bodies:
			_body_offsets.append(at)
			at += 12 + 8 + int(entry.bones) * 8 + (entry.pos_bones as Array).size() * 12
	return _body_offsets[body]


func ball_position(index: int) -> Vector3:
	var buf := frames[clampi(index, 0, frames.size() - 1)]
	return Vector3(buf.decode_float(HEADER_BYTES), buf.decode_float(HEADER_BYTES + 4),
		buf.decode_float(HEADER_BYTES + 8))


func ball_rotation(index: int) -> Quaternion:
	var buf := frames[clampi(index, 0, frames.size() - 1)]
	var at := HEADER_BYTES + 12
	var q := Quaternion(buf.decode_s16(at) / QUAT_SCALE, buf.decode_s16(at + 2) / QUAT_SCALE,
		buf.decode_s16(at + 4) / QUAT_SCALE, buf.decode_s16(at + 6) / QUAT_SCALE)
	return q.normalized() if q.length_squared() > 0.0001 else Quaternion.IDENTITY


func body_position(index: int, body: int) -> Vector3:
	var buf := frames[clampi(index, 0, frames.size() - 1)]
	var at := _offset_of(body)
	return Vector3(buf.decode_float(at), buf.decode_float(at + 4), buf.decode_float(at + 8))


## Which way body `body` faces in frame `index` (its -Z, the way HumanoidRig
## looks), as a world vector.
func body_facing(index: int, body: int) -> Vector3:
	var buf := frames[clampi(index, 0, frames.size() - 1)]
	var at := _offset_of(body) + 12
	var q := Quaternion(buf.decode_s16(at) / QUAT_SCALE, buf.decode_s16(at + 2) / QUAT_SCALE,
		buf.decode_s16(at + 4) / QUAT_SCALE, buf.decode_s16(at + 6) / QUAT_SCALE)
	if q.length_squared() < 0.0001:
		return Vector3.FORWARD
	return q.normalized() * Vector3.FORWARD


## Decodes frame `index` into plain arrays:
## {clock, quarter, goals:[hg,hb,ag,ab], ball_pos, ball_rot,
##  bodies:[{pos, rot, bones: Array[Quaternion], bone_pos: Array[Vector3]}]}
func decode(index: int) -> Dictionary:
	var buf := StreamPeerBuffer.new()
	buf.data_array = frames[clampi(index, 0, frames.size() - 1)]
	var out := {}
	out.clock = buf.get_float()
	out.quarter = buf.get_u8()
	out.goals = [buf.get_u8(), buf.get_u8(), buf.get_u8(), buf.get_u8()]
	out.ball_pos = get_vec3(buf)
	out.ball_rot = get_quat(buf)
	var bodies: Array = []
	if bool(meta.get("lod_poses", false)):
		for i in (meta.bodies as Array).size():
			bodies.append(decode_body(index, i))
	else:
		for body: Dictionary in meta.bodies:
			bodies.append(_get_body(buf, body))
	out.bodies = bodies
	return out


## One body of frame `index`: {pos, rot, bones: Array[Quaternion],
## bone_pos: Array[Vector3]}. Bones the LOD held are blended here (pose_keys),
## so every reader gets them, not only ReplayStage.
func decode_body(index: int, body: int) -> Dictionary:
	var out := _read_body(index, body)
	if not bool(meta.get("lod_poses", false)):
		return out
	var at := clampi(index, 0, frames.size() - 1)
	var keys := pose_keys(at, body)
	var span := time_of(keys.y) - time_of(keys.x)
	var w := clampf((time_of(at) - time_of(keys.x)) / span, 0.0, 1.0) if span > 0.0 else 0.0
	if w <= 0.0:
		return out
	var a := _read_body(keys.x, body)
	var b := _read_body(keys.y, body)
	var bones: Array[Quaternion] = out.bones
	for i in bones.size():
		bones[i] = (a.bones[i] as Quaternion).slerp(b.bones[i], w)
	var bone_pos: Array[Vector3] = out.bone_pos
	for i in bone_pos.size():
		bone_pos[i] = (a.bone_pos[i] as Vector3).lerp(b.bone_pos[i], w)
	return out


func _read_body(index: int, body: int) -> Dictionary:
	var buf := StreamPeerBuffer.new()
	buf.data_array = frames[clampi(index, 0, frames.size() - 1)]
	buf.seek(_offset_of(body))
	return _get_body(buf, meta.bodies[body])


static func _get_body(buf: StreamPeerBuffer, body: Dictionary) -> Dictionary:
	var entry := {}
	entry.pos = get_vec3(buf)
	entry.rot = get_quat(buf)
	var bones: Array[Quaternion] = []
	for b in int(body.bones):
		bones.append(get_quat(buf))
	entry.bones = bones
	var bone_pos: Array[Vector3] = []
	for b in (body.pos_bones as Array).size():
		bone_pos.append(get_vec3(buf))
	entry.bone_pos = bone_pos
	return entry
