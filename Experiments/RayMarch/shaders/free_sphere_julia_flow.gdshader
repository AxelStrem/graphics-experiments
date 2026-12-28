// Written by tools/gen_shaders.py; see raymarch_body.gdshaderinc.
shader_type spatial;
render_mode depth_prepass_disabled, depth_behind;

#define SOLID_SPHERE
#define FOLD_JULIA
#define FREE
#define WARP
#define FLOW
#include "res://Experiments/RayMarch/raymarch_body.gdshaderinc"
