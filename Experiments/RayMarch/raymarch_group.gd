@tool
class_name RayMarchGroup
extends Resource
## Some solids of a RayMarchPrefab joined into one, and carved by one preset. The fractal's
## cells are fitted to the first solid, so that should be the one that shows most.

@export var preset: RayMarchPreset
@export var albedo := Color(0.7, 0.7, 0.7)
@export var solids: Array[RayMarchCsgSolid] = []
## How deep the carving goes here, in metres, instead of the preset's own depth limited by
## the first solid's size. For walls thinner than that solid, as a dome's: 0 for none.
@export var shell_depth := 0.0


static func make(with: RayMarchPreset, color: Color, of: Array[RayMarchCsgSolid], shell := 0.0) -> RayMarchGroup:
	var g := RayMarchGroup.new()
	g.preset = with
	g.albedo = color
	g.solids = of
	g.shell_depth = shell
	return g
