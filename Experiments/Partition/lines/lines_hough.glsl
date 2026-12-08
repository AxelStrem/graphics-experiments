#[compute]
#version 450

// A Hough transform of the error the partition leaves, to suggest where a new line would
// help. Every fit sample votes for the lines through it that run along the colour edge
// there: the edge's normal is the main direction of the colour gradient (the structure
// tensor of the three channels, by central differences on the fit grid), and the sample
// votes in the theta bins within `spread` of it, each at its rho. The vote is the sample's
// own error under its region's fill, times how clearly it is on an edge, so a sample the
// fill already matches votes nothing; and samples near a live line vote less, fading to
// nothing on it, so the lines there already do not keep their own peaks.
//
// Each bin sums the votes and the votes times u, the position along the line, from which a
// line born there takes its seed (where it starts to grow).
//
// One thread per sample. Push constant:
//   p0: fit grid width, height, aspect ratio, band half-width h (height units)
//   p1: the colour gradient (per sample) of a full vote, spread (bins), -, -

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "res://Experiments/Partition/lines/lines_inc.glslinc"

layout(set = 0, binding = 0, std430) restrict readonly buffer SampleBuffer {
	vec4 samples[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer ErrorBuffer {
	vec4 errors[];
};
layout(set = 0, binding = 2, std430) restrict buffer HoughBuffer {
	int hough[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

vec3 q_at(ivec2 s, ivec2 fit) {
	s = clamp(s, ivec2(0), fit - 1);
	return samples[s.y * fit.x + s.x].rgb;
}

void main() {
	ivec2 fit = ivec2(pc.p0.xy);
	ivec2 sp = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(sp, fit))) {
		return;
	}
	vec4 err = errors[sp.y * fit.x + sp.x];
	float h = pc.p0.w;
	float w = err.x * smoothstep(h, 2.0 * h, err.y);
	if (w < 1.0e-5) {
		return;
	}
	vec3 gx = 0.5 * (q_at(sp + ivec2(1, 0), fit) - q_at(sp - ivec2(1, 0), fit));
	vec3 gy = 0.5 * (q_at(sp + ivec2(0, 1), fit) - q_at(sp - ivec2(0, 1), fit));
	float jxx = dot(gx, gx), jxy = dot(gx, gy), jyy = dot(gy, gy);
	float tr = jxx + jyy;
	float lambda = 0.5 * (tr + sqrt(max((jxx - jyy) * (jxx - jyy) + 4.0 * jxy * jxy, 0.0)));
	w *= smoothstep(0.0, pc.p1.x, sqrt(lambda));
	if (w < 1.0e-5) {
		return;
	}
	float angle = 0.5 * atan(2.0 * jxy, jxx - jyy);
	if (angle < 0.0) {
		angle += PI;
	}
	vec2 p = (vec2(sp) + 0.5) / pc.p0.y;
	vec2 d = p - vec2(0.5 * pc.p0.z, 0.5);
	float r_max = 0.5 * sqrt(pc.p0.z * pc.p0.z + 1.0);
	int centre = int(angle / PI * float(HOUGH_T));
	int spread = int(pc.p1.y);
	int vote = int(min(w, 4.0) * H_S);
	for (int b = centre - spread; b <= centre + spread; b++) {
		int tb = (b + HOUGH_T) % HOUGH_T;
		float theta = (float(tb) + 0.5) * PI / float(HOUGH_T);
		vec2 n = vec2(cos(theta), sin(theta));
		float r = dot(d, n);
		float u = dot(d, vec2(-n.y, n.x));
		int rb = clamp(int((r + r_max) / (2.0 * r_max) * float(HOUGH_R)), 0, HOUGH_R - 1);
		int bin = 2 * (tb * HOUGH_R + rb);
		atomicAdd(hough[bin], vote);
		atomicAdd(hough[bin + 1], int(float(vote) * u));
	}
}
