// The neural impostor's vertex/pixel split, configuration k12_p16_l2_f1 (train/vnet.py, README
// "Vertex/pixel split"): the vertex net runs per vertex of the subdivided quad, and the
// pixel net on its interpolated outputs. tools/gen_net_shader.py --vnet writes this file
// and the net_eval beside it.
shader_type spatial;
render_mode skip_vertex_transform, cull_disabled;

#include "res://Experiments/NeuralImpostor/vnet/k12_p16_l2_f1/net_eval.gdshaderinc"
#include "res://Experiments/NeuralImpostor/neural_impostor_body.gdshaderinc"
