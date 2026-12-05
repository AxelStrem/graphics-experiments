Raft on the Desert - Low Poly Pack
Maciej EmacEArt
================================================================

HOW TO ADD IT TO YOUR PROJECT
  Copy the contents of this pack into your Godot project (into res://).
  That is all -- the pack is self-contained and needs no plugins or
  add-ons. Tested on Godot 4.7 (Forward+).

WHAT IS WHERE
  Prefabs/        ready-to-use object scenes (.tscn) -- these are the
                  ones you drag into your own scenes
  Meshes/         source glTF files (.glb), one object per file
  Materials/      six pack materials plus the sky and grass materials
  Textures/       the colour atlas, the decal sheet and the grass maps
  Scenes/         demo scene (DemoScene.tscn) -- the scene that opens
                  when you press Play
  Documentation/  this file, license, contents list

HOW TO USE
  Drag a .tscn file from Prefabs/ into your scene, or use
  "Instantiate Child Scene". Every object arrives with its mesh, its
  material and a collider, so a character can already stand on it.

CHANGING THE LOOK OF THE WHOLE PACK
  Every object is painted from one 132x132 colour atlas
  (Textures/texture.png). Repaint a tile in that file and every object
  using it changes at once -- no UV work needed. The tiles stay flat
  and sharp at any distance.

  The six object materials cover the surface types in the pack:
  standard (sand, rock, terrain), wood, synthetic (cloth, plastic),
  metal, and two cut-out variants for flags and painted decals.

LIGHTING
  The demo scene ships with the light setup from the original Unity
  build: one sun, eighteen warm lamps around the camp, warm ambient
  light, haze in the distance and a soft glow on bright edges. Select
  WorldEnvironment at the top of the scene to change the sky, the haze
  or the ambient colour for everything at once.

COLLISION
  Every prefab comes with a collider shaped to its mesh. If you do not
  want collision on the small scatter props, delete the StaticBody3D
  child inside the prefab -- the object itself stays.

DISTANT OBJECTS
  Godot simplifies these meshes on its own as they move away from the
  camera, so a wide desert view stays cheap. Nothing to set up.

SCALE
  One unit is one metre. The raft is roughly 3.7 m long, the tower
  buildings about 9 m tall.

CONTACT
  Website: emaceart.dev
  Discord: https://discord.com/invite/ctXaf5Ftqw
================================================================