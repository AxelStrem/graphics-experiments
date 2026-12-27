// Written by tools/gen_shaders.py; see raymarch_life.gdshaderinc.
shader_type spatial;
render_mode depth_prepass_disabled, depth_behind;

#define LIFE_FUR
#define FUR_FLAT
#include "res://Experiments/RayMarch/raymarch_life.gdshaderinc"
