class_name MarkPrompt
extends CanvasLayer

## Madden-style contest prompt: a single coloured button badge — (A) green
## Safe, (X) blue Running/RAC, (Y) yellow Aggressive — floating above the
## human-controlled player's head whenever a mark is live for them, so
## "what do I press right now" reads at a glance instead of living only in
## muscle memory or the key-hint bar at the bottom of the screen. Same
## instantiate-and-assign-fields pattern as KickCrosshair/DebugHud — owned
## and updated by whichever mode has a human-controlled player, not wired
## through autoload state.
##
## Exactly one badge, not one per live tier — an earlier version stacked
## every tier PlayerController.live_mark_prompt() considered "would
## connect if pressed", but Safe's reach always covers Running's narrower
## one and Aggressive's MARK_CONTEST_RANGE is wider again, so nearly every
## live moment showed all three stacked at once. live_mark_prompt() (now
## singular) already picks the one actually relevant tier; this component
## only projects that single answer to screen space and draws it, it never
## re-derives eligibility or re-ranks tiers on its own.
##
## Timing cue (user brief: a loading-circle cue synced to the ball's real
## arrival, not a fixed timer, that "should click Y on a full rotation of
## the circle a little before the ball hits players"): a fixed-radius ring
## around the badge sweeps clockwise from empty to a complete lap as
## PlayerController.mark_timing_offset(ball) — the exact live number the
## real catch resolution grades presses against, not a re-derived copy of
## it — counts down toward each tier's own "press now" instant. A full
## rotation *is* press-now, which reads far more directly as "the loading
## bar just finished, go" than the previous version's shrinking-radius ring
## did. That instant isn't always offset zero: Safe/Running resolve the
## same physics frame as the press, but Aggressive's jump takes a fixed
## ACTION_CONTACT[MARK_AGGRESSIVE] seconds to peak, so its "press now" is
## that far *before* the ball's closest approach — see
## _press_target_offset().
##
## The instant the sweep completes its lap, MarkPrompt fires one rumble
## pulse (Tuning.RUMBLE_MARK_TIMING_CUE) and a brief radius pop of its
## own — a physical "now" cue on top of the visual one, once per live
## window (_ring_completed guards against repeating it every frame the
## ring stays full while the ball's still arriving).
##
## 2026-10-24 playtest pass, three changes:
## * The badge shows the button you pressed. It starts on live_mark_
##   prompt()'s recommendation, then switches to A/X/Y the moment one is
##   pressed and holds it for the rest of that ball's flight, including
##   while A is held and through the Y jump (PlayerController.
##   committed_mark_tier). Before, holding A still showed whatever the
##   recommendation was, often Y, and a Y jump hid the badge entirely.
## * The cue is a ring closing in on the badge, not a sweep: a thick ring
##   starts RING_CLOSE_START_RADIUS out and shrinks onto a faint target
##   ring around the badge, landing on it at press-now. Same countdown
##   (MarkCueModel.cue_time_to_press), drawn bigger and outlined in ink so
##   it reads over grass ("make this easier to see").
## * No mark prompt for an opponent's kick until it is
##   MARK_STAND_MIN_DISTANCE off the boot (live_mark_prompt()). The SMOTHER
##   badge that used to show there is gone (playtest: not wanted).

## Pre-Day-5 W3, the "incoming" cue: the badge used to appear only once
## live_mark_prompt() went live, which needs the ball within reach or
## MARK_CONTEST_RANGE of the player, often with under a second left. Now,
## from the moment a kick's predicted drop at hand height is within
## Tuning.MARK_CUE_INCOMING_RADIUS of the player, a dimmed badge shows with
## the ring already closing on an estimate (_incoming_estimate: the ball's
## gravity-only fall to the hands' height, plus the tier's press target).
## When live_mark_prompt() goes live the badge brightens and the ring
## switches to the real countdown; until that countdown exists (mark_timing_
## offset not yet closing) the ring keeps closing on the estimate, so it
## doesn't vanish at the hand-over. The estimate never fires the rumble or
## the timing assist, and nothing here feeds catch resolution: display only
## (RULES_REFERENCE.md §3).

