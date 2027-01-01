// A first pass at a part of the screen's size. Each of its rays stands for all the
// pixels it covers: it goes on only as long as nothing is nearer than those rays are wide apart, and gives how far that is.
// They then start there, and can miss nothing by it. After what defines FIRST_HULL, FIRST_DISTANCE and FIRST_STEP.

uniform int first_steps = 48;
// The camera in the thing's own units: its place, its axes (right, down, ahead), and how wide half of the view is at a distance of 1.
uniform vec3 seen_eye;
uniform mat3 seen_axes;
uniform vec2 seen_wide;
// Which part of the view is drawn here: its corner, and its size.
uniform vec4 seen_part = vec4(0.0, 0.0, 1.0, 1.0);
// A pixel's width at a distance of 1: the full picture's.
uniform float seen_pixel;

void fragment() {
	vec3 way = seen_axes * vec3(((seen_part.xy + UV * seen_part.zw) * 2.0 - 1.0) * seen_wide, 1.0);
	vec3 rd = normalize(way);
	// To the farthest corner of what the ray stands for, and a little more.
	float wide = 0.75 * length(2.0 * seen_wide * seen_part.zw * vec2(dFdx(UV.x), dFdy(UV.y)));
	vec3 safe = mix(rd, vec3(1e-6), lessThan(abs(rd), vec3(1e-6)));
	vec3 to_front = (-sign(safe) * FIRST_HULL - seen_eye) / safe;
	vec3 to_back = (sign(safe) * FIRST_HULL - seen_eye) / safe;
	float t = max(max(to_front.x, max(to_front.y, to_front.z)), 0.02);
	float last = min(to_back.x, min(to_back.y, to_back.z));
	int used = 0;
	if (t < last) {
		for (int i = 0; i < first_steps; i++) {
			float room = FIRST_DISTANCE(seen_eye + rd * t, t) - wide * t;
			used = i + 1;
			if (room < 0.25 * wide * t) {
				break;
			}
			t += room * FIRST_STEP;
			if (t > last) {
				break;
			}
		}
	}
	COLOR = vec4(t, float(used), 0.0, 1.0);
}
