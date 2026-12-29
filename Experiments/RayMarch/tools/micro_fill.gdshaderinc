// For the trial of micro-patterns (micro_test.gd): what the rays of the blocks around a pixel (micro_block.gdshaderinc) say of it, if
// they agree: how far its surface is, its normal and its occlusion. If not, how far its ray may go at once.
uniform sampler2D blocks : filter_nearest, repeat_disable;
// As raymarch_life.gdshaderinc has them for its first pass.
uniform vec3 block_eye;
uniform mat3 block_axes;
uniform vec2 block_wide = vec2(1.0);
// How far the normals of the four may be apart, as the cosine to their mean.
uniform float fill_bend = 0.9;
// How far off the place may be that they say, in pixels' widths.
uniform float fill_off = 3.0;
// Shows in green what was filled.
uniform bool fill_show = false;

struct Block {
	bool fits;
	float t;
	vec3 n;
	float occ;
	float free;
};

vec3 from_octahedral(vec2 e) {
	vec3 n = vec3(e, 1.0 - abs(e.x) - abs(e.y));
	n.xy -= mix(vec2(-1.0), vec2(1.0), greaterThanEqual(n.xy, vec2(0.0))) * max(-n.z, 0.0);
	return normalize(n);
}

Block block_look(vec3 eye, vec3 rd) {
	Block b = Block(false, 0.0, vec3(0.0), 0.0, 0.0);
	vec3 q = rd * block_axes;
	vec2 uv = q.xy / (max(q.z, 1e-4) * block_wide) * 0.5 + 0.5;
	if (q.z <= 0.0 || any(notEqual(uv, clamp(uv, 0.0, 1.0))) || distance(eye, block_eye) > 1e-4 * (1.0 + length(eye))) {
		return b;
	}
	ivec2 size = textureSize(blocks, 0);
	vec4 own = texelFetch(blocks, min(ivec2(uv * vec2(size)), size - 1), 0);
	b.free = own.x > 0.0 ? own.x * fract(own.w) : -own.x;
	vec2 at = uv * vec2(size) - 0.5;
	ivec2 base = clamp(ivec2(floor(at)), ivec2(0), size - 2);
	vec2 f = clamp(at - vec2(base), 0.0, 1.0);
	vec4 part = vec4((1.0 - f.x) * (1.0 - f.y), f.x * (1.0 - f.y), (1.0 - f.x) * f.y, f.x * f.y);
	float inverse = 0.0;
	vec3 n[4];
	bool all_hit = own.x > 0.0;
	for (int i = 0; i < 4; i++) {
		ivec2 texel = base + ivec2(i & 1, i >> 1);
		vec4 c = texelFetch(blocks, texel, 0);
		all_hit = all_hit && c.x > 0.0;
		// Over its depth a plane is straight on the screen.
		inverse += part[i] * length(vec3(((vec2(texel) + 0.5) / vec2(size) * 2.0 - 1.0) * block_wide, 1.0)) / c.x;
		n[i] = from_octahedral(c.yz);
		b.n += part[i] * n[i];
		b.occ += part[i] * floor(c.w) / 31.0;
	}
	if (!all_hit) {
		return b;
	}
	b.n = normalize(b.n + 1e-12);
	b.t = 1.0 / (q.z * inverse);
	float bend = min(min(dot(n[0], b.n), dot(n[1], b.n)), min(dot(n[2], b.n), dot(n[3], b.n)));
	// The rays of a block stop being free about so far before a bare surface: farther before it, something else is near.
	float wide = 0.75 * length(2.0 * block_wide / vec2(size)) * b.t;
	float bare = 3.0 * wide / max(-dot(rd, b.n), 0.15) + b.t / 32.0;
	b.fits = bend > fill_bend && b.t - b.free < bare;
	return b;
}