## In the world (playtest 2026-11-24: "it should feel inside the
## environment, not like a button overlayed; more simple/minimal"): the cue
## is no longer drawn over the picture. The countdown is two rings painted
## on the turf round the player's feet (assets/shaders/mark_cue_ring.
## gdshader): a fixed one in the tier's colour and one closing in across
## the grass, landing on it at press-now. The tier is just its letter,
## floating over the head as a Label3D: no disc, no panel. Both take the
## camera's perspective and lighting depth like the players do. Every
## timing rule above is unchanged: only the drawing moved. The 2D sizes
## below still place the optional timing-assist graph, which stays on
## screen.

## 6T (playtest 2026-11-08, "the X/Y/A marking cue is too large"): every
## size below is scaled by CUE_SCALE, about two-thirds of the old cue. One
## dial so the next "smaller / bigger" note is a one-number change.
const CUE_SCALE := 0.88
const BADGE_RADIUS := 18.0 * CUE_SCALE
const LABEL_SIZE := 17   ## 19 * CUE_SCALE, rounded (a font size is an int)

## Fixed ring radius (no longer animated in/out — see this file's own
## header) and how many seconds of live offset the sweep's full lap spans.
## Purely presentational, so kept local to this file rather than Tuning.gd,
## same precedent as KickTrajectory's own local RING_PULSE_*/DOT_SCALE_*
## constants (that file's cosmetic dials aren't in Tuning either, even
## though the kick itself is heavily Tuning-defined).
const RING_RADIUS := BADGE_RADIUS + 9.0 * CUE_SCALE
## Widened from 1.0 (user report: "improve the quality of the timing cue
## more, start it earlier and have a longer animation") — at 1.0s the sweep
## only had about a second to read and react to before the press-now
## instant, which is a tight ask for a cue that's meant to be teaching
## timing rather than testing reflexes on top of it. A longer lead gives
## the sweep room to start well before the ball is even close and still
## finish its lap at the same honest instant (mark_timing_offset() is
## unchanged — only how much runway the sweep gets to visualise it grew).
const RING_LEAD_TIME := 2.4        ## s of live offset mapped across the closing ring
const RING_THICKNESS := 5.0 * CUE_SCALE
const RING_SEGMENTS := 48
## Where the closing ring starts, at the beginning of the RING_LEAD_TIME
## countdown. It shrinks to RING_RADIUS, landing on the target ring at
## press-now.
const RING_CLOSE_START_RADIUS := RING_RADIUS + 58.0 * CUE_SCALE
const TARGET_RING_THICKNESS := 2.0
const TARGET_RING_ALPHA := 0.55
## Ink outline drawn under the closing ring so it reads over turf.
const RING_OUTLINE_EXTRA := 3.0 * CUE_SCALE
## How dim the incoming cue is: the badge, its target ring and the closing
## ring all draw at this fraction of their live alpha.
const INCOMING_ALPHA := 0.7   ## 0.45 -> 0.7 (playtest 2026-11-18: see the cue early)
## The estimate never lands the ring: "press now" only ever comes from the
## real countdown. A (Y) estimate would otherwise land 0.4 s before the
## ball, often before a press there would register at all (the live cue
## comes up ~0.3 s out, at MARK_CONTEST_RANGE).
const ESTIMATE_MAX_PROGRESS := 0.95

## The in-world cue's sizes, in metres. The fixed ring round the feet, the
## closing ring's starting radius (it lands on the fixed one at press-now),
## the ring's line width, and the flash and completion pops. How high the
## letter floats over the player's origin, and its height. Unplaytested look.
const WORLD_RING_RADIUS := 0.62
const WORLD_RING_START := 2.3
const WORLD_RING_WIDTH := 0.045
const WORLD_FLASH_GROW := 0.30
const WORLD_CUE_GROW := 0.16
const WORLD_RING_LIFT := 0.03          ## above the turf, to beat z-fighting
const WORLD_LETTER_HEIGHT := Tuning.MARK_PROMPT_HEIGHT + 0.28
const WORLD_LETTER_PIXEL := 0.0042     ## m per font pixel: ~0.27 m tall at LABEL_WORLD_SIZE
const LABEL_WORLD_SIZE := 64
const MARK_CUE_SHADER := preload("res://assets/shaders/mark_cue_ring.gdshader")

