#[compute]
#version 450

// Moves each split's line one step down the energy gradient bsp_grad.glsl summed, and
// grows or fades the splits being born and retracts or fades the dying.
//
// The step is the line partition's (lines_update.glsl): a normalised gradient descent,
// separately for the offset and for the turn about the middle of the line's chord, the
// offset moving at most `speed` a frame and the turn at most `speed` over half the chord.
// Here the chord is the line's chord inside its own region (bsp_geometry.glsl). Rho is
// then kept within the region's range along the line's normal, less a margin, so that the
// line still crosses its region and neither child is left empty. Theta is not wrapped:
// turning the line through a half turn would swap its children.
//
// A split that has finished dying (retracted to nothing, or faded out) is turned back into
// a leaf by the spawn pass, which runs next.
//
// One thread per node slot. Push constant:
//   p0: node slots, sample area, speed (height units a frame), band half-width h
//   p1: momentum, mean-square smoothing, grad_floor, -
//   p2: grow mode, fade step (alpha a frame), grow rate (height units a frame), adapt

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Partition/bsp/bsp_inc.glslinc"

layout(set = 0, binding = 0, std430) restrict buffer NodeBuffer {
	Node nodes[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer GradBuffer {
	int grads[];
};
layout(set = 0, binding = 2, std430) restrict readonly buffer GeoBuffer {
	vec4 geo[];
};

layout(push_constant, std430) uniform Push {
	vec4 p0;
	vec4 p1;
	vec4 p2;
	vec4 p3;
} pc;

void main() {
	int k = int(gl_GlobalInvocationID.x);
	if (k >= int(pc.p0.x)) {
		return;
	}
	Node l = nodes[k];
	uint state = uint(l.d.x);
	if (state == NODE_DEAD) {
		nodes[k].d.y = l.d.y + 1.0;
		return;
	}
	l.a.w += 1.0;
	if (state == NODE_LEAF) {
		nodes[k].a.w = l.a.w;
		return;
	}
	bool grow = pc.p2.x > 0.5;
	float speed = pc.p0.z;
	vec4 gm = geo[k];
	bool moves = pc.p2.w > 0.5 && !(grow && state == NODE_DYING);
	if (moves && grads[GSTRIDE * k + G_BAND] > 0) {
		float scale = pc.p0.y / pc.p0.w / G_S;
		float g_rho = float(grads[GSTRIDE * k + G_RHO]) * scale;
		float g_phi = float(grads[GSTRIDE * k + G_PHI]) * scale;
		float half_len = max(gm.y, 0.02);
		l.b.x = mix(g_rho, l.b.x, pc.p1.x);
		l.b.z = mix(g_rho * g_rho, l.b.z, pc.p1.y);
		l.b.y = mix(g_phi, l.b.y, pc.p1.x);
		l.b.w = mix(g_phi * g_phi, l.b.w, pc.p1.y);
		float s_rho = speed * l.b.x / max(sqrt(l.b.z), pc.p1.z);
		s_rho = clamp(s_rho, -speed, speed);
		float turn = speed / half_len;
		float s_phi = turn * l.b.y / max(sqrt(l.b.w), pc.p1.z * half_len);
		s_phi = clamp(s_phi, -turn, turn);
		l.a.x -= s_phi;
		l.a.y -= s_rho + gm.x * s_phi;
	}
	// Within the region: rho inside its range along the normal, less a margin at each side
	// (a tenth of the range, at most a hundredth of the frame's height). The range was
	// taken at the start of the frame, before this step's turn. A line outside it is
	// brought back at `speed` at most, so that it never jumps: an ancestor's line, which
	// is what moves the range, moves no faster.
	if (gm.w > gm.z) {
		float margin = min(0.1 * (gm.w - gm.z), 0.01);
		float inside = clamp(l.a.y, gm.z + margin, gm.w - margin);
		l.a.y += clamp(inside - l.a.y, -speed, speed);
	}

	if (grow) {
		l.a.z = 1.0;
		if (state == NODE_BORN) {
			l.c.y += pc.p2.z;
			if (l.c.x - l.c.y <= gm.x - gm.y && l.c.x + l.c.y >= gm.x + gm.y) {
				l.d.x = float(NODE_SPLIT);
				l.c.y = -1.0;
			}
		} else if (state == NODE_DYING) {
			l.c.y = max(l.c.y - pc.p2.z, 0.0);
		}
	} else {
		l.c.y = -1.0;
		if (state == NODE_BORN) {
			l.a.z = min(l.a.z + pc.p2.y, 1.0);
			if (l.a.z >= 1.0) {
				l.d.x = float(NODE_SPLIT);
			}
		} else if (state == NODE_DYING) {
			l.a.z = max(l.a.z - pc.p2.y, 0.0);
		}
	}
	nodes[k] = l;
}
