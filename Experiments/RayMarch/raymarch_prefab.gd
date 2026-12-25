@tool
class_name RayMarchPrefab
extends Resource
## Several solids joined by constructive solid geometry and marched together in one mesh.
## tools/gen_prefabs.gd makes the shader, the hull, the collider and a scene of it.
##
## Each group is carved by its own preset, and the carved groups are then put together.
## Up to MAX_GROUPS of them, as the shader keeps their levels in one vec4.

const MAX_GROUPS := 4

@export var groups: Array[RayMarchGroup] = []
## Subtracted from every group, before the carving: the cut faces are carved too.
@export var cutters: Array[RayMarchCsgSolid] = []
## Rounds the joins between the groups, as a solid's smoothness does within one.
@export var blend := 0.0
## Solids in the collider only, such as a ramp over steps the walker could not climb.
@export var collider_only: Array[RayMarchCsgSolid] = []
