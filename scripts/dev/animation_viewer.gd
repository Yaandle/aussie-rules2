class_name AnimationViewer
extends Node3D

## Dev-only viewer for the placeholder animation set (FEATURE_AUDIT.md (archived)
## "unbuilt but planned" tooling): a bare HumanoidRig driven by the real
## AnimationTree, standing still, with buttons to force each locomotion
## blend point and fire each discrete action clip in isolation. Not reachable
## from the main menu — open scenes/dev/animation_viewer.tscn directly in the
## editor and press F6, same precedent as scenes/main.tscn's own sandbox.
##
## Locomotion is previewed "on the spot" by driving PlayerAnimation's blend
## space directly rather than moving a CharacterBody3D — the locomotion
## clips only ever write hip bob + joint rotation tracks (see
## player_animation.gd's own "NOT YET WIRED: root motion" note), so nothing
## about the rig's own position needs to change for a gait to read.
##
## Deliberately shows only what has a real clip. Spoil stays a pure physics
## reaction today (knockback — see PlayerController._try_spoil) with no
## AnimationTree state behind it (and no Tuning.Action of its own to hang
## one on); player_animation.gd's ACTION_STATES map is the source of truth
## for which Tuning.Action values actually animate. It shows as a disabled
## button here rather than being left out silently, so this screen stays an
## honest map of what exists versus what's still physics-only.
##
## Every tackle-family clip (TACKLED, TACKLE_GRAB, TACKLE_HELD, TACKLE_
## TAKEDOWN, KNOCKED_BACK, SMOTHERED, SMOTHER_DIVE) is an OUTCOME of a real
## contest, not a canned pose — none of them have their own button in the
## plain ACTIONS list below. Instead the CONTESTS
## group spawns a second, real PlayerController (design brief: "if I select
## the tackle features just generate another character in and run the
## simulation of the player doing the action") and runs a short, fixed,
## non-interactive scripted approach through the same real gameplay code
## every contest resolves through in a match (_resolve_tackle_contact,
## _try_bump_contact, _try_smother_contact) — not a simplified stand-in.
## This replaces the previous pass's free-roam "Tackle Sandbox" mode
## entirely (full field, switch_player, live human input) — deliberately
## removed per direct feedback: this screen is a fixed preview you click and
## watch, the same shape as every other button here, not a second thing to
## learn how to drive.
##
## The SEQUENCES group (same column as CONTESTS) covers the motions that
## aren't a single clip and aren't an opponent contest either: a bounce on
## the run (carrier + real ball, driven into the turf and re-gathered), the
## walk-back off a legal mark (Tuning.MARK_RETREAT_*, run_back blend while
## facing stays downfield), and the field Umpire's ball-up throw-up (its own
## rig and hand-posed crouch/wind/toss — see umpire.gd — with a real Ball
## riding the grip then launched at Tuning.BALL_UP_TOSS_SPEED, the same
## release FullGame._begin_ruck_contest performs). All run through the real
## gameplay code, same as the contests.
##
## MARK DELIVERY (CONTESTS tab, under APPROACH): a real kick-flight Ball
## delivered to a real, scripted PlayerController (B) from a chosen bearing,
## arriving at a chosen height, with B running at a chosen speed and an
## optional opponent standing at B's shoulder — then the real marking code
## (_update_aerial_contest, mark_timing_offset, the tier reach tests) decides
## the catch, and PlayerAnimation picks the situational variant from it.
## B's brain presses the way a human following the MarkPrompt cue would
## (see MarkPreviewBrain), and is a HumanBrain so Safe is timing-graded the
## human way too. VIEW orbits the camera around the catch, so every variant
## can be watched from any side. CUE picks whose countdown the Aggressive
## press and the real MarkPrompt ring over B follow — SHIPPED (the analytic
## ring as in matches), GATED, or MLP (the ML page's trained marking-cue
## model; see MarkCueModel) — and the readout gives how far the ball was
## from B's hands on the leap's contact frame, which is what the cue is for. The ACTIONS tab's MARK VARIANTS buttons
## play each variant clip on its own.
##
## A CONTROL group sits above the three preview columns with a FREE MOVE
## toggle: swaps the bare preview rig for a real, solo PlayerController
## under real input (see _ensure_free_player_built), roaming a bigger
## bounded grid built by the same code the pose-preview studio floor uses.
## Solo only for now — no second body to kick to, no camera changes while
## moving; both are natural follow-ups once this lands. Toggling off
## routes back through the same _show_single_subject every other button
## already uses.

const STAND_ON := Vector3.ZERO

const CAMERA_DISTANCE := 8.0
const CAMERA_HEIGHT := 1.0

const SUBJECT_SCREEN_FRACTION := 0.667


## How far left of the subject the camera sits — pushes the figure right of
## centre in frame (same trick character_backdrop.gd uses via its own
## CAMERA_SIDESTEP) so it clears the three button columns on the left
## rather than standing directly behind them.
const CAMERA_SIDESTEP := 2.5

## Pulled back and raised from the single-subject framing above — a contest
## needs room for two bodies and a few metres of approach, not a portrait
## crop of one standing figure. Sized for APPROACH FROM's full circle: A
## can spawn up to ~4m from B on any bearing, and the menu panel covers
## the left ~half of the window, so the camera sits far enough back and
## left that the whole ring lands in the right half — a 270° run-in no
## longer starts hidden under the panel, nor a 135° one off-screen right.
## Tilted down so the APPROACH FROM aim arrow on the ground (and the
## angle the run-in takes) reads as a shape rather than an edge-on sliver.
const CONTEST_CAMERA_DISTANCE := 12.0
const CONTEST_CAMERA_HEIGHT := 4.5
const CONTEST_CAMERA_SIDESTEP := 4.3
const CONTEST_CAMERA_PITCH_DEG := -16.0

## Wireframe floor grid, drawn in code with ImmediateMesh (same technique
## as skeleton_wireframe.gd, which this scene also attaches to the rig —
## no turf here, just a bounded reference square so the figure reads
## against something instead of floating in flat white).
const GRID_HALF_EXTENT := 1.6
const GRID_STEP := 0.4
const GRID_COLOUR := Color(0.72, 0.75, 0.79)

## Free-move floor: same grid technique as the pose-preview one, just
## bigger — enough room to actually walk/run rather than stand on the
## spot. Kept inside the existing contest floor's physics bound (half-
## extent 10, see _build_contest_floor) so the visible grid never outruns
## what you can actually stand on.
const FREE_MOVE_GRID_HALF_EXTENT := 9.0
const FREE_MOVE_GRID_STEP := 1.0

## Locomotion buttons: label -> blend target. Must agree with
## PlayerAnimation.BLEND_POINTS.
const LOCOMOTION := [
	["IDLE", Vector2(0.0, 0.0)],
	["JOG FWD", Vector2(0.0, 0.55)],
	["RUN FWD", Vector2(0.0, 1.0)],
	["RUN BACK", Vector2(0.0, -1.0)],
	["STRAFE L", Vector2(-1.0, 0.0)],
	["STRAFE R", Vector2(1.0, 0.0)],
	["RUN FWD L", Vector2(-0.75, 0.75)],
	["RUN FWD R", Vector2(0.75, 0.75)],
]

## Action buttons: label -> Tuning.Action. Matches player_animation.gd's
## ACTION_STATES minus the tackle-family entries (TACKLED/TACKLE_GRAB/
## SMOTHERED/SMOTHER_DIVE) — those are contest outcomes, not standalone
## poses, and live in the CONTESTS group below instead.
const ACTIONS := [
	["KICK", Tuning.Action.KICK],
	["HANDBALL", Tuning.Action.HANDBALL],
	["BOUNCE", Tuning.Action.BOUNCE],
	["MARK SAFE", Tuning.Action.MARK_SAFE],
	["MARK RUNNING", Tuning.Action.MARK_RUNNING],
	["MARK AGGRESSIVE", Tuning.Action.MARK_AGGRESSIVE],
	["SAFE MISS", Tuning.Action.MARK_SAFE_MISS],
	["RUNNING MISS", Tuning.Action.MARK_RUNNING_MISS],
	["HIT-OUT", Tuning.Action.HIT_OUT],
]

## No AnimationTree state exists for this yet (see class doc) — listed so
## the gap is visible on the screen itself rather than a silent omission.
const UNIMPLEMENTED := ["SPOIL"]

## Contest scenarios: label -> ContestKind. Each spawns/reuses a second real
## PlayerController and runs a short scripted approach ending in the real
## contest resolver, exactly the "generate another character and run the
## simulation" the brief asked for.
enum ContestKind { TACKLE_SLIDE, TACKLE_LUNGE, BUMP_CLEAN, BUMP_MISS, SMOTHER }

## [button, kind, tooltip]
const CONTESTS := [
	["SLIDE", ContestKind.TACKLE_SLIDE, "Tackle, Slide (hold E / B)"],
	["LUNGE", ContestKind.TACKLE_LUNGE, "Tackle, Lunge (tap Q / X)"],
	["SMOTHER", ContestKind.SMOTHER, "Smother a kicker in their stance"],
	["BUMP", ContestKind.BUMP_CLEAN, "Bump, clean hit"],
	["BUMP MISS", ContestKind.BUMP_MISS, "Bump that whiffs past a bystander"],
]

## Scripted solo/prop sequences — no opposing player, but not a single
## canned clip either: they need real bodies/props and gameplay code to
## read right. See _launch_sequence / _step_sequence.
enum SequenceKind { BOUNCE_RUN, MARK_RETREAT, UMPIRE_BALLUP }

const SEQUENCES := [
	["BOUNCE", SequenceKind.BOUNCE_RUN, "Bounce on the run"],
	["RETREAT", SequenceKind.MARK_RETREAT, "Walk back off a legal mark"],
	["BALL-UP", SequenceKind.UMPIRE_BALLUP, "The field umpire's ball-up"],
]

## MARK DELIVERY — which tier B goes for. AUTO follows PlayerController.
## live_mark_prompt(), the (A)/(X)/(Y) badge a human would be shown.
enum MarkPreviewTier { AUTO, SAFE, RUNNING, AGGRESSIVE }

const MARK_PREVIEW_TIERS := [
	["AUTO", MarkPreviewTier.AUTO, "Whichever tier the live mark prompt shows"],
	["SAFE", MarkPreviewTier.SAFE, "Safe mark (hold) — A"],
	["RUN", MarkPreviewTier.RUNNING, "Running mark (tap on arrival) — X"],
	["AGGRESSIVE", MarkPreviewTier.AGGRESSIVE, "Aggressive mark (the leap) — Y"],
]

## The delivery: launched this far out on the FROM bearing from where B will
## be when it arrives, timed to take this long — a 22 m kick in ~1.45 s is
## an ordinary kick-to-a-lead. Long enough (> Tuning.MARK_STAND_MIN_DISTANCE)
## that a catch is a legal mark. Dev-tool numbers, not gameplay ones.
const MARK_DELIVERY_DISTANCE := 22.0
const MARK_DELIVERY_FLIGHT_TIME := 1.45
const MARK_DELIVERY_RELEASE_HEIGHT := 1.4
## Aim point sits this far ahead of B's chest along its facing — where the
## hands are, not the spine.
const MARK_DELIVERY_AHEAD := 0.25
const MARK_HEIGHT_MIN := 0.6
const MARK_HEIGHT_MAX := 2.7
const MARK_HEIGHT_DEFAULT := 1.45
const MARK_RUN_DEFAULT := 0.0
const MARK_VIEW_DEFAULT := 290.0
## The pack (playtest 2026-11-24, "when I have multiple opponents they
## should all jump at the ball like a pack and they all have ragdoll
## physics"; then "in AFL the players jump forward after moving forward
## ... players coming and starting from different positions"): with
## CONTESTED on, each opponent starts PACK_RUN_IN[i] metres out on its own
## line into the drop (PACK_SLOTS off the kick's line) already running, at
## the speed that brings it to its slot PACK_SLOT_RADIUS from the drop
## when it leaps, and keeps running through the leap, so it flies up and
## forward into the pack. It leaps on the same countdown B's own leap uses
## (MarkCueModel.cue_press_now), each a PACK_LEAP_STAGGER after the last.
## Bodies that meet on the way down go to the ragdoll through the real
## match rule (PlayerController._try_pack_contact); once the ball is
## decided, any opponent still up spills off the pack the same way, and B
## does too unless B took the mark. The catch itself is still the real
## contest (MarkContest), never a roll.
const PACK_LEAP_STAGGER := 0.04   ## s between one opponent's leap and the next
const PACK_SLOTS := [90.0, -90.0, 40.0, -40.0, 0.0]   ## deg from the kick's line, + to B's right
const PACK_SLOT_RADIUS := 1.0     ## m from the drop
## m each opponent starts out beyond its slot, on the same line.
const PACK_RUN_IN := [6.0, 7.5, 5.0, 8.0, 6.5]

