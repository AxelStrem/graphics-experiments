#[compute]
#version 450

// The first pass of the line partition each frame, after the shared prep: packs the live
// lines into the list the per-sample and per-pixel passes loop over (lines_inc.glslinc),
// and fills the control block's header:
//   - the count;
//   - the packed index of the line being born or dying (one at a time), whose merged
//     regions are fitted too, or NONE;
//   - the packed index of the line born last, if it is a few frames old at most: the
//     regions it cuts take their first fill from the region they were cut from;
//   - whether a line finished dying last frame, and its merge key: this frame's regions
//     are last frame's merged regions, and take their fills from those.
//
// One workgroup of 256 threads. Push constant:
//   p0: line slots, aspect ratio, grow mode (0 crossfade, 1 grow), -

layout(local_size_x = 256, local_size_y = 1, local_size_z = 1) in;

#include "res://Experiments/Partition/lines/lines_inc.glslinc"

layout(set = 0, binding = 0, std430) restrict readonly buffer LineBuffer {
	Line lines[];
};
layout(set = 0, binding = 1, std430) restrict writeonly buffer PackedBuffer {
	PLine packed[];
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

shared uint s_count;
shared uint s_transition;
shared uint s_youngest;

void main() {
	uint t = gl_LocalInvocationIndex;
	if (t == 0u) {
		s_count = 0u;
		s_transition = NONE;
		s_youngest = NONE;
	}
	barrier();
	int slots = int(pc.p0.x);
	vec2 c = vec2(0.5 * pc.p0.y, 0.5);
	bool grow = pc.p0.z > 0.5;
	for (int k = int(t); k < slots; k += 256) {
		Line l = lines[k];
		uint state = uint(l.d.x);
		if (state == LINE_DEAD) {
			continue;
		}
		uint i = atomicAdd(s_count, 1u);
		vec2 n = vec2(cos(l.a.x), sin(l.a.x));
		vec2 np = vec2(-n.y, n.x);
		PLine pl;
		pl.g = vec4(n, dot(c, n) + l.a.y, dot(c, np));
		pl.k = l.k;
		float lo = -1.0e6, hi = 1.0e6;
		if (grow && l.c.w >= 0.0) {
			lo = l.c.z - l.c.w;
			hi = l.c.z + l.c.w;
		}
		pl.e = vec4(lo, hi, grow ? 1.0 : l.a.z, float(k));
		pl.h = vec4(l.c.x, float(state), 0.0, 0.0);
		packed[i] = pl;
		if (state == LINE_BORN || state == LINE_DYING) {
			atomicExchange(s_transition, i);
		}
		// The youngest, if born in the last frames: only on the frame a line is born are
		// the regions it cuts new to the table.
		if (l.a.w < 3.0) {
			atomicMin(s_youngest, (uint(l.a.w) << 9) | (511u - i));
		}
	}
	barrier();
	if (t == 0u) {
		control[CTL_COUNT] = s_count;
		control[CTL_TRANSITION] = s_transition;
		control[CTL_YOUNGEST] = s_youngest == NONE ? NONE : 511u - (s_youngest & 511u);
		uint died = control[CTL_DIED_SLOT];
		control[CTL_DIED] = died != NONE ? 1u : 0u;
		if (died != NONE) {
			control[CTL_DIED_MKEY] = lines[died].k.z;
			control[CTL_DIED_MKEY + 1] = lines[died].k.w;
		}
		control[CTL_DIED_SLOT] = NONE;
	}
}
