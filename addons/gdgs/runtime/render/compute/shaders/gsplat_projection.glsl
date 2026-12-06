#[compute]
#version 460

#extension GL_KHR_shader_subgroup_arithmetic: enable

#define SH_C0 0.28209479177387814
#define SH_C1 0.4886025119029199

#define SH_C2_0 1.0925484305920792
#define SH_C2_1 1.0925484305920792
#define SH_C2_2 0.31539156525252005
#define SH_C2_3 1.0925484305920792
#define SH_C2_4 0.5462742152960396

#define SH_C3_0 0.5900435899266435
#define SH_C3_1 2.890611442640554
#define SH_C3_2 0.4570457994644658
#define SH_C3_3 0.3731763325901154
#define SH_C3_4 0.4570457994644658
#define SH_C3_5 1.445305721320277
#define SH_C3_6 0.5900435899266435

#define TILE_SIZE                (16)
// Must match MAX_SORT_ELEMENTS_PER_SPLAT in gaussian_gpu_state_cache.gd: the sort buffers
// hold this many tile entries per splat on average.
#define MAX_SORT_ELEMENTS_PER_SPLAT (10u)
#define NUM_BLOCKS_PER_WORKGROUP (32)
#define SORT_WORKGROUP_SIZE      (512)
#define SORT_PARTITION_DIVISION  (8)
#define SORT_PARTITION_SIZE      (SORT_PARTITION_DIVISION * SORT_WORKGROUP_SIZE)

#define DECODE_COVARIANCE(c) (mat3(c[0], c[1], c[2], c[1], c[3], c[4], c[2], c[4], c[5]))

layout(local_size_x = 256, local_size_y = 1, local_size_z = 1) in;

struct Splat {
	vec3 position;
	float time;
	float covariance[6]; // Contains top triangle of symmetric matrix
	float opacity;
	float _pad;
	float sh_coefficients[16*3]; // Spherical harmonic coefficients in increasing order
};

struct RasterizeData {
	vec2 image_pos;
    vec2 pos_xy;
	vec3 conic;
	float pos_z;
	vec4 color;
	vec4 depth_data;
};

layout(std430, set = 0, binding = 0) restrict readonly buffer SplatsBuffer {
	Splat splat_buffer[];
};

layout(std430, set = 0, binding = 1) restrict writeonly buffer CulledBuffer {
	RasterizeData culled_buffer[];
};

layout (std430, set = 0, binding = 2) restrict buffer Histograms {
	uint sort_buffer_size;
    uint histogram[];
};

layout (std430, set = 0, binding = 3) restrict writeonly buffer SortKeysBuffer {
    uint sort_keys[];
};

layout (std430, set = 0, binding = 4) restrict writeonly buffer SortValuesBuffer {
    uint sort_values[];
};

layout (std430, set = 0, binding = 5) restrict writeonly buffer GridDimensionsBuffer {
	uint grid_dims[];
};

layout (std430, set = 0, binding = 6) restrict readonly buffer SplatInstanceIdsBuffer {
	uvec2 splat_instance_data[]; // x = unique instance id, y = which splat data to use
};

layout (std430, set = 0, binding = 7) restrict readonly buffer InstanceTransformsBuffer {
	mat4 instance_model_matrices[];
};

layout (std140, set = 0, binding = 8) restrict uniform Uniforms {
	vec3 camera_pos;
	float time;
	ivec2 dims; // Texture size
	int point_count;
	int light_count; // relighting; 0 disables the loop entirely
	// Local patch (graphics-experiments): the style block, as SplatStyle.pack() in
	// Experiments/GaussianSplat/splat_style.gd writes it. GaussianRenderer.STYLE_IDENTITY
	// is the block that changes nothing.
	vec4 style_size;   // size scale, min sigma px, max sigma px, keep fraction
	vec4 style_shape;  // anisotropy mode, elongation, stroke angle (rad), kernel
	vec4 style_color;  // levels, saturation, hue jitter, palette size
	vec4 style_tint;   // colour mode, colour mix, depth near, depth far
	vec4 style_misc;   // ring width, opacity scale, -, -
	vec4 style_palette[8];
};

