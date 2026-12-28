@tool
class_name RayMarchField
extends Resource
## A mesh as a solid the ray marching shaders can march: its signed distance on a grid, and
## the colour of its texture, both as 3D textures. Written by tools/bake_fields.gd.
## Or a path, from tools/bake_paths.gd, whose textures hold what sdf_sets.gdshaderinc says.

const DIR := "res://Experiments/RayMarch/fields"

## Signed distance in the mesh's local units, negative inside, at the texels' centres.
@export var distance: Texture3D
## The mesh's own colour at the point of its surface nearest to each texel (sRGB).
@export var color: Texture3D
## The box the textures fill, in the mesh's local space.
@export var box := AABB()
## A texel's side. The texels are cubes.
@export var texel := 0.01
## The mesh's own bounding box, without the parts that are not solid (decals).
@export var solid_box := AABB()
## How deep inside the solid its deepest point is.
@export var inside := 0.1
## Of a path, the widest tube that it has room for. 0: a little over a texel.
@export var thickest := 0.0


## The field baked for a mesh, or null.
static func of(mesh: Mesh) -> RayMarchField:
	var path := "%s/%s.tres" % [DIR, name_of(mesh)]
	return load(path) if ResourceLoader.exists(path) else null


## What a mesh's files are called: its glTF file's name, or the mesh's own.
static func name_of(mesh: Mesh) -> String:
	var file := mesh.resource_path.get_slice("::", 0).get_file().get_basename()
	return file if file != "" else mesh.resource_name


## Whether a material's surface bounds the solid. Decals, cut out of a flat piece of mesh
## that lies on it, do not.
static func is_solid(mat: Material) -> bool:
	return not (mat is BaseMaterial3D and mat.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED)