## CONTESTED: the opponent stands this far to B's right at the catch —
## well inside Tuning.MARK_CONTEST_RANGE, which is what the animation
## layer's contested read checks.
const MARK_OPPONENT_OFFSET := 1.3
## Where the opponent is parked when CONTESTED is off — outside
## MARK_CONTEST_RANGE of every catch spot, still on the floor.
const MARK_OPPONENT_PARK := Vector3(9.0, 0.0, 9.0)
## Camera orbit around the catch spot.
const MARK_CAMERA_RADIUS := 6.0
const MARK_CAMERA_HEIGHT := 2.2
const MARK_PREVIEW_TIMEOUT := 4.0
## CUE button labels, in MarkCueModel.CueSource order.
const MARK_CUE_NAMES: Array[String] = ["SHIPPED", "GATED", "MLP"]
## Shooting-method step for the delivery solver — same gravity + quadratic
## drag Ball._integrate_forces applies (MarkChallenge._predicted_range uses
## the same stepping), spin-free so Magnus is zero.
const MARK_FLIGHT_SIM_STEP := 1.0 / 120.0

## Seconds a BOUNCE_RUN / MARK_RETREAT carrier runs (or holds) before the
## scripted trigger fires, so the action has real motion behind it rather
## than firing from a standstill. UMPIRE_BALLUP uses its own release point
## instead (Tuning.BALL_UP_THROW_DURATION * Umpire.THROW_RELEASE_END).
const SEQUENCE_TRIGGER_DELAY := 0.9

## How long a sequence runs before it stops being _step_sequence's problem
## and the bodies are just left to settle (same intent as CONTEST_TIMEOUT).
const SEQUENCE_TIMEOUT := 4.5

## Bump has no brain-mediated trigger (_update_bump reads InputManager.
## flick_vector() directly, a raw device gesture — see that function's own
## doc comment) — a scripted vignette has no device to generate one, so
## BUMP_CLEAN/BUMP_MISS below inject the dash fields directly instead, the
## same "assign the private fields, no headless device to fake" approach
## this project's own scratch physics tests already use. The injection
## fires once the run-in brings the bumper this close (metres, measured
## along the run line) — a range, not a fixed delay, because APPROACH SPEED
## below changes how long the run-in takes. Inside BUMP_DASH_SPEED *
## BUMP_DASH_DURATION's ~3.8m reach so a clean dash can actually land.
const BUMP_CONTEST_TRIGGER_RANGE := 2.6

## BUMP — MISS's trigger range: the whiff's dash starts this far short of
## the carrier along the run line, so its half-length travel (below) ends
## just past them rather than well before or well beyond.
const BUMP_MISS_CONTEST_TRIGGER_RANGE := 1.0

## Contest geometry. Every scenario now stages the same way, so APPROACH
## FROM / APPROACH SPEED mean the same thing for all of them: B (the
## carrier, or the kicker for SMOTHER, or the bystander for BUMP — MISS)
## stands at CONTEST_TARGET_POS facing -Z, and A (the tackler/bumper/
## smotherer) spawns CONTEST_RUN_IN[kind] metres out on APPROACH FROM's
## bearing around B and runs straight at them at APPROACH SPEED.
##
## Bearing convention is the Physics Ragdoll Lab's IMPACT FROM, so both
## screens agree: 0 = from in front of B, 90 = from B's right, 180 = from
## behind. Run-in distances are each scenario's old fixed spacing,
## stretched where a standing start used to cover the difference.
const CONTEST_TARGET_POS := Vector3(0.0, 0.0, 0.5)
const CONTEST_RUN_IN := {
	ContestKind.TACKLE_SLIDE: 3.5,
	ContestKind.TACKLE_LUNGE: 2.5,
	ContestKind.BUMP_CLEAN: 4.0,
	ContestKind.BUMP_MISS: 3.0,
	ContestKind.SMOTHER: 4.0,
}
## BUMP — MISS only: the run line passes this far to B's side (B on the
## runner's left) — comfortably past the 0.7m two
## collision capsules need to touch, so A runs up close and whiffs wide.
const BUMP_MISS_LATERAL_OFFSET := 0.85
## BUMP — CLEAN only: the carrier walks forward along their own facing at
## this gait (~1 m/s) while A comes in — _resolve_bump_contact grades timing
## on the carrier moving toward the bumper (Tuning.BUMP_APPROACH_DOT_MIN), so
## a carrier who stood still would make every bump read as mistimed. Slow on
## purpose so even APPROACH_SPEED_MIN can run them down from behind; A leads
## them to where they'll be (see _approach_meet_point), so the bearing is
## measured at contact, not at B's starting spot. From in front the real
## resolver grades it clean, from side-on or behind it grades it mistimed.
const BUMP_CLEAN_CARRIER_GAIT := 0.2

const APPROACH_ANGLE_DEFAULT := 0.0
const APPROACH_SPEED_MIN := Tuning.WALK_SPEED
const APPROACH_SPEED_MAX := Tuning.SPRINT_SPEED
const APPROACH_SPEED_DEFAULT := 6.0

## Same orange as the Physics Ragdoll Lab's AimIndicator.
const APPROACH_AIM_COLOUR := Color(0.85, 0.3, 0.15)

## BUMP — MISS only: shortens the dash's own travel window for this
## vignette specifically (viewer-side only, does not touch Tuning.BUMP_
## DASH_DURATION or anything a real match uses) — feedback on the first
## version was the whiff carried the bumper too far and off the edge of
## the floor grid below. Distance scales directly with this (BUMP_DASH_
## SPEED unchanged), so 0.5 halves it.
const BUMP_MISS_CONTEST_DASH_SCALE := 0.5

## How long an APPROACH phase waits for a contest to resolve before giving
## up and holding anyway (a missed cue shouldn't hang the screen forever).
const CONTEST_TIMEOUT := 3.0

## Synthetic vertical hop, independent of the skeleton — there is no jump
## clip to preview (MARK — AGGRESSIVE is the only clip with a jump built
## in, and it already has its own button). Arbitrary dev-tool timing, not
## a gameplay number — does not touch Tuning.
const JUMP_HEIGHT := 0.45
const JUMP_RISE_TIME := 0.28
const JUMP_FALL_TIME := 0.32

## The docked control panel (UIStyle's "Dev tool shell"). 560 wide is what
## the five-button control row needs; the contest camera's sidestep above
## already frames for a panel over the left half of a 1280-wide window.
const MENU_POSITION := Vector2(UIStyle.DEV_EDGE, UIStyle.DEV_EDGE)
const MENU_WIDTH := 560.0


## Camera moves between the single-subject framing and the wider contest one
## are eased over this rather than cut — a hard jump between two quite
## different distances (4m vs 8m) reads as a glitch, not a shot change.
const CAMERA_MOVE_TIME := 0.35

## By path, not preload — the lab would otherwise load (6thbuild rig and
## all) every time this viewer does, just to sit behind one button.
const PHYSICS_RAGDOLL_LAB_SCENE := "res://scenes/dev/physics_ragdoll_lab.tscn"
const BODY_LAB_SCENE := "res://scenes/dev/body_lab.tscn"

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")
const MLExperimentViewerScript := preload("res://scripts/dev/ml_experiment_viewer.gd")

@onready var _camera: Camera3D = $Camera3D
@onready var _ui: Control = $Overlay/UI

var _subject: Node3D
var _rig: HumanoidRig
var _wireframe: SkeletonWireframe
var _player_animation: PlayerAnimation
var _current_blend := Vector2.ZERO
var _state_label: Label
var _blend_label: Label
var _model_label: Label
var _jump_tween: Tween

var _preview_columns: Control
var _studio_floor: MeshInstance3D
var _camera_tween: Tween
var _root_layout: VBoxContainer
var _experiment_ui

var _contest_built := false
var _contest_floor: StaticBody3D
var _contest_ball: Ball
var _contest_a: PlayerController
var _contest_b: PlayerController
var _brain_a: ContestBrain
var _brain_b: ContestBrain
var _contest_status_label: Label

enum ContestStage { NONE, APPROACH, HOLD }
var _contest_kind := ContestKind.TACKLE_SLIDE
var _contest_stage := ContestStage.NONE
var _contest_timer := 0.0
var _contest_bump_triggered := false
## A's run direction for the current contest (world space, ground plane) —
## BUMP — MISS's dash follows it and both bumps measure their trigger
## range against it.
var _contest_run_dir := Vector3.BACK

## APPROACH FROM / APPROACH SPEED — see CONTEST_TARGET_POS. Read at launch,
## so changing either and pressing a contest button re-stages from there.
var _approach_angle_deg := APPROACH_ANGLE_DEFAULT
var _approach_speed := APPROACH_SPEED_DEFAULT
## Ground arrow showing where A will come from for the last-pressed (or
## first) scenario; redrawn whenever either slider moves.
var _approach_aim: MeshInstance3D

## SEQUENCES state — its own stage/timer so _step_contest's resolved-
## detection never trips on a sequence. The Umpire rig is built lazily on
## the first UMPIRE_BALL-UP press, same reasoning as _contest_built.
var _umpire: Umpire
var _sequence_kind := SequenceKind.BOUNCE_RUN
var _sequence_stage := ContestStage.NONE
var _sequence_timer := 0.0
var _sequence_triggered := false

## CONTACT (CONTESTS tab, 2026-11-10): B's pace for the tackles and both
## players' stamina (Tuning's "Stamina"), read at the next contest press;
## the readout is what the real resolver decided (A's last_tackle) and how
## each body took it. Replaced the sandbox tackle model's AUTO/MANUAL
## inputs and P(break) roll: live tackles never roll (TackleBalance), so the
## roll here was a different game from the one being watched.
var _b_speed := 0.0
var _stamina_a := 1.0
var _stamina_b := 1.0
var _contact_result: Label
var _contact_detail: Label
## What each body did over the contest so far (the deepest it got): a
## knock is over in ~0.75 s, long before anyone reads the panel.
var _contact_seen := {}

## Free move — solo real PlayerController under real input, roaming the
## bigger grid above. Built lazily on the first FREE MOVE press, same
## reasoning as _contest_built. See the "Free move" section near the
## bottom for the functions that drive this.
var _mark_active := false
var _mark_timer := 0.0
var _mark_tier := MarkPreviewTier.AUTO
var _mark_from_deg := APPROACH_ANGLE_DEFAULT
var _mark_run_speed := MARK_RUN_DEFAULT
var _mark_height := MARK_HEIGHT_DEFAULT
var _mark_view_deg := MARK_VIEW_DEFAULT
var _mark_contested := false
var _mark_opponent_count := 1
var _mark_opponents: Array[PlayerController] = []
## The pack this delivery (2026-11-24): the opponents in it, and which of
## them have leapt and which have gone down.
var _pack: Array[PlayerController] = []
var _pack_leapt := {}
var _pack_down := {}
var _mark_pressed := false
var _mark_result := ""
var _mark_catch_spot := Vector3.ZERO
var _mark_brain: MarkPreviewBrain
## CUE — whose countdown the scripted Aggressive press and the ring over B
## follow (MarkCueModel.CueSource). Viewer-only: never touches
## Tuning.MARK_CUE_SOURCE, which is what real matches use.
var _mark_cue_source := MarkCueModel.CueSource.ANALYTIC
## YOU PLAY, and the two halves of the cue (MarkPrompt.letter_mode / ring_mode).
var _mark_manual := false
var _mark_show_letter := true
var _mark_show_ring := true
var _mark_prompt: MarkPrompt
var _mark_contact_last := NAN   ## latest per-tick sample, see _sample_mark_contact
var _mark_contact_dist := NAN   ## the contact frame's, frozen when the leap resolves
var _mark_hooks_connected := false

var _free_player: PlayerController
var _free_brain: PlayerBrain
var _free_player_built := false
var _free_move_active := false
var _free_move_floor: MeshInstance3D
var _hints: KeyHintBar
var _menu_panel: PanelContainer
var _pages: VBoxContainer
## Where Tab / the d-pad lands first (UIStyle.dev_focus_entry).
var _first_focus: Control
var _free_move_button: Button
var _player_construction_warmed := false


