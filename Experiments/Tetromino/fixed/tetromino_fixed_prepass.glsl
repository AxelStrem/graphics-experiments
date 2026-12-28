#[compute]
#version 450
// Its exposure is below 0 for a frame that an effect before it has tonemapped (aces_tonemap).

// The pre-pass of the fixed-colour tetromino mosaic: the colour of each cell's piece, once
// per cell, from the tiling the repair pass has just changed. The shader is in
// tetromino_mosaic.glslinc.
#define DYNAMIC
#define FIXED
#define PREPASS
#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/Tetromino/tetromino_tiling.glslinc"
#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#include "res://Experiments/Tetromino/fixed/tetromino_fixed.glslinc"
#include "res://Experiments/Tetromino/tetromino_mosaic.glslinc"
