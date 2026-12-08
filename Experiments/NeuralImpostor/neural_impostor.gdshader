// Neural impostor: draws a mesh as one camera-facing quad whose fragments evaluate the
// mesh's small MLP (trained by train/train.py) on their own ray, and hand Godot the
// albedo, normal and depth it predicts, so Forward+ lights and shadows it like a mesh.
//
// The network sees a ray (d, p) in the object frame: the mesh's local space, centred on
// `center` and divided by `radius`. d is the unit direction from the object towards the
// eye, p the ray's point closest to the centre. Rays that miss the bounding sphere are
// discarded before the network runs, and so are rays the mesh's occupancy texture
// (tools/build_occupancy.py) says cannot hit it. In the shadow pass the light is the camera, so the
// same code casts the impostor's shadow from the light's rays.
//
// The network itself is net_eval.gdshaderinc, which tools/gen_net_shader.py writes for
// one architecture (train.py's default: 56 inputs, 3 hidden ReLU layers of 64, 8 outputs)
// with every loop unrolled and every weight read from the `weights` texture (train.py's
// float RGBA texels) at a constant texel. The rest of the shader is
// neural_impostor_body.gdshaderinc. neural_impostor_w32.gdshader is the same for 32-wide
// nets; NeuralImpostor (neural_impostor.gd) picks one by net.json's width and refuses a
// net.json of another architecture or layout.
shader_type spatial;
render_mode skip_vertex_transform, cull_disabled;

#include "res://Experiments/NeuralImpostor/net_eval.gdshaderinc"
#include "res://Experiments/NeuralImpostor/neural_impostor_body.gdshaderinc"