## Non-input brain for both contest characters — every want is a plain
## field this script sets directly, the scripted-choreography equivalent
## of HumanBrain reading real Input/InputManager. wish_direction() returns
## world space unconverted (no camera to be relative to; every scenario's
## approach direction below is already authored in world space).
class ContestBrain extends PlayerBrain:
	var wish_dir := Vector3.ZERO
	var gait_value := 0.0
	var tackle_wanted := false
	var lunge_wanted := false
	var smother_wanted := false
	var kick_wanted := false
	var bounce_wanted := false
	## MARK DELIVERY's pack: a one-frame leap press (consumed on read).
	var aggressive_tap := false

	func wish_direction(_controller: PlayerController) -> Vector3:
		return wish_dir

	func wants_mark_aggressive() -> bool:
		var tap := aggressive_tap
		aggressive_tap = false
		return tap

	func gait() -> float:
		return gait_value

	func wants_tackle() -> bool:
		return tackle_wanted

	func wants_lunge_tackle() -> bool:
		return lunge_wanted

	func wants_smother() -> bool:
		return smother_wanted

	func wants_kick() -> bool:
		return kick_wanted

	func wants_bounce() -> bool:
		return bounce_wanted


## MARK DELIVERY's marker brain. A HumanBrain on purpose — PlayerController
## times Safe against the ball's arrival only for a HumanBrain (an AIBrain
## gets the old unconditional reach), so this previews what a player
## actually gets. Every input HumanBrain would read is overridden: the
## viewer's own keyboard/mouse never reaches B. The presses themselves are
## set each frame by _step_mark_preview, timed the way the MarkPrompt ring
## tells a human to: Safe held once the ball is close, Running tapped as it
## arrives, Aggressive tapped ACTION_CONTACT ahead of the arrival.
class MarkPreviewBrain extends HumanBrain:
	var wish_dir := Vector3.ZERO
	var gait_value := 0.0
	var safe_hold := false
	var running_tap := false
	var aggressive_tap := false
	var fist_tap := false   ## 6Y's fist-away (mark_cue_harness's `fist` mode)
	## YOU PLAY (2026-12-08): the real input drives B, as in a match. The
	## stick steers (the scripted run-in carries on while it's centred) and
	## A / X / Y are the live Safe / Running / Aggressive presses, so the cue
	## can be judged by actually following it.
	var manual := false

	func wish_direction(controller: PlayerController) -> Vector3:
		if manual:
			var stick := super.wish_direction(controller)
			if stick.length_squared() > 0.01:
				return stick
		return wish_dir

	func gait() -> float:
		if manual and InputManager.get_move_vector().length_squared() > 0.01:
			return super.gait()
		return gait_value

	func wants_kick() -> bool:
		return false

	func wants_kick_execute() -> bool:
		return false

	func wants_handball() -> bool:
		return false

	func wants_bounce() -> bool:
		return false

	func wants_tackle() -> bool:
		return false

	func wants_lunge_tackle() -> bool:
		return false

	func wants_mark_safe() -> bool:
		return super.wants_mark_safe() if manual else safe_hold

	func wants_mark_running() -> bool:
		if manual:
			return super.wants_mark_running()
		var tap := running_tap
		running_tap = false
		return tap

	func wants_mark_aggressive() -> bool:
		if manual:
			return super.wants_mark_aggressive()
		var tap := aggressive_tap
		aggressive_tap = false
		return tap

	func wants_fist() -> bool:
		var tap := fist_tap
		fist_tap = false
		return tap

	func wants_spoil() -> bool:
		return false

	func wants_smother() -> bool:
		return false

	func wants_hit_out() -> bool:
		return false

	func wants_bump_stance() -> bool:
		return false

	func wants_goal_set_shot() -> bool:
		return false


func _ready() -> void:
	add_child(_build_ground_plane())
	add_child(_build_fill_light())
	_studio_floor = _build_studio_floor()
	add_child(_studio_floor)
	_build_subject()
	_camera.rotation = Vector3.ZERO
	_camera.position = STAND_ON + Vector3(-CAMERA_SIDESTEP, CAMERA_HEIGHT, CAMERA_DISTANCE)
	_build_ui()


## A large white ground the figure stands on, meeting the flat-white sky with
## no visible horizon — a seamless studio cove — so the key light's shadow
## has something to fall on and the model reads as grounded rather than
## floating. Same near-white as the background (materials/dev_studio_
## environment.tres) so the cove stays seamless; sits a hair below the y=0
## reference grid so the grid lines still read on top without z-fighting.
func _build_ground_plane() -> MeshInstance3D:
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(60.0, 60.0)
	var instance := MeshInstance3D.new()
	instance.name = "StudioGround"
	instance.mesh = mesh
	instance.position.y = -0.004
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.95, 0.95, 0.944)
	material.roughness = 1.0
	instance.material_override = material
	return instance


## A dim fill from the camera-right, opposite the key, so the shadow side of
## the figure keeps some form instead of crushing to flat ambient. No shadow
## of its own — one soft contact shadow from the key is the whole intent.
func _build_fill_light() -> DirectionalLight3D:
	var light := DirectionalLight3D.new()
	light.name = "Fill"
	light.rotation_degrees = Vector3(-28.0, -46.0, 0.0)
	light.light_energy = 0.28
	light.shadow_enabled = false
	return light


func _build_studio_floor() -> MeshInstance3D:
	var mesh := ImmediateMesh.new()
	var half_steps := int(floor(GRID_HALF_EXTENT / GRID_STEP))
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for step in range(-half_steps, half_steps + 1):
		var x := step * GRID_STEP
		mesh.surface_set_color(GRID_COLOUR)
		mesh.surface_add_vertex(Vector3(x, 0.0, -GRID_HALF_EXTENT))
		mesh.surface_add_vertex(Vector3(x, 0.0, GRID_HALF_EXTENT))
		mesh.surface_add_vertex(Vector3(-GRID_HALF_EXTENT, 0.0, x))
		mesh.surface_add_vertex(Vector3(GRID_HALF_EXTENT, 0.0, x))
	mesh.surface_end()
	var instance := MeshInstance3D.new()
	instance.name = "StudioFloor"
	instance.mesh = mesh
	return instance


func _build_free_move_floor() -> MeshInstance3D:
	var mesh := ImmediateMesh.new()
	var half_steps := int(floor(FREE_MOVE_GRID_HALF_EXTENT / FREE_MOVE_GRID_STEP))
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for step in range(-half_steps, half_steps + 1):
		var x := step * FREE_MOVE_GRID_STEP
		mesh.surface_set_color(GRID_COLOUR)
		mesh.surface_add_vertex(Vector3(x, 0.0, -FREE_MOVE_GRID_HALF_EXTENT))
		mesh.surface_add_vertex(Vector3(x, 0.0, FREE_MOVE_GRID_HALF_EXTENT))
		mesh.surface_add_vertex(Vector3(-FREE_MOVE_GRID_HALF_EXTENT, 0.0, x))
		mesh.surface_add_vertex(Vector3(FREE_MOVE_GRID_HALF_EXTENT, 0.0, x))
	mesh.surface_end()
	var instance := MeshInstance3D.new()
	instance.name = "FreeMoveFloor"
	instance.mesh = mesh
	instance.visible = false
	return instance


func _ensure_free_player_built() -> void:
	if _free_player_built:
		return
	_free_player_built = true
	_ensure_player_construction_warmed()

	_free_player = PlayerScene.instantiate()
	_free_player.team = Tuning.Team.HOME
	_free_player.camera = _camera
	var rig := _free_player.get_node("Rig") as HumanoidRig
	if rig != null:
		rig.high_detail = true
	add_child(_free_player)
	_free_player.global_position = STAND_ON
	_free_brain = HumanBrain.new()
	_free_player.set_brain(_free_brain)

	_free_move_floor = _build_free_move_floor()
	add_child(_free_move_floor)
	_free_move_floor.visible = false


func _show_free_move() -> void:
	_subject.visible = false
	if _contest_built:
		_contest_a.visible = false
		_contest_b.visible = false
		_contest_ball.visible = false
	if _approach_aim != null:
		_approach_aim.visible = false
	if _umpire != null:
		_umpire.visible = false
	if _free_player_built:
		_free_player.visible = true
	if _free_move_floor != null:
		_free_move_floor.visible = true
	_studio_floor.visible = false
	_preview_columns.visible = false
	_set_hints(true)
	get_viewport().gui_release_focus()
	_fit_menu.call_deferred()
	_free_move_active = true
	_move_camera_to(STAND_ON + Vector3(-CAMERA_SIDESTEP, CAMERA_HEIGHT, CAMERA_DISTANCE))


func _on_free_move_toggled(toggled_on: bool) -> void:
	if toggled_on:
		_ensure_free_player_built()
		_show_free_move()
		return
	_show_single_subject()


func _launch_sequence(kind: SequenceKind) -> void:
	_show_single_subject()
	_sequence_kind = kind
	_sequence_stage = ContestStage.NONE
	_sequence_timer = 0.0
	_sequence_triggered = false
	match kind:
		SequenceKind.BOUNCE_RUN:
			pass
		SequenceKind.MARK_RETREAT:
			pass
		SequenceKind.UMPIRE_BALLUP:
			_ensure_umpire()
			_umpire.visible = true
			_umpire.global_position = Vector3(0.0, 0.0, 2.0)


func _step_sequence(delta: float) -> void:
	if _sequence_stage == ContestStage.NONE:
		return
	_sequence_timer += delta
	if _sequence_timer > SEQUENCE_TIMEOUT:
		_sequence_stage = ContestStage.NONE
		_sequence_triggered = false


func _process(delta: float) -> void:
	if _subject.visible and _player_animation != null:
		_player_animation.drive(_current_blend, delta)
		_state_label.text = String(_player_animation.current_state()).to_upper()
		var b := _player_animation.blend_position()
		_blend_label.text = "%.2f, %.2f" % [b.x, b.y]
	_step_contest(delta)
	_step_sequence(delta)
	_step_mark_preview(delta)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"pause") or event.is_action_pressed(&"character_menu"):
		SceneWipe.change_scene("res://scenes/ui/main_menu.tscn")
	elif not _free_move_active:
		UIStyle.dev_focus_entry(get_viewport(), event,
			_experiment_ui.first_focus() if _experiment_ui.is_open() else _first_focus)


# ── Subject: rig + the same AnimationPlayer/AnimationTree/PlayerAnimation
# trio player.tscn wires up, built in code since there are no other exported
# params to set and the default `../Rig` / `../AnimationPlayer` /
# `../AnimationTree` NodePaths on PlayerAnimation just need matching
# siblings, not a specific scene layout. ─────────────────────────────────

func _build_subject() -> void:
	_subject = Node3D.new()
	_subject.position = STAND_ON
	_subject.rotation.y = deg_to_rad(180.0)   # face the camera
	add_child(_subject)

	_rig = HumanoidRig.new()
	_rig.name = "Rig"
	_rig.away_kit = false
	_rig.high_detail = true   # one figure on screen — see HumanoidRig.high_detail
	_subject.add_child(_rig)

	# Bone-line overlay over the mesh — see skeleton_wireframe.gd's own
	# header, which names exactly this kind of single-figure preview as
	# the case it's meant for. Unused everywhere else in the project until
	# now. Flags below (set before it enters the tree, so _ready() reads
	# them) turn on the viewer-only polish — a full on-top overlay with
	# joint markers and no stray root line.
	_wireframe = SkeletonWireframe.new()
	_wireframe.name = "SkeletonWireframe"
	_wireframe.on_top = true
	_wireframe.show_joints = true
	_wireframe.skip_root = true
	_subject.add_child(_wireframe)
	_wireframe.track(_rig.skeleton())

	var player := AnimationPlayer.new()
	player.name = "AnimationPlayer"
	_subject.add_child(player)

	var tree := AnimationTree.new()
	tree.name = "AnimationTree"
	tree.active = false
	_subject.add_child(tree)

	_player_animation = PlayerAnimation.new()
	_player_animation.name = "PlayerAnimation"
	_subject.add_child(_player_animation)

	_update_model_label()


