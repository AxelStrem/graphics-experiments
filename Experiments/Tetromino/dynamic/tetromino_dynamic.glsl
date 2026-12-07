#[compute]
#version 450

// The tetromino mosaic over a tiling kept in a buffer, which edges.glsl and repair.glsl
// change from frame to frame. The shader itself is tetromino_mosaic.glslinc.
#define DYNAMIC
#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/Tetromino/tetromino_tiling.glslinc"
#include "res://Experiments/Tetromino/tetromino_mosaic.glslinc"
