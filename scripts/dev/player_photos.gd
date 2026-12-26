extends Node

## Dev-only (2026-12-24): still photos of players for training a detector. The real
## Full Game (AI against AI, so players run, tackle, mark and kick) seen through a free
## camera that, every few seconds, picks a subject and a lens and saves one JPG: a lone
## player close up, a lone player at mid range, a pack, a wide shot of several, low and
## high lenses, from the front, side and behind. HUD hidden. Nothing here touches the
## game's own camera or settings on disk (Settings are changed in memory only).
##
##   Godot_console.exe --path . --resolution 1920x1080 res://scenes/dev/player_photos.tscn -- \
##       field=park|bush|regional|state [kit=0..7] [count=12] [only=solo_close,solo_mid] \
##       [out=res://highlights/captures/player_images] [seed=1] [interval=3.0] [warm=8.0]
##   (windowed: it needs a GPU. The scene is a positional argument, not --scene.)
##
## kit=N picks the home team's guernsey (KITS below; 0 is the game's own). The away side
## always takes the contrasting preset (TeamKit), so each run is a different pairing of
## colours, which is what a detector needs to see. Settings and the character profile are
## changed in memory only, never saved.
##
## Files are <field>_k<kit>_<nn>_<kind>.jpg in `out`; manifest.json in `out` (appended to, one
## entry per image) records the ground, the shot kind, the lens, and how many players
## are in frame with their rough pixel heights, so a set can be sorted by "one player"
## or "far away" without opening it. The box counts are the tool's own projection of the
## players' bones, not annotations.
##
## A shot is skipped, and another picked, when the subject is not in frame at capture
## time (it ran off while the lens settled) or no player stands at least MIN_HEIGHT_PX tall.

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const JPG_QUALITY := 0.95
const OUT_WIDTH := 1920
const OUT_HEIGHT := 1080
const MIN_HEIGHT_PX := 28.0
## Smallest player, in pixels, an annotator would still box (full-frame kinds).
const ANNOTATE_MIN_PX := 12.0
## Frames between placing the lens and saving, so the render has caught up.
const SETTLE_FRAMES := 3
## Inside this ellipse (a bit tighter than the fence, 91.5 x 76.5 m) a player counts as on
## the field, and the lens may stand anywhere in it.
const FIELD_A := 84.0
const FIELD_B := 70.0
## Where a broadcast lens may stand: south of the pitch, out to just past the fence line.
const BCAST_MAX_X := 112.0
const BCAST_MAX_Z := 94.0

## Home kits: [jersey, shorts, socks] hex, "" for the game's own.
const KITS := [
	["", "", ""],
	["#1f4fb0", "#f0ece0", "#1f4fb0"],
	["#2e8b57", "#1a1a1a", "#2e8b57"],
	["#f2c230", "#1f2d4a", "#f2c230"],
	["#7a1f3d", "#f0ece0", "#7a1f3d"],
	["#e8e8e8", "#222222", "#e8e8e8"],
	["#e05a1c", "#222222", "#e05a1c"],
	["#6a3fa0", "#f0ece0", "#6a3fa0"],
]

