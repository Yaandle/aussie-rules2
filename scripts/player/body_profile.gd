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
}

var model_id := ""
var spans := {}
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
	p.muscles = Tuning.MUSCLE_MODEL and Tuning.MUSCLE_MODEL_MODELS.has(id)
	return p


## `spec` (a BODIES row) as this model wants it: the same dictionary when
## nothing changes, else a copy with the fitted span.
func fit(spec: Dictionary) -> Dictionary:
	if not spans.has(spec.bone):
		return spec
	var out := spec.duplicate()
	out.span = spans[spec.bone]
	return out
