// Written by tools/gen_shaders.py; see life_first.gdshaderinc.
shader_type canvas_item;
render_mode unshaded, blend_disabled;

#define LIFE_BUDS
#define GRANULE
#include "res://Experiments/RayMarch/life_first.gdshaderinc"