// --- relighting (see CLAUDE.md, phase R4) ------------------------------------
// The maths below is a deliberate re-expression of the Raster backend's spatial
// shader (render/raster/materials/gaussian_raster.gdshader). The two MUST stay
// in parity; keep this comment in both when either changes. Both evaluate
// lighting once per splat and multiply the SH colour in sRGB space, before any
// linear conversion, so the two backends stay numerically comparable.

// Four vec4 per light, packed by runtime/lighting/gaussian_light_rig.gd:
//   +0 direction to light (directional) or world position
//   +1 colour * energy, w = type (0 directional, 1 omni, 2 spot)
//   +2 1/range, decay, cos(spot angle), spot angle attenuation
//   +3 direction the light travels (spot cone axis)
layout (std430, set = 0, binding = 9) restrict readonly buffer LightRigBuffer {
	vec4 light_rig[];
};

// One baked record per unique splat, RGBA8 packed into a uint: octahedral
// normal in bytes 0-1, ambient occlusion in 2, confidence in 3.
layout (std430, set = 0, binding = 10) restrict readonly buffer SplatLightingBuffer {
	uint splat_lighting[];
};

// Two vec4 per instance: (unlit level, gain, DC-only, enabled), (ambient rgb, _).
layout (std430, set = 0, binding = 11) restrict readonly buffer InstanceRelightBuffer {
	vec4 instance_relight[];
};

layout(push_constant) restrict readonly uniform PushConstants {
	mat4 view_matrix;
	mat4 projection_matrix;
};

float ease_out_cubic(in float x) {
	float a = 1.0 - x;
	return 1.0 - a*a*a;
}

/** Calculates the color from given spherical harmonic coefficients and view direction. */
#define SH_COEFFICIENTS(x) (vec3(sh_coefficients[x*3], sh_coefficients[x*3+1], sh_coefficients[x*3+2]))
vec3 get_color(in vec3 view_dir, in float sh_coefficients[16*3]) {
	const float x = view_dir.x,
			    y = view_dir.y,
				z = view_dir.z;
	const float xx = x*x, yy = y*y, zz = z*z,
			    xy = x*y, yz = y*z, xz = x*z;
	return max(vec3(0), 0.5 
		// Degree 0
		+  SH_COEFFICIENTS(0) *   SH_C0
		// Degree 1
		-  SH_COEFFICIENTS(1) *   SH_C1 * y
		+  SH_COEFFICIENTS(2) *   SH_C1 * z
		-  SH_COEFFICIENTS(3) *   SH_C1 * x
		// Degree 2
		+  SH_COEFFICIENTS(4) * SH_C2_0 * xy
		-  SH_COEFFICIENTS(5) * SH_C2_1 * yz
		+  SH_COEFFICIENTS(6) * SH_C2_2 * (2.0*zz - xx - yy)
		-  SH_COEFFICIENTS(7) * SH_C2_3 * xz
		+  SH_COEFFICIENTS(8) * SH_C2_4 * (xx - yy)
		// Degree 3
		-  SH_COEFFICIENTS(9) * SH_C3_0 * y * (3.0*xx - yy)
		+ SH_COEFFICIENTS(10) * SH_C3_1 * x * yz
		- SH_COEFFICIENTS(11) * SH_C3_2 * y * (4.0*zz - xx - yy)
		+ SH_COEFFICIENTS(12) * SH_C3_3 * z * (2.0*zz - 3.0*xx - 3.0*yy)
		- SH_COEFFICIENTS(13) * SH_C3_4 * x * (4.0*zz - xx - yy)
		+ SH_COEFFICIENTS(14) * SH_C3_5 * z * (xx - yy)
		- SH_COEFFICIENTS(15) * SH_C3_6 * x * (xx - 3.0*yy));
}

