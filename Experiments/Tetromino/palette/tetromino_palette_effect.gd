@tool
class_name TetrominoPaletteEffect
extends TetrominoEffect
## The tetromino mosaic in a small palette, closer to pixel art: every piece takes one of a
## few colours, and the colours in between are made by the arrangement of the pieces. Each
## piece finds the two palette colours its own colour lies between, and how far along, and a
## dither decides which of the two it takes (see Dither). Over the fixed tiling only.
##
## The effect runs before Godot's tonemapper (see PostFXEffect), and a palette chosen there
## would come out as other colours after it, with glow blending between them. So this effect
## does the scene's ACES tonemapping itself, before choosing, and its scene copies set the
## environment to Linear with exposure 1, glow and adjustments off (apply_postfx.gd --env):
## then the frame on screen holds only palette colours. In a scene that keeps its own
## tonemapper the colours are tonemapped twice.

## How a piece between two palette colours a (the nearest) and b chooses:
## NEAREST takes a, always. PIECE_RANK takes b when its position t between them is above the
## piece's rank, a threshold from tools/gen_ranks.py that differs most between neighbouring
## pieces: an ordered dither of whole pieces. PIECE_HASH does the same with a random
## threshold per piece, for comparison. CELL_SPLIT colours round(4t) of the piece's four cells
## b and the rest a, so a piece holds both colours.
enum Dither { NEAREST, PIECE_RANK, PIECE_HASH, CELL_SPLIT }
## EARTH_16: sixteen colours chosen for these scenes. CUBE_8: the corners of the RGB cube,
## the harsh extreme. CUSTOM: the colours of `palette`.
enum Preset { EARTH_16, CUBE_8, CUSTOM }

const SHADER := "res://Experiments/Tetromino/palette/tetromino_palette.glsl"
const PREPASS_SHADER := "res://Experiments/Tetromino/palette/tetromino_palette_prepass.glsl"
const MAX_COLOURS := 32
const FLAG_BEVEL := 1

## sRGB, in ramps dark to light: stone greys, sand and wood, gold, greens, sky, and a red
## accent. Made for these scenes: a k-means of the baseline stills in Oklab gave the
## ramps (mostly greys, sand and sky), pushed apart and given the greens and accents that an
## average loses.
const EARTH_16 := [
	"1a1c20", "45474a", "77746b", "aaa496", "dcd9d2",
	"5a3e28", "9a7448", "c9ad7e", "e8d7ae",
	"e2b445",
	"2c4a2a", "5f8a3a", "a5bf5e",
	"6f94c8", "a8bfdc",
	"a8452f",
]
const CUBE_8 := ["000000", "ff0000", "00ff00", "0000ff", "00ffff", "ff00ff", "ffff00", "ffffff"]

@export_group("Palette")
@export var preset := Preset.EARTH_16
## The colours used when preset is CUSTOM, at most 32.
@export var palette := PackedColorArray()
@export var dither := Dither.PIECE_RANK
## Scales how far a piece is towards its second colour: 0 is NEAREST, 1 the full dither.
@export_range(0.0, 1.0, 0.01) var dither_strength := 1.0
## How much a pair of palette colours far apart counts against mixing them, per unit of their
## distance in Oklab: 0 mixes any two colours whose segment passes near the piece's colour;
## higher keeps to pairs of neighbouring colours, and to the nearest colour alone.
@export_range(0.0, 1.0, 0.01) var pair_penalty := 0.2
## Draws the bevel and the line round a piece in the palette's next brighter or darker colour,
## so every pixel is a palette colour; off, they darken and brighten the piece's colour.
@export var bevel_in_palette := true
## How far (in Oklab) the bevel's palette colour may be from the shade it stands for; with
## none that near, that bevel is left out.
@export_range(0.0, 1.0, 0.01) var shade_reach := 0.15

@export_group("Tonemap")
## Exposure and white of the scene's ACES tonemapper, which this effect stands in for. The
## baselines use 0.85 and 3.29.
@export_range(0.0, 16.0, 0.01) var exposure := 0.85
@export_range(1.0, 16.0, 0.01) var white := 3.29

var _palette_buf: RID
var _palette_bytes := PackedByteArray()


func _init() -> void:
	# TetrominoEffect's _init asks for the colour copy; an _init here replaces it.
	super()
	# Each of these adds colours outside the palette before the choice; off by default.
	piece_jitter = 0.0
	detail = 0.0


func tonemaps_itself() -> bool:
	return true


func set_scene_tonemap(scene_exposure: float, scene_white: float) -> void:
	exposure = scene_exposure
	white = scene_white


func _get_shader_path() -> String:
	return SHADER


func _get_prepass_path() -> String:
	return PREPASS_SHADER


func _get_params() -> PackedFloat32Array:
	var params := super._get_params()
	params[11] = dither
	params.append_array([dither_strength, pair_penalty, shade_reach, 0.0])
	return params


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd and _palette_buf.is_valid():
		_rd.free_rid(_palette_buf)


## The palette in use, display-referred linear.
func colours() -> PackedColorArray:
	var out := PackedColorArray()
	match preset:
		Preset.EARTH_16:
			for h in EARTH_16:
				out.append(Color.html(h).srgb_to_linear())
		Preset.CUBE_8:
			for h in CUBE_8:
				out.append(Color.html(h).srgb_to_linear())
		_:
			for c in palette:
				out.append(c.srgb_to_linear())
	if out.is_empty():
		out.append(Color.BLACK)
	if out.size() > MAX_COLOURS:
		out.resize(MAX_COLOURS)
	return out


## Godot's ACES white after the curve (environment_storage.cpp), which the shader divides by.
static func aces_white(w: float) -> float:
	const A := 0.0245786
	const B := 0.000090537
	const C := 0.983729
	const D := 0.432951
	const E := 0.238081
	w = maxf(w, 1.0) * 1.8
	return (w * (w + A) - B) / (w * (C * w + D) + E)


## Writes the palette, then runs the pre-pass, which chooses from it.
func _before_render(size: Vector2i, uniforms: Array[RDUniform], frame_number: int) -> void:
	var cols := colours()
	var data := PackedFloat32Array([-1.0 if input_is_display else exposure, aces_white(white), cols.size(),
			FLAG_BEVEL if bevel_in_palette else 0])
	for c in cols:
		data.append_array([c.r, c.g, c.b, 1.0])
	data.resize(4 * (1 + MAX_COLOURS))
	var bytes := data.to_byte_array()
	if not _palette_buf.is_valid():
		_palette_buf = _rd.storage_buffer_create(bytes.size(), bytes)
		_palette_bytes = bytes
	elif bytes != _palette_bytes:
		_rd.buffer_update(_palette_buf, 0, bytes.size(), bytes)
		_palette_bytes = bytes
	super(size, uniforms, frame_number)


func _get_extra_uniforms(view: int) -> Array[RDUniform]:
	var extra := super(view)
	extra.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 5, [_palette_buf]))
	return extra
