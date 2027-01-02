shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

// Build 7's kit: the whole player is one mesh with one material, and this
// colours it. Each face carries a kit slot as the integer part of its UV2.x
// (SLOTS in tools/blender/build_7thbuild_mesh.py: keep the SLOT_* numbers
// below in step with it). The colours are per-instance parameters, which
// HumanoidRig._apply_kit_shader sets from the player's kit, so every
// player shares this one material and still wears their own team's
// colours, hair and number. A player is one draw (and one shadow draw per
// cascade) instead of the first Build 7's ten.
//
// The number: the guernsey faces on the back carry a planar projection of
// the number box in their UV (0..1, u from the viewer's left), and the
// digits are drawn here from outlines, as a signed distance, so they're
// crisp at any size without a texture. They fade out once a stroke is
// under about two pixels, where they'd only shimmer.
//
// Build 8 (tools/blender/build_8thbuild_mesh.py) adds an accent colour: the
// sock bands are their own slot (SLOT_ACCENT), and the sash is drawn here.
// Each guernsey and number vertex carries its distance across the sash in
// UV2.y, offset by 2.0 (SASH_UV_BASE in the generator), so the band is a
// straight, crisp edge whatever the faces under it. Build 7's UV2.y is a
// flat 0.5, below the offset, so it never shows a sash.
//
// Build 10 (tools/blender/build_10thbuild_mesh.py) bends that sash into a
// chevron (the same distance, measured from a V), adds white strapping tape
// and a "fade" slot (skin mixed toward the hair colour by the vertex
// colour's green: stubble and faded sides, right for any hair colour), and
// with kit_detail on uses the vertex colour as detail: rgb tints the slot's
// colour (iris, lids, mouth line), alpha is baked occlusion.

const int SLOT_SKIN = 0;
const int SLOT_JERSEY = 1;
const int SLOT_NUMBER = 2;
const int SLOT_TRIM = 3;
const int SLOT_SHORTS = 4;
const int SLOT_SOCKS = 5;
const int SLOT_BOOT = 6;
const int SLOT_SOLE = 7;
const int SLOT_STUDS = 8;
const int SLOT_HAIR = 9;
const int SLOT_EYES = 10;
const int SLOT_MOUTH = 11;
const int SLOT_ACCENT = 12;
const int SLOT_EYE_WHITE = 13;
const int SLOT_TAPE = 14;
const int SLOT_FADE = 15;

/// SASH_UV_BASE and SASH_HALF_WIDTH (m) in build_8thbuild_mesh.py.
const float SASH_UV_BASE = 2.0;
const float SASH_HALF_WIDTH = 0.068;

instance uniform vec4 kit_jersey : source_color = vec4(0.86, 0.72, 0.30, 1.0);
instance uniform vec4 kit_shorts : source_color = vec4(0.12, 0.12, 0.14, 1.0);
instance uniform vec4 kit_socks : source_color = vec4(0.86, 0.72, 0.30, 1.0);
instance uniform vec4 kit_boot : source_color = vec4(0.10, 0.10, 0.11, 1.0);
/// The model's own tone unless the kit names one (HumanoidRig.kit_skin).
instance uniform vec4 kit_skin : source_color = vec4(0.80, 0.56, 0.40, 1.0);
/// Collar and number: contrasting with the jersey (HumanoidRig._resolved_kit).
instance uniform vec4 kit_trim : source_color = vec4(0.94, 0.92, 0.86, 1.0);
instance uniform vec4 kit_hair : source_color = vec4(0.13, 0.09, 0.06, 1.0);
/// The guernsey number, 0-99.
instance uniform int kit_number = 17;
/// The sash and sock bands (Build 8): HumanoidRig._resolved_kit's "accent".
instance uniform vec4 kit_accent : source_color = vec4(0.78, 0.12, 0.12, 1.0);
/// 1 draws the sash on a model that carries it (Build 8); 0 a plain guernsey.
instance uniform int kit_sash = 1;
/// Boot roughness. 0.45 (Builds 6-7) gave dark boots a blue-white sky sheen;
/// HumanoidRig sets a matte value for Builds 8 and 9 (BOOT_ROUGHNESS_MATTE).
instance uniform float kit_boot_rough = 0.45;
/// 1 reads the vertex colour as Build 10's detail (see the header).
instance uniform int kit_detail = 0;

#include "res://assets/shaders/kit_number.gdshaderinc"

varying flat int v_slot;
varying float v_sash;

