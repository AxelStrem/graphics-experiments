// How a living thing stands at this moment, by what: for raymarch_life.gdshaderinc, which draws it,
// and life_wrap.gdshaderinc, which must find it in the very same pose. After sdf_life.gdshaderinc.

// Half the box's size.
uniform vec3 hull_half = vec3(1.0);
// Local units for each of its metres, and how much of it has grown.
uniform float life_scale = 1.0;
uniform float grown : hint_range(0.0, 1.0) = 1.0;
// How fast its waves go, in radians a second. The name holds "speed" for Tools/capture, which
// stops what moves by that.
uniform float life_speed = 1.0;
// Added to the time: with life_speed 0, the moment of its sway it stands still at.
uniform float life_moment = 0.0;
// How far open it is: `open_most` with the camera at open_near metres, `open_least` at open_far.
// With open_near the larger it is shy instead. Both 0: always open_most.
uniform float open_near = 0.0;
uniform float open_far = 0.0;
uniform float open_least : hint_range(0.0, 1.0) = 0.0;
uniform float open_most : hint_range(0.0, 1.0) = 1.0;

// What now_life is, with the camera at `camera` and the thing at `place` in the world, and the camera
// at `eye` in the box's own units.
vec4 life_now(vec3 camera, vec3 place, vec3 eye, float time) {
	float away = length(max(abs(eye) - hull_half, vec3(0.0)));
	float open = open_most;
	if (open_near != open_far) {
		float near = clamp((open_far - distance(camera, place)) / (open_far - open_near), 0.0, 1.0);
		open = mix(open_least, open_most, near * near * (3.0 - 2.0 * near));
	}
	// Things next to each other are not in step.
	float own_phase = TAU * drift_own_seed + dot(place, vec3(0.9, 0.7, 1.3));
	float now = time * life_speed + life_moment;
	return vec4(open, now + own_phase, 0.37 * now + 2.0 * own_phase, away);
}
