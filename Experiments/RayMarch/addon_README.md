# Fractal object

A node, `FractalObject`, that carves a fractal into a mesh. The mesh is drawn as usual, but
each pixel then marches on into a distance field with the fractal in it, and hands Godot the
colour, normal and depth it finds. So it is lit, casts and takes shadows, and meets other
meshes as any mesh does. It can move, turn, be scaled evenly, and be pushed by physics.

Written by `Experiments/RayMarch/tools/export_addon.py` of the project "Graphics Experiments".
Exporting again overwrites every file here but the fields you baked, so copy a preset before
you change it.

{{BUILD}}

## Use

1. Copy the folder to `addons/fractal_object/` and open the project in the editor once, or run
   `godot --headless --path . --import`. There is no plugin to switch on.
2. Add a `FractalObject` node. Give it a mesh (box, sphere, cylinder, cone, torus, capsule or
   prism) and one of `presets/`. The mesh's `StandardMaterial3D` gives the colour.
3. For an object much smaller than 3 m, lower `cell` and `shell_depth` under Size.

`example/example.tscn` shows a floating one, one that falls, a still one, and one that is
carved as the camera comes near.

| Property | What it does |
| --- | --- |
| `preset` | The fractal, a `RayMarchPreset`. After changing one in code, call its `emit_changed()`. |
| `field` | The baked field, for any other mesh. |
| `intensity` | 0 is the plain mesh in its own materials, 1 fully carved. Meant to be animated. |
| `pattern_seed` | Makes objects of one preset differ, if the preset has a `drift_seed` (`vertigo`, `overgrown`, `ruins`). |
| `cell`, `shell_depth` | The size of the pattern's cells and the depth of the carving, in metres. 0: the preset's. |
| `shadows` | `CHEAP` is hard to tell from `FULL`. `PLAIN` casts the plain mesh's. `SIMPLE`, for living things of the kinds `HEAD` and `BUDS`, casts that of a few balls or a cone, which costs next to nothing. |
| `impostor` | For a living thing (`life_*`): far away, a picture of it is drawn instead, lit and with a shadow. For a scene with hundreds. The node `RayMarchImpostors` has the settings. |
| `granules` | For cones of buds (`life_romanesco`, `life_buds_ember`) and heads (`life_cauliflower`, `life_broccoli`, `life_sunflower`, `life_allium`, `life_pine_cone`): one picture of a part, drawn once when the game runs, stands for all of them. A fifth to a half of the GPU time close up, and not quite the same picture. |
| `view_scale` | Set it to the viewport's `scaling_3d_scale` when using FSR 2. |
| `collider` | A collider of the plain mesh. Under a physics body it is a shape of that body. |

## Fractals that stand free

Some presets do not carve the mesh: `bulb*`, `julia*`, `seahorse*`, `uneven_*`,
`spiral_*`, `chain*`, `coral`, `sponge` (but not those ending in
`_wall`), the attractors `lorenz`, `aizawa`, `halvorsen` and `thomas`, those of
several broken lines (`*_lines`), and `lorenz_carved` and `thomas_carved`. Give the node a box or a
sphere as the room for them, which is not drawn. `intensity` grows them from nothing. The collider is
the whole box or sphere, and a camera inside that sees nothing of the fractal.

## Trees

`tree_broad`, `tree_autumn`, `tree_bare`, `tree_fir` and `tree_strange` are whole trees. Give the node a
box of the preset's `hull_size`, standing on the ground: its bottom is the foot of the trunk. A box of
another size scales the tree. Three trees come with each preset, chosen by `pattern_seed`. The wind
is under Wind in the preset, and `intensity` grows the tree. The collider is the trunk alone. A camera may
go in under the crown. After changing a tree's shape or `tree_seed`, bake its field again, in a
window; colours, leaves' light and wind need none:

```
godot --path . -s res://addons/fractal_object/tools/bake_trees.gd
```

## Ferns, tendrils and creatures

The `life_*` presets are plants and creatures that move by themselves: `life_fern`, `life_fern_night`,
`life_tendril`, `life_vine`, `life_romanesco`, `life_buds_ember`, `life_cauliflower`, `life_broccoli`,
`life_sunflower`, `life_allium`, `life_pine_cone`, `life_succulent`, `life_lotus`,
`life_anemone`, `life_jelly`, `life_hydra`, `life_dragon_tail`, `life_basilisk`, `life_pangolin`,
`life_furball`, `life_caterpillar`, `life_moss`, `life_seahorse`, `life_sea_dragon`, `life_ammonite`,
`life_crawler`, `life_colony` and `life_glowchain`. Give the node a box of the preset's `hull_size`, standing on
the ground, or turned so that its y axis points away from a wall. A box of another height scales it.
`life_vine` climbs round a column of your own, whose size is `column` in the preset.

`pattern_seed` makes another one of the kind. `open_near` and `open_far` in the preset are the camera's
distances at which it is open and shut. The last six look to the box's x, and are made by the numbers in the group
"Chain". `life_sway` and `life_rate` are how far and how fast it moves.
The collider is the stem or body alone, and a camera may go into the box. Nothing needs baking. Use a sun
with `light_angular_distance` 0: a blurred one leaves dots in the shadows of small things.

## Detail up close

Trees and plants grow finer needles, leaflets, teeth, veins and buds as the camera comes within a metre or so.
Bark opens into cracks within cracks; the preset's group "Bark" has their size, depth and kind.
Creatures grow suckers, warts, small arms, canals or scales: `arm_detail` and `body_detail` choose which.
Scales overlap, and the preset's group "Scales" has their number, shape and colours; up close they can cost four times the plain skin.
A creature with a `fur_length` has fur instead, by the group "Fur"; `fur_shape` makes it a ball with eyes, a caterpillar or a cushion of moss. TAA or FSR 2 makes its outline soft.
For petals and bare skin, which stay smooth, the preset's group "Relief" has a small pattern of pores, buds or cracks (`relief`). It is off by default, costs little,
and shows from about 1 m on inwards.
`detail_levels` in the preset is how many levels of them there are; 0 turns them off, which is up to
1.8 times cheaper from 5 cm. Give the camera a `near` of about 0.02 to come that close.

## A least frame rate

Add an `AutoResolution` node, and the viewport it is in is drawn smaller, by FSR 1, only while frames come late.
`target_fps` is the rate to keep and `lowest` the smallest part of the size, 0.5. When the node leaves, the viewport is
as it was. Do not set `scaling_3d_scale` yourself meanwhile.

## Any other mesh

Bake its distance field first, in a window (`--headless` has no GPU):

```
godot --path . -s res://addons/fractal_object/tools/bake_fields.gd -- --mesh res://models/statue.glb [--texels 96]
```

and give the node the file it writes, `fields/statue.tres`, as its `field`. The script also goes
on a `MeshInstance3D` that is already in a model or scene. The mesh need not be closed, but it
has to be thick: parts thinner than two texels stay plain.

## Limits

- Forward+ only.
- Even scale only. An uneven one gets the wrong amount of detail along some axes.
- Collisions are with the plain shape, not with the carving.
- A camera inside sees through it, as with any mesh, but for the trees and the `life_*` presets.
- A texture shows on a mesh with a field only. The shapes with a formula take one colour.
- SSAO does not see it on the fork's build. The shader makes its own occlusion.
- FSR 2 and TAA know how the object moves, but not how its pattern does: a pattern in motion
  smears.
- The first one of its kind to come into view has to compile its shader, which can take a moment.
