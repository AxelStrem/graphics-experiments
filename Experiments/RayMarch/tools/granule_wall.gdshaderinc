// For the trial of granules (granule_test.gd): fills a coarsely marched wall with one patch of its real surface
// (granule_wall_draw.gdshaderinc). The patch is laid in overlapping round tiles, each with another part of it, turned its own way.
// The tiles stand on a grid of triangles in the solid's own space, so they stay where they are as the camera moves. Where they
// overlap, the one whose surface is higher is seen, so that they grow into each other. The ray goes on into that relief.

// How much deeper than the coarse surface, the slope to both sides, and the occlusion; and the traps, the steps, and how deep in the shell.
uniform sampler2D granule : filter_linear_mipmap, repeat_disable;
uniform sampler2D granule_traps : filter_linear_mipmap, repeat_disable;
uniform float patch_wide = 0.2;
uniform float granule_depth = 0.05;
uniform float coarse_levels = 4.0;
// 0 lays every tile as it was found, 1 turns them by quarters, 2 by any angle.
uniform int granule_turn = 1;
uniform int relief_steps = 12;
// How narrow the seam is.
uniform float granule_seam = 0.08;
// How much of the traps, which make the colours, is the patch's. The coarse levels come nearest to them, so their own say more
// of what the form looks like.
uniform float granule_color = 0.25;
// How much the colours differ from tile to tile.
uniform float granule_tint = 0.12;

struct Granule {
	// How much further along the ray, the normal, the occlusion, the traps, and how much of the relief there is.
	float t;
	vec3 n;
	float occ;
	vec4 trap;
	float share;
	float tint;
	float steps;
};

vec4 granule_random(vec2 id) {
	uint n = uint(int(id.x) + 32768) * 1597334673u ^ uint(int(id.y) + 32768) * 3812015801u;
	n ^= n >> 15u;
	n *= 2246822519u;
	n ^= n >> 13u;
	n *= 3266489917u;
	n ^= n >> 16u;
	return unpackUnorm4x8(n);
}

// The three tiles over a place: where each has it in the patch (xy), how it is turned (zw), and how near its middle the place is.
void granule_tiles(vec2 uv, float side, out vec4 where[3], out vec3 near, out vec3 tint) {
	vec2 on = uv / (0.38 * patch_wide);
	vec2 skewed = vec2(on.x - on.y * 0.57735027, on.y * 1.15470054);
	vec2 base = floor(skewed);
	vec2 f = skewed - base;
	bool upper = f.x + f.y > 1.0;
	vec2 id[3];
	id[0] = base + (upper ? vec2(1.0) : vec2(0.0));
	id[1] = base + vec2(1.0, 0.0);
	id[2] = base + vec2(0.0, 1.0);
	near = upper ? vec3(f.x + f.y - 1.0, 1.0 - f.y, 1.0 - f.x) : vec3(1.0 - f.x - f.y, f.x, f.y);
	for (int i = 0; i < 3; i++) {
		vec4 h = granule_random(id[i] + side * vec2(197.0, 59.0));
		vec2 middle = vec2(id[i].x + 0.5 * id[i].y, id[i].y * 0.8660254);
		float angle = granule_turn == 0 ? 0.0 : granule_turn == 1 ? floor(h.x * 3.999) * 0.5 * PI : h.x * TAU;
		vec2 turned = vec2(cos(angle), sin(angle));
		vec2 off = (on - middle) * 0.38;
		// A tile reaches 0.38 of the patch to each side; what is left over is for each to have another part of it.
		where[i] = vec4(vec2(off.x * turned.x - off.y * turned.y, off.x * turned.y + off.y * turned.x) + 0.5 + (h.yz - 0.5) * 0.24, turned);
		tint[i] = h.w;
	}
}

// How deep the relief is there, and how much of each tile is seen.
float granule_deep(vec2 uv, float side, float lod, out vec3 share) {
	vec4 where[3];
	vec3 near;
	vec3 tint;
	granule_tiles(uv, side, where, near, tint);
	vec3 deep = vec3(textureLod(granule, where[0].xy, lod).r, textureLod(granule, where[1].xy, lod).r, textureLod(granule, where[2].xy, lod).r);
	// The nearest of them has at least a third, so one whose edge is here never wins.
	vec3 score = 3.0 * near - deep / granule_depth;
	float most = max(score.x, max(score.y, score.z));
	share = clamp(1.0 + (score - most) / granule_seam, 0.0, 1.0);
	share /= share.x + share.y + share.z;
	return dot(share, deep);
}

Granule granule_fill(vec3 hit, vec3 rd, vec3 n, float wide, float all) {
	vec3 a = abs(n);
	// The side it is seen from: the one the coarse surface faces most.
	vec3 w = a.x > a.y && a.x > a.z ? vec3(sign(n.x), 0.0, 0.0) : a.y > a.z ? vec3(0.0, sign(n.y), 0.0) : vec3(0.0, 0.0, sign(n.z));
	vec3 u = abs(w.y) > 0.5 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
	vec3 v = cross(w, u);
	float side = dot(w, vec3(1.0, 2.0, 3.0)) + 4.0;
	vec2 uv = vec2(dot(hit, u), dot(hit, v));
	float lod = max(log2(wide * float(textureSize(granule, 0).x) / patch_wide), 0.0);
	float down = max(-dot(rd, w), 0.2);
	vec2 aside = vec2(dot(rd, u), dot(rd, v)) / down;
	vec3 share;
	// Into the relief, from a little above: some of it stands out over the coarse surface.
	float top = -0.25 * granule_depth;
	if (all <= 0.0) {
		return Granule(0.0, n, 0.0, vec4(1.0, 1.0, 0.0, 1.0), 0.0, 0.5, 0.0);
	}
	float before = top;
	float gap = 0.0;
	float z = top;
	for (int i = 0; i <= relief_steps; i++) {
		float here = mix(top, granule_depth, float(i) / float(relief_steps));
		float left = all * granule_deep(uv + aside * here, side, lod, share) - here;
		if (left <= 0.0) {
			// Between the last two places, as if it were straight between them.
			z = i == 0 ? here : mix(before, here, gap / max(gap - left, 1e-6));
			break;
		}
		before = here;
		gap = left;
		z = here;
	}
	uv += aside * z;
	granule_deep(uv, side, lod, share);
	vec4 where[3];
	vec3 near;
	vec3 tint;
	granule_tiles(uv, side, where, near, tint);
	vec4 shape = vec4(0.0);
	vec4 traps = vec4(0.0);
	for (int i = 0; i < 3; i++) {
		if (share[i] <= 0.0) {
			continue;
		}
		vec4 one = textureLod(granule, where[i].xy, lod);
		// Its slope turns back with it.
		one.yz = vec2(one.y * where[i].z + one.z * where[i].w, one.z * where[i].z - one.y * where[i].w);
		shape += share[i] * one;
		traps += share[i] * textureLod(granule_traps, where[i].xy, lod);
	}
	shape *= all;
	Granule g;
	g.t = z / down;
	vec3 fine = u * shape.y + v * shape.z + w * sqrt(max(1.0 - dot(shape.yz, shape.yz), 0.0));
	// The patch was looked at straight on; here the coarse surface may slant.
	g.n = normalize(fine + n - w);
	g.occ = shape.w;
	g.trap = vec4(0.0, traps.y, floor(traps.z), traps.x);
	g.steps = fract(traps.z);
	g.share = all;
	g.tint = dot(share, tint);
	return g;
}
