// Written by tools/gen_shaders.py; see raymarch_tree.gdshaderinc.
shader_type spatial;
render_mode depth_prepass_disabled, depth_behind;

#define TREE_BROAD
#include "res://Experiments/RayMarch/raymarch_tree.gdshaderinc"
