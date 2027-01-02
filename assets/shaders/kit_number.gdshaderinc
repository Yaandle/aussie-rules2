// The guernsey number, drawn from outlines as a signed distance. Shared by
// player_kit.gdshader and player_photo.gdshader.

/// The number box's width over its height: NUMBER_SIZE in the generator.
const float NUMBER_BOX_ASPECT = 1.3846;
/// A digit cell's width (its height is 1) and the gap between two digits.
const float DIGIT_W = 0.62;
const float DIGIT_GAP = 0.12;
/// How far the panel behind the number (where a sash stops) reaches past
/// the number box, in box units. Unplaytested look.
const float NUMBER_PANEL_MARGIN = 0.06;

// Chamfered block numerals: each digit is closed outlines (its outside,
// then any counters) in a DIGIT_W x 1 cell, y up, as edges (x0, y0, x1, y1).
// Made by a script from point lists; any edit keeps every outline closed.
const vec4 EDGES[151] = {
	// 0
	vec4(0.09, 0.00, 0.53, 0.00), vec4(0.53, 0.00, 0.62, 0.09), vec4(0.62, 0.09, 0.62, 0.91), vec4(0.62, 0.91, 0.53, 1.00), vec4(0.53, 1.00, 0.09, 1.00), vec4(0.09, 1.00, 0.00, 0.91), vec4(0.00, 0.91, 0.00, 0.09), vec4(0.00, 0.09, 0.09, 0.00), vec4(0.24, 0.20, 0.38, 0.20), vec4(0.38, 0.20, 0.42, 0.24), vec4(0.42, 0.24, 0.42, 0.76), vec4(0.42, 0.76, 0.38, 0.80), vec4(0.38, 0.80, 0.24, 0.80), vec4(0.24, 0.80, 0.20, 0.76), vec4(0.20, 0.76, 0.20, 0.24), vec4(0.20, 0.24, 0.24, 0.20),
	// 1
	vec4(0.24, 0.00, 0.44, 0.00), vec4(0.44, 0.00, 0.44, 1.00), vec4(0.44, 1.00, 0.28, 1.00), vec4(0.28, 1.00, 0.10, 0.84), vec4(0.10, 0.84, 0.10, 0.70), vec4(0.10, 0.70, 0.24, 0.80), vec4(0.24, 0.80, 0.24, 0.00),
	// 2
	vec4(0.09, 0.00, 0.53, 0.00), vec4(0.53, 0.00, 0.62, 0.09), vec4(0.62, 0.09, 0.62, 0.20), vec4(0.62, 0.20, 0.20, 0.20), vec4(0.20, 0.20, 0.20, 0.40), vec4(0.20, 0.40, 0.53, 0.40), vec4(0.53, 0.40, 0.62, 0.49), vec4(0.62, 0.49, 0.62, 0.91), vec4(0.62, 0.91, 0.53, 1.00), vec4(0.53, 1.00, 0.09, 1.00), vec4(0.09, 1.00, 0.00, 0.91), vec4(0.00, 0.91, 0.00, 0.80), vec4(0.00, 0.80, 0.42, 0.80), vec4(0.42, 0.80, 0.42, 0.60), vec4(0.42, 0.60, 0.09, 0.60), vec4(0.09, 0.60, 0.00, 0.51), vec4(0.00, 0.51, 0.00, 0.09), vec4(0.00, 0.09, 0.09, 0.00),
	// 3
	vec4(0.09, 0.00, 0.53, 0.00), vec4(0.53, 0.00, 0.62, 0.09), vec4(0.62, 0.09, 0.62, 0.91), vec4(0.62, 0.91, 0.53, 1.00), vec4(0.53, 1.00, 0.09, 1.00), vec4(0.09, 1.00, 0.00, 0.91), vec4(0.00, 0.91, 0.00, 0.80), vec4(0.00, 0.80, 0.42, 0.80), vec4(0.42, 0.80, 0.42, 0.60), vec4(0.42, 0.60, 0.16, 0.60), vec4(0.16, 0.60, 0.16, 0.40), vec4(0.16, 0.40, 0.42, 0.40), vec4(0.42, 0.40, 0.42, 0.20), vec4(0.42, 0.20, 0.00, 0.20), vec4(0.00, 0.20, 0.00, 0.09), vec4(0.00, 0.09, 0.09, 0.00),
	// 4
	vec4(0.38, 0.00, 0.58, 0.00), vec4(0.58, 0.00, 0.58, 0.28), vec4(0.58, 0.28, 0.62, 0.28), vec4(0.62, 0.28, 0.62, 0.48), vec4(0.62, 0.48, 0.58, 0.48), vec4(0.58, 0.48, 0.58, 1.00), vec4(0.58, 1.00, 0.38, 1.00), vec4(0.38, 1.00, 0.38, 0.48), vec4(0.38, 0.48, 0.20, 0.48), vec4(0.20, 0.48, 0.20, 1.00), vec4(0.20, 1.00, 0.09, 1.00), vec4(0.09, 1.00, 0.00, 0.91), vec4(0.00, 0.91, 0.00, 0.37), vec4(0.00, 0.37, 0.09, 0.28), vec4(0.09, 0.28, 0.38, 0.28), vec4(0.38, 0.28, 0.38, 0.00),
	// 5
	vec4(0.09, 0.00, 0.53, 0.00), vec4(0.53, 0.00, 0.62, 0.09), vec4(0.62, 0.09, 0.62, 0.51), vec4(0.62, 0.51, 0.53, 0.60), vec4(0.53, 0.60, 0.20, 0.60), vec4(0.20, 0.60, 0.20, 0.80), vec4(0.20, 0.80, 0.62, 0.80), vec4(0.62, 0.80, 0.62, 1.00), vec4(0.62, 1.00, 0.09, 1.00), vec4(0.09, 1.00, 0.00, 0.91), vec4(0.00, 0.91, 0.00, 0.40), vec4(0.00, 0.40, 0.42, 0.40), vec4(0.42, 0.40, 0.42, 0.20), vec4(0.42, 0.20, 0.00, 0.20), vec4(0.00, 0.20, 0.00, 0.09), vec4(0.00, 0.09, 0.09, 0.00),
	// 6
	vec4(0.09, 0.00, 0.53, 0.00), vec4(0.53, 0.00, 0.62, 0.09), vec4(0.62, 0.09, 0.62, 0.51), vec4(0.62, 0.51, 0.53, 0.60), vec4(0.53, 0.60, 0.20, 0.60), vec4(0.20, 0.60, 0.20, 0.80), vec4(0.20, 0.80, 0.62, 0.80), vec4(0.62, 0.80, 0.62, 1.00), vec4(0.62, 1.00, 0.09, 1.00), vec4(0.09, 1.00, 0.00, 0.91), vec4(0.00, 0.91, 0.00, 0.09), vec4(0.00, 0.09, 0.09, 0.00), vec4(0.20, 0.20, 0.42, 0.20), vec4(0.42, 0.20, 0.42, 0.40), vec4(0.42, 0.40, 0.20, 0.40), vec4(0.20, 0.40, 0.20, 0.20),
	// 7
	vec4(0.14, 0.00, 0.36, 0.00), vec4(0.36, 0.00, 0.62, 0.91), vec4(0.62, 0.91, 0.53, 1.00), vec4(0.53, 1.00, 0.09, 1.00), vec4(0.09, 1.00, 0.00, 0.91), vec4(0.00, 0.91, 0.00, 0.80), vec4(0.00, 0.80, 0.36, 0.80), vec4(0.36, 0.80, 0.14, 0.00),
	// 8
	vec4(0.09, 0.00, 0.53, 0.00), vec4(0.53, 0.00, 0.62, 0.09), vec4(0.62, 0.09, 0.62, 0.46), vec4(0.62, 0.46, 0.58, 0.50), vec4(0.58, 0.50, 0.62, 0.54), vec4(0.62, 0.54, 0.62, 0.91), vec4(0.62, 0.91, 0.53, 1.00), vec4(0.53, 1.00, 0.09, 1.00), vec4(0.09, 1.00, 0.00, 0.91), vec4(0.00, 0.91, 0.00, 0.54), vec4(0.00, 0.54, 0.04, 0.50), vec4(0.04, 0.50, 0.00, 0.46), vec4(0.00, 0.46, 0.00, 0.09), vec4(0.00, 0.09, 0.09, 0.00), vec4(0.20, 0.20, 0.42, 0.20), vec4(0.42, 0.20, 0.42, 0.40), vec4(0.42, 0.40, 0.20, 0.40), vec4(0.20, 0.40, 0.20, 0.20), vec4(0.20, 0.60, 0.42, 0.60), vec4(0.42, 0.60, 0.42, 0.80), vec4(0.42, 0.80, 0.20, 0.80), vec4(0.20, 0.80, 0.20, 0.60),
	// 9
	vec4(0.53, 1.00, 0.09, 1.00), vec4(0.09, 1.00, 0.00, 0.91), vec4(0.00, 0.91, 0.00, 0.49), vec4(0.00, 0.49, 0.09, 0.40), vec4(0.09, 0.40, 0.42, 0.40), vec4(0.42, 0.40, 0.42, 0.20), vec4(0.42, 0.20, 0.00, 0.20), vec4(0.00, 0.20, 0.00, 0.00), vec4(0.00, 0.00, 0.53, 0.00), vec4(0.53, 0.00, 0.62, 0.09), vec4(0.62, 0.09, 0.62, 0.91), vec4(0.62, 0.91, 0.53, 1.00), vec4(0.42, 0.80, 0.20, 0.80), vec4(0.20, 0.80, 0.20, 0.60), vec4(0.20, 0.60, 0.42, 0.60), vec4(0.42, 0.60, 0.42, 0.80)
};
const int DIGIT_START[11] = {0, 16, 23, 41, 57, 73, 89, 105, 113, 135, 151};

