shader_type spatial;
// Both faces: a pinched elbow, an armhole or a shorts leg must not show the sky.
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Build 10's photographic body: skin, eyes, kit and boots in one surface, told
// apart by the kit slot in UV2.x (SLOTS in build_10thbuild_mesh.py, as
// player_kit.gdshader). Built by tools/blender/build_10thbuild_human.py; the
// textures by build_10thbuild_textures.py. Player colours arrive as the same
// per-instance parameters as the kit shader's, so HumanoidRig sets one list.
//
// UV is the MakeHuman skin atlas (eyes: their own texture). COLOR is, on bare
// skin, how far it mixes toward the hair colour (green: faded sides, stubble);
// on the number faces, the place in the number box (red, green: half of it,
// plus a quarter); on the guernsey, blue = how far on the front (the chevron's);
// alpha is baked occlusion.

const int SLOT_NUMBER = 2;
const int SLOT_JERSEY = 1;
const int SLOT_TRIM = 3;
const int SLOT_SHORTS = 4;
const int SLOT_SOCKS = 5;
const int SLOT_BOOT = 6;
const int SLOT_SOLE = 7;
const int SLOT_STUDS = 8;
const int SLOT_EYES = 10;
const int SLOT_ACCENT = 12;
const int SLOT_TAPE = 14;
const int SLOT_FADE = 15;

/// SASH_UV_BASE and the shader half width the generator scales the chevron to.
const float SASH_UV_BASE = 2.0;
const float SASH_HALF_WIDTH = 0.068;

/// rgb skin colour, a roughness (from a specular map).
uniform sampler2D skin_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
/// Muscle and tendon relief, whole body.
uniform sampler2D skin_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
/// Tiling pores and creases.
uniform sampler2D skin_pores : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D eye_albedo : source_color, filter_linear_mipmap, repeat_disable;
/// The eyebrows, in the skin atlas.
uniform sampler2D brow_mask : hint_default_black, filter_linear_mipmap_anisotropic, repeat_disable;
/// Tiling knit for the cloth.
uniform sampler2D fabric_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
/// The average colour of skin_albedo, so kit_skin sets the player's tone.
uniform vec3 skin_mean : source_color = vec3(0.885, 0.682, 0.557);
// Unplaytested look guesses.
uniform float muscle_depth = 0.55;
uniform float pore_depth = 0.45;
uniform float pore_repeat = 48.0;
uniform float weave_repeat = 44.0;

instance uniform vec4 kit_jersey : source_color, instance_index(0) = vec4(0.86, 0.72, 0.30, 1.0);
instance uniform vec4 kit_shorts : source_color, instance_index(1) = vec4(0.12, 0.12, 0.14, 1.0);
instance uniform vec4 kit_socks : source_color, instance_index(2) = vec4(0.86, 0.72, 0.30, 1.0);
instance uniform vec4 kit_boot : source_color, instance_index(3) = vec4(0.10, 0.10, 0.11, 1.0);
instance uniform vec4 kit_skin : source_color, instance_index(4) = vec4(0.80, 0.56, 0.40, 1.0);
instance uniform vec4 kit_trim : source_color, instance_index(5) = vec4(0.94, 0.92, 0.86, 1.0);
instance uniform vec4 kit_hair : source_color, instance_index(6) = vec4(0.13, 0.09, 0.06, 1.0);
instance uniform int kit_number : instance_index(7) = 17;
instance uniform vec4 kit_accent : source_color, instance_index(8) = vec4(0.78, 0.12, 0.12, 1.0);
instance uniform int kit_sash : instance_index(9) = 1;
instance uniform float kit_boot_rough : instance_index(10) = 0.8;

#include "res://assets/shaders/kit_number.gdshaderinc"

varying flat int v_slot;
varying float v_sash;

void vertex() {
	v_slot = int(UV2.x);
	// glTF's V runs top-down, Blender's bottom-up: undo the flip.
	v_sash = 1.0 - UV2.y;
}

float sash_coverage(float d, float dd) {
	if (kit_sash == 0 || d < SASH_UV_BASE - 1.0) {
		return 0.0;
	}
	float edge = SASH_HALF_WIDTH - abs(d - SASH_UV_BASE);
	return clamp(0.5 + edge / max(dd, 1e-5), 0.0, 1.0);
}

