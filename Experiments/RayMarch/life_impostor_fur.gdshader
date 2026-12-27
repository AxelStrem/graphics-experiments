// Shows what wears fur far away: see life_impostor.gdshaderinc.
shader_type spatial;
render_mode depth_prepass_disabled, depth_behind;

#define FUR
#include "res://Experiments/RayMarch/life_impostor.gdshaderinc"