/** Unpacks one RGBA8 lighting record. Byte 0 lands in the low bits. */
vec4 unpack_lighting(in uint packed_record) {
	return vec4(
		float( packed_record        & 0xFFu),
		float((packed_record >>  8) & 0xFFu),
		float((packed_record >> 16) & 0xFFu),
		float((packed_record >> 24) & 0xFFu)) / 255.0;
}

/** Octahedral unit-vector decode; parity with oct_decode() in the raster shader
    and in runtime/resources/gaussian_lighting_resource.gd, which wrote these
    bytes. sign() is avoided because it returns 0 at 0 and collapses a fold. */
vec3 oct_decode(in vec2 e) {
	vec3 v = vec3(e, 1.0 - abs(e.x) - abs(e.y));
	if (v.z < 0.0) {
		v.xy = (1.0 - abs(e.yx)) * vec2(e.x >= 0.0 ? 1.0 : -1.0, e.y >= 0.0 ? 1.0 : -1.0);
	}
	float len = length(v);
	return len > 0.0 ? v / len : vec3(0.0, 0.0, 1.0);
}

/** Godot's own omni/spot distance falloff, so a light reads the same on splats
    as on the mesh beside them. Parity with the raster shader. */
float omni_attenuation(in float dist, in float inv_range, in float decay) {
	float nd = dist * inv_range;
	nd *= nd;
	nd *= nd;
	nd = max(1.0 - nd, 0.0);
	nd *= nd;
	return nd * pow(max(dist, 0.0001), -decay);
}

/** Per-splat lighting multiplier. Parity with relight_factor() in the raster
    shader; `confidence` gates only the directional response so floaters and
    interior splats fade to flat ambient instead of picking up a bogus
    terminator. */
vec3 relight_factor(
	in uint splat_index,
	in vec3 world_position,
	in mat3 object_linear,
	in float unlit_level,
	in float gain,
	in vec3 ambient
) {
	vec4 record = unpack_lighting(splat_lighting[splat_index]);
	vec3 world_normal = object_linear * oct_decode(record.rg * 2.0 - 1.0);
	float normal_length = length(world_normal);
	world_normal = normal_length > 0.0 ? world_normal / normal_length : vec3(0.0, 0.0, 1.0);
	float ao = record.b;
	float confidence = record.a;

	vec3 direct = vec3(0.0);
	for (int i = 0; i < light_count; i++) {
		vec4 tint = light_rig[i * 4 + 1];
		vec4 setup = light_rig[i * 4 + 2];
		int type = int(tint.a + 0.5);
		vec3 to_light = light_rig[i * 4 + 0].xyz;
		float attenuation = 1.0;
		if (type != 0) {
			vec3 relative = light_rig[i * 4 + 0].xyz - world_position;
			float dist = length(relative);
			if (dist < 1e-6) {
				continue;
			}
			to_light = relative / dist;
			attenuation = omni_attenuation(dist, setup.r, setup.g);
			if (type == 2) {
				float cone_cosine = max(dot(-to_light, light_rig[i * 4 + 3].xyz), setup.b);
				float rim = (1.0 - cone_cosine) / max(1e-4, 1.0 - setup.b);
				attenuation *= 1.0 - pow(clamp(rim, 0.0, 1.0), setup.a);
			}
		}
		direct += tint.rgb * attenuation * max(dot(world_normal, to_light), 0.0);
	}

	vec3 irradiance = ambient * ao + direct * confidence;
	return vec3(unlit_level) + gain * irradiance;
}

// --- stylisation (local patch, graphics-experiments) ---------------------------

/** A well-mixed hash of a 32-bit integer (PCG), as a float in [0, 1). */
float hash01(in uint v) {
	uint state = v * 747796405u + 2891336453u;
	uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
	return float((word >> 22u) ^ word) / 4294967296.0;
}