## Reads HumanoidRig.is_imported() so the MODEL metric card always reflects
## whichever path _rig._build() actually took, including after REBUILD.
func _update_model_label() -> void:
	if _model_label == null or _rig == null:
		return
	_model_label.text = "IMPORTED" if _rig.is_imported() else "PROCEDURAL"


# ── UI ───────────────────────────────────────────────────────────────
# One docked panel in the dev-tool shell (UIStyle's "Dev tool shell":
# parchment, hard shadow, square buttons, sunken metric cards), shared with
# the ML page and the Physics Ragdoll Lab. Title, live cards, the control
# row and the tabs stay put; only the page under the tabs scrolls, and
# _fit_menu keeps that above the key-hint bar. CONTESTS is two columns so
# RESULT sits beside the buttons that produce it instead of under them.

func _build_ui() -> void:
	var root := VBoxContainer.new()
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_theme_constant_override(&"separation", UIStyle.DEV_GAP)

	var panel := UIStyle.dev_panel()
	panel.position = MENU_POSITION
	panel.custom_minimum_size.x = MENU_WIDTH
	var panel_box := panel.get_theme_stylebox(&"panel")
	panel.add_child(root)
	_ui.add_child(panel)
	_menu_panel = panel
	_root_layout = root
	# When the experiment view hides the layout, drop the empty frame too.
	root.visibility_changed.connect(func() -> void:
		panel.add_theme_stylebox_override(&"panel",
			panel_box if root.visible else StyleBoxEmpty.new()))

	root.add_child(UIStyle.label("ANIMATION VIEWER", UIStyle.SIZE_TITLE,
		UIStyle.TEXT_PRIMARY, UIStyle.WEIGHT_HEAVY, UIStyle.TRACK_TITLE))

	# Pinned live metrics. MODEL proves HumanoidRig's import swap took
	# (see humanoid_rig.gd's header); REBUILD re-runs it end to end.
	var metrics := HBoxContainer.new()
	metrics.mouse_filter = Control.MOUSE_FILTER_IGNORE
	metrics.add_theme_constant_override(&"separation", UIStyle.DEV_GAP)
	root.add_child(metrics)
	var state_card := UIStyle.dev_metric_card("STATE")
	_state_label = state_card.value_label
	# Twice the others' share: the longest state name is
	# MARK_AGGRESSIVE_OFFBALANCE_R, a blend is always "0.00, 0.00".
	state_card.node.size_flags_stretch_ratio = 2.0
	metrics.add_child(state_card.node)
	var blend_card := UIStyle.dev_metric_card("BLEND")
	_blend_label = blend_card.value_label
	_blend_label.text = "0.00, 0.00"
	metrics.add_child(blend_card.node)
	var model_card := UIStyle.dev_metric_card("MODEL")
	_model_label = model_card.value_label
	metrics.add_child(model_card.node)
	_update_model_label()

	_experiment_ui = MLExperimentViewerScript.new(self)
	root.add_child(_build_control_group())

	# Tabs swap which page shows in the scrolling pane.
	var tabs := HBoxContainer.new()
	tabs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tabs.add_theme_constant_override(&"separation", 6)
	root.add_child(tabs)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)
	_preview_columns = scroll

	var pages := VBoxContainer.new()
	pages.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pages.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(pages)
	_pages = pages

	var tab_pages: Array[Control] = [
		_build_locomotion_group(), _build_action_group(), _build_contest_group()]
	var tab_group := ButtonGroup.new()
	var tab_names := ["LOCOMOTION", "ACTIONS", "CONTESTS"]
	for i in tab_pages.size():
		tab_pages[i].visible = i == 0
		pages.add_child(tab_pages[i])
		var tab := UIStyle.dev_button(tab_names[i], true)
		tab.button_group = tab_group
		tab.button_pressed = i == 0
		tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tab.pressed.connect(func() -> void:
			for j in tab_pages.size():
				tab_pages[j].visible = j == i
			_fit_menu.call_deferred())
		tabs.add_child(tab)
		if i == 0:
			_first_focus = tab

	# One hint bar under the panel; FREE MOVE swaps its contents.
	_hints = KeyHintBar.new()
	_hints.position = Vector2(24.0, 674.0)
	_ui.add_child(_hints)
	_set_hints(false)

	_experiment_ui.build(_ui)
	get_viewport().size_changed.connect(_fit_menu)
	_fit_menu.call_deferred()


## Fits the scrolling page to the window (UIStyle.dev_fit_scroll).
func _fit_menu() -> void:
	if _menu_panel != null and _pages != null:
		UIStyle.dev_fit_scroll(_menu_panel, _preview_columns, _pages)


func _set_hints(free_move: bool) -> void:
	var hints := [{"keys": "Tab / D-pad", "label": "Focus"}, {"keys": "Esc / C", "label": "Back to menu"}]
	if free_move:
		hints = [{"keys": "WASD", "label": "Move"},
			{"keys": "Kick / Handball / Bounce", "label": "Action inputs"},
			{"keys": "Esc / C", "label": "Back to menu"}]
	_hints.set_hints(hints)


## FREE MOVE, the ML page, the ragdoll lab, and reset / rebuild.
func _build_control_group() -> HBoxContainer:
	var group := HBoxContainer.new()
	group.mouse_filter = Control.MOUSE_FILTER_IGNORE
	group.add_theme_constant_override(&"separation", 6)

	var toggle := UIStyle.dev_button("FREE MOVE", true)
	toggle.tooltip_text = "Swap the preview rig for a real player under your input"
	toggle.toggled.connect(_on_free_move_toggled)
	_free_move_button = toggle

	var experiment_button := UIStyle.dev_button("ML PAGE", true)
	experiment_button.tooltip_text = "Open the ML experiments page"
	experiment_button.toggled.connect(_experiment_ui.on_toggled)

	# Physics Ragdoll Lab (docs/MECHANICS_AUDIT.md §B4): its own scene, not
	# a page of this one. It needs a real floor and a skeleton it can take
	# over with physics. Its Esc returns here.
	var ragdoll_button := UIStyle.dev_button("RAGDOLL LAB")
	ragdoll_button.tooltip_text = "Open the Physics Ragdoll Lab"
	ragdoll_button.pressed.connect(func() -> void:
		SceneWipe.change_scene(PHYSICS_RAGDOLL_LAB_SCENE))

	# Body Lab (docs/MOTOR_CONTROL_AUDIT.md, Phase 1): a tackle or a push as
	# data, a transport that steps a physics tick, and the body's balance as
	# overlays. It is meant to replace CONTESTS and the Ragdoll Lab once played.
	var body_lab_button := UIStyle.dev_button("BODY LAB")
	body_lab_button.tooltip_text = "Open the Body Lab: scenarios, step a tick, balance overlays"
	body_lab_button.pressed.connect(func() -> void:
		SceneWipe.change_scene(BODY_LAB_SCENE))

	var reset_button := UIStyle.dev_button("RESET")
	reset_button.tooltip_text = "Reset the contest and show the single figure"
	reset_button.pressed.connect(func() -> void:
		_reset_contest_state()
		_show_single_subject())

	var rebuild_button := UIStyle.dev_button("REBUILD")
	rebuild_button.tooltip_text = "Rebuild the single figure's rig"
	rebuild_button.pressed.connect(func() -> void:
		if _subject != null:
			_subject.queue_free()
			_build_subject())

	for b: Button in [toggle, experiment_button, body_lab_button, ragdoll_button, reset_button, rebuild_button]:
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		group.add_child(b)
	return group


## A grid of equal-width buttons, `columns` across.
func _button_grid(columns: int) -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = columns
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grid.add_theme_constant_override(&"h_separation", 6)
	grid.add_theme_constant_override(&"v_separation", 6)
	return grid


func _column() -> VBoxContainer:
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override(&"separation", UIStyle.DEV_ROW_GAP)
	return col


func _build_locomotion_group() -> Control:
	var grid := _button_grid(2)
	var toggle_group := ButtonGroup.new()
	for entry: Array in LOCOMOTION:
		var blend: Vector2 = entry[1]
		var button := UIStyle.dev_button(entry[0], true)
		button.button_group = toggle_group
		button.button_pressed = blend == Vector2.ZERO
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.pressed.connect(func() -> void:
			_show_single_subject()
			_current_blend = blend)
		grid.add_child(button)
	return grid


func _build_action_group() -> Control:
	var group := _column()
	var actions := _button_grid(3)
	group.add_child(actions)
	for entry: Array in ACTIONS:
		var action: Tuning.Action = entry[1]
		var button := UIStyle.dev_button(entry[0])
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.pressed.connect(func() -> void:
			_show_single_subject()
			_player_animation.play_action(action))
		actions.add_child(button)

	# Every situational variant MarkVariants built for this rig, on its own
	# (in a match PlayerAnimation picks one from the catch's context — MARK
	# DELIVERY under CONTESTS shows that). Disabled for a rig with none.
	group.add_child(_make_spacer(UIStyle.DEV_ROW_GAP))
	group.add_child(UIStyle.dev_heading("Mark variants"))
	var variants := _button_grid(3)
	group.add_child(variants)
	for variant in MarkVariants.variant_names():
		var state := StringName(variant)
		var button := UIStyle.dev_button(variant.replace("mark_", "").replace("aggressive", "leap").replace("_", " ").to_upper())
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.clip_text = true
		button.tooltip_text = variant
		button.disabled = not _player_animation.has_state(state)
		button.pressed.connect(func() -> void:
			_show_single_subject()
			_player_animation.play_state(state))
		variants.add_child(button)
	return group


## Left: what to run and how the two come together. Right: what the real
## resolver made of it (RESULT), then MARK DELIVERY, which reports there too.
func _build_contest_group() -> Control:
	var group := HBoxContainer.new()
	group.mouse_filter = Control.MOUSE_FILTER_IGNORE
	group.add_theme_constant_override(&"separation", 16)
	var left := _column()
	var right := _column()
	group.add_child(left)
	group.add_child(right)

	left.add_child(UIStyle.dev_heading("Contest"))
	var contests := _button_grid(3)
	left.add_child(contests)
	for entry: Array in CONTESTS:
		var kind: ContestKind = entry[1]
		var button := UIStyle.dev_button(entry[0])
		button.tooltip_text = entry[2]
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.pressed.connect(func() -> void: _launch_contest(kind))
		contests.add_child(button)

	left.add_child(_make_spacer(UIStyle.DEV_ROW_GAP))
	left.add_child(_build_approach_panel())

	left.add_child(_make_spacer(UIStyle.DEV_ROW_GAP))
	left.add_child(UIStyle.dev_heading("Sequences"))
	var sequences := _button_grid(3)
	left.add_child(sequences)
	for entry: Array in SEQUENCES:
		var kind: SequenceKind = entry[1]
		var button := UIStyle.dev_button(entry[0])
		button.tooltip_text = entry[2]
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.pressed.connect(func() -> void: _launch_sequence(kind))
		sequences.add_child(button)

	right.add_child(_build_result_panel())
	right.add_child(_make_spacer(UIStyle.DEV_ROW_GAP))
	right.add_child(_build_mark_delivery_panel())
	return group


## SETUP — where A comes in from and how fast (every CONTESTS button), B's
## pace for the tackles and both players' stamina (Tuning's "Stamina"). Same
## FROM range and step as the Physics Ragdoll Lab's. All of it is read at
## the next contest press.
func _build_approach_panel() -> VBoxContainer:
	var panel := _column()
	panel.add_child(UIStyle.dev_heading("Setup"))
	var set_from := func(v: float) -> void:
		_approach_angle_deg = v
		_draw_approach_aim()
	var set_a_speed := func(v: float) -> void:
		_approach_speed = v
		_draw_approach_aim()
	var set_b_speed := func(v: float) -> void:
		_b_speed = v
		_draw_approach_aim()
	panel.add_child(UIStyle.dev_slider_row("From", 0.0, 355.0, 5.0, _approach_angle_deg,
		set_from, UIStyle.dev_bearing).node)
	panel.add_child(UIStyle.dev_slider_row("A m/s", APPROACH_SPEED_MIN, APPROACH_SPEED_MAX, 0.1,
		_approach_speed, set_a_speed).node)
	panel.add_child(UIStyle.dev_slider_row("B m/s", 0.0, APPROACH_SPEED_MAX, 0.1, _b_speed,
		set_b_speed).node)
	panel.add_child(UIStyle.dev_slider_row("A stamina", 0.0, 1.0, 0.05, _stamina_a,
		func(v: float) -> void: _stamina_a = v).node)
	panel.add_child(UIStyle.dev_slider_row("B stamina", 0.0, 1.0, 0.05, _stamina_b,
		func(v: float) -> void: _stamina_b = v).node)
	return panel


