// Shows living things far away as pictures of themselves (life_capture.gdshaderinc), all of them in one
// MultiMesh: raymarch_impostors.gd has one instance for each, scaled to half its box. The light, the shadows and other
// meshes meet them as they do the marched ones.
//
// For life_impostor.gdshader, and with FUR for life_impostor_fur.gdshader, which has the light of fur
// (fur_light.gdshaderinc). Each draws only its own of the instances.
#include "res://Experiments/RayMarch/impostor_view.gdshaderinc"

uniform sampler2D shapes : filter_nearest, repeat_disable;
uniform sampler2D colors : filter_nearest, repeat_disable;
// A row for each thing. RayMarchImpostors._tell_form() says what is in it.
uniform sampler2D forms : filter_nearest, repeat_disable;
// By the clock that the forms' fades go by.
uniform float now = 0.0;
uniform float ao_direct = 0.3;

// The columns of `forms`: two pictures from the camera, one of them newer, and one from the sun. Each has two.
const int PICTURES = 4;
const int OF_SUN = 8;

varying flat int which;
// The box's own axes and its middle in the world, for a unit of its own.
varying flat vec3 axis_x;
varying flat vec3 axis_y;
varying flat vec3 axis_z;
varying flat vec3 middle;
varying flat vec3 v_eye;
varying vec3 v_pos;

#ifdef FUR
// How long its hair is, in the box's own units, and how it shines.
varying flat vec3 hair_look;
#define fur_shine hair_look.y
#define fur_gloss hair_look.z
#include "res://Experiments/RayMarch/fur_light.gdshaderinc"
const float KIND = 1.0;
#else
const float KIND = 0.0;
#endif

void vertex() {
	which = INSTANCE_ID;
	vec3 hull_half = texelFetch(forms, ivec2(0, which), 0).xyz;
	axis_x = MODEL_MATRIX[0].xyz / hull_half.x;
	axis_y = MODEL_MATRIX[1].xyz / hull_half.y;
	axis_z = MODEL_MATRIX[2].xyz / hull_half.z;
	middle = MODEL_MATRIX[3].xyz;
	mat3 turned = mat3(axis_x, axis_y, axis_z);
	float size2 = dot(axis_x, axis_x);
	// The camera, or the light, in the box's own units. One that has parallel rays is put far off.
	v_eye = PROJECTION_MATRIX[2][3] == 0.0 ? INV_VIEW_MATRIX[2].xyz * turned / sqrt(size2) * 200.0 * length(hull_half)
			: (INV_VIEW_MATRIX[3].xyz - middle) * turned / size2;
	// A quad before the box, as large as the box is from here.
	mat3 view = view_of(v_eye);
	float off = length(v_eye);
	vec2 wide = vec2(0.0);
	for (int i = 0; i < 8; i++) {
		vec3 corner = hull_half * (vec3(float(i & 1), float((i >> 1) & 1), float(i >> 2)) * 2.0 - 1.0) * view;
		wide = max(wide, abs(corner.xy) * off / max(off + corner.z, 0.01 * off));
	}
	float front = max(off - dot(abs(view[2]), hull_half), 0.01 * off);
	v_pos = v_eye + (view * vec3(VERTEX.xy * wide, off)) * front / off;
	float shown = texelFetch(forms, ivec2(2, which), 0).a;
	bool pictured = texelFetch(forms, ivec2(IN_SHADOW_PASS ? OF_SUN : PICTURES + 2 * int(texelFetch(forms, ivec2(3, which), 0).b), which), 0).a > 0.0;
	pictured = pictured && texelFetch(forms, ivec2(3, which), 0).a == KIND;
#ifdef FUR
	hair_look = texelFetch(forms, ivec2(1, which), 0).xyz;
#endif
	POSITION = shown > 0.0 && pictured ? PROJECTION_MATRIX * VIEW_MATRIX * vec4(turned * v_pos + middle, 1.0) : vec4(2.0, 2.0, 2.0, 1.0);
}

// What a picture shows along a ray.
struct Seen {
	// From 0 to 1, how much of the texels around has something.
	float cover;
	// How far along the ray.
	float t;
	vec3 normal;
	vec3 color;
	// What shades it, what goes through, how it glows and how rough it is.
	vec2 light;
	vec2 look;
#ifdef FUR
	// Which way the hairs go.
	vec3 along;
#endif
};