void fragment() {
	// Derivatives and samples before any branch on the slot.
	// The number box's place is stored halved, to fit a 0..1 colour.
	vec2 dbox = fwidth(COLOR.rg) * 2.0;
	float dsash = fwidth(v_sash);
	vec4 skin = texture(skin_albedo, UV);
	vec2 muscle = texture(skin_normal, UV).rg * 2.0 - 1.0;
	vec2 pore = texture(skin_pores, UV * pore_repeat).rg * 2.0 - 1.0;
	vec2 weave = texture(fabric_normal, UV * weave_repeat).rg * 2.0 - 1.0;
	vec3 eye = texture(eye_albedo, UV).rgb;
	float brow = texture(brow_mask, UV).r;

	vec3 tone = skin.rgb * kit_skin.rgb / skin_mean;
	vec3 c = tone;
	float rough = skin.a;
	float spec = 0.32;
	float sss = 0.0;
	// Bare skin's relief; cloth and boots override it.
	vec2 bump = muscle * muscle_depth + pore * pore_depth;
	// A thin, tight top still shows the muscle under it.
	vec2 cloth = muscle * muscle_depth * 0.35 + weave * 0.40;
	bool tinted = true;

	if (v_slot == SLOT_FADE) {
		c = mix(tone, kit_hair.rgb, COLOR.g);
		c = mix(c, kit_hair.rgb + tone * 0.06, brow * 0.9);
		rough = mix(skin.a, 0.82, COLOR.g);
		sss = 0.12 * (1.0 - COLOR.g);
		tinted = false;
	} else if (v_slot == SLOT_EYES) {
		c = eye;
		rough = 0.12;
		spec = 0.35;
		bump = vec2(0.0);
	} else {
		bump = cloth;
		rough = 0.82;
		spec = 0.22;
		if (v_slot == SLOT_JERSEY) {
			// Blue is how far this point is on the front, not a tint.
			float front = smoothstep(0.35, 0.65, COLOR.b);
			c = mix(kit_jersey.rgb, kit_accent.rgb, sash_coverage(v_sash, dsash) * front);
			tinted = false;
		} else if (v_slot == SLOT_NUMBER) {
			vec2 box = COLOR.rg * 2.0 - 0.5;
			c = mix(kit_jersey.rgb, kit_trim.rgb, number_coverage(box, dbox, kit_number));
			tinted = false;
		} else if (v_slot == SLOT_TRIM) {
			c = kit_trim.rgb;
		} else if (v_slot == SLOT_SHORTS) {
			c = kit_shorts.rgb;
			rough = 0.68;
		} else if (v_slot == SLOT_SOCKS) {
			c = kit_socks.rgb;
			rough = 0.9;
		} else if (v_slot == SLOT_ACCENT) {
			c = kit_accent.rgb;
		} else if (v_slot == SLOT_TAPE) {
			c = vec3(0.76, 0.74, 0.68);
			rough = 0.9;
		} else if (v_slot == SLOT_BOOT) {
			c = kit_boot.rgb;
			rough = kit_boot_rough * 0.7;
			spec = 0.35;
			bump = weave * 0.12;
		} else if (v_slot == SLOT_SOLE) {
			c = mix(kit_boot.rgb, vec3(0.02), 0.6);
			rough = 0.7;
			bump = vec2(0.0);
		} else if (v_slot == SLOT_STUDS) {
			c = vec3(0.07);
			rough = 0.85;
			bump = vec2(0.0);
		}
	}
	// The number's and the fade's red and green aren't a tint.
	if (tinted) {
		c *= COLOR.rgb;
	}
	float open = COLOR.a;
	AO = open;
	AO_LIGHT_AFFECT = 0.4;
	ALBEDO = c * mix(1.0, open, 0.35);
	ROUGHNESS = rough;
	SPECULAR = spec;
	METALLIC = 0.0;
	SSS_STRENGTH = sss;
	NORMAL_MAP = vec3(clamp(bump, vec2(-1.0), vec2(1.0)) * 0.5 + 0.5, 1.0);
}