/// Signed distance from p (cell units) to digit d: negative inside.
float digit_distance(int d, vec2 p) {
	float best = 1e3;
	bool inside = false;
	for (int i = DIGIT_START[d]; i < DIGIT_START[d + 1]; i++) {
		vec4 e = EDGES[i];
		vec2 a = e.xy;
		vec2 ba = e.zw - a;
		vec2 pa = p - a;
		float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
		best = min(best, length(pa - ba * h));
		if ((a.y > p.y) != (e.w > p.y) && p.x < a.x + (p.y - a.y) * ba.x / ba.y) {
			inside = !inside;
		}
	}
	return inside ? -best : best;
}

/// How much of this pixel the number covers, 0..1. uv spans the number
/// box; two digits sit side by side, one digit is centred. duv is
/// fwidth(UV), taken before any branch on the slot (derivatives inside
/// divergent control flow aren't defined).
float number_coverage(vec2 uv, vec2 duv, int number) {
	int n = clamp(number, 0, 99);
	// Box units: the box is 1 high and NUMBER_BOX_ASPECT wide.
	vec2 p = vec2(uv.x * NUMBER_BOX_ASPECT, uv.y);
	float width = n >= 10 ? DIGIT_W * 2.0 + DIGIT_GAP : DIGIT_W;
	float x0 = (NUMBER_BOX_ASPECT - width) * 0.5;
	float sd;
	if (n >= 10) {
		float split = x0 + DIGIT_W + DIGIT_GAP * 0.5;
		bool second = p.x >= split;
		vec2 q = p - vec2(second ? x0 + DIGIT_W + DIGIT_GAP : x0, 0.0);
		sd = digit_distance(second ? n % 10 : n / 10, q);
	} else {
		sd = digit_distance(n, p - vec2(x0, 0.0));
	}
	float px = max(length(duv * vec2(NUMBER_BOX_ASPECT, 1.0)), 1e-5);
	float cover = clamp(0.5 - sd / px, 0.0, 1.0);
	// Strokes are 0.2 high: once that's under ~2 px the digits only shimmer.
	return cover * (1.0 - smoothstep(0.07, 0.14, px));
}