## Shot kinds, cycled: [name, group size, distance m (lo, hi), height m (lo, hi), fov, solo?,
## annotatable players wanted in frame (lo, hi)]
const KINDS := [
	["close_single", 1, Vector2(3.4, 5.5), Vector2(1.1, 1.9), Vector2(40, 55)],
	["mid_single", 1, Vector2(9.0, 16.0), Vector2(1.4, 3.5), Vector2(45, 60)],
	["pack_mid", 4, Vector2(14.0, 24.0), Vector2(2.0, 5.0), Vector2(45, 60)],
	["low_single", 1, Vector2(5.0, 9.0), Vector2(0.35, 0.8), Vector2(50, 65)],
	["far_single", 1, Vector2(24.0, 40.0), Vector2(2.0, 6.0), Vector2(35, 50)],
	["wide_group", 6, Vector2(30.0, 55.0), Vector2(5.0, 16.0), Vector2(45, 60)],
	["close_pair", 2, Vector2(6.0, 10.0), Vector2(1.2, 2.5), Vector2(45, 60)],
	["high_single", 1, Vector2(10.0, 20.0), Vector2(9.0, 20.0), Vector2(45, 60)],
	["tele_group", 3, Vector2(35.0, 60.0), Vector2(2.0, 5.0), Vector2(18, 28)],
	["mid_pair", 2, Vector2(12.0, 20.0), Vector2(1.5, 4.0), Vector2(45, 60)],
	["pack_high", 5, Vector2(20.0, 35.0), Vector2(10.0, 24.0), Vector2(45, 60)],
	["close_low_single", 1, Vector2(3.8, 6.0), Vector2(0.4, 0.9), Vector2(45, 60)],
	## Solo kinds: the bearing is searched until this player is the only one in frame
	## (a lens that looks out toward the boundary, away from the pack).
	["solo_close", 1, Vector2(3.6, 6.0), Vector2(1.0, 1.8), Vector2(30, 45), true],
	["solo_mid", 1, Vector2(8.0, 14.0), Vector2(1.3, 3.0), Vector2(28, 40), true],
	## Full-frame kinds (2026-12-26, for annotating quickly): the players fill the frame and
	## the number to label is held to a range. The count is every player with any part of
	## them in frame and at least ANNOTATE_MIN_PX tall, partly cropped ones included, and no
	## umpire may be in frame. The bearing, distance and subject are searched until it fits.
	["full_one", 1, Vector2(3.2, 5.0), Vector2(1.0, 1.8), Vector2(38, 50), false, 1, 1],
	["full_two_three", 2, Vector2(5.0, 9.0), Vector2(1.2, 2.4), Vector2(40, 55), false, 2, 3],
	["full_four_five", 5, Vector2(9.0, 15.0), Vector2(1.5, 3.5), Vector2(42, 58), false, 4, 5],
	## Broadcast kinds (2026-12-26): the lens sits on the south side, high and looking down
	## through a telephoto, as the game's FULL_SIDE rig does (90 m off the centreline, 20 m up),
	## with the same held player count. The lens may stand outside the fence (BCAST_*), so the
	## subject is picked from the north 2/3 of the pitch, where a lens 30-60 m south of it fits.
	## (A shallower 14-20 degree variant at 48-85 m, fov 15-30, was tried: players read well
	## but the frame is mostly empty grass; raise the distances to get it.)
	["bcast_one", 1, Vector2(28.0, 45.0), Vector2(13.0, 22.0), Vector2(20, 30), false, 1, 1, true],
	["bcast_two_three", 2, Vector2(30.0, 50.0), Vector2(14.0, 24.0), Vector2(22, 32), false, 2, 3, true],
	["bcast_four_five", 5, Vector2(36.0, 58.0), Vector2(15.0, 26.0), Vector2(26, 38), false, 4, 5, true],
	## Broadcast-and-crop (2026-12-26): the same high south lens with no count search, then the
	## frame is cropped to a 16:9 window holding exactly N whole players (N cycles 1-5): see
	## _capture_crop(). Quick, because any busy frame has a window that fits, and the crop keeps
	## the broadcast angle. The crop is native pixels (960-1344 wide), never upscaled.
	["bcrop", 6, Vector2(30.0, 50.0), Vector2(13.0, 22.0), Vector2(24, 34), false, 0, 0, true],
]

