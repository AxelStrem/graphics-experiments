// How fur is drawn, for raymarch_life.gdshaderinc with LIFE_FUR: what a ray gathers on its way
// through the hairs (fur_gather.gdshaderinc), and how light falls on them (fur_light.gdshaderinc).
#include "res://Experiments/RayMarch/fur_gather.gdshaderinc"

// The light along a hair: how strong, and how narrow.
uniform float fur_shine : hint_range(0.0, 1.0) = 0.3;
uniform float fur_gloss = 40.0;
#include "res://Experiments/RayMarch/fur_light.gdshaderinc"

// A number for each pixel, 0 to 1, evenly spread over those next to each other. With TAA or FSR 2,
// which move the picture by a part of a pixel each frame, it is another one each frame, and they
// make a soft edge of it. Without them it stands still.
float fur_chance(vec2 pixel_at, mat4 projection) {
	vec2 moved = projection[2].xy;
	pixel_at += 5.588238 * floor(64.0 * fract(moved * 4096.0));
	return fract(52.9829189 * fract(dot(pixel_at, vec2(0.06711056, 0.00583715))));
}
