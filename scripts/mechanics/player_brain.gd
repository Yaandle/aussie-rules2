class_name PlayerBrain
extends RefCounted

## What decides a player's movement and actions each frame — human input
## or AI — behind one interface (design doc §7's Full Game needs both on
## the same PlayerController).
##
## Before this, PlayerController called InputManager/Input directly, so
## only one player could ever be controlled. Every query it made moves
## here unchanged; only where the answer comes from changes.
##
## update() does one think per physics frame for brains that need it
## (AIBrain caches a decision here rather than re-deriving it on every
## getter call); the base implementation is a no-op because HumanBrain
## reads live input on each call and has nothing to precompute.

func update(_controller: PlayerController, _delta: float) -> void:
	pass


## World-space movement intent, length 0..1. PlayerController camera-
## relativises nothing itself any more — a human brain does that against
## the controller's assigned camera; an AI brain already thinks in world
## space, so there is nothing to convert.
func wish_direction(_controller: PlayerController) -> Vector3:
	return Vector3.ZERO


## 0..1, fed to Tuning.speed_for_gait — see InputManager.get_gait.
func gait() -> float:
	return 0.0


## Held-down semantics: true for as long as kick stance/charge should be
## held (LT on a pad) — see PlayerController._update_charge.
func wants_kick() -> bool:
	return false


## Edge-triggered: true for the one frame the kick should actually fire
## (RT tap on a pad), while wants_kick() is still held. Only consulted
## while stance is active; ignored otherwise.
func wants_kick_execute() -> bool:
	return false


## Direct 0..1 override for kick power — "where the end of the trajectory
## line currently reaches to" — or a negative sentinel to mean "no
## override, ramp over hold duration instead" (see
## PlayerController._update_charge). Only a human on a gamepad has stick
## position to read this way; keyboard and AI always fall through to the
## ramp.
func kick_charge_override() -> float:
	return -1.0


## Where a non-human brain wants its kick to go, or null. While the stance
## holds, PlayerController._update_kick_aim steers the aim at this point,
## allowing for the momentum the carrier puts into the ball. A human aims
## with the stick or mouse instead; a brain that returns null keeps the
## aim it had at stance start (its body facing).
func kick_aim_point() -> Variant:
	return null


## Edge-triggered: true for the one frame the action should fire.
func wants_handball() -> bool:
	return false


func wants_bounce() -> bool:
	return false


func wants_tackle() -> bool:
	return false


## Whether the tackle button (B) is the hip-and-shoulder bump rather than the
## Slide for this brain (Tuning.B_BUTTON_BUMP; PlayerController
## _update_slide_dive). A human's only: the AI's wants_tackle() stays its
## Slide, so all-AI matches don't change.
func tackle_button_bumps() -> bool:
	return false


## Held: the tackle button is still down, for a little more effort once the
## arms are on (Tuning's "The tackle contest"). AI never holds it.
func tackle_held() -> bool:
	return false


## Edge-triggered: true for the one frame a Lunge tackle should be attempted
## (Q/X tap, not carrying) — see PlayerController._try_lunge_tackle. Shares
## its physical binding with wants_handball()/wants_mark_running()/
## wants_smother() — target state, not the input layer, decides which of
## those actually fires on any given press. AI never attempts this — only
## AIBrain's existing wants_tackle() standing/Slide-tackle behavior is in
## AI's scope (design doc: AI never attempts Running/Aggressive marks,
## spoil, smother, bump, Hit-Out, or Lunge) — AIBrain and CommandBrain both
## inherit this base false with no override, same as wants_mark_running()/
## wants_smother() today.
func wants_lunge_tackle() -> bool:
	return false


## Whether a Lunge press is waiting, without spending it — so
## PlayerController._try_lunge_tackle can leave a press made a moment
## before a carrier is in reach buffered rather than wasting it. Brains with
## no buffer (AI, scripted test brains) report false and keep the old
## spend-on-read behaviour.
func lunge_tackle_pending() -> bool:
	return false


## Held-down semantics, exactly like wants_kick(): true for as long as a
## Safe Mark should stay readied (A on a pad) — see
## PlayerController._update_aerial_contest. The same query, unchanged, is
## also what drives the A-as-ground-pickup case once the ball isn't
## airborne (PlayerController._update_ground_pickup) — one input, two
## meanings, decided by ball state rather than by the brain.
func wants_mark_safe() -> bool:
	return false


