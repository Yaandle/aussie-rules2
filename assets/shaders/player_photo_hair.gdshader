shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Build 10's hair cards, eyebrows and eyelashes (hair_atlas.png: grey with
// alpha, mid grey = the player's hair colour). COLOR.g thins a card where the
// sides are faded; COLOR.r falls to 0 at the mullet's lower edge; COLOR.a is
// baked occlusion. cull_disabled: a card is seen from both sides.

uniform sampler2D cards : filter_linear_mipmap_anisotropic, repeat_disable;

instance uniform vec4 kit_hair : source_color, instance_index(6) = vec4(0.13, 0.09, 0.06, 1.0);

// Smooth noise across the strands (u), 0 to 1.
float comb(float x) {
	float a = fract(sin(floor(x) * 91.7) * 4375.5);
	float b = fract(sin((floor(x) + 1.0) * 91.7) * 4375.5);
	return mix(a, b, smoothstep(0.0, 1.0, fract(x)));
}

void fragment() {
	vec4 card = texture(cards, UV);
	vec2 texels = UV * vec2(textureSize(cards, 0));
	// Mips thin a strand's alpha until the hair goes bald at a distance.
	vec2 step_size = fwidth(texels);
	float level = max(0.0, log2(max(step_size.x, step_size.y)));
	// The mullet ends in points of hair, not in the card's outline.
	float reach = comb(UV.x * 380.0 + UV.y * 40.0) * 0.8;
	ALPHA = clamp(card.a * (1.0 + 0.3 * level), 0.0, 1.0) * COLOR.g
		* smoothstep(reach - 0.08, reach + 0.08, COLOR.r);
	ALPHA_SCISSOR_THRESHOLD = 0.38;
	ALPHA_ANTIALIASING_EDGE = 0.25;
	ALPHA_TEXTURE_COORDINATE = texels;
	// A flat hair colour this dark crushes the strand texture to black: lift
	// it a little, more in the lighter strands. Unplaytested look guess.
	float strand = card.r * 2.0;
	// Streaks of lighter and darker locks, or the back of the head is one flat shape.
	float lock = 0.75 + 0.6 * comb(UV.x * 130.0 - UV.y * 25.0);
	ALBEDO = (kit_hair.rgb * 1.8 + vec3(0.022, 0.014, 0.008)) * strand * strand * lock * mix(1.0, COLOR.a, 0.35);
	// Much sheen on dark hair turns it sky blue.
	ROUGHNESS = mix(0.78, 0.60, smoothstep(0.9, 1.4, strand));
	SPECULAR = 0.12;
	AO = COLOR.a;
	AO_LIGHT_AFFECT = 0.4;
}
