class_name BodyProfile
extends RefCounted
## Per-model body data for PhysicsRagdoll (MOTOR_CONTROL_AUDIT Phase 2's
## "per-player BodyProfile"). PhysicsRagdoll.BODIES was measured on 6thbuild's
## skeleton, which Builds 7 and 8 share, so they need nothing here and get an
## empty profile: their ragdoll is exactly what it was. Build 9
## (docs/BUILD9_MODEL.md) has its own proportions, shorter thighs and upper
## arms, a longer shin and a neck bone, so its segments are refitted to its
## joints: a thigh built at 6thbuild's 0.484 m ran 5 cm past Build 9's knee.
##
## A profile holds:
##   spans   bone -> Vector2 span (BODIES' "span", skeleton units) replacing
##           the table's for that model.
##   muscles whether the ragdoll runs on MuscleModel (Tuning.MUSCLE_MODEL):
##           per-group torque caps, activation dynamics, the bounded balance.
##
## The model id comes from the skeleton's "model_id" meta, which HumanoidRig
## sets when it loads an imported model. A skeleton without it (the
## procedural rig, a lab that built one by hand) gets the empty profile.

## Build 9's segments, from its rest skeleton (9thbuild.glb, metres):
## shoulder->elbow 0.345, elbow->wrist 0.258 (+0.17 hand to the fingertips,
## the share 6thbuild's 0.445 forearm body carries past its wrist), hip->knee
## 0.432, knee->ankle 0.549. The head body starts at the neck's root (1.80 m)
## instead of the head bone (1.905 m, the skull's base) so it covers the neck
## as 6thbuild's does, and stops where Build 8's capsule does under the hair.
const SPANS := {
	"9thbuild": {
		"head": Vector2(-0.105, 0.265),
		"LeftUpperArm": Vector2(0.0, 0.345),
		"RightUpperArm": Vector2(0.0, 0.345),
		"LeftLowerArm": Vector2(0.0, 0.428),
		"RightLowerArm": Vector2(0.0, 0.428),
		"LeftUpperLeg": Vector2(0.0, 0.432),
		"RightUpperLeg": Vector2(0.0, 0.432),
		"LeftLowerLeg": Vector2(0.0, 0.549),
		"RightLowerLeg": Vector2(0.0, 0.549),
	},
	## Build 10 (tools/blender/measure_10thbuild.py): shoulder->elbow 0.355,
	## elbow->wrist 0.285 (+0.17, as above), hip->knee 0.470, knee->ankle
	## 0.521; the head from the neck's root to just under the hair.
	"10thbuild": {
		"head": Vector2(-0.11, 0.255),
		"LeftUpperArm": Vector2(0.0, 0.355),
		"RightUpperArm": Vector2(0.0, 0.355),
		"LeftLowerArm": Vector2(0.0, 0.455),
		"RightLowerArm": Vector2(0.0, 0.455),
		"LeftUpperLeg": Vector2(0.0, 0.470),
		"RightUpperLeg": Vector2(0.0, 0.470),
		"LeftLowerLeg": Vector2(0.0, 0.521),
		"RightLowerLeg": Vector2(0.0, 0.521),
	},
}

## Other BODIES keys a model replaces. Build 10's forearm is 2.7 cm longer than
## Build 9's and its elbows were thrown further back by a lunge: 3 of the 34
## tackle scenarios past 45 degrees and 7 past 35 (Build 9: 0 and 1). A lighter
## forearm and hand with a closer stop gave 0 and 5 (ragdoll_joint_check
## --verbose). Impact results here swing with any small change, so this is the
## best of those tried, not a derived value; what is drawn is clamped whatever
## the bodies do (BodyCorrectives).
const OVERRIDES := {
	"10thbuild": {
		"LeftLowerArm": {"mass": 1.6, "limits": Vector2(-15.0, 120.0)},
		"RightLowerArm": {"mass": 1.6, "limits": Vector2(-15.0, 120.0)},
	},
}

var model_id := ""
var spans := {}
var overrides := {}
## Whether this model's ragdoll runs on MuscleModel and the bounded balance.
var muscles := false


static func for_skeleton(skeleton: Skeleton3D) -> BodyProfile:
	var id := ""
	if skeleton != null and skeleton.has_meta(&"model_id"):
		id = String(skeleton.get_meta(&"model_id"))
	return for_model(id)


static func for_model(id: String) -> BodyProfile:
	var p := BodyProfile.new()
	p.model_id = id
	if Tuning.RAGDOLL_BODY_FIT and Tuning.RAGDOLL_BODY_FIT_MODELS.has(id):
		p.spans = SPANS.get(id, {})
		p.overrides = OVERRIDES.get(id, {})
	p.muscles = Tuning.MUSCLE_MODEL and Tuning.MUSCLE_MODEL_MODELS.has(id)
	return p


## `spec` (a BODIES row) as this model wants it: the same dictionary when
## nothing changes, else a copy with the fitted span and overrides.
func fit(spec: Dictionary) -> Dictionary:
	if not spans.has(spec.bone) and not overrides.has(spec.bone):
		return spec
	var out := spec.duplicate()
	if spans.has(spec.bone):
		out.span = spans[spec.bone]
	out.merge(overrides.get(spec.bone, {}), true)
	return out