## MARK DELIVERY controls — see the class doc. FROM uses APPROACH FROM's
## bearing convention (0 = from in front of B, 90 = from B's right, 180 =
## from behind), RUN is B's own speed along its facing, HEIGHT is where the
## ball is aimed to arrive above B's feet, VIEW orbits the camera.
func _build_mark_delivery_panel() -> VBoxContainer:
	var panel := _column()
	panel.add_child(UIStyle.dev_heading("Mark delivery"))
	var tiers := []
	for entry: Array in MARK_PREVIEW_TIERS:
		var tier: MarkPreviewTier = entry[1]
		tiers.append([entry[0], func() -> void: _launch_mark_preview(tier)])
	var tier_row := UIStyle.dev_button_row(tiers)
	for i in MARK_PREVIEW_TIERS.size():
		(tier_row.get_child(i) as Button).tooltip_text = MARK_PREVIEW_TIERS[i][2]
	panel.add_child(tier_row)

	panel.add_child(UIStyle.dev_slider_row("From", 0.0, 355.0, 5.0, _mark_from_deg,
		func(v: float) -> void: _mark_from_deg = v,
		UIStyle.dev_bearing).node)
	panel.add_child(UIStyle.dev_slider_row("Run m/s", 0.0, APPROACH_SPEED_MAX, 0.1, _mark_run_speed,
		func(v: float) -> void: _mark_run_speed = v).node)
	panel.add_child(UIStyle.dev_slider_row("Height m", MARK_HEIGHT_MIN, MARK_HEIGHT_MAX, 0.05, _mark_height,
		func(v: float) -> void: _mark_height = v).node)
	var set_view := func(v: float) -> void:
		_mark_view_deg = v
		# Live: re-orbit a delivery that's running or just finished.
		if _contest_built and _contest_b.visible and _contest_b.brain() == _mark_brain:
			_update_mark_camera()
	var degrees := func(v: float) -> String: return "%d°" % roundi(v)
	panel.add_child(UIStyle.dev_slider_row("View", 0.0, 355.0, 5.0, _mark_view_deg,
		set_view, degrees).node)

	var contested := UIStyle.dev_button("CONTESTED", true)
	contested.tooltip_text = "Place one or more opponents in the mark contest"
	contested.toggled.connect(func(on: bool) -> void:
		_mark_contested = on
		if _mark_active:
			_launch_mark_preview(_mark_tier)
	)
	panel.add_child(contested)

	panel.add_child(UIStyle.dev_slider_row("Opponents", 1.0, 5.0, 1.0, float(_mark_opponent_count),
		func(v: float) -> void:
			_mark_opponent_count = clampi(roundi(v), 1, 5)
			if _mark_active:
				_launch_mark_preview(_mark_tier),
		func(v: float) -> String: return "%d" % roundi(v)).node)

	# CUE: whose countdown the Aggressive press and B's ring follow.
	var cues := []
	for source in MARK_CUE_NAMES.size():
		cues.append([MARK_CUE_NAMES[source],
			func() -> void: _mark_cue_source = source as MarkCueModel.CueSource])
	var cue_row := UIStyle.dev_button_row(cues, ButtonGroup.new(), _mark_cue_source)
	var cue_label := UIStyle.dev_caption("CUE")
	cue_label.custom_minimum_size.x = UIStyle.DEV_LABEL_WIDTH - 20.0
	cue_row.add_child(cue_label)
	cue_row.move_child(cue_label, 0)
	panel.add_child(cue_row)

	# YOU PLAY: the real controls drive B; the two CUE toggles show or hide
	# the tier letter and the closing timing ring, to judge each alone.
	var manual := UIStyle.dev_button("YOU PLAY", true)
	manual.tooltip_text = "Control B yourself: stick to steer, A hold (Safe), X (Running), Y (Aggressive). Press a tier button again to re-deliver."
	manual.toggled.connect(func(on: bool) -> void:
		_mark_manual = on
		if _mark_brain != null:
			_mark_brain.manual = on)
	panel.add_child(manual)
	var letter := UIStyle.dev_button("CUE LETTER", true)
	letter.button_pressed = _mark_show_letter
	letter.toggled.connect(func(on: bool) -> void:
		_mark_show_letter = on
		if _mark_prompt != null:
			_mark_prompt.letter_mode = 1 if on else 0)
	panel.add_child(letter)
	var ring := UIStyle.dev_button("TIMING RING", true)
	ring.button_pressed = _mark_show_ring
	ring.toggled.connect(func(on: bool) -> void:
		_mark_show_ring = on
		if _mark_prompt != null:
			_mark_prompt.ring_mode = 1 if on else 0)
	panel.add_child(ring)

	return panel


## Stages one delivery: B placed so it reaches the catch spot (the contest
## target) exactly as the ball does, already running at RUN; the opponent at
## B's right shoulder or parked out of range; the ball launched as a real
## kick flight (Ball.launch with is_kick_disposal, so it's markable) on the
## velocity _mark_launch_velocity solves for. From then on it's all the real
## marking code — _step_mark_preview only presses the buttons.
func _launch_mark_preview(tier: MarkPreviewTier) -> void:
	_ensure_contest_built()
	_show_contest()
	_reset_contest_state()
	_approach_aim.visible = false
	if _mark_brain == null:
		_mark_brain = MarkPreviewBrain.new()
	if not _mark_hooks_connected:
		_mark_hooks_connected = true
		get_tree().physics_frame.connect(_sample_mark_contact)
		_contest_b.mark_caught.connect(_on_mark_preview_caught)
		_contest_b.mark_missed.connect(_on_mark_preview_missed)
	_contest_b.set_brain(_mark_brain)
	_mark_brain.safe_hold = false
	_mark_brain.running_tap = false
	_mark_brain.aggressive_tap = false
	_mark_brain.manual = _mark_manual

	_contest_b._animation._last_mark_selection = {}
	_mark_tier = tier
	_mark_active = true
	_mark_timer = 0.0
	_mark_pressed = false
	_mark_result = ""
	_mark_contact_last = NAN
	_mark_contact_dist = NAN
	_contact_result.text = "…"
	_contact_detail.text = ""
	# The real MarkPrompt over B, on the CUE picked here — the ring a human
	# would be shown, sweeping on the same countdown the scripted press uses.
	if _mark_prompt == null:
		_mark_prompt = MarkPrompt.new()
		add_child(_mark_prompt)
	_contest_b.camera = _camera
	_mark_prompt.cue_source = _mark_cue_source
	_mark_prompt.letter_mode = 1 if _mark_show_letter else 0
	_mark_prompt.ring_mode = 1 if _mark_show_ring else 0
	# The badge shows the tier picked here (RUN shows X, AGGRESSIVE Y), not
	# whichever the live prompt would choose (it always picked A).
	match tier:
		MarkPreviewTier.SAFE:
			_mark_prompt.forced_tier = Tuning.Action.MARK_SAFE
		MarkPreviewTier.RUNNING:
			_mark_prompt.forced_tier = Tuning.Action.MARK_RUNNING
		MarkPreviewTier.AGGRESSIVE:
			_mark_prompt.forced_tier = Tuning.Action.MARK_AGGRESSIVE
		_:
			_mark_prompt.forced_tier = Tuning.Action.NONE
	_mark_prompt.ball = _contest_ball
	_mark_prompt.player = _contest_b
	var t := MARK_DELIVERY_FLIGHT_TIME
	_mark_catch_spot = CONTEST_TARGET_POS
	var run_start := _mark_catch_spot - Vector3.FORWARD * _mark_run_speed * t
	_place_contest_body(_contest_b, run_start, Vector3.FORWARD, _mark_run_speed)
	_mark_brain.wish_dir = Vector3.FORWARD if _mark_run_speed > 0.05 else Vector3.ZERO
	_mark_brain.gait_value = _gait_for_speed(_mark_run_speed)

	# B faces -Z, so its right is +X. The opponents (playtest 2026-11-18)
	# stand in a line across the catch spot, MARK_OPPONENT_OFFSET apart, out
	# from B's shoulders alternately right and left, all facing the way B
	# runs: a pack for marking contests on the motor ragdoll.
	var count := _mark_opponent_count if _mark_contested else 0
	_pack.clear()
	_pack_leapt.clear()
	_pack_down.clear()
	for body: PlayerController in [_contest_a, _contest_b] + _mark_opponents:
		if body.is_ragdolled():
			body.ragdoll_controller().cancel()
	for i in 1 + _mark_opponents.size():
		var opponent := _contest_a if i == 0 else _mark_opponents[i - 1]
		var pack_brain := opponent.brain() as ContestBrain
		if pack_brain != null:
			pack_brain.aggressive_tap = false
			pack_brain.wish_dir = Vector3.ZERO
			pack_brain.gait_value = 0.0
		if i < count:
			_pack.append(opponent)
			var slot := _pack_slot(i)
			var out := (slot - _mark_catch_spot).normalized()
			var run_in: float = PACK_RUN_IN[i % PACK_RUN_IN.size()]
			var speed := run_in / _pack_leap_time()
			_place_contest_body(opponent, slot + out * run_in, -out, speed)
			opponent.visible = true
			if pack_brain != null:
				pack_brain.wish_dir = -out
				pack_brain.gait_value = _gait_for_speed(speed)
			continue
			var step := float(i / 2 + 1) * MARK_OPPONENT_OFFSET
			var side := 1.0 if i % 2 == 0 else -1.0
			_place_contest_body(opponent, _mark_catch_spot + Vector3.RIGHT * step * side, Vector3.FORWARD, 0.0)
			opponent.visible = true
		else:
			_park_mark_opponent(opponent, i)

	var target := _mark_catch_spot + Vector3.UP * _mark_height + Vector3.FORWARD * MARK_DELIVERY_AHEAD
	var start := _mark_catch_spot + _mark_source_dir() * MARK_DELIVERY_DISTANCE \
		+ Vector3.UP * MARK_DELIVERY_RELEASE_HEIGHT
	var v := _mark_launch_velocity(start, target, t)
	var dir := v.normalized()
	var up_reference := Vector3.UP if absf(dir.y) < 0.98 else Vector3.FORWARD
	_contest_ball.global_transform = Transform3D(Basis.looking_at(-dir, up_reference), start)
	_contest_ball.launch(dir, v.length(), Vector3.ZERO, null, true)
	_update_mark_camera()


## World-space unit vector from the catch spot toward where the kick comes
## from — APPROACH FROM's convention with B's facing (-Z) as front.
func _mark_source_dir() -> Vector3:
	var a := deg_to_rad(_mark_from_deg)
	return Vector3(sin(a), 0.0, -cos(a))


## Launch velocity that puts the ball at `to` after `t` seconds from `from`:
## shooting method on the same gravity + quadratic drag the Ball itself
## integrates, a few corrections from the drag-free guess. Lands within a
## few cm; Ball's catch-gravity assist near the hands does the rest, as it
## would for any kick.
func _mark_launch_velocity(from: Vector3, to: Vector3, t: float) -> Vector3:
	var v := (to - from) / t + Vector3.UP * 0.5 * Tuning.GRAVITY * t
	for i in 8:
		v += (to - _simulate_ball_flight(from, v, t)) / t
	return v


func _simulate_ball_flight(p: Vector3, v: Vector3, t: float) -> Vector3:
	var elapsed := 0.0
	while elapsed < t:
		var dt := minf(MARK_FLIGHT_SIM_STEP, t - elapsed)
		var drag := -v * v.length() * Tuning.BALL_DRAG_COEFF / Tuning.BALL_MASS
		v += (drag + Vector3.DOWN * Tuning.GRAVITY) * dt
		p += v * dt
		elapsed += dt
	return p


## Orbits the camera around the catch spot at VIEW's bearing (same
## convention again: 0 = in front of B).
func _update_mark_camera() -> void:
	if _camera_tween != null and _camera_tween.is_valid():
		_camera_tween.kill()
	var a := deg_to_rad(_mark_view_deg)
	var focus := _mark_catch_spot + Vector3.UP * 1.3
	_camera.position = focus + Vector3(sin(a), 0.0, -cos(a)) * MARK_CAMERA_RADIUS \
		+ Vector3.UP * (MARK_CAMERA_HEIGHT - 1.3)
	_camera.look_at(focus)
	# Same 66%-across framing as the single subject, clear of the menu.
	_camera.position -= _camera.global_basis.x * _screen_fraction_sidestep() \
		* (MARK_CAMERA_RADIUS / CAMERA_DISTANCE)


