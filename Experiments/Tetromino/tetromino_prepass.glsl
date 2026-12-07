#[compute]
#version 450

// The pre-pass of the fixed-tiling tetromino mosaic: the colour of each cell's piece, once
// per cell. The shader is in tetromino_mosaic.glslinc.
#define PREPASS
#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/Tetromino/tetromino_tiling.glslinc"
#include "res://Experiments/Tetromino/tetromino_mosaic.glslinc"