## Brief post-resolution flash so the result reads as clearly as the
## countdown did — connects directly to the player's own mark_caught/
## mark_missed signals rather than the badge/ring needing any new state
## threaded through from PlayerController. Kept alive through _screen_pos/
## _tier holding their last-live values (see _process()) so the flash is
## actually visible even on the same frame the tier itself goes NONE
## (catching/missing changes player state — is_carrying(), a fresh
## gather_cooldown — which is exactly what makes live_mark_prompt() stop
## recommending anything the instant the outcome lands).
const FLASH_DURATION := 0.30
const FLASH_RING_GROW := 10.0 * CUE_SCALE      ## px the ring briefly pops outward by on a hit

## The completion pop — distinct from FLASH_RING_GROW above (that one is
## the catch/miss *outcome*; this one is "the sweep just finished", before
## the outcome is even known).
const CUE_DURATION := 0.18
const CUE_RING_GROW := 6.0 * CUE_SCALE

var player: PlayerController = null:
	set(value):
		if value == player:
			return
		_disconnect_player()
		player = value
		_connect_player()

var ball: Ball = null

## Which countdown the ring sweeps on — a MarkCueModel.CueSource. Real
## matches get Tuning.MARK_CUE_SOURCE (GATED since 2026-10-24); a dev page
## can set its own instance's without touching matches. See
## MarkCueModel.cue_time_to_press.
var cue_source: int = Tuning.MARK_CUE_SOURCE

## Mark-timing assist (6AF, Tuning's "Mark-timing assist"): -1 follows the
## HUD option and only runs for a human-controlled player, 0 / 1 force it
## off / on (dev tools).
var assist_mode := -1

## The two halves of the cue, each switchable (2026-12-08, "toggle the marking
## cue and the circle timing event so we can work on them"): the tier letter
## over the head, and the closing timing ring on the turf with its rumble
## "now" pulse. -1 follows the HUD options (MARK CUE, TIMING RING); 0 / 1
## force off / on (dev tools). Display only: catch resolution never reads
## either (RULES_REFERENCE.md section 3), so turning them off changes nothing
## about who wins a mark.
var letter_mode := -1
var ring_mode := -1


func _letter_on() -> bool:
	return letter_mode == 1 if letter_mode >= 0 else Settings.hud_on(&"mark_cue_letter")


func _ring_on() -> bool:
	return ring_mode == 1 if ring_mode >= 0 else Settings.hud_on(&"mark_cue_ring")

## Dev tools only (the animation viewer's MARK DELIVERY): show this tier's
## badge (A / X / Y) whenever any tier is live or incoming, instead of the
## one the prompt would pick. NONE (the default) is the normal behaviour.
var forced_tier := Tuning.Action.NONE

## The assist's graph: panel size in px, how far above the ring it floats,
## and the stretch of time it plots either side of the press instant.
const ASSIST_SIZE := Vector2(124.0, 68.0)
const ASSIST_GAP := 10.0
const ASSIST_PAD := 8.0
const ASSIST_SPAN_BEFORE := 1.2   ## s
const ASSIST_SPAN_AFTER := 0.4    ## s
const ASSIST_MIN_TOP := 3.0       ## m: the least height the y axis spans
const ASSIST_SAMPLES := 28
const ASSIST_PANEL := Color(0.165, 0.165, 0.165, 0.86)   ## #2a2a2a
const ASSIST_IN_WINDOW := Color("#8BC896")

## Seconds of game time to the cue's press-now instant (the number the ring
## counts down), NAN while there's nothing to count down to.
var _to_press := NAN
## True while this prompt has Engine.time_scale off 1.0, so it only ever
## puts back what it took.
var _assist_owns_time := false

var _canvas: Control
var _ring_mesh: MeshInstance3D
var _ring_material: ShaderMaterial
var _letter: Label3D
var _tier := Tuning.Action.NONE
var _screen_pos := Vector2.ZERO
var _visible_this_frame := false
var _ring_visible_this_frame := false
var _ring_progress := 0.0   ## 0 = ring just started closing, 1 = on the badge — press now
## The incoming cue is up this frame (and the live one isn't).
var _incoming_this_frame := false
## This frame's ring progress came from _incoming_estimate, not the real
## countdown: no completion rumble off it.
var _ring_from_estimate := false
## _incoming_estimate's answer this frame: seconds to the press instant and
## the tier it expects, or NAN / NONE when no kick is coming down near.
var _estimate_to_press := NAN
var _estimate_tier := Tuning.Action.NONE

