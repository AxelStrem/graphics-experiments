// Written by tools/gen_shaders.py; see raymarch_tree.gdshaderinc.
shader_type spatial;
render_mode depth_prepass_disabled, cull_front, shadows_disabled;

#define TREE_FIR
#define INSIDE
#include "res://Experiments/RayMarch/raymarch_tree.gdshaderinc"