/** The splat's normal: the direction of least spread of its 3D covariance, read off the
    largest column of the adjugate (for a flat splat that matrix is nearly rank one). */
vec3 covariance_normal(in mat3 m) {
	vec3 c0 = cross(m[1], m[2]);
	vec3 c1 = cross(m[2], m[0]);
	vec3 c2 = cross(m[0], m[1]);
	vec3 n = c0;
	if (dot(c1, c1) > dot(n, n)) n = c1;
	if (dot(c2, c2) > dot(n, n)) n = c2;
	float len = length(n);
	return len > 0.0 ? n / len : vec3(0.0, 1.0, 0.0);
}

/** A world point in the pixel coordinates of image_pos. */
vec2 world_to_pixels(in vec3 world, in ivec2 dims) {
	vec4 clip = projection_matrix * (view_matrix * vec4(world, 1.0));
	return (clip.xy / clip.w + 1.0) * 0.5 * vec2(dims - 1);
}

/** Reshapes a projected 2D covariance (xx, xy, yy, in pixels squared) by the style's
    anisotropy and pixel limits. */
vec3 restyle_covariance(in vec3 cov, in mat3 world_covariance, in vec3 world_pos, in float view_depth, in ivec2 dims) {
	float mid = 0.5 * (cov.x + cov.z);
	float disc = sqrt(max(0.0, mid * mid - (cov.x * cov.z - cov.y * cov.y)));
	float s1 = sqrt(mid + disc);
	float s2 = sqrt(max(mid - disc, 1e-4));
	vec2 v1 = abs(cov.y) > 1e-6 ? normalize(vec2(cov.y, mid + disc - cov.x)) : (cov.x >= cov.z ? vec2(1.0, 0.0) : vec2(0.0, 1.0));
	int mode = int(style_shape.x + 0.5);
	float elongation = max(style_shape.y, 1e-3);
	if (mode == 0) {
		s1 *= elongation;
		s2 /= elongation;
	} else {
		float g = sqrt(s1 * s2);
		s1 = g;
		s2 = g;
		if (mode >= 2) {
			float angle = style_shape.z;
			vec2 d;
			if (mode == 2) {
				d = vec2(cos(angle), sin(angle));
			} else {
				vec3 n = covariance_normal(world_covariance);
				vec3 t = vec3(0.0, 1.0, 0.0) - n.y * n;
				if (dot(t, t) < 1e-4) t = vec3(1.0, 0.0, 0.0) - n.x * n;
				t = normalize(t);
				t = cos(angle) * t + sin(angle) * cross(n, t);
				float eps = 1e-3 * max(view_depth, 0.01);
				d = world_to_pixels(world_pos + t * eps, dims) - world_to_pixels(world_pos, dims);
			}
			if (dot(d, d) > 1e-12) v1 = normalize(d);
			s1 = g * elongation;
			s2 = g / elongation;
		}
	}
	if (style_size.y > 0.0) {
		s1 = max(s1, style_size.y);
		s2 = max(s2, style_size.y);
	}
	if (style_size.z > 0.0) {
		s1 = min(s1, style_size.z);
		s2 = min(s2, style_size.z);
	}
	vec2 v2 = vec2(-v1.y, v1.x);
	float l1 = s1 * s1, l2 = s2 * s2;
	return vec3(
		l1 * v1.x * v1.x + l2 * v2.x * v2.x,
		l1 * v1.x * v1.y + l2 * v2.x * v2.y,
		l1 * v1.y * v1.y + l2 * v2.y * v2.y);
}

vec3 rgb_to_hsv(in vec3 c) {
	vec4 K = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
	vec4 p = mix(vec4(c.bg, K.wz), vec4(c.gb, K.xy), step(c.b, c.g));
	vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
	float d = q.x - min(q.w, q.y);
	return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + 1e-10)), d / (q.x + 1e-10), q.x);
}