## The button pressed during this ball's live window, or NONE until one is.
## Overrides the recommendation for display (see this file's header) and is
## cleared once the window closes.
var _chosen_tier := Tuning.Action.NONE
## True from the first frame live_mark_prompt() goes live until neither it
## nor a committed attempt is left. A held A or an airborne Y only keeps the
## badge up inside an open window, so holding A while a ball is in the air
## somewhere else doesn't conjure a badge.
var _window_open := false

## Guards the completion rumble/pop to firing once per live window, not
## every frame the sweep sits at a full lap waiting for the ball to
## actually arrive. Cleared whenever the prompt goes non-live or the tier
## changes (see _process()).
var _ring_completed := false
var _cue_timer := 0.0

## 0 = no flash, 1 = just caught, -1 = just missed — decays via _flash_timer.
var _flash_sign := 0
var _flash_timer := 0.0


func _ready() -> void:
	layer = 4
	var canvas := Control.new()
	canvas.name = "Badge"
	canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	canvas.draw.connect(_draw_badge.bind(canvas))
	add_child(canvas)
	_canvas = canvas

	# The in-world cue. Top level, so they sit in world space wherever this
	# CanvasLayer is in the tree.
	_ring_material = ShaderMaterial.new()
	_ring_material.shader = MARK_CUE_SHADER
	_ring_mesh = MeshInstance3D.new()
	_ring_mesh.name = "MarkCueRing"
	var quad := PlaneMesh.new()
	var span := (WORLD_RING_START + WORLD_FLASH_GROW + 0.3) * 2.0
	quad.size = Vector2(span, span)
	_ring_mesh.mesh = quad
	_ring_mesh.material_override = _ring_material
	_ring_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ring_mesh.top_level = true
	_ring_mesh.visible = false
	add_child(_ring_mesh)
	_letter = Label3D.new()
	_letter.name = "MarkCueLetter"
	_letter.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_letter.font = SoftBrutalist.font(SoftBrutalist.WEIGHT_HEAVY)
	_letter.font_size = LABEL_WORLD_SIZE
	_letter.pixel_size = WORLD_LETTER_PIXEL
	_letter.outline_size = 12
	_letter.outline_modulate = Color(SoftBrutalist.INK, 0.6)
	_letter.shaded = false
	_letter.double_sided = true
	_letter.top_level = true
	_letter.visible = false
	add_child(_letter)


func _process(delta: float) -> void:
	_flash_timer = maxf(0.0, _flash_timer - delta)
	if _flash_timer <= 0.0:
		_flash_sign = 0
	_cue_timer = maxf(0.0, _cue_timer - delta)

	var previous_tier := _tier
	_ring_visible_this_frame = false
	_ring_from_estimate = false
	_to_press = NAN
	var live_now := false
	var incoming_now := false
	if is_instance_valid(player) and is_instance_valid(ball):
		var camera := player.camera as Camera3D
		if is_instance_valid(camera):
			_incoming_estimate()
			var tier := _display_tier()
			var world := player.global_position + Vector3.UP * Tuning.MARK_PROMPT_HEIGHT
			if tier != Tuning.Action.NONE:
				if not camera.is_position_behind(world):
					# _screen_pos/_tier only update while genuinely live, so
					# they hold their last-live values through the post-
					# resolution flash below even once live_mark_prompt()
					# itself has already gone NONE (see FLASH_DURATION's
					# own comment).
					_screen_pos = camera.unproject_position(world)
					_tier = tier
					live_now = true
					if tier != Tuning.Action.SMOTHER_DIVE:
						_update_ring()
			elif _estimate_tier != Tuning.Action.NONE and _flash_sign == 0 \
					and not camera.is_position_behind(world):
				_screen_pos = camera.unproject_position(world)
				_tier = _estimate_tier
				incoming_now = true
				_ring_from_estimate = true
				_ring_progress = minf(_progress_for(_estimate_to_press), ESTIMATE_MAX_PROGRESS)
	_visible_this_frame = live_now
	_incoming_this_frame = incoming_now
	_update_assist(delta)

	if not live_now or _tier != previous_tier:
		_ring_completed = false
	if _ring_visible_this_frame and not _ring_from_estimate and _ring_progress >= 1.0 \
			and not _ring_completed:
		_ring_completed = true
		_cue_timer = CUE_DURATION
		if _ring_on():
			InputManager.rumble(Tuning.RUMBLE_MARK_TIMING_CUE)

	_update_world()
	_canvas.queue_redraw()


