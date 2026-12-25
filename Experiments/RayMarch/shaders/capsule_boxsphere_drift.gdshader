// Written by tools/gen_shaders.py; see raymarch_body.gdshaderinc.
shader_type spatial;
render_mode depth_prepass_disabled, depth_behind;

#define SOLID_CAPSULE
#define FOLD_BOXSPHERE
#define MAPPED
#define DRIFT
#include "res://Experiments/RayMarch/raymarch_body.gdshaderinc"
