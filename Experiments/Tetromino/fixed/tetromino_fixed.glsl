#[compute]
#version 450
// Its exposure is below 0 for a frame that an effect before it has tonemapped (aces_tonemap).

// The tetromino mosaic with a fixed colour per piece type, over the dynamic tiling, which
// cells.glsl and repair_fixed.glsl change from frame to frame. The shader itself is
// tetromino_mosaic.glslinc, with FIXED and DYNAMIC defined.
#define DYNAMIC
#define FIXED
#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/Tetromino/tetromino_tiling.glslinc"
#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#include "res://Experiments/Tetromino/fixed/tetromino_fixed.glslinc"
#include "res://Experiments/Tetromino/tetromino_mosaic.glslinc"