## Places and colours the in-world cue for this frame from the same state
## the 2D badge used to draw from.
func _update_world() -> void:
	var show_live := _visible_this_frame or _flash_sign != 0
	var show_incoming := _incoming_this_frame and not _visible_this_frame and _flash_sign == 0
	if not is_instance_valid(player) or not (show_live or show_incoming):
		_ring_mesh.visible = false
		_letter.visible = false
		return
	var dim := INCOMING_ALPHA if show_incoming else 1.0
	var ring_on := _ring_on()
	var colour := _badge_colour(_tier)
	var target := WORLD_RING_RADIUS
	var target_alpha := TARGET_RING_ALPHA * dim
	var closing := WORLD_RING_START
	var closing_alpha := 0.0
	if _flash_sign != 0:
		colour = _flash_colour()
		target += WORLD_FLASH_GROW * (_flash_timer / FLASH_DURATION)
		target_alpha = _flash_timer / FLASH_DURATION
	else:
		if _cue_timer > 0.0:
			target += WORLD_CUE_GROW * (_cue_timer / CUE_DURATION)
		if ring_on and (_ring_visible_this_frame or show_incoming) and _ring_progress > 0.0:
			if _ring_progress < 1.0:
				closing = lerpf(WORLD_RING_START, WORLD_RING_RADIUS, _ring_progress)
				closing_alpha = clampf(_ring_progress * 4.0, 0.0, 1.0) * dim
			else:
				# Landed: the fixed ring goes solid.
				target_alpha = 1.0
	var feet := player.global_position
	_ring_mesh.global_position = Vector3(feet.x, WORLD_RING_LIFT, feet.z)
	var span := (_ring_mesh.mesh as PlaneMesh).size.x
	_ring_material.set_shader_parameter(&"ring_colour", Color(colour, 1.0))
	_ring_material.set_shader_parameter(&"target_radius", target / span)
	_ring_material.set_shader_parameter(&"target_alpha", target_alpha)
	_ring_material.set_shader_parameter(&"closing_radius", closing / span)
	_ring_material.set_shader_parameter(&"closing_alpha", closing_alpha)
	_ring_material.set_shader_parameter(&"width", WORLD_RING_WIDTH / span)
	# The fixed target ring and the result flash show while either half of the
	# cue is on; the closing ring is the timing event (ring_on).
	_ring_mesh.visible = ring_on or _letter_on()
	_letter.global_position = feet + Vector3.UP * WORLD_LETTER_HEIGHT
	_letter.text = _badge_label(_tier)
	_letter.modulate = Color(colour, dim if _flash_sign == 0 else maxf(target_alpha, 0.4))
	_letter.visible = _letter_on()


## What the badge should show this frame: the pressed (or still-committed)
## tier inside an open mark window, else the recommendation, else NONE.
## (There was a SMOTHER badge too; playtest didn't want it.)
func _display_tier() -> Tuning.Action:
	# The predicted take, not just the first tier live (see
	# PlayerController.prompt_mark_tier: the ring used to finish on (Y)).
	var live := player.prompt_mark_tier(ball)
	var committed := player.committed_mark_tier()
	if forced_tier != Tuning.Action.NONE:
		return forced_tier if live != Tuning.Action.NONE or committed != Tuning.Action.NONE else Tuning.Action.NONE
	if live != Tuning.Action.NONE:
		_window_open = true
	elif committed == Tuning.Action.NONE:
		_window_open = false
		_chosen_tier = Tuning.Action.NONE
	if _window_open:
		if live != Tuning.Action.NONE:
			# Read, not consumed: PlayerController's own buffered reads of
			# the same actions are untouched by this.
			if Input.is_action_just_pressed(&"mark_safe"):
				_chosen_tier = Tuning.Action.MARK_SAFE
			elif Input.is_action_just_pressed(&"mark_running"):
				_chosen_tier = Tuning.Action.MARK_RUNNING
			elif Input.is_action_just_pressed(&"mark_aggressive"):
				_chosen_tier = Tuning.Action.MARK_AGGRESSIVE
		if committed != Tuning.Action.NONE:
			_chosen_tier = committed
		return _chosen_tier if _chosen_tier != Tuning.Action.NONE else live
	return Tuning.Action.NONE


