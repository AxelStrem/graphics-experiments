// The neural impostor for 32-wide nets (train.py --width 32): neural_impostor.gdshader
// with net_eval_w32.gdshaderinc, which tools/gen_net_shader.py --width 32 writes, in
// place of net_eval.gdshaderinc. The header of neural_impostor.gdshader says the rest.
shader_type spatial;
render_mode skip_vertex_transform, cull_disabled;

#include "res://Experiments/NeuralImpostor/net_eval_w32.gdshaderinc"
#include "res://Experiments/NeuralImpostor/neural_impostor_body.gdshaderinc"
