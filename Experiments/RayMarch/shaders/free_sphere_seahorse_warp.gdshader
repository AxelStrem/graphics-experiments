// Written by tools/gen_shaders.py; see raymarch_body.gdshaderinc.
shader_type spatial;
render_mode depth_prepass_disabled, depth_behind;

#define SOLID_SPHERE
#define FOLD_SEAHORSE
#define FREE
#define WARP
#include "res://Experiments/RayMarch/raymarch_body.gdshaderinc"