## Aggressive's catch resolves ACTION_CONTACT[MARK_AGGRESSIVE] seconds
## *after* the jump is committed (see PlayerController._resolve_aggressive_
## mark), so the moment worth pressing at is that far before the ball's
## own closest-approach instant, not at it — jump early enough that the
## fixed-length rise lands you there. A Running tap opens a catch window
## (Tuning.MARK_RUNNING_CATCH_WINDOW), so its best press is a little ahead
## of the ball: MARK_RUNNING_CUE_LEAD, which leaves a press either side of
## the ring's close inside the window. Safe is held, so offset zero.
## Same targets as MarkCueModel.press_target.
func _press_target_offset(tier: Tuning.Action) -> float:
	return MarkCueModel.press_target(tier)


## Only ever called from _process() while `tier` is already known live —
## no redundant re-checks here. `_tier` has already been updated to the
## current live tier by the caller before this runs.
##
## Always marks the ring visible once live — it used to bail out (leaving
## the ring hidden) whenever mark_timing_offset() reported "not
## meaningfully closing yet" (early in the ball's flight, before real
## closing speed builds — see that function's own comment) or "past peak"
## (right at the tail of a live window). That made the ring's first
## appearance a hard pop-in sometime *after* the badge had already been
## showing alone, and — since closing_speed can wobble across that
## MARK_TIMING_MIN_CLOSING_SPEED threshold for a frame or two right around
## a trajectory's apex — could flicker the ring on/off before it settled.
## Reported as "shows static, flickers away, then reappears with the
## timing cue" instead of one continuous cue. Now the ring is part of the
## same live moment as the badge from frame one, just sitting at progress
## 0 (a zero-length arc — effectively invisible, but never toggled off)
## until there's a real countdown to show, so there's no separate
## hide-then-show step left to flicker.
func _update_ring() -> void:
	_ring_visible_this_frame = true
	# `_tier` (updated by the caller just before this runs — see this
	# function's own doc comment) scopes the "basically here" arrived-
	# radius to the tier actually live right now, same as every resolution
	# call site does — see mark_timing_offset()'s own comment for why a
	# generic/tier-agnostic radius drew the ring's own "press now" instant
	# too early for Running.
	#
	# The countdown itself comes from MarkCueModel.cue_time_to_press. Under
	# the ANALYTIC source that's this ring's original arithmetic, unchanged:
	# _press_target_offset(_tier) - mark_timing_offset(), with NAN on the
	# not-closing sentinel.
	var to_press := MarkCueModel.cue_time_to_press(player, ball, _tier, cue_source)
	_to_press = to_press
	if is_nan(to_press):
		# Nothing meaningful to count down yet. If the incoming estimate is
		# running, keep closing on it so the ring doesn't drop back to empty
		# at the hand-over from the incoming cue (no rumble off it).
		if not is_nan(_estimate_to_press):
			_ring_progress = minf(_progress_for(_estimate_to_press), ESTIMATE_MAX_PROGRESS)
			_ring_from_estimate = true
		else:
			_ring_progress = 0.0
		return
	_ring_progress = _progress_for(to_press)


## 0 at the start of the countdown window, 1 (ring on the badge) right at
## the press-now instant.
func _progress_for(to_press: float) -> float:
	return clampf(1.0 - to_press / RING_LEAD_TIME, 0.0, 1.0)