vec3 hsv_to_rgb(in vec3 c) {
	vec3 p = abs(fract(c.xxx + vec3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
	return c.z * mix(vec3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
}

/** The style's colour changes, on the splat's sRGB colour. */
vec3 restyle_color(in vec3 c, in uint id, in float view_depth, in vec3 view_normal) {
	int mode = int(style_tint.x + 0.5);
	if (mode == 1) {
		float t = clamp((view_depth - style_tint.z) / max(style_tint.w - style_tint.z, 1e-3), 0.0, 1.0);
		vec3 ramp = t < 0.5
			? mix(vec3(0.10, 0.25, 0.85), vec3(0.85, 0.85, 0.80), t * 2.0)
			: mix(vec3(0.85, 0.85, 0.80), vec3(0.95, 0.40, 0.08), t * 2.0 - 1.0);
		c = mix(c, ramp, style_tint.y);
	} else if (mode == 2) {
		c = mix(c, view_normal * 0.5 + 0.5, style_tint.y);
	}
	if (style_color.y != 1.0) {
		float luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
		c = max(vec3(0.0), mix(vec3(luma), c, style_color.y));
	}
	if (style_color.z > 0.0) {
		vec3 hsv = rgb_to_hsv(max(c, vec3(0.0)));
		hsv.x = fract(hsv.x + (hash01(id ^ 0x9e3779b9u) * 2.0 - 1.0) * style_color.z);
		c = hsv_to_rgb(hsv);
	}
	int palette_size = int(style_color.w + 0.5);
	if (palette_size > 0) {
		vec3 best = style_palette[0].rgb;
		float best_d = 1e20;
		for (int i = 0; i < palette_size; i++) {
			vec3 d = c - style_palette[i].rgb;
			// Weighted by the eye's sensitivity, so a palette's greys and greens are not
			// picked over a closer hue.
			float dist = dot(d * d, vec3(0.3, 0.59, 0.11));
			if (dist < best_d) {
				best_d = dist;
				best = style_palette[i].rgb;
			}
		}
		c = best;
	}
	if (style_color.x >= 2.0) {
		float steps = style_color.x - 1.0;
		c = floor(clamp(c, 0.0, 1.0) * steps + 0.5) / steps;
	}
	return c;
}

/** Computes a 2D projected covariance matrix from the given Gaussian parameters. */
vec3 project_covariance(in mat3 covariance_3d, in float scale_modifier, in vec3 mean, in ivec2 dims) {
	const mat3 cov_3d = covariance_3d * scale_modifier*scale_modifier;
	// Godot camera space looks down -Z, so use positive forward depth here.
	vec2 tan_fov_inv = vec2(projection_matrix[0][0], projection_matrix[1][1]);
	vec2 focal = vec2(dims - 1) * 0.5 * tan_fov_inv;
	// RenderData projections can encode a Y flip in projection_matrix[1][1].
	// Keep that sign in the focal scale, but use absolute FOV extents for clamping.
	vec2 tan_fov = 1.0 / abs(tan_fov_inv);
	float depth_inv = -1.0 / mean.z;
	focal *= depth_inv;

	mean.xy = clamp(mean.xy * depth_inv, -tan_fov * 1.3, tan_fov * 1.3);
	mat3 view_linear = mat3(view_matrix);
	mat3 jacobian = mat3(
		focal.x, 0, 0,
		0, focal.y, 0,
		focal.x * mean.x, focal.y * mean.y, 0);
	mat3 screen_transform = jacobian * view_linear;
	mat3 cov_2d = screen_transform * cov_3d * transpose(screen_transform);
	return vec3(cov_2d[0][0] + 0.3, cov_2d[0][1], cov_2d[1][1] + 0.3);
}

uvec4 get_rect(in vec2 image_pos, in float radius, in uvec2 grid_size) {
	return ivec4(
		clamp(     (image_pos - radius) / TILE_SIZE,  vec2(0), grid_size),
		clamp(ceil((image_pos + radius) / TILE_SIZE), vec2(0), grid_size));
}

void main() {
	const int id = int(gl_GlobalInvocationID.x);
	const uvec2 grid_size = (dims + TILE_SIZE - 1) / TILE_SIZE;

	if (id >= uint(point_count)) return;
	
	barrier();
	uvec2 instance_data = splat_instance_data[id];
	uint instance_id = instance_data.x;
	uint unique_splat_index = instance_data.y;
	
	const Splat splat = splat_buffer[unique_splat_index];
	mat4 model_matrix = instance_model_matrices[instance_id];

	// --- VISIBILITY ---
	float is_visible = model_matrix[0][3];
	if (is_visible < 0.5) return;
	model_matrix[0][3] = 0.0;

	// --- STYLE: COUNT --- (local patch) a fixed hashed subset of the splats.
	if (style_size.w < 1.0 && hash01(uint(id)) >= style_size.w) return;
	
	// --- FRUSTUM CULLING ---
	mat3 object_linear = mat3(model_matrix);
	mat3 world_covariance = object_linear * DECODE_COVARIANCE(splat.covariance) * transpose(object_linear);
	vec4 world_pos = model_matrix * vec4(splat.position, 1.0);
	vec4 view_pos = view_matrix * world_pos;
	vec4 clip_pos = projection_matrix * view_pos;
	vec2 view_bounds = clip_pos.ww*1.2;
	if (any(lessThan(clip_pos.xyz, vec3(-view_bounds, 0.0))) || any(greaterThan(clip_pos.xyz, vec3(view_bounds, clip_pos.w)))) {
		return;
	}
	
	// --- GAUSSIAN PROJECTION ---
	float splat_time = time - splat.time;
	float time_factor = ease_out_cubic(clamp(splat_time, 0, 1));
	float time_factor_late = ease_out_cubic(clamp(splat_time - 0.35, 0, 1));

	float splat_opacity = min(splat.opacity * style_misc.y, 1.0) * time_factor_late*time_factor_late;
	float splat_scale = mix(2.0, 1.0, time_factor_late) * style_size.x;

	vec3 covariance = project_covariance(world_covariance, splat_scale, view_pos.xyz, dims);
	// --- STYLE: SHAPE --- (local patch) only when it changes something, so that the
	// identity style draws exactly what upstream does.
	if (style_shape.x > 0.5 || style_shape.y != 1.0 || style_size.y > 0.0 || style_size.z > 0.0) {
		covariance = restyle_covariance(covariance, world_covariance * splat_scale * splat_scale, world_pos.xyz, -view_pos.z, dims);
	}
	float det = covariance.x*covariance.z - covariance.y*covariance.y;
	if (det == 0.0) return;

	float mid = 0.5 * (covariance.x + covariance.z);
	vec2 eigenvalues = mid + vec2(1, -1)*sqrt(max(0.1, mid*mid - det));
	if (any(lessThan(eigenvalues, vec2(0)))) return;

	vec3 ndc_pos = clip_pos.xyz / clip_pos.w;
	vec2 image_pos = ((ndc_pos.xy + 1.0)*0.5 - vec2(1,0.75)*(1.0 - time_factor)) * (dims - 1);

	// We bias the radius (w/ base=2.5x standard deviation) such that low opacity splats cover 
	// fewer screen tiles. This has the effect of making the image *slightly* brighter while
	// minimizing perceptible tile artifacts.
	float radius = pow(splat_opacity, 0.2) * 2.5*sqrt(max(eigenvalues.x, eigenvalues.y));
	// Local patch: the hard kernels reach 2 sigma at full alpha, whatever the opacity.
	float kernel = style_shape.w;
	if (kernel > 0.5) radius = 2.0*sqrt(max(eigenvalues.x, eigenvalues.y)) + 1.0;
	uvec4 rect_bounds = get_rect(image_pos, radius, grid_size);
	uint num_tiles_touched = (rect_bounds.z - rect_bounds.x)*(rect_bounds.w - rect_bounds.y);

	if (num_tiles_touched == 0 /*|| num_tiles_touched > grid_size.x*grid_size.y/3*/) return;

	const uint buffer_size = atomicAdd(sort_buffer_size, num_tiles_touched);
	// Local patch: the sort buffers hold MAX_SORT_ELEMENTS_PER_SPLAT entries per splat, and
	// large splats (a style's size, or a near camera) can ask for more. A splat that does
	// not fit gives its reservation back and is dropped. Any reservation made while this
	// one was counted also overflows and is given back, so the kept entries stay
	// contiguous from 0 and the final count never exceeds the buffers.
	if (buffer_size + num_tiles_touched > uint(point_count) * MAX_SORT_ELEMENTS_PER_SPLAT) {
		atomicAdd(sort_buffer_size, 0u - num_tiles_touched);
		return;
	}
	uint sort_buffer_offset = buffer_size;
	// SH coefficients live in the splat's object space, so the view direction
	// must be brought into that space (issue #29). inverse(), not transpose():
	// object_linear may carry non-uniform scale.
	vec3 view_dir = normalize(inverse(object_linear) * (world_pos.xyz - camera_pos));

	vec3 base_color = get_color(view_dir, splat.sh_coefficients);
	vec4 relight = instance_relight[instance_id * 2u];
	if (relight.w > 0.5) {
		if (relight.z > 0.5) {
			// DC-only: baked view-dependent specular fights new lighting.
			base_color = max(vec3(0.0), vec3(0.5) + vec3(
				splat.sh_coefficients[0], splat.sh_coefficients[1], splat.sh_coefficients[2]
			) * SH_C0);
		}
		base_color *= relight_factor(
			unique_splat_index, world_pos.xyz, object_linear,
			relight.x, relight.y, instance_relight[instance_id * 2u + 1u].rgb
		);
	}

	// --- STYLE: COLOUR --- (local patch)
	if (style_tint.x > 0.5 || style_color.x >= 2.0 || style_color.y != 1.0 || style_color.z > 0.0 || style_color.w > 0.5) {
		vec3 view_normal = mat3(view_matrix) * covariance_normal(world_covariance);
		view_normal = normalize(view_normal);
		if (dot(view_normal, view_pos.xyz) > 0.0) view_normal = -view_normal;
		base_color = restyle_color(base_color, uint(id), -view_pos.z, view_normal);
	}

	RasterizeData data;
	data.image_pos = image_pos;
	data.conic = vec3(covariance.z, -covariance.y, covariance.x) / det; // Inverse 2D covariance
	data.color = vec4(base_color, splat_opacity);
	data.pos_xy = world_pos.xy;
	data.pos_z = world_pos.z;
	// Local patch: y and z carry the kernel and the ring width to gsplat_render.glsl.
	data.depth_data = vec4(-view_pos.z, kernel, style_misc.x, 0.0);
	culled_buffer[id] = data;
	barrier();

	// --- GAUSSIAN DUPLICATION ---
	// Use clip-space w as a monotonic distance proxy so ordering stays front-to-back
	// even when the renderer uses reverse-z projection.
	float view_depth = max(0.0, clip_pos.w);
	float depth01 = view_depth / (1.0 + view_depth);
	uint depth = uint(depth01 * 65535.0) & 0xFFFF;
	for (uint y = rect_bounds.y; y < rect_bounds.w; ++y)
	for (uint x = rect_bounds.x; x < rect_bounds.z; ++x) {
		uint tile_id = y*grid_size.x + x;
		uint key = (tile_id << 16) | depth;
		sort_keys[sort_buffer_offset] = key;
		sort_values[sort_buffer_offset] = id;
		sort_buffer_offset++;
	}
}