void vertex() {
	v_slot = int(UV2.x);
	// glTF's V runs top-down, Blender's bottom-up: undo the flip.
	v_sash = 1.0 - UV2.y;
}

/// How much of this pixel the sash covers, 0..1.
float sash_coverage(float d, float dd) {
	if (kit_sash == 0 || d < SASH_UV_BASE - 1.0) {
		return 0.0;
	}
	float edge = SASH_HALF_WIDTH - abs(d - SASH_UV_BASE);
	return clamp(0.5 + edge / max(dd, 1e-5), 0.0, 1.0);
}

void fragment() {
	vec2 duv = fwidth(UV);
	// Taken before any branch on the slot, like duv.
	float dsash = fwidth(v_sash);
	vec3 c = kit_skin.rgb;
	float rough = 0.62;
	if (v_slot == SLOT_JERSEY) {
		c = mix(kit_jersey.rgb, kit_accent.rgb, sash_coverage(v_sash, dsash));
		rough = 0.84;
	} else if (v_slot == SLOT_NUMBER) {
		// glTF's V runs top-down, Blender's (and the box's) bottom-up.
		vec2 box = vec2(UV.x, 1.0 - UV.y);
		// The sash stops at a jersey-coloured panel round the number, so the
		// digits read exactly as on a plain guernsey (the accent is often
		// the trim colour, and trim digits on it vanished; outlined, they
		// read as hollow shapes).
		vec2 out_of_box = max(abs(box - 0.5) - 0.5 - NUMBER_PANEL_MARGIN, vec2(0.0));
		float panel = 1.0 - clamp(max(out_of_box.x, out_of_box.y) / max(max(duv.x, duv.y), 1e-5), 0.0, 1.0);
		vec3 ground = mix(kit_jersey.rgb, kit_accent.rgb, sash_coverage(v_sash, dsash) * (1.0 - panel));
		c = mix(ground, kit_trim.rgb, number_coverage(box, duv, kit_number));
		rough = 0.84;
	} else if (v_slot == SLOT_TRIM) {
		c = kit_trim.rgb;
		rough = 0.8;
	} else if (v_slot == SLOT_SHORTS) {
		c = kit_shorts.rgb;
		rough = 0.78;
	} else if (v_slot == SLOT_SOCKS) {
		c = kit_socks.rgb;
		rough = 0.9;
	} else if (v_slot == SLOT_BOOT) {
		c = kit_boot.rgb;
		rough = kit_boot_rough;
	} else if (v_slot == SLOT_SOLE) {
		// A sole a shade off the boot: dark under a dark boot, grey under a
		// white one, never the bright fleck a fixed light sole was.
		c = mix(kit_boot.rgb, vec3(0.02), 0.6);
		rough = 0.7;
	} else if (v_slot == SLOT_STUDS) {
		// Studs and (Build 9) the boots' lace strip. 0.32 at 0.5 rough read as
		// a bright blue-white patch across the instep from the front
		// (2026-12-23); a dark grey, matte.
		c = vec3(0.07);
		rough = 0.85;
	} else if (v_slot == SLOT_HAIR) {
		c = kit_hair.rgb;
		rough = 0.85;
	} else if (v_slot == SLOT_EYES) {
		c = vec3(0.025, 0.025, 0.03);
		rough = 0.35;
	} else if (v_slot == SLOT_EYE_WHITE) {
		c = vec3(0.80, 0.78, 0.74);
		rough = 0.4;
	} else if (v_slot == SLOT_ACCENT) {
		c = kit_accent.rgb;
		rough = 0.9;
	} else if (v_slot == SLOT_MOUTH) {
		c = kit_skin.rgb * vec3(0.62, 0.52, 0.5);
		rough = 0.6;
	} else if (v_slot == SLOT_TAPE) {
		c = vec3(0.76, 0.74, 0.68);
		rough = 0.9;
	} else if (v_slot == SLOT_FADE) {
		c = mix(kit_skin.rgb, kit_hair.rgb, kit_detail == 1 ? COLOR.g : 0.0);
		rough = 0.66;
	}
	float open = 1.0;
	if (kit_detail == 1) {
		if (v_slot != SLOT_FADE) {
			c *= COLOR.rgb;
		}
		open = COLOR.a;
		c *= mix(1.0, open, 0.35);
	}
	AO = open;
	AO_LIGHT_AFFECT = 0.4;
	ALBEDO = c;
	ROUGHNESS = rough;
	METALLIC = 0.0;
}
