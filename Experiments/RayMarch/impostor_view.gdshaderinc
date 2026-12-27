// What life_capture.gdshaderinc, which draws the picture of a living thing, and life_impostor.gdshader,
// which shows it, have to agree on. raymarch_impostors.gd has view_of() once more, as picture_basis().

// Of a picture taken from `from`, in the box's own units: to the right, down or up, and away from there.
// Its plane goes through the middle of the box, which is the origin.
mat3 view_of(vec3 from) {
	vec3 ahead = -normalize(from);
	vec3 side = normalize(cross(ahead, abs(ahead.y) < 0.98 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
	return mat3(side, cross(side, ahead), ahead);
}

// The depth where a picture shows nothing. All others are far less.
const float NOTHING = 1000.0;

// A direction as two numbers from -1 to 1, and back.
vec2 fold_normal(vec3 n) {
	n /= abs(n.x) + abs(n.y) + abs(n.z);
	return n.z >= 0.0 ? n.xy : (1.0 - abs(n.yx)) * mix(vec2(-1.0), vec2(1.0), greaterThanEqual(n.xy, vec2(0.0)));
}

vec3 unfold_normal(vec2 e) {
	vec3 n = vec3(e, 1.0 - abs(e.x) - abs(e.y));
	float over = max(-n.z, 0.0);
	n.xy -= over * mix(vec2(-1.0), vec2(1.0), greaterThanEqual(n.xy, vec2(0.0)));
	return normalize(n);
}

// Two numbers from 0 to 1 in one, of 64 and 32 steps: a half float holds whole numbers to 2048.
float pack_two(float a, float b) {
	return floor(clamp(a, 0.0, 1.0) * 63.0 + 0.5) * 32.0 + floor(clamp(b, 0.0, 1.0) * 31.0 + 0.5);
}

vec2 unpack_two(float both) {
	return vec2(floor(both / 32.0) / 63.0, mod(both, 32.0) / 31.0);
}

// More than 0 and less than 1, for each pixel its own, evenly spread: where something is `faded` more than this,
// what takes its place is drawn, and else itself. So the two never leave a gap, nor meet.
float fade_noise(vec2 pixel_at) {
	return 0.001 + 0.998 * fract(52.9829189 * fract(dot(floor(pixel_at), vec2(0.06711056, 0.00583715))));
}
