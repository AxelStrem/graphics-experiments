#[compute]
#version 450
// Its exposure is below 0 for a frame that an effect before it has tonemapped (aces_tonemap).

// The tetromino mosaic in a small palette, over the fixed tiling. The shader is
// tetromino_mosaic.glslinc; the palette, the tonemapper and the dithers are in
// tetromino_palette.glslinc, which uses the mosaic's tables and so comes after it.
#define PALETTE
#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/Tetromino/tetromino_tiling.glslinc"
#include "res://Experiments/Tetromino/palette/tetromino_ranks.glslinc"
#include "res://Experiments/Tetromino/tetromino_mosaic.glslinc"
#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#include "res://Experiments/Tetromino/palette/tetromino_palette.glslinc"