## Presses for B the way the MarkPrompt cue tells a human to — the same live
## mark_timing_offset() the catch is graded against, never a re-derived
## number: Safe held once the ball is near, Running tapped on arrival
## (offset 0), Aggressive tapped ACTION_CONTACT ahead of it.
func _step_mark_preview(delta: float) -> void:
	if not _mark_active:
		return
	_mark_timer += delta
	var ball := _contest_ball
	var b := _contest_b
	var tier := _mark_tier
	if tier == MarkPreviewTier.AUTO:
		match b.prompt_mark_tier(ball):
			Tuning.Action.MARK_SAFE:
				tier = MarkPreviewTier.SAFE
			Tuning.Action.MARK_RUNNING:
				tier = MarkPreviewTier.RUNNING
			Tuning.Action.MARK_AGGRESSIVE:
				tier = MarkPreviewTier.AGGRESSIVE
	if _mark_manual:
		pass   # the real input presses; this only reads the result
	elif ball.is_airborne() and not ball.is_held:
		match tier:
			MarkPreviewTier.SAFE:
				_mark_brain.safe_hold = ball.global_position.distance_to(b.catch_point_position()) < 8.0
			MarkPreviewTier.RUNNING:
				var offset := b.mark_timing_offset(ball, Tuning.Action.MARK_RUNNING)
				if not _mark_pressed and offset > -0.02 and offset < Tuning.MARK_TIMING_PAST_PEAK_OFFSET:
					_mark_brain.running_tap = true
					_mark_pressed = true
			MarkPreviewTier.AGGRESSIVE:
				# CUE picks whose countdown the press follows — the same
				# MarkCueModel.cue_press_now the on-screen ring (and, behind
				# its flag, AIBrain) uses. SHIPPED is the old inline test,
				# offset reaching -ACTION_CONTACT, unchanged.
				if not _mark_pressed and MarkCueModel.cue_press_now(b, ball, Tuning.Action.MARK_AGGRESSIVE, _mark_cue_source):
					_mark_brain.aggressive_tap = true
					_mark_pressed = true
	else:
		_mark_brain.safe_hold = false
	_step_pack(ball)
	if _mark_result == "":
		_contest_status_label.text = "MARK DELIVERY   B: %s   offset %.2f s" % [
			Tuning.Action.keys()[b._action], b.mark_timing_offset(ball, Tuning.Action.MARK_SAFE)]
	if _mark_result != "" or _mark_timer > MARK_PREVIEW_TIMEOUT or ball.is_settled():
		if _mark_result == "":
			_mark_result = "no attempt — the ball was never in reach"
			_contact_result.text = "NO ATTEMPT"
			_contest_status_label.text = "MARK DELIVERY   " + _mark_result
		_mark_active = false
		_mark_brain.safe_hold = false
		_mark_brain.wish_dir = Vector3.ZERO


## The pack (see PACK_LEAP_STAGGER): step in, leap on the countdown, and
## go down on body contact in the air or once the ball is decided.
func _step_pack(ball: Ball) -> void:
	if _pack.is_empty():
		return
	# An opponent out-marked B (the real contest, MarkContest): B's own
	# mark_caught / mark_missed never fire, so the readout says so here.
	var holder := ball.holder() as PlayerController
	if _mark_result == "" and holder != null and _pack.has(holder):
		_mark_result = "pack mark: opponent %d took it" % (_pack.find(holder) + 1)
		_contact_result.text = "PACK MARK"
		_contest_status_label.text = "MARK DELIVERY   " + _mark_result
	var live := ball.is_airborne() and not ball.is_held
	for i in _pack.size():
		var p := _pack[i]
		var brain := p.brain() as ContestBrain
		if brain == null or _pack_down.has(p):
			continue
		# Run on in to the drop, through the leap; stop once back on the
		# ground after it.
		if _pack_leapt.has(p) and float(_pack_leapt[p]) < 0.0 and p.is_on_floor() \
				and p._action != Tuning.Action.MARK_AGGRESSIVE:
			brain.wish_dir = Vector3.ZERO
			brain.gait_value = 0.0
		if live and not _pack_leapt.has(p) \
				and MarkCueModel.cue_press_now(p, ball, Tuning.Action.MARK_AGGRESSIVE, _mark_cue_source):
			_pack_leapt[p] = _mark_timer + PACK_LEAP_STAGGER * float(i)
		if _pack_leapt.has(p) and float(_pack_leapt[p]) >= 0.0 and _mark_timer >= float(_pack_leapt[p]):
			brain.aggressive_tap = true
			_pack_leapt[p] = -1.0   # pressed
	# Body contact in the air is the match rule (PlayerController.
	# _try_pack_contact): just note who it has put down.
	for p: PlayerController in _pack + [_contest_b]:
		if p.is_ragdolled():
			_pack_down[p] = true
	# The ball decided: whoever of the pack is still up spills off it.
	if _mark_result != "":
		for p: PlayerController in _pack:
			if not _pack_down.has(p) and not p.is_on_floor():
				_pack_fall(p, p.global_position - _mark_catch_spot, _contest_b)
		if not _mark_result.begins_with("caught") and not _pack_down.has(_contest_b) \
				and not _contest_b.is_on_floor():
			_pack_fall(_contest_b, _contest_b.global_position - _mark_catch_spot, _pack[0])


## When the pack leaps, seconds after the kick: the ball's flight less the
## leap's rise to contact (the press the countdown asks for).
func _pack_leap_time() -> float:
	return maxf(MARK_DELIVERY_FLIGHT_TIME - Tuning.action_contact_time(Tuning.Action.MARK_AGGRESSIVE), 0.3)


## Opponent `i`'s place in the pack: PACK_SLOT_RADIUS from the drop at
## PACK_SLOTS[i] off the line the kick comes in on.
func _pack_slot(i: int) -> Vector3:
	var toward_kick := _mark_source_dir()
	var a := deg_to_rad(float(PACK_SLOTS[i % PACK_SLOTS.size()]))
	return _mark_catch_spot + toward_kick.rotated(Vector3.UP, -a) * PACK_SLOT_RADIUS


## One body out of the pack. Whoever has taken the mark (B or an opponent)
## keeps it: they aren't knocked.
func _pack_fall(p: PlayerController, push: Vector3, by: PlayerController) -> void:
	if _pack_down.has(p) or p.is_carrying() or (p == _contest_b and _mark_result.begins_with("caught")):
		return
	if p.pack_ragdoll(push, by):
		_pack_down[p] = true


## Contact readout: how far the ball is from B's hands on the leap's contact
## frame — the number the cue is trying to bring to its minimum. Sampled on
## SceneTree.physics_frame, which fires before any node's _physics_process,
## so each sample is the state that tick's resolution will grade; the
## sample taken on the tick mark_caught / mark_missed fires is the contact
## frame's (the harness measures it the same way). _process can't do this:
## at a render rate below the physics rate it skips ticks.
func _sample_mark_contact() -> void:
	if _mark_active and _contest_b != null and _contest_b._action == Tuning.Action.MARK_AGGRESSIVE \
			and not _contest_ball.is_held:
		_mark_contact_last = _contest_ball.global_position.distance_to(_contest_b.catch_point_position())


## mark_caught fires inside _finish_mark_catch, a beat BEFORE _begin() plays
## the clip (which is when PlayerAnimation picks the variant) — so the
## readout is finished deferred, once the pick for THIS catch exists.
func _on_mark_preview_caught(tier: Tuning.Action, legal_mark: bool) -> void:
	if not _mark_active:
		return
	_mark_result = "caught %s%s" % [Tuning.Action.keys()[tier], " (legal mark)" if legal_mark else ""]
	_contact_result.text = "CAUGHT"
	if tier == Tuning.Action.MARK_AGGRESSIVE:
		_mark_contact_dist = _mark_contact_last
	_mark_brain.wish_dir = Vector3.ZERO
	_finish_mark_readout.call_deferred(tier)


func _on_mark_preview_missed(tier: Tuning.Action) -> void:
	if not _mark_active:
		return
	_mark_result = "missed %s" % Tuning.Action.keys()[tier]
	_contact_result.text = "MISSED"
	if tier == Tuning.Action.MARK_AGGRESSIVE:
		_mark_contact_dist = _mark_contact_last
		_finish_mark_readout.call_deferred(tier)   # the leap's own pick, made at the press
	else:
		_contest_status_label.text = "MARK DELIVERY   " + _mark_result + " — miss clip"


func _finish_mark_readout(tier: Tuning.Action) -> void:
	var pick: Dictionary = _contest_b._animation.last_mark_selection()
	if int(pick.get("action", -1)) == tier:
		_mark_result += " — %s (%s)" % [pick.get("state", "?"), pick.get("reason", "")]
	if tier == Tuning.Action.MARK_AGGRESSIVE:
		_mark_result += "   cue %s, ball %.2f m from the hands at contact" % [
			MARK_CUE_NAMES[_mark_cue_source], _mark_contact_dist]
	_contest_status_label.text = "MARK DELIVERY   " + _mark_result


## RESULT: what the last contest or mark delivery came to. The card is the
## outcome, the line under it the live actions (or the mark's story), and
## the block under that the tackle as resolved (see _update_contact_readout).
## Replaced the sandbox tackle model's inputs and P(break) roll on
## 2026-11-10: live tackles never roll (TackleBalance).
func _build_result_panel() -> VBoxContainer:
	var panel := _column()
	panel.add_child(UIStyle.dev_heading("Result"))
	var card := UIStyle.dev_metric_card("OUTCOME")
	_contact_result = card.value_label
	panel.add_child(card.node)
	_contest_status_label = UIStyle.dev_caption("Press a contest.", true)
	# Room for a mark's three-line story, so the columns don't jump.
	_contest_status_label.custom_minimum_size.y = 56.0
	panel.add_child(_contest_status_label)
	_contact_detail = UIStyle.dev_readout("")
	_contact_detail.clip_text = true
	_contact_detail.custom_minimum_size.y = 70.0
	panel.add_child(_contact_detail)
	return panel


## The readout: the tackle as resolved (TackleBalance on the real contact)
## and each body's state — FALL (whole ragdoll), REACT tone (upper body on
## physics, 1 = nothing lost), or nothing physical.
func _update_contact_readout() -> void:
	if _contact_result == null or _contest_a == null:
		return
	var t: Dictionary = _contest_a.last_tackle
	if _contest_kind != ContestKind.TACKLE_SLIDE and _contest_kind != ContestKind.TACKLE_LUNGE:
		_contact_result.text = "—"
	elif t.is_empty():
		_contact_result.text = "…"
	elif t.get("missed", false):
		_contact_result.text = "MISSED"
	elif not t.get("held", false):
		_contact_result.text = "BROKE"
	else:
		_contact_result.text = String(t.get("outcome", "held")).to_upper()
	# Fixed-pitch columns: each body and its stamina, then the formula's inputs.
	var lines: Array[String] = [
		"A  %-10s  stam %.2f" % [_body_state(&"a", _contest_a), _contest_a.stamina],
		"B  %-10s  stam %.2f" % [_body_state(&"b", _contest_b), _contest_b.stamina]]
	if t.has("b"):
		lines.append("b %.2f  p(break) %.2f  drive %+.1f" % [float(t.b),
			float(t.get("p_break", NAN)), float(t.get("drive", NAN))])
		lines.append("closing %.1f m/s at %.0f°" % [
			float(t.get("closing_speed", NAN)), float(t.get("approach_angle", NAN))])
	_contact_detail.text = "\n".join(lines)


## FALL (whole ragdoll), react and the lowest tone the knock left (upper
## body on physics, 1 = nothing lost), or "-": the deepest seen this
## contest.
func _body_state(tag: StringName, player: PlayerController) -> String:
	var r := player.ragdoll_controller()
	if player.is_ragdolled():
		_contact_seen[tag] = -1.0
	elif r != null and r.phase() == PlayerRagdoll.Phase.REACTING and float(_contact_seen.get(tag, 2.0)) >= 0.0:
		_contact_seen[tag] = minf(float(_contact_seen.get(tag, 2.0)), r.reaction_tone())
	var seen := float(_contact_seen.get(tag, 2.0))
	return "FALL" if seen < 0.0 else ("react %.2f" % seen if seen <= 1.0 else "-")