Seen look_up(int column, vec3 rd) {
	Seen seen;
	seen.cover = 0.0;
	seen.t = 0.0;
	seen.normal = vec3(0.0);
	seen.color = vec3(0.0);
	seen.light = vec2(0.0);
	seen.look = vec2(0.0);
#ifdef FUR
	seen.along = vec3(0.0);
#endif
	vec4 from = texelFetch(forms, ivec2(column, which), 0);
	vec4 tile = texelFetch(forms, ivec2(column + 1, which), 0);
	if (from.w <= 0.0) {
		return seen;
	}
	vec3 hull_half = texelFetch(forms, ivec2(0, which), 0).xyz;
	mat3 view = view_of(from.xyz);
	float off = length(from.xyz);
	// The ray as the picture has it, where a place further along it may be another texel.
	vec3 o = v_eye * view;
	vec3 d = rd * view;
	vec3 safe = mix(rd, vec3(1e-6), lessThan(abs(rd), vec3(1e-6)));
	vec3 to_front = (-sign(safe) * hull_half - v_eye) / safe;
	vec3 to_back = (sign(safe) * hull_half - v_eye) / safe;
	float first = max(to_front.x, max(to_front.y, to_front.z));
	float last = min(to_back.x, min(to_back.y, to_back.z));
	if (first >= last) {
		return seen;
	}
	float scale = off / from.w;
	vec3 a = o + d * first;
	vec3 b = o + d * last;
	int steps = clamp(int(ceil(distance(a.xy / (off + a.z), b.xy / (off + b.z)) * scale)), 1, 16);
	// Where the ray goes behind what the picture has there. One that only passes far behind a thin arm does not
	// meet it: that place on the ray is another texel.
	float t = -1.0;
	vec2 texel = vec2(0.0);
	if (steps == 1) {
		vec3 q = o - d * (o.z / d.z);
		t = -o.z / d.z;
		texel = q.xy / (off + q.z) * scale;
	} else {
		for (int i = 0; i < steps; i++) {
			float here = mix(first, last, (float(i) + 0.5) / float(steps));
			vec3 q = o + d * here;
			vec2 p = q.xy / (off + q.z) * scale;
			vec2 in_tile = floor(p + 0.5 * tile.zw);
			if (any(lessThan(in_tile, vec2(0.0))) || any(greaterThanEqual(in_tile, tile.zw))) {
				continue;
			}
			float behind = texelFetch(shapes, ivec2(tile.xy + in_tile), 0).b;
			if (behind > 0.5 * NOTHING) {
				continue;
			}
			float there = (behind - o.z) / d.z;
			q = o + d * there;
			vec2 its_own = q.xy / (off + q.z) * scale;
			if (distance(its_own, p) < 1.0) {
				t = there;
				texel = its_own;
				break;
			}
		}
		if (t < 0.0) {
			return seen;
		}
	}
	// The four texels around it. The normals and depths of what is not the same surface do not mix.
	vec2 low = floor(texel + 0.5 * tile.zw - 0.5);
	vec2 part = texel + 0.5 * tile.zw - 0.5 - low;
	vec4 shape[4];
	float weight[4];
	float most = 0.0;
	float its_depth = 0.0;
	for (int i = 0; i < 4; i++) {
		vec2 corner = vec2(float(i & 1), float(i >> 1));
		vec2 in_tile = low + corner;
		bool inside = all(greaterThanEqual(in_tile, vec2(0.0))) && all(lessThan(in_tile, tile.zw));
		shape[i] = inside ? texelFetch(shapes, ivec2(tile.xy + in_tile), 0) : vec4(0.0, 0.0, NOTHING, 0.0);
		vec2 share = mix(1.0 - part, part, corner);
		weight[i] = shape[i].b < 0.5 * NOTHING ? share.x * share.y : 0.0;
		seen.cover += weight[i];
		if (weight[i] > most) {
			most = weight[i];
			its_depth = shape[i].b;
		}
	}
	float sum = 0.0;
	float depth = 0.0;
	for (int i = 0; i < 4; i++) {
		if (weight[i] <= 0.0 || abs(shape[i].b - its_depth) > 4.0 * from.w) {
			continue;
		}
		vec2 in_tile = low + vec2(float(i & 1), float(i >> 1));
		vec4 color = texelFetch(colors, ivec2(tile.xy + in_tile), 0);
		sum += weight[i];
		depth += weight[i] * shape[i].b;
		seen.normal += weight[i] * unfold_normal(shape[i].rg);
#ifdef FUR
		seen.along += weight[i] * unfold_normal(unpack_two(shape[i].a) * 2.0 - 1.0);
#else
		seen.look += weight[i] * unpack_two(shape[i].a);
#endif
		seen.color += weight[i] * color.rgb;
		seen.light += weight[i] * unpack_two(color.a);
	}
	if (sum > 0.0) {
		seen.t = (depth / sum - o.z) / d.z;
		seen.normal /= sum;
		seen.look /= sum;
		seen.color /= sum;
		seen.light /= sum;
	}
	return seen;
}