var _args := {}
var _game: Node
var _camera: BroadcastCamera
var _cam: Camera3D
var _rng := RandomNumberGenerator.new()
var _field := "state"
var _kit := 0
var _out := ""
var _count := 12
var _interval := 3.0
var _warm := 8.0
var _taken := 0
var _kind_index := 0
var _clock := 0.0
var _next_shot := 0.0
var _settle := -1
var _pending: Dictionary = {}
var _manifest: Array = []
var _attempts := 0


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.split("=", true, 1)
		_args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	_field = String(_args.get("field", "state"))
	match _field:
		"park": Settings.field_style = Settings.FieldStyle.CLASSIC
		"bush": Settings.field_style = Settings.FieldStyle.OVAL_1
		"regional": Settings.field_style = Settings.FieldStyle.REGIONAL
		_: Settings.field_style = Settings.FieldStyle.SMALL_STADIUM
	_kit = clampi(int(_args.get("kit", "0")), 0, KITS.size() - 1)
	var kit: Array = KITS[_kit]
	CharacterProfile.jersey_color = kit[0]
	CharacterProfile.shorts_color = kit[1]
	CharacterProfile.socks_color = kit[2]
	_count = int(_args.get("count", "12"))
	_interval = float(_args.get("interval", "3.0"))
	_warm = float(_args.get("warm", "8.0"))
	_rng.seed = int(_args.get("seed", "1")) * 7919 + _field.hash() % 1000 + _kit * 31
	seed(int(_args.get("seed", "1")))
	_out = ProjectSettings.globalize_path(String(_args.get("out", "res://highlights/captures/player_images")))
	DirAccess.make_dir_recursive_absolute(_out)
	var manifest_path := _out.path_join("manifest.json")
	if FileAccess.file_exists(manifest_path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
		if parsed is Array:
			_manifest = parsed
	# Offset the kind rotation per ground so four grounds do not all start on the same shot.
	# Kits 0-3 and 4-7 start half a rotation apart, so two runs on one ground cover all kinds.
	_kind_index = ((_field.hash() % KINDS.size() + KINDS.size()) + (_kit / 4) * (KINDS.size() / 2)) % KINDS.size()
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	Settings.full_game_camera_mode = Settings.FullGameCameraMode.THIRD_PERSON
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	var player := ControlMode.controlled_player(Tuning.Team.HOME)
	var slot: int = (_game.get("_home_players") as Array).find(player)
	player.set_brain(_game.call("_configure_ai_brain", AIBrain.new(), Tuning.Team.HOME, 1.0,
		_game.call("_kickoff_slot", slot, 1.0, Tuning.Team.HOME)))
	_camera = _game.get("_camera") as BroadcastCamera
	_camera.set_mode(BroadcastCamera.Mode.CHASE)
	for layer in _game.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	_cam = Camera3D.new()
	_cam.far = 4000.0
	_cam.near = 0.05
	add_child(_cam)
	_cam.make_current()
	_next_shot = _warm


func _process(delta: float) -> void:
	_clock += delta
	if _taken >= _count:
		_finish()
		return
	if _settle >= 0:
		_settle -= 1
		if _settle == 0:
			_capture()
		return
	if _clock >= _next_shot:
		_place_next()


## The next kind in rotation, or the next whose name is in `only=` when that is given.
func _next_kind() -> Array:
	var only: PackedStringArray = String(_args.get("only", "")).split(",", false)
	for _i in KINDS.size():
		var kind: Array = KINDS[_kind_index % KINDS.size()]
		if only.is_empty() or String(kind[0]) in only:
			return kind
		_kind_index += 1
	return KINDS[0]


func _all_players() -> Array[PlayerController]:
	var out: Array[PlayerController] = []
	for team in [_game.get("_home_players"), _game.get("_away_players")]:
		for p: PlayerController in team:
			if is_instance_valid(p) and _on_field(p.global_position):
				out.append(p)
	return out


func _on_field(p: Vector3) -> bool:
	return pow(p.x / FIELD_A, 2.0) + pow(p.z / FIELD_B, 2.0) < 1.0


## Picks the next subject and puts the lens on it; _capture() saves it SETTLE_FRAMES later.
func _place_next() -> void:
	var players := _all_players()
	if players.size() < 4:
		_next_shot = _clock + 1.0
		return
	var kind: Array = _next_kind()
	_attempts += 1
	# Half the subjects are chosen near the ball, where the contests are; the rest at random.
	var lead: PlayerController
	var is_bcast: bool = kind.size() > 8 and kind[8]
	if is_bcast:
		players = players.filter(func(p: PlayerController) -> bool: return p.global_position.z < 55.0)
		if players.size() < 3:
			_next_shot = _clock + 1.0
			return
	var ball := _camera.ball
	if ball != null and _rng.randf() < 0.5:
		var best := INF
		for p in players:
			var d := p.global_position.distance_to(ball.global_position)
			if d < best + _rng.randf_range(0.0, 8.0):
				best = d
				lead = p
	if lead == null:
		lead = players[_rng.randi_range(0, players.size() - 1)]
	var group: Array[PlayerController] = [lead]
	var want: int = kind[1]
	if want > 1:
		var others := players.duplicate()
		others.erase(lead)
		others.sort_custom(func(a: PlayerController, b: PlayerController) -> bool:
			return a.global_position.distance_squared_to(lead.global_position) \
				< b.global_position.distance_squared_to(lead.global_position))
		for i in mini(want - 1, others.size()):
			group.append(others[i])
	var centre := Vector3.ZERO
	var spread := 0.0
	for p in group:
		centre += p.global_position
	centre /= group.size()
	for p in group:
		spread = maxf(spread, p.global_position.distance_to(centre))
	centre.y += 1.0
	var dist_range: Vector2 = kind[2]
	var dist := _rng.randf_range(dist_range.x, dist_range.y) + spread * 1.2
	var height_range: Vector2 = kind[3]
	var fov := _rng.randf_range((kind[4] as Vector2).x, (kind[4] as Vector2).y)
	# Stratify the bearing so consecutive shots do not all come from one side.
	var bearing := fposmod(float(_taken) * 2.4 + _rng.randf_range(-0.6, 0.6), TAU)
	var solo: bool = kind.size() > 5 and kind[5]
	var want_lo: int = kind[6] if kind.size() > 7 else 0
	var want_hi: int = kind[7] if kind.size() > 7 else 0
	var searched := solo or want_hi > 0
	var bcast: bool = kind.size() > 8 and kind[8]
	var cam_pos := Vector3.ZERO
	var ok := false
	for _try in (72 if want_hi > 0 else (48 if solo else 14)):
		var h := _rng.randf_range(height_range.x, height_range.y)
		if bcast:
			bearing = PI * 0.5 + _rng.randf_range(-0.9, 0.9)     # south of the subject, looking north
		cam_pos = Vector3(centre.x + cos(bearing) * dist, h, centre.z + sin(bearing) * dist)
		var clear := true
		for p in players:
			if Vector2(p.global_position.x - cam_pos.x, p.global_position.z - cam_pos.z).length() < 1.4 \
					and p not in group:
				clear = false
		var lens_ok := (absf(cam_pos.x) < BCAST_MAX_X and cam_pos.z < BCAST_MAX_Z) if bcast else _on_field(cam_pos)
		if lens_ok and clear:
			if not searched:
				ok = true
				break
			_cam.fov = fov
			_cam.global_position = cam_pos
			_cam.look_at(centre, Vector3.UP)
			if want_hi > 0:
				var n := _annotatable()
				if n >= want_lo and n <= want_hi and not _umpire_in_frame():
					ok = true
					break
			else:
				var seen := 0
				for box: Dictionary in _project_players():
					if float(box["h"]) >= MIN_HEIGHT_PX:
						seen += 1
				if seen == 1:
					ok = true
					break
		bearing += 0.5 if searched else 0.7
		if want_hi > 0:
			dist = clampf(dist * _rng.randf_range(0.85, 1.2), dist_range.x, dist_range.y + spread * 1.2)
		elif not solo:
			dist = maxf(dist * 0.9, dist_range.x)
	if not ok:
		_next_shot = _clock + 0.5
		return
	_cam.fov = fov
	_cam.global_position = cam_pos
	_cam.look_at(centre, Vector3.UP)
	_pending = {"kind": kind[0], "solo": solo, "want_lo": want_lo, "want_hi": want_hi, "fov": snappedf(fov, 0.1), "group": group, "bearing": bearing,
		"distance": snappedf(cam_pos.distance_to(centre), 0.1), "height": snappedf(cam_pos.y, 0.1)}
	_settle = SETTLE_FRAMES


func _capture() -> void:
	_settle = -1
	if _pending["kind"] == "bcrop":
		_capture_crop()
		return
	var group: Array = _pending["group"]
	var visible_boxes := _project_players()
	var subject_in_frame := false
	for p: PlayerController in group:
		for b: Dictionary in visible_boxes:
			if b["player"] == p and float(b["h"]) >= MIN_HEIGHT_PX:
				subject_in_frame = true
	if not subject_in_frame:
		# Ran out of frame, or too small: pick again straight away.
		_next_shot = _clock
		return
	if _pending.get("solo", false) and visible_boxes.filter(func(b: Dictionary) -> bool: return float(b["h"]) >= MIN_HEIGHT_PX).size() != 1:
		_next_shot = _clock           # somebody ran into frame while the lens settled
		return
	if int(_pending["want_hi"]) > 0:
		var n := _annotatable()
		if n < int(_pending["want_lo"]) or n > int(_pending["want_hi"]) or _umpire_in_frame():
			_next_shot = _clock        # the count moved while the lens settled
			return
	var name := "%s_k%d_%02d_%s" % [_field, _kit, _taken + 1, _pending["kind"]]
	var path := _out.path_join(name + ".jpg")
	var image := get_viewport().get_texture().get_image()
	# The window comes out a few pixels short of 1920x1080 (title bar), and not always the
	# same few: a uniform size is what a dataset wants. A 2% resize, aspect within 0.1%.
	if image.get_width() != OUT_WIDTH or image.get_height() != OUT_HEIGHT:
		image.resize(OUT_WIDTH, OUT_HEIGHT, Image.INTERPOLATE_LANCZOS)
	image.save_jpg(path, JPG_QUALITY)
	var heights: Array = []
	for b: Dictionary in visible_boxes:
		if float(b["h"]) >= MIN_HEIGHT_PX:
			heights.append(int(b["h"]))
	heights.sort()
	_manifest.append({"file": name + ".jpg", "ground": _field, "home_kit": _kit, "kind": _pending["kind"],
		"width": image.get_width(), "height": image.get_height(), "fov": _pending["fov"],
		"camera_distance_m": _pending["distance"], "camera_height_m": _pending["height"],
		"players_in_frame": heights.size(), "player_heights_px": heights,
		"annotatable_players": _annotatable()})
	print("photo ", path, " players=", heights.size())
	_taken += 1
	_kind_index += 1
	_next_shot = _clock + _interval


## Every on-field player whose head and feet both project into the frame (a little margin),
## with their pixel height. Bones give a tighter height than the capsule; the head bone is a
## joint, so 12 cm is added above it.
func _project_players() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var size := get_viewport().get_visible_rect().size
	for p in _all_players():
		var feet := p.global_position
		var head := p.global_position + Vector3(0.0, 1.85, 0.0)
		if _cam.is_position_behind(feet) or _cam.is_position_behind(head):
			continue
		var f2 := _cam.unproject_position(feet)
		var h2 := _cam.unproject_position(head)
		var margin := 4.0
		if f2.x < margin or f2.x > size.x - margin or h2.x < margin or h2.x > size.x - margin \
				or h2.y < margin or f2.y > size.y - margin:
			continue
		out.append({"player": p, "h": absf(f2.y - h2.y)})
	return out


## Crop mode. Boxes every person in frame (players, and umpires so none sneak in), then looks
## for a 16:9 window, 960-1344 px wide, that holds exactly `target` whole players, with every
## other person entirely outside it (an 8 px margin either way, so nobody is cut by an edge).
func _capture_crop() -> void:
	var image := get_viewport().get_texture().get_image()
	if image.get_width() != OUT_WIDTH or image.get_height() != OUT_HEIGHT:
		image.resize(OUT_WIDTH, OUT_HEIGHT, Image.INTERPOLATE_LANCZOS)
	var vsize := get_viewport().get_visible_rect().size
	var sx := float(OUT_WIDTH) / vsize.x
	var sy := float(OUT_HEIGHT) / vsize.y
	var people: Array[Dictionary] = []
	for team in [_game.get("_home_players"), _game.get("_away_players")]:
		for p: PlayerController in team:
			if is_instance_valid(p):
				_add_person(people, p.global_position, false, sx, sy)
	for u in _game.find_children("*", "Umpire", true, false):
		_add_person(people, (u as Node3D).global_position, true, sx, sy)
	var target: int = [1, 4, 2, 5, 3, 4, 1, 2, 5][(_kit + _taken) % 9]
	var found := false
	var crop := Rect2i()
	var inside := 0
	var anchors: Array[Dictionary] = people.filter(func(q: Dictionary) -> bool: return not q["umpire"])
	for _try in 160:
		if anchors.is_empty():
			break
		var anchor: Dictionary = anchors[_rng.randi_range(0, anchors.size() - 1)]
		var w: int = [960, 1152, 1344][_rng.randi_range(0, 2)]
		var h: int = w * 9 / 16
		var ac: Vector2 = (anchor["rect"] as Rect2).get_center()
		var x0 := clampi(int(ac.x - w * _rng.randf_range(0.2, 0.8)), 0, OUT_WIDTH - w)
		var y0 := clampi(int(ac.y - h * _rng.randf_range(0.2, 0.8)), 0, OUT_HEIGHT - h)
		var win := Rect2(x0, y0, w, h)
		var n := 0
		var clean := true
		for q: Dictionary in people:
			var r: Rect2 = q["rect"]
			if win.grow(-8.0).encloses(r):
				if q["umpire"]:
					clean = false
				else:
					n += 1
			elif win.grow(8.0).intersects(r):
				clean = false
		if clean and n == target:
			found = true
			crop = Rect2i(x0, y0, w, h)
			inside = n
			break
	if not found:
		print("crop miss: people=", people.size(), " target=", target, " anchors=", anchors.size())
		_next_shot = _clock
		return
	var name := "%s_k%d_%02d_bcrop_%dp" % [_field, _kit, _taken + 1, inside]
	var path := _out.path_join(name + ".jpg")
	var cropped := image.get_region(crop)
	cropped.save_jpg(path, JPG_QUALITY)
	_manifest.append({"file": name + ".jpg", "ground": _field, "home_kit": _kit, "kind": "bcrop",
		"width": cropped.get_width(), "height": cropped.get_height(), "fov": _pending["fov"],
		"camera_distance_m": _pending["distance"], "camera_height_m": _pending["height"],
		"annotatable_players": inside, "crop_of_1920x1080": [crop.position.x, crop.position.y]})
	print("photo ", path, " players=", inside)
	_taken += 1
	_kind_index += 1
	_next_shot = _clock + _interval


## Adds one person's screen rectangle (in 1920x1080 pixels) when they are wholly in frame.
func _add_person(into: Array[Dictionary], feet: Vector3, umpire: bool, sx: float, sy: float) -> void:
	var head := feet + Vector3(0.0, 1.85, 0.0)
	if _cam.is_position_behind(feet) or _cam.is_position_behind(head):
		return
	var f2 := _cam.unproject_position(feet)
	var h2 := _cam.unproject_position(head)
	var height := absf(f2.y - h2.y)
	if height < ANNOTATE_MIN_PX:
		return
	var rect := Rect2((f2.x - 0.34 * height) * sx, (minf(f2.y, h2.y) - 0.07 * height) * sy,
		0.68 * height * sx, 1.14 * height * sy)
	if not Rect2(0, 0, OUT_WIDTH, OUT_HEIGHT).intersects(rect):
		return
	into.append({"rect": rect, "umpire": umpire})


## Players an annotator would box: any part of them in frame (a cropped player counts), in
## front of the lens, at least ANNOTATE_MIN_PX tall. Every player on the pitch, not only the
## on-field filter's, since a lens near the boundary can see one just outside it.
func _annotatable() -> int:
	var n := 0
	for team in [_game.get("_home_players"), _game.get("_away_players")]:
		for p: PlayerController in team:
			if is_instance_valid(p) and _body_in_frame(p.global_position):
				n += 1
	return n


func _umpire_in_frame() -> bool:
	for u in _game.find_children("*", "Umpire", true, false):
		if _body_in_frame((u as Node3D).global_position):
			return true
	return false


func _body_in_frame(feet: Vector3) -> bool:
	var head := feet + Vector3(0.0, 1.85, 0.0)
	if _cam.is_position_behind(feet) and _cam.is_position_behind(head):
		return false
	var size := get_viewport().get_visible_rect().size
	var f2 := _cam.unproject_position(feet)
	var h2 := _cam.unproject_position(head)
	if absf(f2.y - h2.y) < ANNOTATE_MIN_PX:
		return false
	# Sample the body from feet to head: any sample on screen (and in front) is "in frame".
	for t in [0.0, 0.25, 0.5, 0.75, 1.0]:
		var pt := feet.lerp(head, t)
		if _cam.is_position_behind(pt):
			continue
		var q := _cam.unproject_position(pt)
		if q.x >= 0.0 and q.x <= size.x and q.y >= 0.0 and q.y <= size.y:
			return true
	return false


func _finish() -> void:
	var f := FileAccess.open(_out.path_join("manifest.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(_manifest, "\t"))
	f.close()
	print("PLAYER_PHOTOS wrote %d images for %s, %d attempts" % [_taken, _field, _attempts])
	get_tree().quit()