# ── Menu building blocks ─────────────────────────────────────────────
# Buttons, cards, headings and slider rows are UIStyle's dev_* builders.

func _make_spacer(height: float) -> Control:
	var spacer := Control.new()
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	spacer.custom_minimum_size.y = height
	return spacer


## Swaps which subject is visible/live — the bare single-figure rig for
## every plain locomotion/action/jump button, or the two-body contest for
## CONTESTS. Both keep existing once built (contest bodies keep simulating
## physics even while hidden — there are only ever these three bodies in
## this scene, no ambiguity for _nearest_player's group scan to trip over,
## same reasoning the old sandbox mode already relied on), this just picks
## which one is on screen and getting driven by _process.
func _show_single_subject() -> void:
	_subject.visible = true
	_move_camera_to(STAND_ON + Vector3(-_screen_fraction_sidestep(), CAMERA_HEIGHT, CAMERA_DISTANCE))
	if _contest_built:
		_contest_a.visible = false
		_contest_b.visible = false
		_contest_ball.visible = false
	if _approach_aim != null:
		_approach_aim.visible = false
	if _umpire != null:
		_umpire.visible = false
	if _free_player_built:
		_free_player.visible = false
	if _free_move_floor != null:
		_free_move_floor.visible = false
	_contest_stage = ContestStage.NONE
	_sequence_stage = ContestStage.NONE
	_mark_active = false

	_free_move_active = false
	_studio_floor.visible = true
	_preview_columns.visible = true
	_set_hints(false)
	_fit_menu.call_deferred()
	if _free_move_button != null:
		_free_move_button.set_pressed_no_signal(false)


func _show_contest() -> void:
	_subject.visible = false
	_contest_a.visible = true
	_contest_b.visible = true
	_contest_ball.visible = true
	_draw_approach_aim()
	_approach_aim.visible = true
	if _umpire != null:
		_umpire.visible = false
	if _free_player_built:
		_free_player.visible = false
	if _free_move_floor != null:
		_free_move_floor.visible = false
	_free_move_active = false
	if _free_move_button != null:
		_free_move_button.set_pressed_no_signal(false)
	_preview_columns.visible = true
	_set_hints(false)
	_fit_menu.call_deferred()
	_move_camera_to(STAND_ON \
		+ Vector3(-CONTEST_CAMERA_SIDESTEP, CONTEST_CAMERA_HEIGHT, CONTEST_CAMERA_DISTANCE),
		CONTEST_CAMERA_PITCH_DEG)


## Eases the camera to a framing rather than cutting. Only the two preview
## modes are ever this far apart; every plain locomotion/action button
## re-targets the same single-subject spot, so those calls settle instantly
## (the tween is already there) and cost nothing.
func move_camera_to(target: Vector3) -> void:
	_move_camera_to(target)

func show_single_subject() -> void:
	_show_single_subject()

func set_studio_floor_visible(visible_: bool) -> void:
	_studio_floor.visible = visible_

func set_root_layout_visible(visible_: bool) -> void:
	_root_layout.visible = visible_

func _move_camera_to(target: Vector3, pitch_deg := 0.0) -> void:
	if _camera_tween != null and _camera_tween.is_valid():
		_camera_tween.kill()
	var goal_rotation := Vector3(deg_to_rad(pitch_deg), 0.0, 0.0)
	if _camera.position.is_equal_approx(target):
		_camera.rotation = goal_rotation
		return
	_camera_tween = create_tween().set_parallel()
	_camera_tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_camera_tween.tween_property(_camera, "position", target, CAMERA_MOVE_TIME)
	_camera_tween.tween_property(_camera, "rotation", goal_rotation, CAMERA_MOVE_TIME)


## Converts SUBJECT_SCREEN_FRACTION (0=left edge, 0.5=centre, 1=right edge)
## into a world-space camera sidestep at CAMERA_DISTANCE, using the
## camera's own horizontal FOV — this is what makes the 66%-across framing
## hold across window resolutions instead of a hardcoded metre offset.
func _screen_fraction_sidestep() -> float:
	var half_width_at_distance := CAMERA_DISTANCE * tan(deg_to_rad(_camera.fov) * 0.5) * _camera.get_viewport().get_visible_rect().size.aspect()
	# fraction 0.5 => sidestep 0 (centred); 1.0 => full half-width right.
	return (SUBJECT_SCREEN_FRACTION - 0.5) * 2.0 * half_width_at_distance


# ── Contests: real PlayerController/Ball physics, two bodies, a short
# scripted approach through the real gameplay resolvers, fixed camera —
# not a free-roam sandbox. See ContestKind/CONTESTS above. ───────────────

## Physics floor only — split out of _ensure_contest_built so free-move
## can get somewhere to stand without paying for two PlayerControllers it
## doesn't use. Shared by both.
func _ensure_contest_floor_built() -> void:
	if _contest_floor != null:
		return
	_contest_floor = _build_contest_floor()
	add_child(_contest_floor)


func _ensure_contest_ball_built() -> void:
	if _contest_ball != null:
		return
	_contest_ball = BallScene.instantiate()
	add_child(_contest_ball)


## Same-frame-construction-race workaround (HANDOVER.md (archived, see docs/LESSONS.md), Tackle
## Sandbox + TACKLED entries): a handful of throwaway PlayerControllers
## spawned and freed first, ahead of any PlayerController that actually
## matters. Split into its own guarded function so whichever of contests
## or free-move builds first pays this cost exactly once, rather than it
## being tied to _ensure_contest_built specifically.
func _ensure_player_construction_warmed() -> void:
	if _player_construction_warmed:
		return
	_player_construction_warmed = true
	for i in 3:
		var throwaway := PlayerScene.instantiate()
		add_child(throwaway)
		throwaway.queue_free()


func _ensure_contest_built() -> void:
	if _contest_built:
		return
	_contest_built = true

	_ensure_contest_floor_built()
	_ensure_player_construction_warmed()
	_ensure_contest_ball_built()

	# high_detail set before add_child so the rig's own _ready() builds the
	# fuller mesh — same window, same one-to-three-bodies budget as the
	# single subject (see HumanoidRig.high_detail).
	_contest_a = PlayerScene.instantiate()
	_contest_a.team = Tuning.Team.HOME
	(_contest_a.get_node("Rig") as HumanoidRig).high_detail = true
	add_child(_contest_a)
	_contest_a.global_position = Vector3(-2.0, 0.0, 0.0)
	_brain_a = ContestBrain.new()
	_contest_a.set_brain(_brain_a)

	_contest_b = PlayerScene.instantiate()
	_contest_b.team = Tuning.Team.AWAY
	var rig_b := _contest_b.get_node("Rig") as HumanoidRig
	rig_b.away_kit = true
	rig_b.high_detail = true
	add_child(_contest_b)
	_contest_b.global_position = Vector3(2.0, 0.0, 0.0)   # distinct from A's spot from frame 0
	_brain_b = ContestBrain.new()
	_contest_b.set_brain(_brain_b)

	# MARK DELIVERY's extra opponents (CONTESTED, Opponents 2-5). HOME, like
	# A: B is AWAY. Parked well away, apart, when unused, so they never
	# touch the other contests.
	_mark_opponents.clear()
	for i in 4:
		var opponent := PlayerScene.instantiate()
		opponent.team = Tuning.Team.HOME
		(opponent.get_node("Rig") as HumanoidRig).high_detail = false
		add_child(opponent)
		opponent.set_brain(ContestBrain.new())
		_mark_opponents.append(opponent)
		_park_mark_opponent(opponent, i + 1)


## Out of the way: A at MARK_OPPONENT_PARK (as before), the extra opponents
## in a row past it.
func _park_mark_opponent(opponent: PlayerController, index: int) -> void:
	_place_contest_body(opponent, MARK_OPPONENT_PARK + Vector3.RIGHT * 3.0 * float(index), Vector3.FORWARD, 0.0)
	opponent.visible = false


## A small, flat collision floor — deliberately not the full 165x135m
## Field scene (design brief: "remove it... instead of me being able to
## move the player around freely it is fixed"); a fixed-camera vignette
## only ever needs a few metres of ground under two bodies, not a full
## oval with markings and goalposts. Same StaticBody3D/BoxShape3D shape
## and collision_layer=1/mask=0 as Field's own "Ground" node, just sized
## for this screen instead.
func _build_contest_floor() -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "ContestFloor"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	# 40 m, not 20: MARK DELIVERY's marker can run in from ~12 m out at a
	# sprint, and the ball lands long when it isn't caught.
	box.size = Vector3(40.0, 2.0, 40.0)
	shape.shape = box
	shape.position = Vector3(0.0, -1.0, 0.0)
	body.add_child(shape)
	return body


## Field Umpire rig, built on the first UMPIRE_BALL-UP press — its own
## HumanoidRig (via kit_* overrides) and hand-posed throw-up, nothing to do
## with the two contest PlayerControllers. See umpire.gd.
func _ensure_umpire() -> void:
	if _umpire != null:
		return
	_umpire = Umpire.new()
	_umpire.role = Umpire.Role.FIELD
	add_child(_umpire)
	_umpire.visible = false


## Clears both contest bodies + both brains back to a clean slate. Shared
## by _launch_contest and _launch_sequence so neither leaves the other's
## last run bleeding into the next (a live tackle hold, a pending dash, a
## still-running stage timer).
func _reset_contest_state() -> void:
	_contest_stage = ContestStage.NONE
	_sequence_stage = ContestStage.NONE
	_mark_active = false

	if _contest_a == null or _contest_b == null:
		return

	# MARK DELIVERY swaps B onto its own brain and leaves it mid-walk-back
	# off a mark — hand both back to the contests in a clean state.
	if _contest_b.brain() != _brain_b:
		_contest_b.set_brain(_brain_b)
	_contest_b._end_mark_retreat()
	_contest_b._mark_readying = false
	_contest_b._gather_cooldown = 0.0
	# MARK DELIVERY lends B the viewer camera so its MarkPrompt can project;
	# the other contests never had one.
	_contest_b.camera = null
	if _mark_prompt != null:
		_mark_prompt.player = null
	_contest_a.visible = true

	_contest_a.velocity = Vector3.ZERO
	_contest_b.velocity = Vector3.ZERO
	_contest_a._stun_timer = 0.0
	_contest_b._stun_timer = 0.0
	_contest_a._action = Tuning.Action.NONE
	_contest_b._action = Tuning.Action.NONE
	_contest_a._bump_dash_timer = 0.0
	_contest_a._bump_dash_active = false
	_contest_a._bump_cooldown = 0.0
	_contest_a._lunge_tap_cooldown = 0.0
	_contest_a._smother_dive_timer = 0.0
	_contest_a._smother_dive_cooldown = 0.0
	_contest_a._knockdown_hop_timer = 0.0
	_contest_b._knockdown_hop_timer = 0.0
	# A Slide connect locks the two bodies together for the length of the
	# grab (PlayerController._begin_tackle_hold) — re-running a scenario
	# while one is still live would have the new setup's teleported
	# positions immediately dragged back toward the old contest.
	_contest_a._end_tackle_hold()
	_contest_b._end_tackle_hold()
	_contest_a._end_mark_retreat()
	_contest_a.drop_ball()
	_contest_b.drop_ball()
	_contest_ball.unlock()

	for brain in [_brain_a, _brain_b]:
		brain.wish_dir = Vector3.ZERO
		brain.gait_value = 0.0
		brain.tackle_wanted = false
		brain.lunge_wanted = false
		brain.smother_wanted = false
		brain.kick_wanted = false
		brain.bounce_wanted = false


