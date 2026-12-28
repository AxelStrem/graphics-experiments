#[compute]
#version 450
// Its exposure is below 0 for a frame that an effect before it has tonemapped (aces_tonemap).

// The pre-pass of the tetromino mosaic in a small palette: the colour and palette index of
// each cell's piece, once per cell, and the table of bevel shades. The shader is in
// tetromino_mosaic.glslinc, the palette in tetromino_palette.glslinc.
#define PALETTE
#define PREPASS
#include "res://PostFX/postfx_inc.glslinc"
#include "res://Experiments/Tetromino/tetromino_tiling.glslinc"
#include "res://Experiments/Tetromino/palette/tetromino_ranks.glslinc"
#include "res://Experiments/Tetromino/tetromino_mosaic.glslinc"
#include "res://Experiments/Tetromino/tetromino_color.glslinc"
#include "res://Experiments/Tetromino/palette/tetromino_palette.glslinc"
