#[compute]
#version 450

// Moves each line one step down the energy gradient lines_grad.glsl summed, fades or grows
// the lines being born and retracts or fades the dying, and works out each line's chord
// across the frame for the next frame's passes.
//
// The step is the normalised gradient descent of voronoi_update.glsl, made separately for
// the line's offset (rho) and its turn about the middle of its chord (phi): each
// gradient's running mean over the root of its running mean square, times `speed`, so a
// line whose gradient keeps one sign moves at `speed` and one that flips about a minimum
// stays. The offset moves at most `speed` a frame, and the turn at most `speed` over half
// the chord's length, so neither the line's middle nor its ends ever jump. A turn by phi
// about u_mid is theta += phi with rho += u_mid * phi. Theta is kept in [0, pi): past it,
// theta - pi with -rho is the same line, its u running the other way. Rho is kept within
// the frame, so every line crosses it.
//
// Births and deaths, one at a time, as lines_spawn.glsl starts them. The draw blends each
// pixel between its region with the line and its region merged across it:
//   crossfade: by alpha, which rises from 0 to 1 over fade_frames (born) or falls to 0
//   (dying);
//   grow: by whether the pixel is within `extent` of the seed along the line, the extent
//   growing at grow_rate until it spans the frame (born) or shrinking to nothing (dying).
// A line that finishes dying leaves its slot in the control block, so that the next frame
// takes its fills from the merged regions.
//
// One thread per line slot. Push constant:
//   p0: line slots, sample area, speed (height units a frame), band half-width h
//   p1: momentum, mean-square smoothing, grad_floor, aspect ratio
//   p2: grow mode, fade step (alpha a frame), grow rate (height units a frame), adapt

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

#include "res://Experiments/Partition/partition_fit.glslinc"
#include "res://Experiments/Partition/lines/lines_inc.glslinc"

layout(set = 0, binding = 0, std430) restrict buffer LineBuffer {
	Line lines[];
};
layout(set = 0, binding = 1, std430) restrict readonly buffer GradBuffer {
	int grads[];
};
layout(set = 0, binding = 2, std430) restrict buffer ControlBuffer {
	uint control[];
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
	Line l = lines[k];
	uint state = uint(l.d.x);
	if (state == LINE_DEAD) {
		l.d.y += 1.0;
		lines[k] = l;
		return;
	}
	l.a.w += 1.0;
	float aspect = pc.p1.w;
	bool grow = pc.p2.x > 0.5;
	float speed = pc.p0.z;
	bool moves = pc.p2.w > 0.5 && !(grow && state == LINE_DYING);
	if (moves && grads[4 * k + 3] > 0) {
		float scale = pc.p0.y / pc.p0.w / G_S;
		float g_rho = float(grads[4 * k]) * scale;
		float g_phi = float(grads[4 * k + 1]) * scale;
		float half_len = max(l.c.y, 0.05);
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
		l.a.y -= s_rho + l.c.x * s_phi;
	}
	// Theta back into [0, pi).
	if (l.a.x >= PI || l.a.x < 0.0) {
		l.a.x += l.a.x < 0.0 ? PI : -PI;
		l.a.y = -l.a.y;
		l.b.x = -l.b.x;
		l.c.x = -l.c.x;
		l.c.z = -l.c.z;
	}
	// Within the frame: rho at most 0.95 of the frame's half extent along n.
	vec2 n = vec2(cos(l.a.x), sin(l.a.x));
	float r_max = 0.95 * (0.5 * aspect * abs(n.x) + 0.5 * abs(n.y));
	l.a.y = clamp(l.a.y, -r_max, r_max);
	vec2 ch = chord(l.a.x, l.a.y, aspect);
	l.c.xy = ch;

	if (grow) {
		l.a.z = 1.0;
		if (state == LINE_BORN) {
			l.c.w += pc.p2.z;
			if (l.c.z - l.c.w <= ch.x - ch.y && l.c.z + l.c.w >= ch.x + ch.y) {
				l.d.x = float(LINE_ALIVE);
				l.c.w = -1.0;
			}
		} else if (state == LINE_DYING) {
			l.c.w -= pc.p2.z;
			if (l.c.w <= 0.0) {
				l.d.x = float(LINE_DEAD);
				l.d.y = 0.0;
				control[CTL_DIED_SLOT] = uint(k);
			}
		}
	} else {
		l.c.w = -1.0;
		if (state == LINE_BORN) {
			l.a.z = min(l.a.z + pc.p2.y, 1.0);
			if (l.a.z >= 1.0) {
				l.d.x = float(LINE_ALIVE);
			}
		} else if (state == LINE_DYING) {
			l.a.z -= pc.p2.y;
			if (l.a.z <= 0.0) {
				l.a.z = 0.0;
				l.d.x = float(LINE_DEAD);
				l.d.y = 0.0;
				control[CTL_DIED_SLOT] = uint(k);
			}
		}
	}
	lines[k] = l;
}