## Resets both contest bodies' timers/possession/brain wants, then sets up
## whichever scenario `kind` is — see ContestKind. Re-callable: pressing
## the same CONTESTS button again just tears down and re-runs the same
## scenario from scratch, the "generate another character and run the
## simulation" behaviour applying every time, not just the first.
func _launch_contest(kind: ContestKind) -> void:
	_contest_kind = kind
	_ensure_contest_built()
	_show_contest()
	_reset_contest_state()

	# Every scenario stages the same way — see CONTEST_TARGET_POS. A spawns
	# on APPROACH FROM's bearing already moving at APPROACH SPEED (not from
	# a standstill), so the speed it meets B at is the speed asked for, not
	# whatever a few metres of acceleration happened to reach. That also
	# makes the AUTO tackle-model dspeed read back APPROACH SPEED itself.
	var run_dir := -_approach_source_dir()
	_contest_run_dir = run_dir
	_place_contest_body(_contest_b, CONTEST_TARGET_POS, Vector3.FORWARD, 0.0)
	_place_contest_body(_contest_a, _approach_start(kind), run_dir, _approach_speed)
	_brain_a.wish_dir = run_dir
	_brain_a.gait_value = _gait_for_speed(_approach_speed)

	match kind:
		# TACKLE — SLIDE is the one to watch for the hold: once it
		# connects, the two bodies are pinned together at Tuning.TACKLE_
		# HOLD_DISTANCE and turned to face each other for the full 1.0s
		# grab, so the tackler is visibly wrapped around the carrier
		# rather than the two clips playing side by side. Nothing here
		# arranges that — it comes from the real _try_tackle path this
		# vignette already runs through.
		ContestKind.TACKLE_SLIDE, ContestKind.TACKLE_LUNGE:
			_contest_b.give_possession(_contest_ball)
			if kind == ContestKind.TACKLE_SLIDE:
				_brain_a.tackle_wanted = true
			else:
				_brain_a.lunge_wanted = true
			# B runs on along their facing at CONTACT's pace.
			_contest_b.velocity = Vector3.FORWARD * _b_speed
			_contest_b._speed = _b_speed
			_brain_b.wish_dir = Vector3.FORWARD if _b_speed > 0.05 else Vector3.ZERO
			_brain_b.gait_value = _gait_for_speed(_b_speed)
		ContestKind.BUMP_CLEAN:
			# B runs on along their own facing — see BUMP_CLEAN_CARRIER_GAIT.
			# Whether that counts as clean timing is the real resolver's call:
			# from in front it does, from behind (B running away) it doesn't.
			_contest_b.give_possession(_contest_ball)
			_contest_b.velocity = Vector3.FORWARD * Tuning.speed_for_gait(BUMP_CLEAN_CARRIER_GAIT)
			_brain_b.wish_dir = Vector3.FORWARD
			_brain_b.gait_value = BUMP_CLEAN_CARRIER_GAIT
		ContestKind.BUMP_MISS:
			# B never carries the ball, so there's no valid _try_bump_contact()
			# target however close the line runs — a genuine whiff.
			pass
		ContestKind.SMOTHER:
			_contest_b.give_possession(_contest_ball)
			_brain_a.smother_wanted = true
			_brain_b.kick_wanted = true

	_contest_stage = ContestStage.APPROACH
	_contest_timer = 0.0
	_contest_bump_triggered = false
	_contest_a.last_tackle = {}
	_contact_seen.clear()
	_contest_a.stamina = _stamina_a
	_contest_b.stamina = _stamina_b


## Teleports a contest body and points it along `facing` (ground plane),
## already moving that way at `speed`. Sets the controller's own facing/
## heading too, not just rotation.y — _update_facing() otherwise turns the
## body back toward its stale _facing_yaw over the first few frames.
func _place_contest_body(body: PlayerController, pos: Vector3, facing: Vector3, speed: float) -> void:
	var yaw := atan2(-facing.x, -facing.z)
	body.global_position = pos
	body.rotation.y = yaw
	body._facing_yaw = yaw
	body._heading = facing
	body.velocity = facing * speed


## World-space unit vector from B toward where A comes in from — the Physics
## Ragdoll Lab's _impact_source_dir with B's staging facing (-Z) as the
## basis: player-local forward is -Z, right is +X.
func _approach_source_dir() -> Vector3:
	var a := deg_to_rad(_approach_angle_deg)
	return Vector3(sin(a), 0.0, -cos(a))


## Where A and B meet if neither changes course: B's staging spot, except
## for BUMP — CLEAN, where B walks forward for the run-in's duration first.
func _approach_meet_point(kind: ContestKind) -> Vector3:
	var b_speed := 0.0
	if kind == ContestKind.BUMP_CLEAN:
		b_speed = Tuning.speed_for_gait(BUMP_CLEAN_CARRIER_GAIT)
	elif kind == ContestKind.TACKLE_SLIDE or kind == ContestKind.TACKLE_LUNGE:
		b_speed = _b_speed
	var run_in_time := float(CONTEST_RUN_IN[kind]) / _approach_speed
	return CONTEST_TARGET_POS + Vector3.FORWARD * b_speed * run_in_time


## Where A spawns for `kind`: CONTEST_RUN_IN out from the meet point along
## the bearing, and for BUMP — MISS shifted sideways so the run line passes
## beside B, not through them.
func _approach_start(kind: ContestKind) -> Vector3:
	var source := _approach_source_dir()
	var start := _approach_meet_point(kind) + source * float(CONTEST_RUN_IN[kind])
	if kind == ContestKind.BUMP_MISS:
		start += (-source).cross(Vector3.UP) * BUMP_MISS_LATERAL_OFFSET
	return start


## Inverse of Tuning.speed_for_gait — the gait a brain has to ask for to
## hold `speed` m/s.
func _gait_for_speed(speed: float) -> float:
	if speed <= 0.0:
		return 0.0
	if speed < Tuning.WALK_SPEED:
		return remap(speed, 0.0, Tuning.WALK_SPEED, 0.0, Tuning.GAIT_WALK)
	if speed < Tuning.JOG_SPEED:
		return remap(speed, Tuning.WALK_SPEED, Tuning.JOG_SPEED, Tuning.GAIT_WALK, Tuning.GAIT_JOG)
	return clampf(remap(speed, Tuning.JOG_SPEED, Tuning.SPRINT_SPEED, Tuning.GAIT_JOG, 1.0), 0.0, 1.0)


## Ground arrow from A's spawn point into B for the current scenario —
## same idea and colour as the Physics Ragdoll Lab's AimIndicator. Drawn
## from the staged geometry, not B's live position, so it keeps showing
## where this run came from after B has been tackled or knocked away.
## Speed moves it too for BUMP — CLEAN (a faster A meets B sooner).
func _draw_approach_aim() -> void:
	if _approach_aim == null:
		_approach_aim = MeshInstance3D.new()
		_approach_aim.name = "ApproachAim"
		_approach_aim.mesh = ImmediateMesh.new()
		_approach_aim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.vertex_color_use_as_albedo = true
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_approach_aim.material_override = material
		_approach_aim.visible = false
		add_child(_approach_aim)

	var mesh := _approach_aim.mesh as ImmediateMesh
	mesh.clear_surfaces()
	var source := _approach_source_dir()
	var lift := Vector3(0.0, 0.01, 0.0)
	var start := _approach_start(_contest_kind) + lift
	# Tip stops just short of the meet point, outside B's capsule.
	var tip := start - source * (float(CONTEST_RUN_IN[_contest_kind]) - 0.45)
	var head_base := tip + source * 0.4
	# Filled ribbon + head rather than the lab's 1px lines — this camera
	# sits 12m back, where a single-pixel line all but disappears.
	var side := source.cross(Vector3.UP).normalized()
	var shaft := side * 0.05
	var head := side * 0.2
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	mesh.surface_set_color(APPROACH_AIM_COLOUR)
	for v in [start - shaft, start + shaft, head_base + shaft,
			start - shaft, head_base + shaft, head_base - shaft,
			head_base - head, head_base + head, tip]:
		mesh.surface_add_vertex(v)
	mesh.surface_end()


## Drives the running scenario each frame. Bump's dash is injected directly
## (see BUMP_CONTEST_TRIGGER_RANGE's own doc comment); everything else is
## fully brain-mediated — _update_smother/_try_tackle/_try_lunge_tackle all
## fire on their own the moment the scripted approach brings the bodies
## into real range, through the identical resolvers a real match uses.
## Once resolved (or CONTEST_TIMEOUT expires), this goes quiet — the
## contest bodies keep simulating on their own (a knockdown's own Action
## duration naturally plays out the fall AND the recovery with no extra
## logic needed here), it just stops being this function's job.
func _step_contest(delta: float) -> void:
	if _contest_stage == ContestStage.NONE:
		return
	_contest_timer += delta

	if _contest_stage == ContestStage.APPROACH:
		if _contest_kind == ContestKind.BUMP_CLEAN or _contest_kind == ContestKind.BUMP_MISS:
			var to_b := _contest_b.global_position - _contest_a.global_position
			to_b.y = 0.0
			# CLEAN measures straight-line distance (B is running too);
			# MISS measures along the run line, since the line never
			# passes closer than BUMP_MISS_LATERAL_OFFSET to B anyway.
			var closed := to_b.length() <= BUMP_CONTEST_TRIGGER_RANGE \
				if _contest_kind == ContestKind.BUMP_CLEAN \
				else to_b.dot(_contest_run_dir) <= BUMP_MISS_CONTEST_TRIGGER_RANGE
			if not _contest_bump_triggered and closed:
				_contest_bump_triggered = true
				# The dash takes over from here — stop the run-in brain so
				# A pulls up after it rather than jogging on off the floor.
				_brain_a.wish_dir = Vector3.ZERO
				var dir: Vector3
				var dash_timer := Tuning.BUMP_DASH_DURATION
				if _contest_kind == ContestKind.BUMP_CLEAN:
					dir = _contest_b.global_position - _contest_a.global_position
				else:
					# Along the run line, NOT aimed at B directly — B sits close
					# enough to this line to read as a deliberate near-miss
					# (see _approach_start / BUMP_MISS_LATERAL_OFFSET) but far
					# enough to the side that the two collision capsules
					# (CapsuleShape3D radius 0.35 each, so 0.7m clears both)
					# never actually touch — aiming straight at B would just
					# collide with their capsule and stall the dash, which
					# reads as running into them, not past them. B never
					# carries the ball either way, so there's no valid
					# _try_bump_contact() target regardless of how close the
					# geometry runs — a genuine whiff, not a swing at nothing.
					dir = _contest_run_dir
					dash_timer *= BUMP_MISS_CONTEST_DASH_SCALE
				dir.y = 0.0
				_contest_a._bump_dash_direction = dir.normalized() if dir.length_squared() > 0.0001 \
					else Vector3.FORWARD
				_contest_a._bump_dash_timer = dash_timer
				_contest_a._bump_dash_active = true
				_contest_a._bump_cooldown = Tuning.BUMP_COOLDOWN

		# TACKLE_GRAB/TACKLE_TAKEDOWN are safe to treat as "resolved" —
		# _try_tackle()/_try_lunge_tackle() only ever start them in the same
		# call that also resolves the target's own TACKLE_HELD/TACKLED, so
		# each pair is simultaneous. SMOTHER_DIVE is NOT: unlike a tackle,
		# launching the dive only starts a real travel window
		# (Tuning.SMOTHER_DIVE_DURATION) before it either connects or
		# doesn't — treating "started diving" as "resolved" would cut the
		# vignette off mid-flight, before _try_smother_contact() ever gets a
		# chance to actually land it. Bump has no such false-positive: its
		# own dash never sets an Action on the bumper at all while travelling
		# (see _update_bump's own doc comment), only on resolution.
		var resolved := _contest_a._action == Tuning.Action.TACKLED \
			or _contest_a._action == Tuning.Action.TACKLE_GRAB \
			or _contest_a._action == Tuning.Action.TACKLE_TAKEDOWN \
			or _contest_a._action == Tuning.Action.TACKLE_SLING \
			or _contest_b._action == Tuning.Action.TACKLED \
			or _contest_b._action == Tuning.Action.TACKLE_HELD \
			or _contest_b._action == Tuning.Action.KNOCKED_BACK \
			or _contest_b._action == Tuning.Action.SMOTHERED
		if resolved or _contest_timer > CONTEST_TIMEOUT:
			_contest_stage = ContestStage.HOLD
			# The run-in was only ever to get A there. Left wishing on at
			# APPROACH SPEED, a slinging A slid on under his clip at the
			# action's 0.4 of it and sprinted off the floor once it ended
			# (playtest 2026-11-18); a real player lets the stick go or turns.
			if resolved and (_contest_kind == ContestKind.TACKLE_SLIDE \
					or _contest_kind == ContestKind.TACKLE_LUNGE):
				_brain_a.wish_dir = Vector3.ZERO
				_brain_a.gait_value = 0.0
				_brain_a.tackle_wanted = false
				_brain_a.lunge_wanted = false

	_update_contact_readout()
	_contest_status_label.text = "A: %s   B: %s" % [
		Tuning.Action.keys()[_contest_a._action], Tuning.Action.keys()[_contest_b._action],
	]