## The incoming cue's estimate (see this file's header): sets
## _estimate_to_press / _estimate_tier, or NAN / NONE. A live kick (not the
## player's own) whose gravity-only fall reaches the hands' height on the
## way down within Tuning.MARK_CUE_INCOMING_RADIUS of the player, on the
## ground plane. The tier is the take prompt_mark_tier() would most likely
## settle on: (Y) with an opponent within MARK_CONTEST_RANGE of that drop,
## else (A). An opponent's kick still within MARK_STAND_MIN_DISTANCE of the
## boot shows nothing to the player standing by the kicker (the man on the
## mark: same reason live_mark_prompt() holds off there).
func _incoming_estimate() -> void:
	_estimate_to_press = NAN
	_estimate_tier = Tuning.Action.NONE
	if ball.is_held or not ball.is_kick_flight() or player.is_carrying() \
			or player.is_ragdolled() or ball.last_disposer() == player:
		return
	var to_player := ball.global_position - player.global_position
	to_player.y = 0.0
	if ball.kick_team() != player.team and ball.kick_team() != Tuning.Team.NONE \
			and ball.distance_since_launch() < Tuning.MARK_STAND_MIN_DISTANCE \
			and to_player.length() < Tuning.MARK_STAND_MIN_DISTANCE:
		return
	var hands := player.catch_point_position().y
	var y0 := ball.global_position.y
	var vy := ball.linear_velocity.y
	var through := vy * vy + 2.0 * Tuning.GRAVITY * (y0 - hands)
	if through < 0.0:
		return
	var t_down := (vy + sqrt(through)) / Tuning.GRAVITY
	if t_down <= 0.0:
		return
	var drop := ball.global_position + Vector3(ball.linear_velocity.x, 0.0, ball.linear_velocity.z) * t_down
	var to_drop := drop - player.global_position
	to_drop.y = 0.0
	if to_drop.length() > Tuning.MARK_CUE_INCOMING_RADIUS:
		return
	drop.y = player.global_position.y
	var tier := Tuning.Action.MARK_SAFE
	if SpatialQuery.nearest_opponent_distance(player, drop) <= Tuning.MARK_CONTEST_RANGE:
		tier = Tuning.Action.MARK_AGGRESSIVE
	if forced_tier != Tuning.Action.NONE:
		tier = forced_tier
	_estimate_tier = tier
	_estimate_to_press = t_down + _press_target_offset(tier)


func _draw_badge(canvas: Control) -> void:
	# The cue itself is in the world now (_update_world); the canvas only
	# carries the optional timing-assist graph.
	_draw_assist(canvas)


# ── Mark-timing assist (6AF) ─────────────────────────────────────────

func _assist_on() -> bool:
	if assist_mode >= 0:
		return assist_mode == 1
	return Settings.hud_on(&"mark_assist") and is_instance_valid(player) \
		and player.brain() is HumanBrain


## Slows the game around the press instant and lets it back up after. The
## ease runs on real time (delta is already scaled, so it's divided back).
func _update_assist(delta: float) -> void:
	var want := 1.0
	if _visible_this_frame and _ring_visible_this_frame and not is_nan(_to_press) \
			and _assist_on() \
			and _to_press <= Tuning.MARK_ASSIST_SLOW_LEAD \
			and _to_press >= -Tuning.MARK_ASSIST_SLOW_AFTER \
			and player.committed_mark_tier() != Tuning.Action.MARK_AGGRESSIVE:
		want = Tuning.MARK_ASSIST_TIME_SCALE
	if not _assist_owns_time and want >= 1.0:
		return
	_assist_owns_time = true
	var real_delta := delta / maxf(Engine.time_scale, 0.01)
	var rate := (1.0 - Tuning.MARK_ASSIST_TIME_SCALE) / Tuning.MARK_ASSIST_EASE
	Engine.time_scale = move_toward(Engine.time_scale, want, rate * real_delta)
	if want >= 1.0 and Engine.time_scale >= 0.999:
		_release_time()


func _release_time() -> void:
	if _assist_owns_time:
		Engine.time_scale = 1.0
		_assist_owns_time = false


## A pause, or the match ending mid slow-down, mustn't leave the menus
## running at 0.4x.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PAUSED or what == NOTIFICATION_EXIT_TREE:
		_release_time()