void fragment() {
	vec4 through = texelFetch(forms, ivec2(1, which), 0);
	vec4 glows = texelFetch(forms, ivec2(2, which), 0);
	// The marched one has the other pixels.
	if (glows.a <= fade_noise(FRAGCOORD.xy)) {
		discard;
	}
	vec3 rd = normalize(v_pos - v_eye);
	mat3 turned = mat3(axis_x, axis_y, axis_z);
	Seen seen;
	float enough = 0.5;
	if (IN_SHADOW_PASS) {
		seen = look_up(OF_SUN, rd);
		seen.t += texelFetch(forms, ivec2(0, which), 0).a;
	} else {
		// From the older picture to the newer, in the time that the next one takes to come.
		vec4 fade = texelFetch(forms, ivec2(3, which), 0);
		int newer = int(fade.b);
		float mixed = clamp((now - fade.r) * fade.g, 0.0, 1.0);
		seen = look_up(PICTURES + 2 * newer, rd);
		if (mixed < 1.0) {
			Seen old = look_up(PICTURES + 2 * (1 - newer), rd);
			float mine = mixed * seen.cover;
			float its = (1.0 - mixed) * old.cover;
			float share = mine / max(mine + its, 1e-6);
			// Where only one of them has something, each pixel changes at a time of its own, not all at half way.
			enough += (fade_noise(FRAGCOORD.xy) - 0.5) * 0.95 * abs(seen.cover - old.cover);
			seen.cover = mine + its;
			seen.t = mix(old.t, seen.t, share);
			seen.normal = mix(old.normal, seen.normal, share);
			seen.color = mix(old.color, seen.color, share);
			seen.light = mix(old.light, seen.light, share);
			seen.look = mix(old.look, seen.look, share);
#ifdef FUR
			seen.along = mix(old.along, seen.along, share);
#endif
		}
	}
	if (seen.cover < enough) {
		discard;
	}
	vec3 surf_view = (VIEW_MATRIX * vec4(turned * (v_eye + rd * seen.t) + middle, 1.0)).xyz;
	vec4 clip = PROJECTION_MATRIX * vec4(surf_view, 1.0);
	// Reverse Z: nearer is larger. Never nearer than the quad, as depth_behind promises.
	DEPTH = min(clip.z / clip.w, FRAGCOORD.z);
	if (!IN_SHADOW_PASS) {
		ALBEDO = seen.color;
		NORMAL = normalize((VIEW_MATRIX * vec4(turned * seen.normal, 0.0)).xyz);
#ifdef FUR
		// As in raymarch_life.gdshaderinc. An eye is where no hair is.
		float eye = 1.0 - seen.light.y;
		v_hair = normalize((VIEW_MATRIX * vec4(turned * seen.along, 0.0)).xyz + 1e-6);
		// AO is from 0.25 at the skin to 1 at the tips.
		v_fur = vec2((1.0 - seen.light.x) / 0.75, 1.0 - eye);
		ROUGHNESS = mix(1.0, 0.08, eye);
		SPECULAR = 0.5 * eye;
		AO = seen.light.x;
		LIGHT_VERTEX = surf_view + (VIEW_MATRIX * vec4(turned * seen.normal, 0.0)).xyz * 0.5 * hair_look.x;
#else
		ROUGHNESS = seen.look.y;
		SPECULAR = 0.4;
		BACKLIGHT = through.rgb * seen.light.y;
		EMISSION = glows.rgb * 2.0 * seen.look.x;
		AO = 1.0 - through.a * (1.0 - seen.light.x);
		AO_LIGHT_AFFECT = ao_direct;
		LIGHT_VERTEX = surf_view;
#endif
	}
}
