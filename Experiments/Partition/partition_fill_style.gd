extends RefCounted
## The fill styles of the partitions' draw passes (partition_fill_style.glslinc), shared by
## VoronoiEffect, LinesEffect and BspEffect. Each effect exports fill_style, pattern_px,
## palette_bands, palette_exposure and palette_white, and passes `params()` as the draw
## pass's p3.
##
## SMOOTH is the region's fill as fitted. PALETTE cuts the gradient into palette_bands
## flat bands, each in the colour of TetrominoPaletteEffect.EARTH_16 nearest it after ACES;
## its scene copies set the environment to Linear, exposure 1, glow off, as the palette
## mosaic's do, so the colours it writes are the ones on screen. HALFTONE and HATCH draw the
## two ends of the gradient as dots or as strokes along the slope, pattern_px apart.

enum Style { SMOOTH, PALETTE, HALFTONE, HATCH }

const TetrominoPalette := preload("res://Experiments/Tetromino/palette/tetromino_palette_effect.gd")


## The draw pass's FILL_STYLE_PARAMS: style, the pattern period in pixels of this frame
## (pattern_px is in pixels of a 1080-high frame) or the band count, exposure, and ACES
## white after the curve.
static func params(style: int, pattern_px: float, bands: int, exposure: float, white: float, height: int) -> Array:
	var second := float(bands) if style == Style.PALETTE else pattern_px * height / 1080.0
	return [style, second, exposure, TetrominoPalette.aces_white(white)]