## The graph: time along x (the press instant ASSIST_SPAN_BEFORE in from the
## left), the ball's height up y. The curve is the ball's flight from where
## it is now under gravity alone; the window sits on the curve at the press
## instant, and the dot is the ball, now.
func _draw_assist(canvas: Control) -> void:
	if not _visible_this_frame or not _ring_visible_this_frame or is_nan(_to_press) \
			or not _assist_on() or not is_instance_valid(ball):
		return
	var top_left := _screen_pos + Vector2(-ASSIST_SIZE.x * 0.5,
		-(RING_CLOSE_START_RADIUS + ASSIST_GAP + ASSIST_SIZE.y))
	top_left.y = maxf(top_left.y, 8.0)
	var panel := Rect2(top_left, ASSIST_SIZE)
	canvas.draw_rect(panel, ASSIST_PANEL)
	var plot := panel.grow(-ASSIST_PAD)
	var axis := Color(SoftBrutalist.PANEL, 0.55)
	canvas.draw_line(plot.position, Vector2(plot.position.x, plot.end.y), axis, 1.0)
	canvas.draw_line(Vector2(plot.position.x, plot.end.y), plot.end, axis, 1.0)

	var span := ASSIST_SPAN_BEFORE + ASSIST_SPAN_AFTER
	var heights := PackedFloat32Array()
	var top := ASSIST_MIN_TOP
	for i in ASSIST_SAMPLES + 1:
		# t: seconds from the press instant; ahead: seconds from now.
		var t := -ASSIST_SPAN_BEFORE + span * float(i) / ASSIST_SAMPLES
		heights.append(_assist_height(t + _to_press))
		top = maxf(top, heights[i])
	var curve := PackedVector2Array()
	for i in ASSIST_SAMPLES + 1:
		curve.append(Vector2(plot.position.x + plot.size.x * float(i) / ASSIST_SAMPLES,
			plot.end.y - plot.size.y * heights[i] / top))
	canvas.draw_polyline(curve, Color(SoftBrutalist.PANEL, 0.8), 1.5, true)

	var per_second := plot.size.x / span
	var press_x := plot.position.x + ASSIST_SPAN_BEFORE * per_second
	var press_y := plot.end.y - plot.size.y * _assist_height(_to_press) / top
	var in_window := absf(_to_press) <= Tuning.MARK_ASSIST_WINDOW
	var window_colour := ASSIST_IN_WINDOW if in_window else _badge_colour(_tier)
	var window := Rect2(press_x - Tuning.MARK_ASSIST_WINDOW * per_second, press_y - 9.0,
		2.0 * Tuning.MARK_ASSIST_WINDOW * per_second, 18.0).intersection(plot.grow(2.0))
	canvas.draw_rect(window, Color(window_colour, 0.25))
	canvas.draw_rect(window, window_colour, false, 2.0)

	var ball_x := clampf(press_x - _to_press * per_second, plot.position.x, plot.end.x)
	var ball_y := plot.end.y - plot.size.y * _assist_height(0.0) / top
	canvas.draw_circle(Vector2(ball_x, ball_y), 3.5,
		ASSIST_IN_WINDOW if in_window else SoftBrutalist.PANEL)


## The ball's height `ahead` seconds from now (negative: back along the
## same arc), gravity only.
func _assist_height(ahead: float) -> float:
	return maxf(0.0, ball.global_position.y + ball.linear_velocity.y * ahead
		- 0.5 * Tuning.GRAVITY * ahead * ahead)


func _flash_colour() -> Color:
	# No dedicated fail/red anywhere in this palette (soft_brutalist.gd) —
	# a muted grey reads as "missed" without introducing a colour the rest
	# of the UI never uses elsewhere.
	return SoftBrutalist.ACCENT_SECONDARY if _flash_sign > 0 else SoftBrutalist.MUTED


func _badge_colour(tier: Tuning.Action) -> Color:
	match tier:
		Tuning.Action.MARK_RUNNING:
			return SoftBrutalist.BUTTON_X
		Tuning.Action.MARK_AGGRESSIVE:
			return SoftBrutalist.BUTTON_Y
		_:
			return SoftBrutalist.BUTTON_A


func _badge_label(tier: Tuning.Action) -> String:
	match tier:
		Tuning.Action.MARK_RUNNING:
			return "X"
		Tuning.Action.MARK_AGGRESSIVE:
			return "Y"
		_:
			return "A"


func _on_mark_caught(_tier: Tuning.Action, _legal_mark: bool) -> void:
	_flash_sign = 1
	_flash_timer = FLASH_DURATION


func _on_mark_missed(_tier: Tuning.Action) -> void:
	_flash_sign = -1
	_flash_timer = FLASH_DURATION


func _connect_player() -> void:
	if not is_instance_valid(player):
		return
	if not player.mark_caught.is_connected(_on_mark_caught):
		player.mark_caught.connect(_on_mark_caught)
	if not player.mark_missed.is_connected(_on_mark_missed):
		player.mark_missed.connect(_on_mark_missed)


func _disconnect_player() -> void:
	if not is_instance_valid(player):
		return
	if player.mark_caught.is_connected(_on_mark_caught):
		player.mark_caught.disconnect(_on_mark_caught)
	if player.mark_missed.is_connected(_on_mark_missed):
		player.mark_missed.disconnect(_on_mark_missed)