## Edge-triggered: true for the one frame a Running/RAC mark should be
## attempted (X tap).
func wants_mark_running() -> bool:
	return false


## Edge-triggered: true for the one frame an Aggressive/Spectacular mark
## should be attempted (Y tap) — commits to a jump immediately, whether or
## not it will connect.
func wants_mark_aggressive() -> bool:
	return false


## Edge-triggered: true for the one frame a Punch/Spoil should be
## attempted (LT tap, not carrying) — see PlayerController._try_spoil.
func wants_spoil() -> bool:
	return false


## Edge-triggered: true for the one frame a Smother should be attempted
## (RB tap, not carrying — shared with the ruck Hit-Out, which only a ruck
## contestant can use) — see PlayerController._update_smother.
func wants_smother() -> bool:
	return false


## Edge-triggered: true for the one frame a ruck contestant should attempt
## a Hit-Out (RB tap) — see PlayerController._update_ruck_contest. Only
## read while the controller has been nominated into a live contest
## (set_ruck_contestant); meaningless otherwise, same as every other
## wants_* here being read only in the context that gives it meaning.
func wants_hit_out() -> bool:
	return false


## Edge-triggered (6Y): the carrier's fend-off, "don't argue" (RB while
## carrying). See PlayerController._update_fend. AI doesn't fend yet.
func wants_fend() -> bool:
	return false


## Edge-triggered (6Y): fist the ball away in a mark contest (RB, the
## ruck tap's button, while a mark prompt is live). See
## PlayerController._try_fist. AI doesn't fist yet.
func wants_fist() -> bool:
	return false


## Held (6Z): curve the kick being struck, a snap or a banana (LB held
## while kicking). See PlayerController._curve_kick.
func wants_kick_curve() -> bool:
	return false


## Held-down semantics, exactly like wants_kick()/wants_mark_safe(): true
## for as long as bump stance should be held (LB on a pad) — see
## PlayerController._update_bump. The flick that actually commits a bump
## comes from InputManager.flick_vector() directly, not through a brain
## method, since it's a raw device gesture rather than a per-player intent.
func wants_bump_stance() -> bool:
	return false


## Edge-triggered: the carrier's juke or spin (2026-12-09), the right stick
## flicked while carrying. The stick's raw (x, y) on the frame the sweep
## completes, ZERO on every other frame; PlayerController._update_evade turns
## it into a world direction and decides which move it is. AI never jukes (a
## balance call: the juke beats a committed tackle, and every AI carrier with
## it would be hard to tackle for the human).
func evade_flick() -> Vector2:
	return Vector2.ZERO


## Whether this brain's handball takes its power from how long the button is
## held (Tuning.HANDBALL_CHARGE_*). Only a human's: everyone else's handball
## goes at Tuning.HANDBALL_SPEED on the press.
func charges_handball() -> bool:
	return false


## Held: the handball button is still down (read only while charging).
func handball_held() -> bool:
	return false


## Held: the shepherd stance (LT, not carrying). AI never shepherds.
func wants_shepherd() -> bool:
	return false


## Where the body should face while the feet do something else, a direction on
## the ground, or Vector3.ZERO for "face the way it moves" (the default, and
## every human's: a stick turns the body its own way). AIBrain's off-ball flow
## (Tuning.AI_OFFBALL_FLOW) asks for it for a player holding or shadowing a man
## at a walk, who should be reading the play, not facing wherever his last
## step happened to point him. PlayerController._update_facing reads it, and
## only while the body is neither in an action, a ragdoll nor on the mark.
func look_direction(_controller: PlayerController) -> Vector3:
	return Vector3.ZERO


## Edge-triggered: true for the one frame a set shot for goal should be
## lined up (within Tuning.GOAL_SET_SHOT_MAX_DISTANCE of goal, still under
## mark/free-kick protection) — see PlayerController._update_charge. AI has
## its own goal-shot decision in AIBrain's carrying logic, so this stays
## false there same as every other human-only want above.
func wants_goal_set_shot() -> bool:
	return false


## World-space direction to palm a ruck tap toward, or Vector3.ZERO for
## "no opinion" — PlayerController then falls back to the move stick
## (_wish_dir), then body-forward. A human aims it with the right stick
## (playtest: RB + right stick, so moving and aiming the tap are separate
## hands); AI has no second stick and keeps the move-direction fallback.
func hit_out_aim(_controller: PlayerController) -> Vector3:
	return Vector3.ZERO
