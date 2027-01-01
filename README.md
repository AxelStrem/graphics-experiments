# Graphics Experiments

Graphics experiments on our Godot fork (4.8 custom build, Forward+, D3D12): ways to give
low-poly or rough scenes a distinctive, stylised look automatically. Experiments are run
on copies of a fixed set of test scenes and compared, shot by shot, with baseline
screenshots of the untouched scenes.

## Layout

| Folder | What it holds |
| --- | --- |
| `Prefabs/ Meshes/ Materials/ Textures/ Shaders/` | The "Raft on the Desert" low-poly pack (EmacEArt, see `Documentation/`). **Read-only**: shared by every scene. |
| `addons/EZ-Tree-Godot-Port/` | Procedural tree generator, third-party (MIT). Patched locally: the patches are listed under "Local patches" in its `README.md`. Otherwise read-only. |
| `addons/gdgs/` | GDGS, a Gaussian splat renderer, third-party (MIT). Patched locally: the patches are listed under "Local patches" in its `README.md`. Otherwise read-only. |
| `Scenes/DemoScene.tscn` | The pack's own demo scene, as shipped. |
| `Scenes/Baseline/<Name>/` | The baseline test scenes, one folder each. |
| `Screenshots/baseline/` | Baseline stills (`<Scene>/<Shot>.png`) and `bench.json`. Godot ignores this folder (`.gdignore`). |
| `Tools/` | Capture/benchmark, scene copy, post-process apply and scene build scripts. |
| `PostFX/` | Shared plumbing of the full-screen post-process experiments. |
| `Experiments/<Name>/` | An experiment's own code (effects, shaders). |
| `Scenes/Experiments/<Name>/<Scene>/` | Copies of the baseline scenes with an experiment applied. |
| `Screenshots/<experiment>/` | Its stills and `bench.json`, shot for shot with `baseline/`. |
| `Menu/` | The test menu, the project's main scene: every scene above, opened with a first-person walker. |

## The test scenes

| Scene | What it tests |
| --- | --- |
| `DesertCamp` | The pack's demo scene taken over whole: dense props, 18 point lights, grass scatter, haze. The heavy benchmark. |
| `PropShowcase` | About a dozen hero props, each standing clear of the others on flat ground, in neutral light. The per-object scene (impostors, splats). |
| `RuinsVista` | A ruined fort among rocks, dunes and clouds, with detail at every distance out to the horizon. Distance, LOD, silhouettes. |
| `Grove` | Trees baked from EZ-Tree among cacti, grass and rocks. Alpha-cut foliage, thin geometry. |
| `Blockout` | A rough untextured blockout of primitives: the case the experiments should make stylish on their own. |

Each scene is **self-contained**: its folder holds the scene and everything local to it
(its own WorldEnvironment and sun, baked meshes for Grove), and it references nothing
else but the read-only asset library. There are no autoloads and no project settings it
depends on. Each scene has:

- still cameras named `Shot_*` - the captures are taken from these;
- a `BenchPath` (Path3D > PathFollow3D > Camera3D) - the benchmark flythrough. Its
  metadata `bench_seconds` gives its length, and `look_target` (if set) a world point the
  camera keeps facing.

Prefabs are instanced, not copied, so every object is still a `MeshInstance3D` inside a
prefab instance: an experiment can walk `find_children("*", "MeshInstance3D", true,
false)` at runtime, or make the instances local in its copy and rework them.

## The test menu

The project's main scene, `Menu/main_menu.tscn`, is a menu of every scene above, so that
an effect can be judged in motion as it would look in a first-person game. Run the
project (the fork's editor binary, windowed). Beside opening a scene as it is, it can change
the scene's settings and put post-processes on top: see
[Tuning scenes and stacking effects](#tuning-scenes-and-stacking-effects).

```
godot --path .
```

The menu is a tree: an idea (Baseline, Post-process, Gaussian splats, Neural impostors,
Neural splats, Ray marching), then its variants, then the test scenes that variant has. Only scenes that
exist are listed: an effect made for PropShowcase alone shows PropShowcase alone. Esc or
Backspace goes up a level.

A scene opens in `Menu/play.tscn` with a walker (`Menu/player.gd`):

| Key | Does |
| --- | --- |
| WASD, mouse | walk, look |
| Mouse wheel | slower or faster, from 0.02 to 4 times: slow, to look at things from a few centimetres |
| Shift | run (fly faster when flying) |
| Space | jump; up when flying |
| F | fly, passing through everything (Space / Ctrl up and down) |
| 1-9, 0 | jump to the scene's first ten `Shot_*` cameras, flying, to compare with the stills |
| R | back to the start |
| U | go through the ways to draw the 3D view: native, FSR 1 at 0.77, 0.67, 0.5, 0.4 and 0.33 of the size, FSR 2 at 1.0 and 0.67, and "auto, 60 fps", which lowers the size only while frames come late ([below](#a-least-frame-rate-up-close)). `--view <n>` after a scene's path starts with the nth, from 0. Kept from scene to scene; only looked at with the ray marched scene, and post-processes that draw cells or lines will change size with it |
| H | shadows off and on again, for every light of the scene that casts them. Kept from scene to scene; `--no-shadows` after a scene's path starts with them off. It does not reach shadows baked into splats (GaussianSplatShadowBaked, GaussianSplatShadowBoth, the trained splats), nor the ray marched shaders' own ambient occlusion, which can darken direct light too |
| V | go through the display modes, below. Kept from scene to scene; `--mode <n>` after a scene's path starts with the nth, from 0 |
| Tab | settings of the scene and the effects on it, [below](#tuning-scenes-and-stacking-effects); Tab or Esc closes them |
| Esc | free the mouse (click to take it again); Esc again goes back to the menu |

The display modes (`Menu/display_modes.gd`). Post-processes are off in all but the first, as
they would draw over them. Splats are not meshes and write no depth or normals, so they
show in the normal picture and unshaded alone.

| Mode | Shows | Leaves out |
| --- | --- | --- |
| 0 normal picture | the scene as it is | |
| 1 wireframe | the meshes' edges | of ray marched objects and impostors, only the hulls and quads they are drawn on |
| 2 normals | the engine's normals, in view space, normal maps included | ray marched objects and impostors: they skip the pass these are written in |
| 3 normals from depth | normals rebuilt from the depth buffer, ray marched surfaces and impostors too | smoothing and normal maps: every facet shows |
| 4 depth | near white, far black, logarithmic from 5 cm to 1 km | transparent things |
| 5 unshaded | the colours without light | light baked into splats stays |
| 6 lighting only | light and shadow on white | ray marched objects and impostors, but for their shadows |
| 7 overdraw | how many layers are drawn at each pixel | of ray marched objects and impostors, only the hulls and quads |

The walker starts under the scene's first `Shot_*` camera, standing on whatever is
below it, with that camera's lens. The scene is loaded as it is and not changed on disk.
At run time its cameras are switched off, and every mesh with no collider of its own gets
a static trimesh body: the ground planes, Blockout's primitives and Grove's trees. Hidden
meshes get one too, so a scene that hides its meshes behind splats keeps its ground.
Meshes with a script, such as impostor quads, get none. The pack's prefabs bring their own
colliders, except grass, which the walker passes through. A scene therefore needs no
player, collision or anything else of its own to be walkable.

To open a scene by path without the menu:
`godot --path . res://Menu/play.tscn -- res://Scenes/Experiments/Cel/Grove/Grove.tscn`.

### Tuning scenes and stacking effects

A **stack** is a base scene with any number of post-processes on top, each with settings of
its own. "Build your own" at the top of the menu goes on with the last one; "Tune" beside a
scene starts one from it. The builder has the base and the effects on the left, in the order
they run (`^` and `v` move one, Copy puts it on once more), and the settings of the selected
one on the right, with a tooltip for most. Launch opens it. In the scene, Tab opens the same
at the side, for a scene that was opened as it is too, and every change shows at once; click
the scene to look around, Tab again for the mouse. Going back leads to the builder. Saved stacks
are JSON files in `user://stacks/`, that hold only what was changed.

What can go where:

| | Scenes | |
| --- | --- | --- |
| Only the base | Baseline, Gaussian splats, neural impostors, neural splats, ray marching | they are things in space, so one cannot go on another |
| On top of anything, in any order, more than once | cel shading, the tetromino mosaics, pixel sorting, the screen partitions, the screen medium | each changes the picture that the one before it left. Their scenes in the menu are a baseline scene with one of them, and open in the builder as that |

Three things to know:

- **Effects that choose colours as they look on the screen** (the small palette, the fixed colours, the
  partitions' Palette fill style) do the scene's tonemapping themselves. While one is on, the
  environment is set to Linear without glow or adjustments. A second one takes the colours as
  they come, so they are not tonemapped twice.
- **Cel shading on ray marched scenes and neural nets** takes its normals from the depth buffer
  (`normals_from_depth`), as those things are not in the renderer's normals. It draws every
  edge of a fractal; `normal_threshold` thins the lines out.
- **Splats write no depth**, so outlines and edges found by depth do not see them.

The settings of a base scene (`Menu/scene_params.gd`) say how to change what the scene has, not
what to set: a ray marched Blockout has 50 materials with values of their own. All scenes have
their sun, sky, exposure, glow and fog; ray marched ones the folds, the size and depth of the
pattern, colours, light in the creases, speed, sway, growth and drift, each only where a scene has
it; Gaussian splats their style, with the saved looks to start from; neural nets a few of their own.
Changing Speed makes moving patterns jump, as they go by the time since the start.

How it works:

| File | Does |
| --- | --- |
| `Menu/stack_data.gd` | a stack, and its file |
| `Menu/effect_stack.gd` | puts it on the open scene: the walker's camera gets a compositor and an environment of its own, so the scene's are not touched |
| `Menu/scene_params.gd` | the base scenes' settings |
| `Menu/setting_list.gd` | an effect's settings, from its script's `@export` lines |
| `Menu/param_panel.gd`, `Menu/stack_builder.gd` | the panel and the builder |
| `Menu/param_help.json` | the tooltips: the `##` comments, which an exported build does not have. `godot --headless --path . -s res://Tools/gen_param_help.gd` writes it |

`godot --path . res://Menu/play.tscn -- --stack <file.json> [--tune] [--screenshot <file.png>]`
opens a stack without the menu. `Tools/check_stacks.gd` checks all of this; its head says how. Run
without options it takes seconds and needs no window.

Every effect in a stack is a pass of its own over the whole frame, so their costs add up. Roughly,
at 1920x1080 on the RTX 3090, over the ray marched Kaleidoscope (the median of 200 frames in a
single run, with other programs on the GPU, so good to a millisecond or so at best):

| On the scene | GPU, ms a frame | Video memory, MB |
| --- | --- | --- |
| nothing | 6.4 | 236 |
| cel shading | 8.8 | 236 |
| tetromino mosaic | 7.8 | 254 |
| pixel sorting in Voronoi cells | 10.1 | 307 |
| dynamic tetromino mosaic, then pixel sorting in Voronoi cells | 13.5 | 308 |

### Adding a new effect to the menu

1. Make its scenes as usual, `Scenes/Experiments/<Name>/<Scene>/<Scene>.tscn` (the rule
   the capture tool uses). From then on they are in the menu, under **Unlisted**.
2. Give it its place in the tree: add an entry to `Menu/effects.json`, under the idea it
   belongs to, or as a new idea at the top level:

   ```json
   {
   	"title": "Fixed colours",
   	"description": "One line on what the variant does, shown beside the menu.",
   	"folder": "res://Scenes/Experiments/TetrominoFixed"
   }
   ```

   For a post-process, `"effect": "res://....gd"` and, if its scenes have it with other values
   than the script's own, `"set": {"name": value}` make it one of those that go on top of any
   scene. For scenes of another kind, `"settings": [...]` names the kinds of settings they have
   (the list is in `Menu/scene_params.gd`), here or at a node above. Then run
   `Tools/gen_param_help.gd` and `Tools/check_stacks.gd`, which says what does not match.

   An entry with `"children": [...]` is a submenu. One with `"folder"` lists the scenes in
   that folder. One with `"scene": "res://..."` opens that one scene, for a scene that is
   not in the usual layout.
3. Check it: `godot --headless --path . -s res://Tools/check_menu.gd [-- --only <Name>]`
   prints the tree, and fails when a scene folder is missing from the menu or listed
   twice. It then opens each scene in the play scene and checks that the walker stands on
   something, or flies where there is nothing below the start.

An effect that needs something at run time (a compositor on the WorldEnvironment,
a script on a node) must have it saved in its scene, as the capture tool needs anyway.
The menu adds nothing but the walker and the colliders.

## Building

```
powershell -ExecutionPolicy Bypass -File Tools/build.ps1
```

exports the project for Windows and Linux and leaves
`export/graphics-experiments-windows-x86_64.zip` and
`export/graphics-experiments-linux-x86_64.zip`, each a ready build that opens on the test
menu; `export/` is not in git. When an export template is missing, or older than the fork's
editor or last commit, it is rebuilt first, which takes longer: the Linux one in WSL, the
Windows one with `scons` in the fork's worktree.

- `-Plan` only says which templates are stale and what would be done.
- `-SkipTemplates` rebuilds none, and stops if one is stale. Agents working on this project
  use it, as they do not build the fork.
- `-AllowStaleTemplates` rebuilds none, and exports with a stale one.
- `-NoSplats` leaves out the Gaussian splat files, for a much smaller build whose Gaussian
  splat scenes show no splats.

On Linux the build needs `chmod +x graphics-experiments.x86_64` first, as the zip does not
keep that.

The presets are in `export_presets.cfg`. An export takes along only resources and what
`include_filter` names: `Menu/effects.json` and the networks' `.json` and `.bin` files. A
file of another kind that a scene reads by itself must be added there, in both presets. The
splat files in `Experiments/GaussianSplat/data/` cannot be, as that folder has a
`.gdignore`: the script copies those that the scenes under `Scenes/` name as `source_path`
beside the executable, in the same subfolders, so keep them together. They are not in git
either, and one that is missing on the machine gives a warning.

## Starting an experiment on a copy

```
godot --headless --path . -s res://Tools/copy_scene.gd -- PropShowcase res://Scenes/Experiments/MyIdea/PropShowcase
```

copies the scene's folder, points its local paths at the copy and drops their uids, so
the copy is independent of the original. Work on the copy, never on the baseline. If the
change must reach an asset of the library, copy that asset into the scene's folder first.

## Capturing and benchmarking

Run windowed (`--headless` renders nothing). `godot` is the fork's editor binary,
`E:/Source/Repos/godot-custom/godot-local-development/bin/godot.windows.editor.x86_64.console.exe`.

```
godot --path . res://Tools/capture/capture.tscn -- [--scenes <dir>] [--out <dir>] [--only A,B] [--bench] [--video] [--fps 30] [--seconds <n>] [--no-stills] [--size 1920x1080] [--settle 60] [--animate] [--upscale off|bilinear|fsr1|fsr2] [--scale 0.67] [--taa]
```

- Defaults: every scene under `res://Scenes/Baseline`, written to
  `res://Screenshots/baseline`, at 1920x1080 whatever the window size.
- Stills freeze TIME-driven shader motion (wind, cloud drift, animated tints) by zeroing
  those uniforms in memory, so captures repeat (two runs differ by at most 1 in a few
  pixels in a million); `--animate` leaves it running.
  The first pass and the wrap of a living form (`FractalObject`) are stopped with it.
- `--bench` runs each `BenchPath` with vsync off after a 2 s warm-up and writes
  frame-time stats (avg/p50/p95/p99/max ms, 1% low fps, GPU ms, draw calls, primitives)
  with the GPU and Godot version to `bench.json`.
- `--video` records each scene's `BenchPath` flythrough as `<out>/<Scene>/bench.mp4`
  (H.264, yuv420p, plays in a browser), so an effect can be judged in motion. It needs
  `ffmpeg` on PATH. `--fps <n>` (default 30) and `--seconds <n>` (default the path's
  `bench_seconds`) set the clip; the camera moves by frame index, not by the clock, and
  every frame is rendered in order, so the clip is the same on any machine and effects
  that keep state between frames see the whole sequence. Wind and other TIME-driven motion
  is frozen unless `--animate` is given, and then pass Godot's `--fixed-fps` (the same
  value as `--fps`) before the `--` so shader time advances one video frame a step.
  Clips can be recorded at the same time, even of one scene, if each has its own `--out`.
  Keep committed clips short (10 s, 720p at most):

  ```
  godot --path . --fixed-fps 30 res://Tools/capture/capture.tscn -- --scenes res://Scenes/Baseline --out res://Screenshots/baseline --only Blockout --video --no-stills --size 1280x720 --seconds 8
  ```

- `--upscale` with `--scale`, or `--taa`, draws the 3D view that way instead of the
  project's (`Tools/view_scaling.gd`). For a clip with `fsr2` or `--taa`, pass
  `--fixed-fps` too. A shader with a `view_scale` uniform is told the scale under FSR 2, so
  that it can draw detail for the finished picture rather than for the smaller one.
- For an experiment, give its scenes and its own output folder, for example
  `--scenes res://Scenes/Experiments/MyIdea --out res://Screenshots/MyIdea --bench`.
  Same scenes, same shots: the PNGs line up with the baseline's one for one.

## Post-process experiments

A post-process is a `CompositorEffect` that extends `PostFXEffect`
(`PostFX/postfx_effect.gd`): a compute shader run over the frame after the transparent
pass, which can read depth, Forward+'s view-space normals (`needs_normal_roughness`) and a
copy of the frame (`needs_color_copy`, for shaders that read neighbours while writing).
A subclass gives its shader path and up to 16 float parameters, and its shader includes
`res://PostFX/postfx_inc.glslinc` for the bindings and helpers. Godot has no hook after
tonemapping, so the effect sees linear HDR colour, and glow and tonemapping come after it.

```
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Cel/cel_effect.gd res://Scenes/Experiments/Cel [--only A,B] [--set name=value] [--env name=value] [--force]
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/Cel --out res://Screenshots/cel --bench
```

copies every baseline scene and gives its WorldEnvironment a Compositor holding the
effect, saved in the scene, where its parameters can be tuned in the editor. `--set` sets
an effect parameter in every copy; `--env` sets a property of the copy's own Environment
(for an effect that needs, say, the tonemapper off). Run
`godot --headless --path . --import` first after adding or changing a `.glsl` shader, so
the capture runs the new one.

| Experiment | Effect | Copies | Shots |
| --- | --- | --- | --- |
| Cel shading | `Experiments/Cel/cel_effect.gd` | `Scenes/Experiments/Cel/` | `Screenshots/cel/` |
| Tetromino mosaic | `Experiments/Tetromino/tetromino_effect.gd` | `Scenes/Experiments/Tetromino/` | `Screenshots/tetromino/`, `Screenshots/tetromino_c14/` |
| Tetromino mosaic, dynamic tiling | `Experiments/Tetromino/dynamic/tetromino_dynamic_effect.gd` | `Scenes/Experiments/TetrominoDynamic/` | `Screenshots/tetromino_dynamic/` (and `_edges`, `_changes`, `_c2`, `_c8`, `_eager`) |
| Tetromino mosaic, small palette | `Experiments/Tetromino/palette/tetromino_palette_effect.gd` | `Scenes/Experiments/TetrominoPalette/` | `Screenshots/tetromino_palette/` (and `_nearest`, `_hash`, `_split`, `_cube8`, `_cells`) |
| Tetromino mosaic, fixed colours | `Experiments/Tetromino/fixed/tetromino_fixed_effect.gd` | `Scenes/Experiments/TetrominoFixed/` | `Screenshots/tetromino_fixed/` (and `_flat`, `_grey`, `_scenefill`, `_hue`, `_changes`, `_fillers`) |
| Voronoi partition | `Experiments/Partition/voronoi/voronoi_effect.gd` | `Scenes/Experiments/PartitionVoronoi/` | `Screenshots/partition_voronoi/` (and `_flat`, `_c32`, `_cells`) |
| Line partition | `Experiments/Partition/lines/lines_effect.gd` | `Scenes/Experiments/PartitionLines/` | `Screenshots/partition_lines/` (and `_crossfade`, `_l96`, `_regions`) |
| BSP partition | `Experiments/Partition/bsp/bsp_effect.gd` | `Scenes/Experiments/PartitionBSP/` | `Screenshots/partition_bsp/` (and `_crossfade`, `_s512`, `_regions`) |
| Delaunay partition | `Experiments/Partition/delaunay/delaunay_effect.gd` | `Scenes/Experiments/PartitionDelaunay/`, `PartitionDelaunayFlat/` | `Screenshots/partition_delaunay/` (and `_flat`, `_wire`) |
| Pixel sorting | `Experiments/PixelSort/pixel_sort_effect.gd` | `Scenes/Experiments/PixelSort/`, `PixelSortVoronoi/`, `PixelSortScreen/` | `Screenshots/pixel_sort/`, `pixel_sort_voronoi/`, `pixel_sort_screen/`, `pixel_sort_looks.png` |
| Pixel sorting, streaks | `Experiments/PixelSort/streaks/pixel_streak_effect.gd` | `Scenes/Experiments/PixelSortStreaks/`, `PixelSortOutlines/` | `Screenshots/pixel_sort_streaks/`, `pixel_sort_outlines/`, `pixel_sort_more_looks.png` |
| Pixel sorting, masked grains | `Experiments/PixelSort/pixel_sort_effect.gd` | `Scenes/Experiments/PixelSortMasked/` | `Screenshots/pixel_sort_masked/` |
| Pixel sorting, fitted cells | `Experiments/PixelSort/fitted/pixel_sort_fitted_effect.gd` | `Scenes/Experiments/PixelSortFitted/` | `Screenshots/pixel_sort_fitted/` |
| Pixel sorting, spread over time | `Experiments/PixelSort/crawl/pixel_crawl_effect.gd` | `Scenes/Experiments/PixelSortCrawl/` | `Screenshots/pixel_sort_crawl/` |
| Screen medium | `Experiments/Medium/screen_medium_effect.gd` | `Scenes/Experiments/MediumCluster/`, `MediumDiffuse/`, `MediumFall/`, `MediumSlide/`, `MediumChaos/`, `MediumSnakes/`, `MediumCorners/`, `MediumHueWars/`, `MediumFrost/`, `MediumCells/`, `MediumCellsGradient/` | `Screenshots/medium_cluster/` and so on, RuinsVista alone; `medium_looks.jpg`, `medium_cells_looks.jpg` |
| Screen medium by depth | `Experiments/Medium/screen_medium_effect.gd`, `Experiments/PixelSort/crawl/pixel_crawl_effect.gd` | `Scenes/Experiments/MediumDepthFarther/`, `MediumDepthNearer/`, `MediumDepthAround/`, `MediumDepthContours/`, `MediumDepthWave/`, `MediumOutlines/`, `MediumFarCluster/`, `MediumFarDiffuse/`, `MediumFarFall/`, `MediumFarSlide/`, `MediumFarChaos/`, `MediumFarSnakes/`, `MediumFarCorners/`, `MediumFarHueWars/`, `PixelSortCrawlFar/` | `Screenshots/medium_depth_farther/` and so on, a clip of DesertCamp each; `medium_depth_looks.jpg` |
| Neural impostors | `Experiments/NeuralImpostor/` (see below) | `Scenes/Experiments/NeuralImpostor/`, `NeuralImpostorW32/`, `NeuralImpostorVnet/` (PropShowcase) | `Screenshots/neural_impostor/`, `neural_impostor_w32/`, `neural_impostor_convdepth/`, `neural_impostor_variants/`, `neural_impostor_vnet/` |

### Tetromino mosaic

"Pixel art" made of tetrominoes, not square pixels. The screen is tiled with tetrominoes
of all 19 fixed orientations. Each piece is one flat colour, the mean of the frame under
it, with a bevel along its outline: lit on its top and left edges, shaded on its bottom
and right, and a thin dark line round it. The tiling is fixed in screen space. It is a
32 x 32-cell torus of 256 pieces, repeated across the screen with no seam, made by
`Experiments/Tetromino/tools/gen_tiling.py` and compiled into the shader as
`tetromino_tiling.glslinc`:

```
python Experiments/Tetromino/tools/gen_tiling.py [--size 32] [--seed 7]
```

Then run `tools/gen_ranks.py`, whose piece ranks for the palette mosaic follow the tiling, and
`--import`.

`TetrominoEffect` parameters, all in the inspector:

- `cell_px`: the side of a cell, in pixels of a 1080-high frame. Sizes scale with the
  frame, so the editor viewport shows the same pieces as the capture. The default is 8,
  so a piece spans 16 to 32 px.
- `samples`: points averaged per cell along each axis (2: 16 taps per piece).
- `levels`: posterising per channel, in gamma space; 0 is off.
- `saturation`: saturation of the piece colour.
- `piece_jitter`: a random brightness per piece, so neighbours of one colour read apart.
- `detail`: how much of the frame's own brightness shows through inside a piece.
- `bevel`, `bevel_px`, `gap`: the strength and width of the bevel, and the darkness of the
  line round each piece.
- `cell_lines`: seams between the cells inside a piece; off by default.
- `mode`:
  - `PASS_THROUGH` leaves the frame as it was.
  - `PIECES` gives each piece a random colour, to check the tiling.
  - `CELLS` is plain square pixelation over the same cells, for comparison.

`Screenshots/tetromino/` holds the default (8 px cells) with `bench.json`.
`Screenshots/tetromino_c14/` holds stills with 14 px cells, made from scratch copies
(`--set cell_px=14`) that were not kept.

The lookup tables are copied into workgroup shared memory before use. Indexed per pixel
straight from the const arrays, they cost about 0.6–1.0 ms. From shared memory, the
whole pass costs about 0.23 ms of GPU time at 1920x1080 on an RTX 3090, including
PostFXEffect's colour copy, measured with GPU timestamps around the effect. Other
programs were using the GPU while `Screenshots/tetromino/bench.json` was taken. A
baseline benchmark run the same afternoon gave numbers anywhere from 30 % faster to 35 %
slower than the tetromino run, so that file cannot resolve a cost this small. Compare it
with `baseline/bench.json` only on a quiet machine.

**Two passes.** All three tetromino effects run a pre-pass before the mosaic
(`tetromino_prepass.glsl`, and `dynamic/` and `palette/` twins: the same
`tetromino_mosaic.glslinc` with `PREPASS` defined). It runs one thread per cell, and writes the
colour of the cell's piece to a buffer at binding 7: the mean, posterise, saturation and
jitter, and for the palette effect the cell's palette index too. The main pass, one thread
per pixel, reads that, applies `detail` (which depends on the pixel) and draws the bevel.
Before, every pixel worked out its piece's mean again (4 x `samples`² taps), and in the
palette effect its palette pair too. The output is the same: the stills of all three effects,
the palette variants, 14 px cells, CELLS and PIECES modes and the palette effect with `detail`
are pixel-identical to the code before, or within the run-to-run noise above.

Cost of the effect, GPU time with the effect on minus off, alternating, at the four shots, 1920x1080,
RTX 3090. The code before and after were measured in the same session; the "after" range is
two runs:

| Effect | Blockout before | after | RuinsVista before | after |
| --- | --- | --- | --- | --- |
| `TetrominoEffect` | 0.36 ms | 0.27–0.30 ms | 0.64 ms | 0.39–0.52 ms |
| `TetrominoPaletteEffect` | 1.00 ms | 0.43–0.51 ms | 1.86 ms | 0.71–1.07 ms |
| `TetrominoDynamicEffect` | 0.58 ms | 0.31–0.54 ms | 0.68 ms | 0.51–0.53 ms |

### Tetromino mosaic with a dynamic tiling

`TetrominoDynamicEffect` (`Experiments/Tetromino/dynamic/`) is the same mosaic over a tiling
that changes from frame to frame, so that the piece boundaries settle onto the edges of
objects instead of cutting across them. Only as few pieces as possible change per frame, so
the tiling that is there is kept, and it is altered only where a piece straddles an edge.
The static tiling is untouched; the same shader file draws both
(`tetromino_mosaic.glslinc`, with `DYNAMIC` defined by `dynamic/tetromino_dynamic.glsl`).

All on the GPU, with no readback, in three passes a frame:

1. **State.** The tiling is a buffer with one `uint` per cell of the grid (the screen in
   cells, rounded up to a multiple of the 32-cell torus): the piece byte as in
   `tetromino_tiling.glslinc` (shape and the cell's index in it), and the frame of the cell's
   last change above it. It starts as the generated torus (`init.glsl`).
2. **Edges** (`edges.glsl`, a thread per cell). For the cell and the one right of it, and the
   one below, the depth buffer's disparity (1 / distance, which is linear in screen space
   along a plane) is sampled at the two cell centres, at `edge_samples` rows (or columns), a
   cell apart. A boundary is an edge when a plane extrapolated from either side misses the
   other side by more than `depth_edge`, relative, on both sides; optionally also when the
   normals differ by more than `normal_edge`. The strength is the fraction of the samples
   that break, smoothed over time by `edge_smoothing`. The test is made between cell
   centres, not at the border: a silhouette is hardly ever on a cell border.
3. **Repair** (`repair.glsl`, a thread per window of 4 x 4 cells). The windows are disjoint and
   shift by a different offset every frame, and they are visited in a shuffled order. In a
   window, the pieces lying entirely inside it are free, and a depth-first search tries every
   tiling of the free cells with tetrominoes. A tiling costs the edge strength summed over
   the cell pairs a piece joins, plus `change_cost` for each piece not already there; it is
   taken only if it costs `accept_margin` less than the current one, and only while fewer
   than `max_changes` windows have changed this frame. A window with next to no edge in it
   is skipped at once. Pieces straddling the window's border stay, so threads never write
   the same cell, and the tiling stays valid however many windows change at once.

Then the mosaic's pre-pass (see "Two passes" above) works out the piece colours from the
tiling as the repair pass left it, and the main pass draws them.

The tiling is in screen space, like the fixed one: a moving camera makes pieces re-snap to
edges as the edges slide under them. Carrying the tiling along with the camera (by motion
vectors) is not done. `PostFXEffect` got hooks for this, used by no other effect:
`_before_render` (extra passes before the main one), `_get_extra_uniforms` (bindings 5 and
up), a frame counter in the push constant, and a fourth parameter vector (16 parameters).

Parameters, besides those of `TetrominoEffect`:

- `adapt`: off freezes the tiling as it is now.
- `max_changes`: windows changed per frame, over the whole screen (about 2500 windows at 1080p
  with 8 px cells). Few: the pieces drift onto the edges slowly. Many: they snap.
- `accept_margin`, `change_cost`: hysteresis and the price of a new piece, in units of edge
  strength. Raise them to change less.
- `depth_edge`, `normal_edge`, `edge_samples`, `edge_smoothing`: the edge measure. `normal_edge`
  is off (0) by default, and with it no normal buffer is rendered.
- `view`: `EDGES` draws the strengths, red where a piece boundary lies on the edge, yellow
  where a piece still joins two cells across it; `CHANGES` tints the pieces changed in the
  last 15 frames; `INVALID` paints magenta wherever the four cells of a piece do not all point
  back at it, which would mean the repair broke the tiling.

Making the copies, stills and clips:

```
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Tetromino/dynamic/tetromino_dynamic_effect.gd res://Scenes/Experiments/TetrominoDynamic
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/TetrominoDynamic --out res://Screenshots/tetromino_dynamic --bench
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/TetrominoDynamic --out res://Screenshots/tetromino_dynamic --only RuinsVista --video --no-stills --size 1280x720 --seconds 10 --crf 28
```

Stills of a still camera show a tiling that has settled; the point is the clips (the flythrough
squeezed into 10 s, so the camera is faster than in the benchmark). Clips are `bench.mp4` in
`Screenshots/tetromino_dynamic/{Blockout,PropShowcase,RuinsVista}`, and the fixed tiling over the
same paths in `Screenshots/tetromino/{Blockout,RuinsVista}`, to compare. The other sets are
RuinsVista from scratch copies that were not kept: `_c2` and `_c8` with `max_changes` 2 and 8
(slow drift), `_eager` with `max_changes` 2048, `accept_margin` 0.1, `change_cost` 0.02 and
`edge_smoothing` 0.2 (snaps to edges sooner, and more of the tiling is in motion). With 16 or
256 changes the clip is the same file as with the default 64: on these paths fewer than 16
windows a frame find a gain worth the margin, so the cap hardly binds; `accept_margin` and
`change_cost` are what set how much changes. `_changes` is the same path in the `CHANGES`
view (Blockout, PropShowcase, RuinsVista), `_edges` has stills in the `EDGES` view (Blockout,
RuinsVista). Seen at 8 px cells the difference from the fixed tiling is mostly in how the
boundaries along silhouettes sit; the flat regions keep the same pieces.

Checked:

- Validity. `view = INVALID` over the 10 s flythrough of each of the five scenes (300 frames
  each): no magenta pixel in any frame (`tools/check_dynamic.py invalid <clip>`). A first version
  did show it, from a negative `%` in the shader, which GLSL leaves undefined; the check does
  see a broken tiling.
- Pieces that change. In the `CHANGES` view with the default `max_changes`, the pieces changed
  in the last 15 frames cover 0.6 to 1.8 % of the frame on average over those flythroughs
  (`tools/check_dynamic.py changes <clip>`), so about 0.1 to 0.2 % of the pieces change in a
  frame, in the places where the boundaries cross an edge.
- The static effects are unchanged by the plumbing: Tetromino and Cel stills against the
  committed ones differ by at most a few pixels (the run-to-run noise noted above).
- Cost, GPU time at 1920x1080 with GPU timestamps around the passes, RTX 3090: edges 0.03 ms,
  repair 0.25 to 0.35 ms (most of it the sync between the small passes: it hardly depends on
  the scene), the mosaic itself 0.3 to 0.4 ms against about 0.23 ms for the fixed tiling, which
  reads its tiling from shared memory and this one from a buffer. So the dynamic tiling costs
  about 0.4 ms more than the fixed one. `Screenshots/tetromino_dynamic/bench.json` has the
  frame times, but GPU clocks and other programs moved the frame times of the same scene by
  a factor of 2 between runs, as for the fixed tiling, so compare passes, not that file.

Godot does not reimport a `.glsl` when only a `.glslinc` it includes changed: after editing
`tetromino_mosaic.glslinc`, `tetromino_color.glslinc` or `postfx_inc.glslinc`, delete the shader's file in
`.godot/imported/` (or change the `.glsl` itself) before `--import`, or the capture runs the
old shader. That means every wrapper that includes it, the `*_prepass.glsl` ones too. An `#include` inside an include is not resolved either, so the wrappers include
the three files one after another.

### Tetromino mosaic in a small palette

`TetrominoPaletteEffect` (`Experiments/Tetromino/palette/`) is the fixed-tiling mosaic with
every piece in one of a few colours, closer to pixel art. A colour between two palette
colours is made by how whole pieces of the two are arranged, as a dither of pieces rather
than pixels. Every pixel of a still is a palette colour, the bevel and the outline
included.

**The tonemapper.** The effect runs before Godot's tonemapper and glow (see `PostFXEffect`),
which would turn a palette into other colours and blend between them. So the effect does
the scene's ACES tonemapping itself before it chooses: the same curve and constants as
Godot's `tonemap.glsl`, with `exposure` and `white` (0.85 and 3.29, as the baselines). Its
copies set the environment to Linear, exposure 1, white 1, with glow and adjustments off,
so that the colours it writes are the ones on screen:

```
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Tetromino/palette/tetromino_palette_effect.gd res://Scenes/Experiments/TetrominoPalette --env tonemap_mode=0 --env tonemap_exposure=1.0 --env tonemap_white=1.0 --env glow_enabled=false --env adjustment_enabled=false
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/TetrominoPalette --out res://Screenshots/tetromino_palette --bench
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/TetrominoPalette --out res://Screenshots/tetromino_palette --only RuinsVista --video --no-stills --size 1280x720 --seconds 10 --crf 28
```

In a scene that keeps its own tonemapper, the colours are tonemapped twice. In
`PASS_THROUGH` the effect writes the frame through its own tonemapper. On Blockout and
RuinsVista that matches the baseline with glow off to within 1 level of 255, which checks
that the two tonemappers agree.

**Choosing a colour.** For each piece (its mean, as in the plain mosaic, with `saturation`),
after the tonemapper:

- `a` is the nearest palette colour in Oklab.
- `b` is the colour whose segment from `a` passes nearest the piece's colour. Each segment's
  length counts against it, by `pair_penalty`. Without that penalty, far-apart pairs win:
  a lavender sky came out as sky blue sprinkled with brick red and black. At 0.2 the
  dither stays between neighbouring colours of a ramp, and shows on gradients. At 0.5 it
  is almost `NEAREST`.
- `t` is how far along `a -> b` the colour lies, measured in linear light, where the eye
  averages the mix.

`dither` decides between `a` and `b`:

- `NEAREST`: `a` always. Flat posterised bands.
- `PIECE_RANK` (default): `b` when `t` is above the piece's rank. The rank is a threshold per
  piece from `tools/gen_ranks.py` (`palette/tetromino_ranks.glslinc`), which orders the 256
  pieces of the torus the progressive void-and-cluster way: each next rank goes to the piece
  farthest from those ranked so far. Touching pieces differ in rank by 106 on average, against
  85 for random ranks. At `t = 0.5`, 64 % of touching pairs differ in colour, against 51 %
  for random ranks. It is fixed in screen space with the tiling, so a still camera shows no
  flicker. In motion it is a screen-fixed ordered dither: the pattern stays put while the
  image slides under it.
- `PIECE_HASH`: the same with a random threshold per piece, for comparison. Clumpier.
- `CELL_SPLIT`: `floor(4t + rank)` of the piece's four cells take `b`, the cells of one
  checkerboard parity first. A piece then holds both colours, as a 2-colour pattern
  inside the piece.
- Error diffusion between pieces is not done: it needs a serial order, which one parallel
  pass does not have.

`dither_strength` fades the dither to `NEAREST`. `mode = CELLS` is square pixels with the same
palette, with a 4x4 Bayer matrix over cells for the ordered dithers.

**Bevel and outline.** With `bevel_in_palette` (default), the lit and shaded bevels and the
dark line round a piece take the palette's nearest brighter or darker colour to the shade
the plain mosaic would draw. Only a colour within `shade_reach` (0.15 in Oklab) will do,
so that a bevel stays on its own ramp rather than outlining the piece in another hue.
Where none is that near, the bevel is left out: the 8-colour cube has no bevels.
`piece_jitter` and `detail` are 0 by default, since both add colours before the choice.

**Palettes** (`preset`):

- `EARTH_16` is in ramps: stone greys, sand and wood, gold, greens, sky, and a red accent.
  A k-means of the baseline stills in Oklab gave the ramps (mostly greys, sand and sky).
  The greens and accents were added by hand, since an average loses them.
- `CUBE_8` is the corners of the RGB cube, the harsh extreme.
- `CUSTOM` uses `palette`, up to 32 colours.

**Shots.**

- `Screenshots/tetromino_palette/` holds the default (EARTH_16, PIECE_RANK): stills of all five
  scenes, `bench.json`, and clips (`bench.mp4`) of Blockout, PropShowcase and RuinsVista.
- `_nearest`, `_hash` and `_split` hold the other dithers: RuinsVista stills, and clips of
  PropShowcase and RuinsVista.
- `_cube8` (the 8-colour cube) and `_cells` (square pixels, same palette) hold RuinsVista
  only.
- The plain mosaic over the same paths is in `Screenshots/tetromino/{Blockout,PropShowcase,RuinsVista}/bench.mp4`.
- The variant sets were made from scratch copies (`--set dither=0|2|3`, `--set preset=1`,
  `--set mode=3`), which were not kept.

`tools/check_palette.py` counts colours in stills and clips:

- Every still of every set above is 100 % palette colours, with at most 16 distinct
  colours (8 for `CUBE_8`).
- Clips are lossy H.264, so only about 86 % of their pixels are within 24 levels of a
  palette colour. That figure only compares clips with each other.

**Cost.** Measured with GPU timestamps around the effect at 1920x1080 (RTX 3090), Blockout
and RuinsVista, two runs each:

| Variant | GPU time | Against the plain mosaic, same runs (0.8–0.9 ms) |
| --- | --- | --- |
| Default | 1.4–1.7 ms | +0.6–0.8 ms |
| `NEAREST`, `bevel_in_palette` off | 0.76 ms | the same |
| Default with `bevel_in_palette` off | 1.2 ms | +0.4 ms |

So the pair search costs about 0.45 ms, and the in-palette bevel about 0.3 ms. Both are
work per piece done again for every pixel of it, as the plain mosaic does with its mean.
The absolute numbers are higher than the 0.23 ms the plain mosaic measured before; GPU
clocks on this machine vary between runs.

That was before the pre-pass. The pre-pass now makes the choice once per cell, and the bevel
shades come from a table of 32 colours x 9 shade factors that the pre-pass fills once a frame.
The default now costs 0.4–1.1 ms, from 1.0–1.9 ms, about 0.1–0.5 ms over the plain mosaic in
the same runs (see the table under "Two passes"). With `detail` above 0 the choice depends on
each pixel's brightness, so the main pass still makes it per pixel, and costs what it did.

### Tetromino mosaic with fixed colours

`TetrominoFixedEffect` (`Experiments/Tetromino/fixed/`) gives every piece type one fixed
colour, as classic falling-block games do: I cyan, O yellow, T purple, S green, Z red, J blue,
L orange (`type_colours`, sRGB; empty means these). The image is made by choosing the shapes: a
blue region is tiled with J pieces, a red one with Z pieces. Where no tetromino fits, a 1-cell
filler stands in. The effect is the dynamic tiling (see above) with another cost in its repair
pass, so the tiling changes as the colours under it change, a few pieces at a time.

Each frame, on the GPU and with no readback:

1. **Edges** (`dynamic/edges.glsl`), as in the dynamic effect.
2. **Cell colours** (`fixed/cells.glsl`, a thread per cell): the mean of the frame over the
   cell, through the scene's tonemapper, in Oklab, smoothed over frames by `colour_smoothing`.
3. **Repair** (`fixed/repair_fixed.glsl`): the window search of `repair.glsl`, with the 19
   shapes and the filler (shape 19, one cell). A piece costs the distance from each of its
   cells' colours to its type's colour, plus `edge_weight` times the depth edges it joins, plus
   `change_cost` if it is new. A filler costs `filler_cost`, plus the distance to the colour it
   is drawn in. A window is skipped when even the best conceivable tiling (each cell at its
   cheapest colour) could not beat the current one by `accept_margin`, which is most of them
   once the tiling has settled. The search cuts every branch that cannot beat the best tiling
   so far by that bound, and stops after `max_steps` steps. Each cell's cost in each of the
   eight colours is worked out once per window, as half floats. At each anchor cell the
   types are tried cheapest first, so a good tiling is found within the first steps and the
   bound cuts from the start. A type whose cost on the anchor cell alone already loses ends
   the node, since every type after it costs at least as much there.
4. **Pre-pass and mosaic** (`tetromino_mosaic.glslinc` with `FIXED` and `DYNAMIC` defined):
   each piece takes its type's colour, with the usual bevel.

The colour distance is Oklab's, with the cell's chroma multiplied by `match_chroma` (5) and the
lightness axis by `lightness_weight` (0.3). The scenes are pastel next to the type colours: with
their chroma as it is, the type nearest grey (orange, or cyan) wins almost everywhere, and the
trees of Grove came out orange. At 5 the trees are green, the sky blue fading to cyan, and the
sand castle of RuinsVista yellow against orange sand.

**The tonemapper.** As in the palette effect, the effect does the scene's ACES tonemapping
itself (`exposure`, `white`), and its copies set the environment to Linear with glow and
adjustments off, so the colours it writes are the ones on screen. The tonemapper and Oklab are
in `tetromino_color.glslinc`, shared with the palette effect.

```
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Tetromino/fixed/tetromino_fixed_effect.gd res://Scenes/Experiments/TetrominoFixed --env tonemap_mode=0 --env tonemap_exposure=1.0 --env tonemap_white=1.0 --env glow_enabled=false --env adjustment_enabled=false
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/TetrominoFixed --out res://Screenshots/tetromino_fixed --bench
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/TetrominoFixed --out res://Screenshots/tetromino_fixed --only RuinsVista --video --no-stills --size 1280x720 --seconds 10 --crf 28
```

Parameters, besides those of the dynamic effect:

- `shade` (0.7): how much of the frame's lightness a piece takes, in Oklab, keeping its type's
  hue and chroma. At 0 the pieces are the flat type colours, and an object of one colour is
  one flat area. At 0.7 its shading shows.
- `filler_mode`: `NEAREST` (default) draws a filler in the colour of the type its cell matches
  best, so fillers blend into their region and only their outline shows. `FIXED` draws them in
  `filler_colour` (grey): the grey walls of Blockout become grey fillers. `SCENE` draws them in
  the frame's own colour, so what no type matches shows as it is, in square cells.
- `filler_cost` (0.03): per filler cell, in Oklab distance. Low, a piece of the wrong colour is
  broken into fillers soon, and the fillers merge into pieces of the right type when a window
  allows it. Without cheap fillers the starting tiling's pieces stayed, scattered over every region:
  a region of one colour can be re-tiled only where the free cells of a window happen to be
  tileable with that one shape (S and Z cannot tile any rectangle). Under `SCENE` the cost must
  be higher (0.15 in the `_scenefill` set): at 0.03 nearly every cell is a filler, and the
  image is square pixels.
- `match_chroma`, `lightness_weight`, `edge_weight` (0.05): the cost, as above.
- `max_changes` (1024), `accept_margin` (0.04), `change_cost` (0.01): as in the dynamic
  effect, but in units of Oklab distance. Colour is wrong almost everywhere under the starting
  tiling, so many more windows change at first than in the dynamic effect.
- `max_fillers` (16): fillers per window. `max_steps` (256): search steps per window. With the
  cheapest types tried first, 256 steps give tilings as good as 2048 did before (see Cost
  below). 128 costs a little more colour error, and 512 costs 0.2 ms more GPU time for under 0.1 % less colour error.
- `view`: `FILLERS` draws the fillers white and the rest dark; `CHANGES` and `INVALID` as in
  the dynamic effect, with the rest of the frame in grey, so that red Z and purple T pieces
  do not count as changes or broken pieces.
- `colour_smoothing` (0.5), `exposure`, `white`.

**Shots.** `Screenshots/tetromino_fixed/` holds the default: stills of all five scenes,
`bench.json`, and clips (`bench.mp4`) of Blockout, PropShowcase and RuinsVista. The other sets
are from scratch copies that were not kept, with stills and clips of Blockout and RuinsVista:

- `_flat`: `shade` 0, the flat colours;
- `_grey`: `filler_mode` FIXED, grey fillers;
- `_scenefill`: `filler_mode` SCENE, `filler_cost` 0.15;
- `_hue`: `lightness_weight` 0, `shade` 1: matched by hue and chroma alone, lit by the scene.

`_changes` (the `CHANGES` view) and `_fillers` (the `FILLERS` view) have clips of Blockout,
PropShowcase and RuinsVista. All of these were taken before the search tried the cheapest types
first (see Cost). Their tilings cost the same as the current ones, but piece outlines fall
in other places.

Checked:

- **Validity.** `view = INVALID` over the 10 s flythrough of each of the five scenes (300
  frames each): no magenta pixel in any frame (`tools/check_dynamic.py invalid`).
- **Fixed colours.** Every pixel of the `_flat` stills is within 1 level of one of the seven
  type colours or of their bevel and outline shades: 15 to 35 distinct colours per still.
- **Fillers.** In the `FILLERS` view, about 12 % of the frame is fillers on average over the
  three flythroughs, 14 to 16 % at most (`tools/check_dynamic.py fillers`).
- **Changes.** In the `CHANGES` view, the pieces changed in the last 15 frames cover 11 to 23 %
  of the frame on average, against 0.6 to 1.8 % for the dynamic effect. So about 1.5 to 3 % of
  the frame changes in a frame while the camera moves, which is far more than the dynamic
  effect: colour changes wherever the camera moves, not only along depth edges. With the camera
  still, the tiling settles: stills in the `CHANGES` view after 120 frames have no red pixel.
- **The other effects are unchanged.** The plain and dynamic shaders compile to the same SPIR-V
  as before. The palette shaders do not, as their tonemapper moved to `tetromino_color.glslinc`.
  Their stills of Blockout and RuinsVista are identical to the committed ones (0 px), as are
  those of the plain mosaic and dynamic Blockout. Dynamic RuinsVista differs, as two runs of
  the same build already did.
- **Loads clean.** `--import` and a headless load of all five copies give no ERROR or WARNING.
- **Cost**, GPU time of the cells and repair passes together (`TETROMINO_PASS_TIMES`, below), at
  1920x1080 on an RTX 3090. Each flythrough is stepped one camera step a frame at 30 fps
  (`step_flythrough.tscn`), and the mean is taken over its 300 moving frames. That is more
  work a frame than the free-running bench does at 450 fps. Two or three runs each, alternating:

  | Repair | Blockout | PropShowcase | RuinsVista |
  | --- | --- | --- | --- |
  | before, `max_steps` 2048 | 1.87–2.09 ms | 1.64–1.91 ms | 1.75–1.94 ms |
  | table only, 2048 (one run) | 1.67 ms | | |
  | table, cheapest first, 2048 (one run) | 1.37 ms | | |
  | all three, 2048 | 0.90–1.02 ms | | |
  | all three, 512 | 0.71–0.88 ms | 0.81–0.87 ms | 0.75–0.89 ms |
  | all three, 256 (default) | 0.55–0.76 ms | 0.50–0.70 ms | 0.56–0.62 ms |

  The cells pass is 0.03 ms of that. The cost table in workgroup memory, a column per thread,
  timed the same as in registers, so it stays in registers. The flythroughs are run to run
  within about 15 %: compare runs of one session only.

  The colour cost of the tiling (`TETROMINO_TILING_COST`), averaged over the same frames. These
  runs repeat exactly, since each frame waits for the GPU:

  | Repair | Blockout | PropShowcase | RuinsVista |
  | --- | --- | --- | --- |
  | before, 2048 | 0.13825 | 0.12139 | 0.11709 |
  | before, 512 | 0.13872 | 0.12165 | 0.11745 |
  | before, 128 | 0.14475 | 0.12437 | 0.12114 |
  | now, 2048 | 0.13803 | 0.12137 | 0.11708 |
  | now, 512 | 0.13811 | 0.12137 | 0.11706 |
  | now, 256 (default) | 0.13823 | 0.12141 | 0.11717 |
  | now, 128 | 0.13832 | 0.12152 | 0.11721 |

  The search used to need 2048 steps. Now 256 steps reach the same cost, within 0.07 %, and
  the same share of fillers (12.7 %, 11.7 %, 11.8 %), for a third of the GPU time. Before, 128
  steps left 2.5 to 4.7 % more colour error, and that showed as pieces of the wrong colour.
  Now 128 steps leave at most 0.1 % more. The tilings differ from before where two cost the
  same, so the frames differ in where piece outlines fall but not in colour. The INVALID view
  stays clean over all five flythroughs. With the repair at 0.5 to 0.75 ms, the effect costs
  about 0.3 ms more than the dynamic one (0.16–0.5 ms for its repair), not 1 ms.

**Measuring.** Two environment variables make the effect write a line a frame to a file.
Both are off unless set:

- `TETROMINO_PASS_TIMES=<file>`: the GPU times of the cells and repair passes, from
  timestamps, as `<frame> <cells ms> <repair ms>`. Godot drops an effect's timestamps in a
  frame that is read back, so capture.gd's `--video` gives none.
  `tools/step_flythrough.tscn` steps the flythrough the same way without reading frames back,
  or only every n-th one with `--save-every n`.
- `TETROMINO_TILING_COST=<file>`: the colour cost of the tiling, from `fixed/tiling_cost.glsl`,
  as `<frame> <mean cost per cell> <share of fillers> <mean cost per filler>`. Each frame
  waits for the GPU, so don't time a run with it set.

```
TETROMINO_PASS_TIMES=times.txt godot --path . res://Experiments/Tetromino/tools/step_flythrough.tscn -- --scenes res://Scenes/Experiments/TetrominoFixed --out <dir> --only Blockout --video --no-stills --seconds 10
```

### Voronoi partition

`VoronoiEffect` (`Experiments/Partition/voronoi/`) cuts the screen into a few large Voronoi
cells (128 by default) and fills each with one colour or a 1D gradient. The cells are not
fixed. Every frame the sites take one small step down the gradient of the fit's error, so the
boundaries flow onto the edges of objects and onto colour boundaries. Cells are split where
the picture needs more of them and retired where it needs fewer, a few at a time. All of it
runs on the GPU, with no readback. The colour space and the per-region fit
(`Experiments/Partition/partition_fit.glslinc`) and the first pass
(`partition_prep.glsl`) are shared with the line partition (see "Line partition" below).

```
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Partition/voronoi/voronoi_effect.gd res://Scenes/Experiments/PartitionVoronoi
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/PartitionVoronoi --out res://Screenshots/partition_voronoi --settle 240
```

**The fit.** The cells are fitted to a coarse grid of samples, not to the pixels.
`fit_rows` (270) rows of samples, whatever the resolution, so the fit costs the same at
4K as at 1080p. Each sample holds its block's mean colour and an edge strength. Colours are
fitted in q = c / (1 + c) per channel, so that the HDR frame fits in [0, 1) and the
statistics fit in 32-bit fixed point. Each cell sums, with atomics, its count, its positions'
first and second moments, its colour, and colour times position. From those sums:

- `FLAT` fills a cell with its mean.
- `GRADIENT` takes the 2D least-squares slope of each channel. It then takes their common
  main direction and fits the exact least-squares slope along it, so all three channels
  run one way.
  - The slope is limited so the fill stays within (0, 1) over two standard deviations of
    the cell. Beyond that the fill is held. Without these limits, a thin dark strip in a
    cell sent its far end to black, and thin cells grew stray hues.
  - The slope is also shrunk towards flat for cells of few samples (n / (n + 24)).
- Each frame's fill is blended into the last (`fill_smoothing`, 0.8 kept), so colours drift
  rather than flicker.

**The motion.** The energy is the sum over samples of |q - fill|². Take a sample in cell
i whose second-nearest site is j, at distance t from their boundary. The boundary is
treated as soft over a band of `band` samples. Moving it towards the sample hands the
sample to j at a rate k(t) = (1 - t/h) / h. That changes the energy by
(e_j - e_i) k(t). The boundary moves with the sites as dt/ds_i = (p - s_i) / L and
dt/ds_j = -(p - s_j) / L. Summed over the band, this is the boundary line integral that
the exact gradient is (`voronoi_grad.glsl`). Two terms are added to it:

- an edge term, which pulls boundaries onto samples of high edge strength (depth breaks,
  as in the dynamic tetromino; optionally normals and colour);
- a small Lloyd term, which pulls each site towards its cell's centroid and keeps cells
  round where nothing else pulls.

The step is a normalised gradient descent: the gradient's running mean over the root of
its running mean square, times `speed` (`voronoi_update.glsl`). A site whose gradient keeps
pointing one way moves at `speed`. A site whose gradient flips about a minimum averages to
almost nothing and stays. The step is never more than `speed` (1.5 px a frame for a cell
of the typical size), so no boundary jumps. The limit scales with the cell's size, within
4x either way, because what reads as smooth is a boundary's motion relative to its cell.

**Births and deaths** (`voronoi_spawn.glsl`). These keep the count at `cells`, at most
`max_changes` of each a frame. Every `swap_interval` frames at the target, the cell with the
most error left in it is split and the cell that costs least to lose is retired, while the
first's residual is over `swap_ratio` times the second's removal cost. The removal cost is
summed by the gradient pass: each sample's error under its second-nearest cell's fill,
minus its own.

- **A split** puts two sites a quarter of a pixel either side of the old one, along its
  fill's slope, both with its fill. Nothing changes on screen on that frame. The two are
  given momentum apart and then part as their fills are refitted to their halves.
- **A retirement** lowers the dying site's power weight (pixels go to the site of least
  |p - s|² - w) a little each frame. Its cell shrinks smoothly into its neighbours, and the
  slot is freed once no sample is left in it.

Weights are never positive, which bounds the bucket search.

**Finding the cell** (`method`). This is the part that grows with the cell count. There are
three ways:

- `BRUTE` tries every site per pixel.
- `GRID` sorts the sites into buckets about a cell wide (count, one-workgroup prefix sum,
  scatter: `voronoi_grid.glsl`). Each pixel then searches rings of buckets round its own,
  until no site beyond them can be nearer than the second found. The search is exact.
- `JFA` jump-floods a buffer of one site per pixel (`voronoi_jfa.glsl`, log2 of the frame
  size passes, plus one). The draw pass then takes the second-nearest site from the
  neighbouring pixels.

The fit passes always use `GRID`, or `BRUTE` when that is chosen.

**Look.** Neighbouring cells are blended over `aa_px` (1.5 px) at their boundary as
anti-aliasing, and there is an optional dark line along the boundaries (`line_px`). Debug
views: `CELLS` gives each cell a random colour, `EDGES` shows the edge strength,
`RESIDUAL` each cell's mean error, and `SITES` marks the sites (dying ones red).

**Following the camera.** The cells live in screen space, as the dynamic tetromino's tiling
does. When the camera turns, the picture slides under them and they chase it at `speed`,
so during fast turns the cells lag the objects by a few frames and smear them.
`follow_motion` (`voronoi_advect.glsl`) instead carries each site, and its fill, along with
the scene's motion vectors (Godot's `prev_uv - uv`, the same convention TAA uses). A site
carried out of the frame starts dying. On the RuinsVista flythrough this did worse than
leaving it off:

- Moving forward and turning, the picture flows out at one side. Cells leave there by the
  dozen and are born where the residual is highest, mostly on the detailed horizon. The
  flat sand and sky are left to a few huge cells that cross the horizon.
- The sky has no motion vectors, so its cells stay as the ground slides past them.

So it is off by default and left as an option. Doing it well would need sites born where
others left, not only where the error is highest, and the sky moved with the camera's
rotation.

**Measuring.** Two environment variables, both off unless set:

- `PARTITION_PASS_TIMES=<file>` writes each pass's GPU time a frame, from timestamps, as
  `<frame> <cells> <method> <size> <prep> <stats> <solve> <grad> <update> <grid> <jfa> <draw> <total>`.
  `update` includes the spawn pass, and `draw` is the main pass. As with the tetromino
  timings, use `Experiments/Tetromino/tools/step_flythrough.tscn`, which reads no frame
  back.
- `PARTITION_SET="name=value,..."` overrides parameters for the run, so that one scene copy
  serves a whole sweep.

```
PARTITION_PASS_TIMES=times.txt PARTITION_SET="cells=1024,method=1" godot --path . res://Experiments/Tetromino/tools/step_flythrough.tscn -- --scenes res://Scenes/Experiments/PartitionVoronoi --out <dir> --only RuinsVista --video --no-stills --seconds 4 --size 3840x2160
```

**How many cells are feasible.** These are GPU times on an RTX 3090, in ms. Each is the
median over the 120 frames of the RuinsVista flythrough (4 s, stepped), after a 60-frame
settle. The other passes together cost 0.15–0.4 ms whatever the count, so the table shows
only the draw and the effect's total.

| Cells | 1080p BRUTE | 1080p GRID | 1080p JFA | 4K BRUTE | 4K GRID | 4K JFA |
| --- | --- | --- | --- | --- | --- | --- |
| 16 | 0.46 / 1.35 | 0.43 / 0.70 | 0.19 / 2.05 | 1.90 / 2.42 | 1.79 / 2.59 | 0.77 / 11.2 |
| 64 | 1.28 / 1.61 | 0.56 / 0.85 | 0.20 / 2.76 | 4.38 / 5.05 | 1.98 / 2.57 | 0.62 / 13.2 |
| 256 | 3.78 / 4.26 | 0.52 / 1.51 | 0.20 / 3.80 | 18.6 / 19.6 | 1.90 / 2.64 | 0.89 / 17.0 |
| 1024 | 10.3 / 11.4 | 0.49 / 1.36 | 0.22 / 3.96 | 78.4 / 80.4 | 1.37 / 1.75 | 0.75 / 15.4 |
| 4096 | 56.0 / 61.1 | 0.63 / 1.51 | 0.24 / 4.50 | 269 / 274 | 4.00 / 5.66 | 1.38 / 28.8 |

Each entry is draw / total.

- **GRID is the method.** Its cost hardly depends on the count. At 1080p the effect costs
  0.7–1.5 ms from 16 to 4096 cells. At 4K it costs 1.7–2.6 ms up to 1024 cells and 5.7 ms
  at 4096. There the buckets are small and a pixel searches more of them.
- **What dominates is per-pixel work, not the cell count.** That is the bucket search and
  two fills blended at the boundary for every pixel: about 0.45 ms at 1080p and 1.4–2 ms
  at 4K. So no count stays under 1 ms at 4K. Under 2 ms at 4K, GRID holds up to about
  1024 cells (1.75 ms).
- **BRUTE grows as expected,** in pixels times cells. It is usable only up to about 64 cells
  at 1080p.
- **JFA has the cheapest draw** (0.2 ms at 1080p, 0.6–1.4 ms at 4K), because a pixel reads
  its cell from a buffer. But the 13 flood passes cost 1.6–3.5 ms at 1080p and 9–26 ms at
  4K, so it never pays here.
- **The fit does not grow with the resolution.** The prep, stats, solve, grad, update and
  grid passes run on the fixed 270-row fit grid. Together they stay at 0.15–0.25 ms up to
  1024 cells, and reach about 0.35 ms at 4096.
- **Caveat on the prep pass.** It sometimes measured 0.5–0.9 ms in place of its usual
  0.06–0.12 ms. These outliers came in no pattern by method or count. Another Godot editor
  was open on the same GPU during the sweep, so take ±0.5 ms on any one total.

**What it looks like.** On a still camera (the stills settle for 240 frames), cells hug
objects: Blockout's columns, the tree and the fort each get their own cells. The gradient
fill is what makes large cells work. The sand and the sky are spanned by a handful of
cells whose gradients join almost seamlessly, while the cells crowd onto silhouettes. At
32 cells (`Screenshots/partition_voronoi_c32/`) the picture is a few broad shards, and the
gradients still carry the light across them. With `FLAT` fills
(`Screenshots/partition_voronoi_flat/`), the same cells read as a stained-glass mosaic, and
the sky breaks into visible patches. `Screenshots/partition_voronoi_cells/` shows the partition itself. Thin cells along a bright horizon still sometimes take
on a stray hue at their far end: a purple or green sliver on DesertCamp's and Grove's
horizons. The slope limits made this rarer but did not remove it.
In motion (`bench.mp4` of RuinsVista and DesertCamp), boundaries flow and cells split and
shrink away without popping. Fast camera turns are the weak point: cells lag the picture
by a few frames and smear objects until they catch up (see "Following the camera").

The stats pass was first 0.6 ms at 1080p with 16 cells, more than with 1024. The samples of
a few huge cells all added to the same few addresses, and those atomics serialise. Now
the samples in the cell of each workgroup's first sample sum their share in shared memory,
and one atomic per field adds the group's total. That made the pass 0.07 ms, and the
gradient pass does the same for residuals.

### Line partition

`LinesEffect` (`Experiments/Partition/lines/`) cuts the screen with straight lines that
cross it from edge to edge (32 by default), and fills each polygon of the cut with one
colour or a 1D gradient. Like the Voronoi partition, it fits itself to the frame by gradient
descent every frame. Lines are born where a straight edge has no line, and the least useful
ones retire, one change at a time. All of it runs on the GPU, with no readback. It reuses
the Voronoi partition's prep pass and region fit (`partition_prep.glsl`,
`partition_fit.glslinc`).

```
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Partition/lines/lines_effect.gd res://Scenes/Experiments/PartitionLines
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/PartitionLines --out res://Screenshots/partition_lines --settle 240
```

**Regions.** A line is θ and ρ, the set of points with dot(p - c, n) = ρ, with c the centre
of the frame. A pixel's region is the set of lines it is on the positive side of. Its
signature is the XOR of a random 64-bit key per line (Zobrist hashing), so for any number
of lines:

- the signature costs one dot product, one test and one XOR per line;
- a region keeps its signature from frame to frame while the lines move;
- the region across line k is the signature XOR k's key.

Region statistics live in a hash table keyed by signature: open addressing, 4 uints a slot,
sized for every region L lines can cut (1 + L + L(L-1)/2, at most one per fit sample) at a
load of a third. It is rebuilt every frame (`lines_insert.glsl`). A 64-bit key cannot be
claimed with one compare-and-swap, so its two words are claimed one after the other, and a
thread whose two words do not both match moves on. The last frame's table is kept beside
it, so each region's fill is blended with its own fill of the last frame, found by its
signature (`lines_solve.glsl`). The fill is the Voronoi partition's, flat or a 1D gradient,
except that a region of fewer than 64 fit samples is filled flat. These are the thin
slivers between nearly parallel lines, and the slopes fitted to them took on stray hues.

**Motion** (`lines_grad.glsl`, `lines_update.glsl`). The energy is the Voronoi partition's:
the fit's squared error, minus `edge_weight` times the edge strength the lines pass
through. Take a fit sample within `band` of line k, at distance t on side σ. If the line came
t nearer, the sample would go to the region across, whose fill errs by e_across where its
own errs by e_own. So:

- dE/dρ is the band's sum of -σ dE/dt;
- the gradient of a turn about the middle of the line's chord across the frame is the sum
  of σ (u - u_mid) dE/dt, with u the position along the line;
- dE/dt = -(e_across - e_own)(1 - t/h)/h + edge_weight · edge / h², as in the Voronoi
  partition.

The step is the Voronoi partition's normalised descent, made separately for the offset and
the turn. The offset moves at most `speed` (3 px of a 1080-high frame) a frame. The turn
is at most `speed` over half the chord, so neither the middle nor the ends of a line ever
jump. Turning about the chord's middle, rather than about the foot of the normal from the
centre, keeps the offset and the turn from fighting for lines far from the centre. ρ is
kept within the frame, so every line crosses it.

**Births and retirements** (`lines_hough.glsl`, `lines_spawn.glsl`):

- **The Hough pass.** Every fit sample votes for the lines that run along the colour edge
  through it. The edge's normal is the main direction of the structure tensor of the three
  channels, and the sample votes in the `hough_spread` (3) θ bins either side of it. The
  vote is the sample's error under its region's fill, times how clearly it is on an edge,
  and it fades to nothing near a live line. The accumulator is 180 θ bins by 256 ρ bins,
  and also sums the votes times u, which gives a new line its seed.
- **The spawn pass.** Below the target count it gives the best peak a line. It skips
  peaks within `separation_degrees` and `separation_px` of a live line, and needs the peak
  to stand for more error than `spawn_min`. Above the target it retires the line of least
  removal cost: the band's sum of e_across - e_own, what merging the two sides would cost
  near the line.
- **Swaps.** At the target, every `change_interval` (15) frames, the cheapest line is
  retired if the best peak is over `swap_ratio` (2) times its removal cost. The new line
  comes once the old one has gone.
- **One change at a time.** Only one line is ever being born or dying.
- **Warm-up.** After the buffers are made, or when the camera cuts (it turns more than
  `cut_degrees` or moves more than `cut_metres` in a frame), the effect starts again with
  no lines. It then gives the frame up to `warm_births` (4) whole lines a frame until the
  count is met. At one change at a time, refitting 32 lines that are all in the wrong place
  would take a minute.

**Two ways to be born and to die** (`birth`). Both blend the regions with the changing line
and the regions merged across it, without the line. For those, while a line is born or dies,
every fit sample also adds its statistics to its merged region. That region's key is the
signature without the line's key, XOR a merge key of the line's own, so it is not taken for
the region on the line's negative side.

- `CROSSFADE` blends the two by the line's alpha, rising from 0 to 1 over `fade_frames`
  (20), or falling from 1 to 0.
- `GROW` (the default) blends them by place. Within a segment round the line's seed (where
  its Hough votes were), the line is there; past the segment's ends it fades into the
  merged regions over `grow_soft_px`. The segment grows at `grow_px` (30) a frame at each
  end until it spans the frame. A dying line closes towards the middle of its chord the
  same way. The line reads as a crack running across the picture.

Both are continuous:

- At birth, the merged regions are the regions the line cuts, and their first fill is
  those regions' last fill. The two halves the line cuts take theirs from the same place.
- When a line has died, every region is last frame's merged region, and takes that fill.

The first version of `GROW` had a segment's line simply not exist past its ends. That
splits a region with a half-strip, bounded across the whole half-plane by the
perpendiculars through the segment's ends: a straight cut where no line is drawn.

**Look.** A dark ink line along every line, `ink_px` (1 px) wide and scaled by the line's
alpha (with `GROW`, along the segment it has grown to). Regions are blended across a line
over `aa_px` (1.5 px) as anti-aliasing. Debug views:

- `REGIONS` colours each region at random;
- `LINES` marks the lines: born green, dying red;
- `HOUGH` shows the accumulator, θ across and ρ down, with a dot for each live line;
- `EDGES` shows the edge strength;
- `RESIDUAL` shows each fit sample's error.

**Measuring.** These are the same environment variables as the Voronoi partition's.
`PARTITION_PASS_TIMES` writes `<frame> <lines> <birth> <size> <prep> <pack> <insert> <stats> <solve> <grad> <hough> <update> <draw> <total>`.
`update` includes the spawn pass, and `draw` is the main pass.

```
PARTITION_PASS_TIMES=times.txt PARTITION_SET="lines=128" godot --path . res://Experiments/Tetromino/tools/step_flythrough.tscn -- --scenes res://Scenes/Experiments/PartitionLines --out <dir> --only RuinsVista --video --no-stills --seconds 4 --size 3840x2160
```

**How many lines are feasible.** These are GPU times on an RTX 3090, in ms, measured as for
the Voronoi partition: each is the median over the 120 frames of the RuinsVista flythrough
(4 s, stepped) after a 60-frame settle, with `spawn_min=0` so that the warm-up gives the
frame its full count. At 256 it reached 200 to 256 lines; even then some frames ran out of
peaks away from the live lines. Each entry is draw / total.

| Lines | 1080p | 4K |
| --- | --- | --- |
| 8 | 0.26 / 0.53 | 0.76 / 1.10 |
| 16 | 0.20 / 0.42 | 0.89 / 1.40 |
| 32 | 0.55 / 0.95 | 1.53 / 1.85 |
| 64 | 0.84 / 1.30 | 1.90 / 2.21 |
| 128 | 1.38 / 1.96 | 3.31 / 3.70 |
| 256 | 2.02 / 2.77 | 3.91 / 4.39 |

- **Nothing stays under 1 ms at 4K.** Even 8 lines cost 1.1 ms, 0.76 ms of it the draw.
  Under 2 ms at 4K, the limit is **32 lines** (1.85 ms); 64 lines cost 2.2 ms. At 1080p,
  32 lines stay under 1 ms and 128 under 2 ms.
- **The cost is the draw: the per-pixel signature and the table lookups.** The loop over
  the lines grows with the count. A pixel also makes one to three lookups, for its region,
  the region across the nearest line and, while a line changes, the merged region. That
  part does not grow with the count, and is about 0.2 ms at 1080p and 0.7 ms at 4K.
  The loop's first version also worked out the ink and the position along every line.
  Keeping only the side and the nearest two lines in the loop halved the draw (128 lines
  at 4K: 7.2 to 3.3 ms).
- **The fit costs little, and the same at any resolution.** It runs on the 270-row fit
  grid. Insert, stats and solve together cost 0.1 ms at 8 lines and 0.3 ms at 256. The
  gradient pass, which also loops over the lines per sample, costs 0.03 to 0.3 ms.
- **The Hough pass is never the problem:** 0.01 to 0.06 ms. It costs less with more lines,
  since samples near a line do not vote.
- **The table's insert first cost 0.3 ms at 8 lines.** Every sample made its
  compare-and-swap, its anchor `atomicMax` and its write on the same few slots, and those
  serialised. Now a workgroup's samples that share its first sample's region take that
  sample's slot. Other samples find an existing slot by plain reads first, and only the
  thread that creates a slot writes its keys. The pass is down to 0.03 ms.
- **The prep pass sometimes measured 0.4 to 0.75 ms** in place of its usual 0.05 to 0.1 ms,
  as in the Voronoi sweep, in no pattern. Take ±0.3 ms on any one total.
- **At the default `spawn_min`, a scene gives itself fewer lines than asked.** On
  RuinsVista the warm-up and births stop at about 30 to 45 lines, because no peak left
  stands for enough error. So `lines` above about 48 only takes effect with a lower
  `spawn_min`. Compared with the Voronoi partition, 32 lines cut about 250 to 300
  regions, and cost about what 1024 Voronoi cells do at 4K.

**A fix in the shared fit.** `fill_solve` took a square root of the region's variance along
its slope. In fixed point a thin region's variances can come out slightly negative, and
the root was then NaN. That NaN then lived on through every later frame's blend. In the
line partition, whose many thin slivers hit it every frame, the NaN regions showed the
unprocessed frame through them. The variances are now clamped to a valid covariance. This
also applies to the Voronoi partition. As noted under the dynamic tetromino, Godot does not
reimport a `.glsl` when only an include changed. After editing `partition_fit.glslinc`,
delete the partition shaders' files in `.godot/imported/`.

**What it looks like.** The stills settle for 240 frames
(`Screenshots/partition_lines/`). With 32 lines a scene becomes a few dozen shards in an
expressionist, cubist way:

- The lines run along the strongest straight edges: Blockout's columns and boxes, the
  raft's planks in PropShowcase, the fort's walls and towers in RuinsVista's gate shot.
- Every line crosses the whole frame, so each one also cuts the sky and the ground. The
  gradient fill keeps those cuts faint.
- A distant subject, as in RuinsVista's wide shot, gets few lines of its own, and reads
  only as a few warm shards.
- 96 lines (`Screenshots/partition_lines_l96/`) carve the gate in detail, with the sky
  hatched by thin slivers.
- `Screenshots/partition_lines_regions/` shows the regions.
- A few thin slivers between nearly parallel lines still take on a stray hue (thin
  purple or green bands), even filled flat.

**In motion** (`bench.mp4` of RuinsVista and DesertCamp, for `GROW` in
`Screenshots/partition_lines/` and `CROSSFADE` in `Screenshots/partition_lines_crossfade/`):

- The lines slide and turn without jumps.
- With `GROW` a new line runs out from its seed like a crack, across the frame in about a second at 30 fps.
- With `CROSSFADE` new regions surface gradually. It is the quieter of the two, and the
  harder to notice.
- `GROW` is the default, because it reads as the expressionist gesture.
- Like the Voronoi cells, the lines live in screen space and chase the edges at `speed`.
  On the fast flythroughs (a 25 s path in 10 s) the lines lag the picture, and the scenes
  turn into moving abstractions of sky and sand bands more than recognisable places.

### BSP partition

`BspEffect` (`Experiments/Partition/bsp/`) cuts the screen into convex shards (128 by
default) with a binary space partition. Each split is a straight line that cuts only its
own region, and each leaf of the tree is filled with one colour or a 1D gradient. It fixes
two weaknesses of the line partition:

- a line partition's line crosses the whole frame, so it also cuts the sky and the ground;
- every pixel loops over all the lines there.

Here a pixel descends the tree, one test per level, so the cost grows with the depth and
not with the count. There are as many shards as splits plus one, not about L². The lines
move by the line partition's gradient descent. The leaves with the most error left are
split along the colour edge there, and the cheapest splits are merged again, a few at a
time. All of it runs on the GPU, with no readback. It reuses the prep pass and the region
fit (`partition_prep.glsl`, `partition_fit.glslinc`).

```
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Partition/bsp/bsp_effect.gd res://Scenes/Experiments/PartitionBSP
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/PartitionBSP --out res://Screenshots/partition_bsp --settle 240
```

**The tree** (`bsp_inc.glslinc`). Nodes live in a buffer of slots, and node 0 is the root.

- A split holds a line in the line partition's form (θ and ρ about the frame's centre).
  Its positive side goes to child 1.
- Every node's fill lives in the slot of the same index.
- A *twig* is a split whose two children are both leaves. It is fitted too, to the union of
  its children, which is the region it would be if the split died. That fit gives the cost
  of removing the split, and it is what a split being born or dying blends with.
- A node keeps its slot while it lives, so each frame's fill blends with its own last fill
  with no lookup. There is no hash table, unlike the line partition.

Each frame, `bsp_geometry.glsl` clips the frame by every node's ancestors' lines (a
convex polygon of at most 4 + depth corners). From the polygon it takes:

- the region's centroid, which anchors its statistics;
- the line's chord inside the region, which is the pivot of its turn and what a growing
  split must span;
- the range of ρ over the region.

It writes the packed tree that the later passes descend. That packed tree is the frame's
snapshot: the draw reads it, not the nodes the update and spawn passes change.

**The fit and the motion** (`bsp_stats.glsl`, `bsp_solve.glsl`, `bsp_grad.glsl`,
`bsp_update.glsl`). Each fit sample descends to its leaf and adds its statistics there. If
the leaf's parent is a twig, it adds them to the twig as well.

The energy and its gradient are the line partition's, with one change. A sample counts
towards a split's gradient only if its path passes the split and it lies within the band.
The region across the line is the leaf reached by taking the split's other branch from
there. The step is the line partition's normalised descent, with the turn's pivot and
speed limit taken from the chord inside the region.

ρ is then kept inside the region's range, less a margin, so that both children keep some
area. A line pushed out by a moving ancestor is brought back at `speed` at most, so it
never jumps. θ is not wrapped, since a half turn would swap the children.

**Splits and merges** (`bsp_spawn.glsl`). Every `change_interval` (10) frames, up to
`max_changes` (2) changes start:

- **Below the target**, the leaves with the most residual are split. A leaf's residual is
  the sum of its samples' errors times a sample's area.
- **Above the target**, the twigs with the least removal cost start to die. A twig's
  removal cost is the sum over its samples of the error under the twig's fit, less their
  own error.
- **At the target**, the best leaf is split and the cheapest twig dies, pair by pair,
  while the leaf's residual is over `swap_ratio` (2) times the twig's cost. The two scores
  are in the same units.

A new split's line runs through the leaf's *seed*, along the edge there. The seed is the
sample with the greatest error times edge clarity, away from existing lines. Edge clarity
is how clearly the sample is on a colour edge, the structure tensor of the line
partition's Hough pass. The edge direction is the tensor's main direction over the 5 × 5
samples round the seed.

Both new leaves take the leaf's fill, and the old leaf, now a twig, keeps it as its own
fit, so nothing changes on the frame of the split. With `GROW` (the default) the line
then runs out from the seed across its region like a crack. With `CROSSFADE` the split
fades in over `fade_frames`. A twig that dies runs the same backwards, and becomes a leaf
again with the twig fit it has had all along.

Three rules keep this simple:

- Only a leaf whose parent is a settled split may be split, and only a twig may die. So a
  pixel's path holds at most one split being born or dying, and several changes can run
  at once. The line partition allows one at a time.
- After a camera cut, the effect starts again from a single shard. Up to `warm_births`
  (16) leaves are then split a frame, whole, until the count is met.
- A twig whose line has left its region, which leaves one shard empty, is merged at once.

**Look.** These are as in the line partition:

- an ink line along every split, `ink_px` (1 px) wide, scaled by alpha, and only inside
  the split's region;
- anti-aliasing across the nearest line on the pixel's path, over `aa_px`;
- debug views: `REGIONS`, `LINES` (born green, dying red), `EDGES` and `RESIDUAL`.

**Measuring.** These are the same environment variables as the other two partitions use.
`PARTITION_PASS_TIMES` writes:

```
<frame> <target> <birth> <size> <leaves> <depth> <prep> <geometry> <stats> <solve> <grad> <update> <draw> <total>
```

The leaf count and the tree's depth are read back from the GPU every 15 frames, and only
in this mode.

```
PARTITION_PASS_TIMES=times.txt PARTITION_SET="leaves=256,spawn_min=0.0" godot --path . res://Experiments/Tetromino/tools/step_flythrough.tscn -- --scenes res://Scenes/Experiments/PartitionBSP --out <dir> --only RuinsVista --video --no-stills --seconds 6 --size 3840x2160
```

**How many shards are feasible.** These are GPU times on an RTX 3090, in ms, measured as
for the other two partitions: each is the median over the 120 frames after a 60-frame
settle of the RuinsVista flythrough (stepped), with `spawn_min=0`. Each entry is draw /
total. The depth is the deepest leaf.

| Leaves (reached) | Depth | 1080p | 4K |
| --- | --- | --- | --- |
| 16 | 6–8 | 0.26 / 0.61 | 0.73 / 1.09 |
| 64 | 9–12 | 0.31 / 0.69 | 0.60 / 0.91 |
| 256 (225–250) | 15–20 | 0.35 / 0.87 | 0.67 / 0.99 |
| 1024 (660–1020) | 21–26 | 0.43 / 1.02 | 0.78 / 1.56 |

- **Up to 256 shards cost under 1 ms at 4K, and 1024 cost 1.6 ms.** Compared at 4K:
  - The line partition's 32 lines cut about 250 to 300 regions for 1.85 ms, so the BSP
    gives as many shards for about half the cost.
  - The Voronoi partition with `GRID` costs 1.75 ms for 1024 cells and 2.6 ms for 256,
    against 1.56 ms and 0.99 ms here.
  - At 1080p, the effect stays at 0.6 to 1.0 ms from 16 to 1024 shards.
- **The draw hardly grows with the count.** It costs 0.26 to 0.43 ms at 1080p and 0.6 to
  0.8 ms at 4K from 16 to 1024 leaves, because the tree's depth grows only from 7 to 25.
  The greedy splits make the tree two to three times deeper than a balanced one
  (log2 1024 = 10), but a level is one dot product and one test.
  - What does not grow is the fill, the anti-aliasing (a second, partial descent for
    pixels near a line) and the blending with a changing split.
- **The fit costs little at any resolution:** geometry, stats, solve, grad and update
  together cost 0.2 to 0.4 ms. The geometry pass clips up to 2300 polygons and costs 0.03
  to 0.09 ms.
- **At 1024 the count is not held on a fast flythrough.** The warm-up reaches 1018
  leaves. Then lines pushed out of their shrinking regions merge their twigs, faster than
  2 changes per 10 frames refill them, and a leaf of fewer than 16 fit samples is never
  split. So the count falls to about 770 by the end of the run. At 256 it stays within
  10 %.
- **The draw times are bimodal,** either about 0.67 or about 1.2 ms at 4K from one frame
  to the next, with no other program on the GPU. The medians are the lower mode. Take
  ±0.3 ms on any one total.

**What it looks like.** The stills settle for 240 frames (`Screenshots/partition_bsp/`):

- The big flat areas stay whole, which the line partition could not do. RuinsVista's sand
  in front of the gate is one shard, and Blockout's ground is a few. The splits crowd onto
  the objects: the columns, the tree and the boulder in Blockout, the fort's walls, and the
  raft's planks.
- At 128 shards the look is cubist, close to the line partition's, but the shards are
  local. A split ends where its region ends, so the cuts form T-junctions rather than
  crossing the frame.
- At 512 shards (`Screenshots/partition_bsp_s512/`) the objects are nearly recovered as
  faceted low-poly versions of themselves, with the sky and the ground still in a few
  shards.
- `Screenshots/partition_bsp_regions/` shows the shards themselves.
- Some splits still cut the sky into long thin wedges. The sky's gradient is fitted well
  by a few big shards, but a wedge between two lines whose error is low costs little to
  keep, and the swaps only replace it when a leaf elsewhere has twice its value.
- As in the other partitions, a few thin shards take on a stray hue, such as a red sliver
  on DesertCamp's left.

**In motion** (`bench.mp4` of RuinsVista and DesertCamp in `Screenshots/partition_bsp/`,
and `CROSSFADE` for RuinsVista in `Screenshots/partition_bsp_crossfade/`):

- Lines slide, turn, and grow in from their seeds without jumps. The frame-to-frame change
  of the clips is about the line partition's: a median of 0.46 against 0.64 grey levels on
  RuinsVista.
- As with the other two partitions, the shards live in screen space and chase the
  picture. On the fast flythroughs, splits made for an object stay on after it has moved
  on, and they fan out across the sand. Merges come at the same slow rate as splits, so
  the ground of a moving shot is cut more than a still's.

**Anisotropic cells, not tried.** The plan for the partitions also listed Voronoi cells
with a per-site metric stretched along the local edge, for a brush-stroke look. They were
dropped:

- Most of the Voronoi draw's cost is the per-pixel bucket search, and a stretched metric
  breaks its exact stopping bound: the search radius would grow with the largest stretch
  of any site.
- Under a per-site metric, cells can become non-convex, or split in two.
- The boundary gradient of the Voronoi energy would need deriving again for moving metrics.
- The brush-stroke look is cheaper as a hatch fill along each region's slope, which
  "Fill styles" below adds to all three partitions.

### Fill styles

The three partitions can draw their regions in other ways than the smooth fill. Each
effect (`VoronoiEffect`, `LinesEffect`, `BspEffect`) has a "Fill style" group:

- `fill_style`
- `pattern_px`
- `palette_bands`
- `palette_exposure`
- `palette_white`

The styles live in one include, `Experiments/Partition/partition_fill_style.glslinc`. Each
draw pass calls its `fill_styled()` where it called `fill_eval()`: for the pixel's region,
for the region across the nearest boundary (anti-aliasing), and for the BSP and line
partitions' region being born or dying. A style uses only what the fit already gives a
region: its mean, the main direction of its slope (`fill_direction()`), and the two ends of
its 1D gradient at ± the reach (`d.x`). There is no new pass and no new statistic.
`partition_fill_style.gd` packs the parameters into the draw pass's `p3`. The Voronoi
pass's anti-aliasing width moved from `p3.x` to `p2.z` to make room.

- **`SMOOTH`** (default): the fill as fitted. Nothing changes for the existing scenes.
- **`PALETTE`**: the region's gradient is cut into `palette_bands` (3) flat bands along its
  slope, and a flat region is one band.
  - Each band takes the colour of TetrominoPalette's `EARTH_16` nearest the fill at its
    middle, in Oklab after ACES. The tonemapper comes from
    `Experiments/Tetromino/tetromino_color.glslinc`, unchanged, with `palette_exposure` and
    `palette_white` at the baselines' 0.85 and 3.29.
  - The pass has no palette buffer, so the include holds the 16 colours as constants
    (linear and Oklab), written out from `TetrominoPaletteEffect.EARTH_16`.
  - As with the palette mosaic, the scene copies set the environment to Linear with glow
    off, so the colours written are the ones on screen. A scene that keeps its own
    tonemapper (a `PARTITION_SET="fill_style=1"` run on the plain copies) shows them
    tonemapped twice, paler.
  - Band edges are blended over a pixel, as region edges are.
- **`HALFTONE`**: the gradient's two end colours as dots. The dots sit on a grid
  `pattern_px` apart (in pixels of a 1080-high frame), centred on the region's centroid and
  turned to its slope, so the pattern moves and turns with the region rather than sliding
  under it.
  - The darker colour's share follows the position along the gradient. Its dots grow into
    a checker and then into light dots on dark. The screen is the sum of two cosines,
    thresholded.
  - A flat region (or one of a faint slope) has its two colours pushed at least 0.06
    apart in q luma about its mean (`FILL_MIN_SPREAD`), so it still shows a 50 % pattern.
- **`HATCH`**: the same two colours as strokes running along the slope, `pattern_px` apart.
  Their width follows the position along the gradient: a cosine thresholded at
  cos(π · share), so the share is exact.

The patterns are anti-aliased without derivatives, which a compute pass does not have.
The threshold is softened over the field's analytic slope a pixel. Where that vanishes, at
a dot's centre, the field's curvature over a pixel stands in, so small dots fade in rather
than flicker. `pattern_px` scales with the frame's height like the other pixel widths, so
a 4K frame shows the same pattern, finer in pixels, not one twice as dense.

```
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Partition/voronoi/voronoi_effect.gd res://Scenes/Experiments/PartitionVoronoiHalftone --only Blockout,DesertCamp,RuinsVista --set fill_style=2
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Partition/voronoi/voronoi_effect.gd res://Scenes/Experiments/PartitionVoronoiHatch --only Blockout,DesertCamp,RuinsVista --set fill_style=3
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Partition/voronoi/voronoi_effect.gd res://Scenes/Experiments/PartitionVoronoiPalette --only Blockout,DesertCamp,RuinsVista --set fill_style=1 --env tonemap_mode=0 --env tonemap_exposure=1.0 --env tonemap_white=1.0 --env glow_enabled=false --env adjustment_enabled=false
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/PartitionVoronoiHalftone --out res://Screenshots/partition_voronoi_halftone --settle 240
```

The scene copies are of the Voronoi partition, which has the most varied regions. They
cover Blockout, DesertCamp and RuinsVista, and in the menu they sit under "Screen
partitions > Voronoi cells" beside the smooth fill. The line and BSP partitions take the
same styles through `fill_style` in the editor or through `PARTITION_SET`.

A capture run of the three scenes together loses the D3D12 device on RuinsVista's first
still (`0x887a0005`). The plain Voronoi copies do the same, and the tool still reports
0 errors. So each style's RuinsVista stills were captured in a run of their own.

**Stills** (`Screenshots/partition_voronoi_{palette,halftone,hatch}/`, the same shots as
`Screenshots/partition_voronoi/`, settled 240 frames):

- `PALETTE` reads as a posterised poster. The sky is two or three flat blues and the sand
  one or two tans, and the cells of one colour merge, so the cell structure shows only
  where neighbours differ. `Experiments/Tetromino/tools/check_palette.py` finds 98.1 to
  99.2 % of every still's pixels within 1 level of a palette colour. The rest are the
  anti-aliased edges between cells and bands (`aa_px 0` would give 100 %, stepped).
- `HALFTONE` gives a print look. The dots grow towards the dark end of each cell, so the
  shading across a column or a rock is carried by dot size.
- `HATCH` strokes follow each cell's slope, so neighbouring cells hatch at different
  angles and the cell boundaries show even where the colours match. On the large flat sky
  cells the minimum spread gives a faint fine stroke.
- As in the smooth fill, a thin sliver cell along a bright edge can take a stray hue. The
  pattern styles make it more visible, since they draw the gradient's ends, where the
  stray hue is strongest.

**Cost** at 3840x2160: the draw pass, median of the 120 frames of the stepped RuinsVista
flythrough (4 s, `step_flythrough.tscn`, `PARTITION_SET="fill_style=<n>"` on the plain
copies), RTX 3090, D3D12. The draw times here are bimodal from run to run: one run of a
setting can land on either mode, about 0.6 ms apart for Voronoi and the lines. So the
table gives the lowest of 2 runs (3 for Voronoi), in ms:

| Draw pass | `SMOOTH` | `PALETTE` | `HALFTONE` | `HATCH` |
| --- | --- | --- | --- | --- |
| Voronoi, 128 cells | 1.00 | 1.42 (+0.42) | 1.04 (+0.04) | 1.10 (+0.10) |
| Lines, 32 lines | 1.38 | 2.11 (+0.73) | 1.27 (≈0) | 1.25 (≈0) |
| BSP, 128 shards | 0.65 | 1.28 (+0.63) | 0.72 (+0.07) | 0.71 (+0.06) |

- **The two patterns cost under 0.1 ms at 4K,** within the noise for the lines. Each is a
  few trigonometric functions per region evaluated.
- **`PALETTE` costs 0.4 to 0.7 ms at 4K.** Each band's colour is chosen again in every
  pixel: ACES, a cube root per channel for Oklab, and 16 distances, once per region
  evaluated, and twice near a band edge.
  - A pass that chose each region's band colours once a frame, after the solve, would
    remove nearly all of it. It was not added, to keep the styles to the draw pass.
  - The Voronoi draw now evaluates the neighbouring cell only within the anti-aliasing
    band, where it has weight. Before, it did so for every pixel, which made `PALETTE`
    cost +0.8 to 1.2 ms there.

**Radial gradients, not tried.** A radial fill needs each region's Σr, Σr² and Σq·r about
its centroid. That is three new statistics in all three stats passes, a new solve, and a
choice of whether a region is linear or radial. That is a new fit, beyond what this item
set out to do, which was to restyle the fit already there. Large regions rarely look
radial anyway: the sky and the sand run one way, and the objects' cells are small.

### Delaunay partition

`DelaunayEffect` (`Experiments/Partition/delaunay/`) cuts the screen into the Delaunay
triangles of a few hundred moving vertices (256 free ones by default). Each triangle is
filled with the linear interpolation of its three vertex colours, or with their mean, for
a low-poly look. Every frame:

- the vertices take a step down the gradient of the fill's error;
- their colours take a step of the least-squares fit;
- vertices are born where the error is worst and retired where they cost least, a few at a
  time.

All of it runs on the GPU, with no readback. It reuses the prep pass and the fitting space
(`partition_prep.glsl`, `partition_fit.glslinc`). It also reuses the Voronoi partition's
bucket grid (`voronoi_grid.glsl`, unchanged), because the vertices are its `Site` records.

```
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Partition/delaunay/delaunay_effect.gd res://Scenes/Experiments/PartitionDelaunay
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Partition/delaunay/delaunay_effect.gd res://Scenes/Experiments/PartitionDelaunayFlat --set fill_mode=1
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/PartitionDelaunay --out res://Screenshots/partition_delaunay --settle 240
PARTITION_SET="line_px=1.0" godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/PartitionDelaunayFlat --out res://Screenshots/partition_delaunay_wire --only Blockout,DesertCamp,RuinsVista --settle 240
```

**Why the vertices have their own fit.** The Voronoi partition's sites are not triangulated
as they are. Those sites are fitted so that the cell *boundaries* lie on the edges of
objects, which puts the sites inside the objects. Their Delaunay edges would cross the
object edges. For triangles, the *vertices* belong on the edges and corners, so they get
their own energy and motion.

**The vertices.** There are four kinds:

- the free ones, `vertices` of them;
- a fixed vertex on each corner of the frame;
- vertices on each side of the frame, at half the spacing of a triangulation with the
  typical edge length. They slide along their side and never leave it.

The corners and sides make the triangles cover the whole frame. Each vertex has a position
and a colour in q, the partition fit's space.

**The triangulation, every frame** (`delaunay_tri.glsl`). It is kept as one *fan* per
vertex: its Delaunay neighbours in order round it. There is no triangle list, and nothing is
carried over from the last frame. For each vertex:

- **Candidates.** The 6 nearest vertices in each of 8 directions (sectors) round it, from
  the buckets. The rings of buckets are searched until every sector has its 6 within the
  rings searched, or the frame ends in that direction.
  - Taking candidates by sector, not the K nearest overall, is what makes this work. The
    fitted vertices crowd onto edges. The 24 nearest of a vertex on an object's outline all
    lie along the outline, so its Delaunay neighbour across an empty sky would be missed.
- **Gift-wrapping.** The nearest candidate is always a Delaunay neighbour. From the edge to
  it, the next neighbour round is the candidate on the edge's left whose circumcircle with
  the edge bulges least to the left. That circle is empty of the other candidates. Wrapping
  goes round until the first neighbour comes back. On the frame's sides, where nothing is
  left on that side, it goes the other way round as well, which gives an open fan.

Each vertex is worked by 16 threads, 4 vertices to a group of 64. The time of the pass is
set by its slowest vertex, one alone in an empty stretch of sky that searches many rings,
so the threads share that work:

- **Search.** The threads split each ring's buckets between them. They queue in shared
  memory the vertices that could enter a sector's list. Then one thread per sector merges
  the queue into its sorted list. This gives the same lists as one thread inserting them
  all, ties aside.
- **Wrap.** At each step of the wrap, the threads score the 48 candidates between them,
  and thread 0 takes the best and keeps the fan.

On one thread per vertex the pass took 0.6 to 1.6 ms. Shared, it takes 0.2 to 0.5 ms, with
the same fan counters. Splits of 8 by 8 and 2 by 32 threads were no faster.

A second dispatch counts the triangles, each once from its lowest-numbered vertex. It also
checks that the fans agree: every triangle of a vertex's fan must be in its other two
corners' fans.

- With 3 candidates per sector, about 25 of the 1700 fan triangles disagreed each frame at
  256 vertices, and they left holes.
- With 4, about 5 disagreed.
- With 6, 0 to 8 disagree at 256 vertices and at most about 30 of 25 000 at 4096.

**Point location** (`delaunay_inc.glslinc`'s `locate`). Each pixel and fit sample does this:

1. It finds its nearest vertex from the buckets.
2. It finds the wedge of that vertex's fan it lies in.
3. While it is outside that triangle, it walks across the edge it is beyond. The triangle
   across an edge comes from either end's fan.

Usually the walk ends in the nearest vertex's own triangle or the next one. Where the fans
disagree and the walk gets stuck, every triangle of the fans round the nearest vertex is
tried. The remaining failures are counted. With 6 candidates per sector, 0 to 2 of the
roughly 130 000 fit samples a frame fail.

**The colours** (`delaunay_stats.glsl`, `delaunay_update.glsl`). The least-squares
piecewise-linear fit has a sparse normal matrix, M_uv = Σ λ_u λ_v over the fit samples.
Rather than solving it, each frame takes one damped Jacobi step:

c_v += `color_rate` · Σ λ_v (q − f) / Σ λ_v

The sums are added with atomics in the stats pass. The divisor is the row sum of M, not its
diagonal Σ λ_v², which the plan had. With the row sum the step never overshoots. With the
diagonal it doubles a uniform error.

A weak pull towards the mean of the neighbours' colours, worth one sample, is added. It
gives a vertex whose triangles hold no samples its neighbours' colour, and a vertex with
samples hardly feels it. Without it, tight clusters of vertices left where an object had
been kept their old colour. They showed as dark needles in the sky.

**The motion.**

- **Colour term.** For a sample in triangle (a, b, c), moving corner a changes the sample's
  coordinates by dλ_i/da = −λ_a ∇λ_i. So ∂f/∂a = −λ_a J, where J is the fill's gradient in
  the triangle, and ∂|q − f|²/∂a = 2 λ_a Jᵀ(q − f). The fill is continuous across the
  edges, so the energy has no boundary term, unlike the Voronoi partition's.
- **Edge term.** A sample within `band` of an edge of its triangle pulls that edge towards
  itself, in proportion to its edge strength. The pull is shared between the edge's two
  ends by where along the edge the sample lies.
- **Sliver penalty.** Every angle of a vertex's triangles under `min_angle_degrees` (15°)
  costs (θ₀ − θ)². Its gradient with respect to the vertex comes from the triangles of the
  vertex's fan.
- **Step.** The step is the Voronoi partition's normalised descent, with momentum. `speed`
  scales with the vertex's mean edge length, within 4x either way.

**Births and deaths** (`delaunay_spawn.glsl`). These keep the free count at `vertices`.
Every `swap_interval` frames, a birth and a death are paired, up to `max_changes` pairs a
round, while the birth's residual is over `swap_ratio` times the death's cost.

- **A birth** is a new vertex at the worst fit sample of the vertex with the most residual.
  - The residual is counted per vertex, over the samples it is the nearest corner of. The
    plan had it per triangle, which would need triangle indices.
  - The new vertex takes the colour the fill already has there. Inserting a vertex into a
    linear interpolant with its own value leaves the triangle it splits unchanged. Only
    the Delaunay flips round it change the fill, a little.
  - A vertex is not a source of births while it or a neighbour is younger than 15 frames,
    so births do not pile up before the last one has settled.
- **A death** retires the free vertex whose removal costs least. The cost is the change in
  error if its colour were its nearest neighbour's: Σ (|r − λ_v (c_u − c_v)|² − |r|²).
  - The dying vertex moves onto that neighbour over `fade_frames`, colour included, and is
    freed when it gets there.
  - Neither the neighbour nor any vertex something is dying onto may die meanwhile.
- **Camera cuts.** On a cut (`reset_on_cut`, the BSP partition's test), the vertices start
  again from an even spread. Otherwise the last shot's vertices linger in the new one,
  clustered where its objects were.

**Look.**

- `fill_mode` `LINEAR` (the default) is the fitted fill, continuous across the edges, so it
  needs no anti-aliasing.
- `FLAT` fills each triangle with the mean of its vertex colours. That gives the faceted
  low-poly look, anti-aliased over a pixel against the triangle across the nearest edge.
  The scene copies of `PartitionDelaunayFlat` use it.
- `line_px` draws a dark wire along the triangle edges.
- The fill styles of "Fill styles" above work too. They take each triangle as a region,
  with its centroid, its mean, and its three channels' slopes.
- Debug views:
  - `TRIANGLES`: a random colour per triangle, wired;
  - `VERTICES`: born green, dying red, the sides' grey;
  - `EDGES`: the edge strength;
  - `RESIDUAL`: each pixel's error against the fill.

**Measuring.** These are the same environment variables as the other partitions use.
`PARTITION_PASS_TIMES` writes:

```
<frame> <vertices> <size> <live> <triangles> <mismatched> <truncated> <open> <walk_fail> <prep> <stats> <update> <grid> <tri> <check> <draw> <total>
```

The counters are read back every 15 frames, and only in this mode. `update` includes the
spawn pass. `tri` is the fans and `check` the consistency count.

```
PARTITION_PASS_TIMES=times.txt PARTITION_SET="vertices=1024" godot --path . res://Experiments/Tetromino/tools/step_flythrough.tscn -- --scenes res://Scenes/Experiments/PartitionDelaunay --out <dir> --only RuinsVista --video --no-stills --seconds 6 --size 3840x2160
```

**What it costs.** These are GPU times on an RTX 3090, in ms. Each is the median over the
120 frames after a 60-frame settle of the RuinsVista flythrough (stepped), and the lower of
two runs. Whole runs land in a mode about twice as slow, as with the other partitions. Each
entry is draw / total. "Triangulation" is the grid, fan and check passes together. The
Voronoi partition's `GRID` figures are from its own table above.

| Free vertices (triangles) | 1080p | 1080p triangulation | 4K | 4K triangulation | Voronoi `GRID` 1080p | Voronoi `GRID` 4K |
| --- | --- | --- | --- | --- | --- | --- |
| 64 (175) | 0.55 / 1.18 | 0.30 | 1.83 / 2.43 | 0.26 | 0.56 / 0.85 | 1.98 / 2.57 |
| 256 (570) | 0.57 / 1.28 | 0.41 | 1.74 / 2.39 | 0.34 | 0.52 / 1.51 | 1.90 / 2.64 |
| 1024 (2140) | 0.59 / 1.42 | 0.49 | 1.83 / 2.57 | 0.42 | 0.49 / 1.36 | 1.37 / 1.75 |
| 4096 (8350) | 0.56 / 1.64 | 0.62 | 1.92 / 2.99 | 0.59 | 0.63 / 1.51 | 4.00 / 5.66 |

With the fans on one thread per vertex (measured the same way, before the shared search),
the triangulation was 0.81, 1.08, 1.51 and 1.67 ms at 1080p and 0.72, 0.98, 1.36 and
1.61 ms at 4K, and the totals 1.68, 1.90, 2.33 and 2.67 ms at 1080p and 2.88, 3.03, 3.49
and 3.83 ms at 4K.

- **The draw costs about what Voronoi `GRID`'s does,** 0.5 to 0.6 ms at 1080p and 1.7 to
  1.9 ms at 4K. At 4096 vertices it is less than half. A pixel searches its single nearest
  vertex (the first version searched two, as the Voronoi search does, and cost 35 % more at
  4K), then usually tests one or two triangles.
- **The triangulation:** 0.3 to 0.6 ms, with the search shared by 16 threads per vertex.
  - Its time is set by the slowest vertex more than by the count. A vertex in an empty
    stretch of sky searches far rings of buckets before every sector has 6 candidates.
    On one thread per vertex that was one long chain of dependent loads, and the
    triangulation cost 0.7 to 1.7 ms. Moving the candidate lists from local arrays to
    shared memory had helped little.
  - So the effect's total is 1.2 to 1.6 ms at 1080p and 2.4 to 3.0 ms at 4K. That is about
    what the Voronoi partition costs: less at 4K but with 1024 vertices, and at 1080p less
    with 256.
  - The plan's kinetic triangulation (keep the fans from frame to frame and only flip what
    moved) could cut it further. It was not built.
- **The fit costs little:** prep, stats and update together are 0.25 to 0.45 ms. The spawn
  pass (in `update`) grows to 0.2 ms at 4096.

**What it looks like** (`Screenshots/partition_delaunay/`, `_flat/`, `_wire/`; settled 240
frames):

- **The vertices go where they should.** The wire stills show them lined up along the
  horizon, the fort's outline and Blockout's columns and tree. The sand and the sky are
  spanned by a few long triangles fanning from the frame's sides.
- **`FLAT`** is the classic low-poly picture. The facets follow the objects' outlines, and
  their colours are the fitted ones, so the shading across a rock or the tree's cone reads
  as faceted light.
- **`LINEAR`** is soft. A continuous piecewise-linear fill cannot hold a step: a sharp
  silhouette needs a strip of thin triangles along it, which the sliver penalty works
  against. So objects look smeared across their outlines, more like Gouraud shading than
  facets.
  - Where a vertex's fitted colour overshoots to fit a thin dark line, star-shaped dark
    spikes fan out from it along its edges.
  - `FLAT` averages these away.

**In motion** (`bench.mp4` of RuinsVista and DesertCamp in `Screenshots/partition_delaunay/`
and `_flat/`):

- Vertices slide and the triangulation flips without visible pops.
- The plan's crossfade of the two diagonals across a flip was not needed. With `LINEAR` a
  flip changes the fill over a quad, but only by the difference between the two diagonals'
  interpolants, which is small where the four colours are near a plane.
- The frame-to-frame change of RuinsVista's clip is a median of 0.46 grey levels, against
  0.50 for the Voronoi partition's clip and 0.89 for the BSP partition's, measured the
  same way here.
- Its 95th percentile is higher (5.0 against 3.3): on the fast turn near the end, `FLAT`'s
  hard facets change more per frame than smooth gradients do.
- As with the other partitions, the triangles live in screen space and chase the picture
  at `speed`.

### Pixel sorting

`PixelSortEffect` (`Experiments/PixelSort/`) divides the screen into grains and moves the
frame's own pixels about inside each, until they lie in order of brightness along a path
through the grain, such as a spiral from its centre. No colour is made or lost. It all runs
on the GPU, with no readback.

`Screenshots/pixel_sort_looks.png` shows twelve settings on one shot.

```
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/PixelSort/pixel_sort_effect.gd res://Scenes/Experiments/PixelSort
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/PixelSort/pixel_sort_effect.gd res://Scenes/Experiments/PixelSortVoronoi --set grains=1 --set path=1
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/PixelSort/pixel_sort_effect.gd res://Scenes/Experiments/PixelSortScreen --set grains=3 --set path=3 --set hue_bits=9
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/PixelSort --out res://Screenshots/pixel_sort
```

**One sort for any division of the screen.** Two lists of all the pixels are kept:

- the *path* list, in order of (grain, place along the grain's path). It does not depend on
  the picture, so it is only sorted again when the grains change;
- the *colour* list, in order of (grain, colour key), sorted every frame.

A grain has the same stretch of both lists, so the i-th pixel of the first gets the colour
of the i-th of the second. Grains can have any shape and size, up to the whole screen.

The sort is GDGS's radix sort (`addons/gdgs/`), its shaders loaded as they are, 8 bits a
pass. A colour key is the grain's number and at least 12 bits of brightness: 2 passes for a
few grains, 3 up to 4096 grain numbers (the numbers count the grains at the frame's border
too), 4 above. The buffers take 24 bytes a pixel: 50 MB at 1080p, 199 MB at 4K.

**Parameters.**

- `grains`: `TRIANGLES` (a jittered grid cut along random diagonals), `VORONOI`, `SQUARES`,
  or `SCREEN`, the whole frame as one grain. `count` is about how many, up to 16384.
  None of them looks at the picture. `drift_frames` makes them slowly change shape, and
  `reshuffle_frames` deals new ones now and then.
- `path`:
  - `SPIRAL`, round. With `pitch_px` at 1 the colours lie in rings; at 10 or more the arms
    of the spiral show.
  - `INSET`, a spiral in the shape of the grain's own outline.
  - `LINEAR`, across the grain, at an angle that can differ from grain to grain.
  - `HILBERT`, a space-filling curve stretched over the grain's box.
- `sort_by`: brightness (on a logarithmic scale, as the colour is linear light), hue,
  saturation or depth; `descending` turns the order round.
- `hue_bits`: gives the low bits of the brightness key to the hue. See "In motion".
- `amount` blends with the frame as it was, and `line_px` draws a dark line between grains.
- `low`, `high`, `invert`, `sky`: a mask. Only pixels between two grey levels, or in the sky
  or out of it, are sorted; see "Masked grains" below.
- `view = GRAINS` colours the grains at random.

**What it costs.** GPU times on an RTX 3090 in ms: the median over the RuinsVista
flythrough (stepped), and the fastest of four runs. "Write" moves the colours, and the total
includes the copy of the frame the pass reads from.

The card was hot, and the fastest run is the one the clocks spoiled least. The driver
reported thermal slowdown in most of the later runs, with the GPU at 350 to 500 MHz, and
those took up to about ten times as long. So read the table as what the effect costs on a
card at its normal clocks, to perhaps a third either way. There is no `bench.json` for the
same reason. Before timing anything, look at the clocks:
`nvidia-smi --query-gpu=clocks.gr,clocks_event_reasons.active --format=csv` (reason 0x20 is
thermal slowdown).

| Setting | 1080p sort | 1080p write | 1080p total | 4K sort | 4K write | 4K total |
| --- | --- | --- | --- | --- | --- | --- |
| 64 triangles | 0.56 | 0.12 | 0.81 | 1.81 | 0.25 | 3.01 |
| 512 triangles | 0.37 | 0.08 | 0.55 | 1.87 | 0.26 | 2.86 |
| 4096 triangles (4 passes) | 0.73 | 0.12 | 0.98 | 2.80 | 0.39 | 4.13 |
| 512 Voronoi cells | 0.33 | 0.06 | 0.48 | 1.45 | 0.25 | 2.33 |
| the whole screen (2 passes) | 0.45 | 0.12 | 0.73 | 1.00 | 0.24 | 2.02 |
| 512 triangles, `line_px` 2 | 0.62 | 0.18 | 0.94 | 1.95 | 0.46 | 2.79 |
| 512 triangles, drifting | 0.35 | 0.07 | 1.89 | 1.68 | 0.29 | 8.77 |

- **Sorting every pixel of the screen fits in a frame.** The whole screen as one grain is
  among the cheapest, as it needs no bits for grain numbers. Grains are a choice of look.
- The number of grains matters only through the number of passes. The differences between
  rows of 3 passes are the noise between runs.
- Drifting grains cost most: every pixel's grain is found again and the path list sorted
  again, 1.0 ms at 1080p and 5.4 ms at 4K.

```
PIXELSORT_PASS_TIMES=times.txt PIXELSORT_SET="count=4096" godot --path . res://Experiments/Tetromino/tools/step_flythrough.tscn -- --scenes res://Scenes/Experiments/PixelSort --out <dir> --only RuinsVista --video --no-stills --seconds 4 --size 3840x2160
```

`PIXELSORT_CHECK=1` checks the lists on the GPU after a sort and prints the faults: pixels
not in the list exactly once, keys out of order, and places whose grain is not that of the
colour they get. There were none in any division, path or key tried.

**What it looks like.**

- **Voronoi cells with inset spirals** read best. The brightest colour of each cell becomes
  a rim along its outline and the darkest its heart, like stained glass or cobbles. The
  picture is easy to recognise at 512 cells.
- **Triangles with round spirals** turn anything dark into round dots, and plain areas into
  a faint low-poly texture. The scene is harder to read.
- Cells of one colour do not change, so smooth sky and sand stay calm, and the effect
  gathers at edges and details.
- `LINEAR` with random angles looks like crumpled foil, and `INSET` with `descending` like
  cut gems.
- At thousands of grains the picture is nearly the original, with its edges broken up.
- **The whole screen** is a map of the frame's colours, and nothing of the scene is left:
  the walker cannot see where to go. It shows how the light and palette change.

**In motion** (`bench.mp4` of RuinsVista in `pixel_sort/` and `pixel_sort_voronoi/`, of
DesertCamp in `pixel_sort/` and `pixel_sort_screen/`):

- The grains stay still on the screen, and the scene passes behind them as behind patterned
  glass.
- They do not sparkle. A small change of the picture changes the sorted brightnesses little,
  and within a small grain pixels of one brightness mostly have one hue.
- The whole screen does sparkle when sorted by brightness alone: blue sky and yellow sand of
  equal brightness mix pixel by pixel, differently every frame. With `hue_bits` at 9 they
  gather in patches instead.

| RuinsVista, 720p, 5 s | Median change a frame, grey levels | Pixels changing by over 16 levels, median |
| --- | --- | --- |
| Baseline | 2.46 | 4.9 % |
| Triangles, spiral | 1.36 | 2.6 % |
| Voronoi, inset spiral | 1.39 | 2.7 % |
| Whole screen, `hue_bits` 0 | 6.59 | 21.7 % |
| Whole screen, `hue_bits` 6 | 4.93 | 13.1 % |
| Whole screen, `hue_bits` 9 | 2.76 | 4.2 % |

### Pixel sorting: streaks, masks and other ways

Four more ways to sort the frame's pixels. `Screenshots/pixel_sort_more_looks.png` shows them
on two shots.

```
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/PixelSort/streaks/pixel_streak_effect.gd res://Scenes/Experiments/PixelSortStreaks
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/PixelSort/streaks/pixel_streak_effect.gd res://Scenes/Experiments/PixelSortOutlines --set angle_degrees=-35.0 --set depth_edge=0.05
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/PixelSort/pixel_sort_effect.gd res://Scenes/Experiments/PixelSortMasked --set grains=1 --set path=1 --set high=0.6
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/PixelSort/fitted/pixel_sort_fitted_effect.gd res://Scenes/Experiments/PixelSortFitted --set cells=512
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/PixelSort/crawl/pixel_crawl_effect.gd res://Scenes/Experiments/PixelSortCrawl
```

**Streaks** (`PixelStreakEffect`) are the pixel sorting of glitch art. Along lines at any
angle, each run of pixels between two grey levels (`low`, `high`) is put in order, and the
rest of the picture stays.

- `depth_edge` breaks runs where the depth does. This is the best look of all of them: every
  object keeps its outline and is filled with strokes, like a painting. Without it, dark and
  bright things are drawn out over the whole frame.
- `max_length` cuts long runs, at places that differ from line to line but not from frame to
  frame. `invert` and `sky` choose what is sorted, for example the sky alone.
- The lines need no list of their pixels: the frame is sheared, so that a pixel's place on its
  line is worked out from its position. A line that leaves the frame goes on at the other
  side, as a new run.
- A run is known by the address of its first pixel. Together with a colour that does not fit
  in the sort's 32-bit key, so there are two sorts: by colour, then by run. The radix sort is
  stable, so the runs keep the order of colour.

**Masked grains** are `PixelSortEffect` with `low`, `high`, `invert` or `sky` set. Pixels
outside the mask stay in place and the others fill what is left of their grain's path. The
path list is not sorted again: one pass of the sort splits it into the pixels in the mask and
the rest. The scenes sort only the darker pixels, so shade and dark things turn to cells while
sunlit ground stays plain.

**Cells that follow the picture** (`PixelSortFittedEffect`) sorts inside the cells of the
[Voronoi partition](#voronoi-partition), which move onto the picture's edges. Objects keep their
shapes much better than with fixed cells. Small and shrinking cells show as dark round blots.
Whatever moves the cells (`speed`, `cells`, ...) works as there.

**Sorting spread over time** (`PixelCrawlEffect`) does no full sort. It keeps a picture, puts
in a random share of the new frame's pixels each frame (`refresh`), and swaps neighbours
`steps` times. It looks like chalk or pastel, and smears when the camera moves. It is grainy
and never still, and with a low `refresh` the scene is lost in motion. Blending the new
frame in, rather than replacing pixels, only looked like motion blur.

**Tried and dropped: a histogram instead of the sort.** Each grain's pixels were counted in 64
bins of brightness, and each place on the path took the mean colour of the bin with its rank.
The picture is nearly the same, a little softer. It was hardly cheaper: 0.81 ms against 0.92 ms at
1080p and 2.92 ms against 3.14 ms at 4K, as counting a pixel costs about as much as sorting it.

**What it costs.** GPU times on an RTX 3090 in ms, the median over the RuinsVista flythrough
(stepped, 2 s), the lower of two runs, which agreed within 5 %. The card was cool but lightly
loaded, so it kept its clocks low (0.5 to 1.7 GHz): compare the rows here with each other, not
with the table above. The Voronoi cells of that table are here too.

| Effect | 1080p before the sort | 1080p sort | 1080p total | 4K before the sort | 4K sort | 4K total |
| --- | --- | --- | --- | --- | --- | --- |
| 512 Voronoi cells, no mask | 0.08 | 0.64 | 0.91 | 0.26 | 2.21 | 3.09 |
| Masked grains | 0.38 | 0.64 | 1.16 | 1.29 | 2.14 | 3.88 |
| Streaks | 0.29 | 1.12 | 1.58 | 1.36 | 3.40 | 5.30 |
| Streaks inside outlines | 0.58 | 1.12 | 1.87 | 2.41 | 3.22 | 6.14 |
| Fitted cells | 1.69 | 0.65 | 2.54 | 4.45 | 1.87 | 6.87 |
| Spread over time, 32 steps | - | 1.72 | 1.83 | - | 5.95 | 6.25 |

"Before the sort" finds the runs, splits the path list by the mask, or fits the cells and sorts
their paths.

**In motion** only the crawl flickers. A clip's change from frame to frame, as measured above:

| 720p, 5 s | Median change a frame, grey levels | Pixels changing by over 16 levels, median |
| --- | --- | --- |
| RuinsVista: untouched | 2.43 | 4.2 % |
| Streaks | 2.64 | 3.7 % |
| Streaks inside outlines | 2.69 | 4.1 % |
| Masked grains | 2.38 | 3.9 % |
| Fitted cells | 2.21 | 3.4 % |
| Spread over time | 5.10 | 6.8 % |
| DesertCamp: untouched | 14.92 | 25.9 % |
| Streaks inside outlines | 14.50 | 24.7 % |

`pixel_sorter.gd` holds what the effects share: the lists, the radix sort, and the
`PIXELSORT_SET`, `PIXELSORT_PASS_TIMES` and `PIXELSORT_CHECK` variables, which work with all of
them (there is no sort to check in the crawl). The streaks' `view = FAULTS` shows in red a
pixel out of order. After editing a `.glslinc` here, delete `.godot/imported/pixel_*` before
`--import`.

### Screen medium

A layer between the viewer and the scene (`ScreenMediumEffect`). It keeps a picture of its own
from frame to frame and shows that instead of the scene. Each frame a random share of the scene's pixels, as
the effects before it left them, gets into the layer, each into its own place. From then on
they live by the layer's rules. `Screenshots/medium_looks.jpg` shows the looks, and `medium_cells_looks.jpg` the two with cells.

```
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumCluster --set speed=8.0 --set reach=4 --set breath_seconds=4.0 --set cell_px=2 --set entry=0.01 --set catch_up=0.2
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumDiffuse --set attraction=-1.0 --set reach=4 --set entry=0.06
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumFall --set behaviour=2 --set entry=0.05 --set catch_up=0.5 --set entry_size=6 --set cell_px=2
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumSlide --set behaviour=3 --set entry=0.06 --set speed=2.0
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumChaos --set behaviour=4 --set entry=0.05 --set swirl=0.5
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumSnakes --set behaviour=5 --set entry=0.0
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumCorners --set behaviour=5 --set entry=0.01 --set pattern=0 --set snake_width=7.0 --set snake_length=160.0 --set snakes=1500
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumHueWars --set behaviour=6 --set entry=0.004 --set catch_up=0.5 --set speed=0.5
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumFrost --set behaviour=7 --set entry=0.05 --set catch_up=0.5 --set cell_px=3 --set speed=0.4
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumCells --set behaviour=9 --set speed=1.0
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumCellsGradient --set behaviour=9 --set speed=1.0 --set fill=1 --set curve=0.6
```

| `behaviour` | What the pixels do | Its settings |
| --- | --- | --- |
| `STILL` | nothing: the scene seeps through grain by grain. It has no scenes of its own | |
| `CLUSTER` | pairs change places when that puts each among colours more like it. What is mixed up gathers into worms and drops | `attraction` (below 0 the opposite, which is diffusion; 0 plain mixing), `breath_seconds`, `heat`, `reach` |
| `FALL` | some come loose, fall, leave a trail and pile up at the edge like sand | `loosen`, `trail`, `scatter`, `uneven`, `pile_seconds`, `way` |
| `SLIDE` | the whole layer sinks, each column at its own pace | `uneven`, `column_width`, `way` |
| `CHAOS` | they jitter, and slowly turning eddies carry them off like smoke | `jitter`, `swirl`, `eddy_size`, `restlessness` |
| `SNAKES` | lines crawl over the layer and paint it in the colour of the place they started from | `pattern`: right-angled corners, waves, spirals, or `SAME_COLOUR`, which keeps to what is of the snake's colour and so draws the scene; `snakes`, `snake_width`, `snake_length`, `rim` |
| `HUE_WARS` | each kind of hue beats the next in a circle: a pixel with enough neighbours of the kind that beats it takes their colour | `kinds`, `threshold`, `disorder`, `equal_shares`, `hue_turn` |
| `FROST` | snowflakes grow over whatever is of one colour in the scene, and melt | `seeds`, `tolerance`, `melt_seconds`, `shine` |
| `CELLS` | Voronoi cells round points that wander over the screen, each in a colour of its own: see "Wandering cells" below | `points`, `move_distance`, `travel_seconds`, `rest_seconds`, `curve`, `colour_speed`, `refresh`, `fill`, `gap`, `gap_look`, `evenness` |

Common to all:

- `entry` is the chance of a pixel to get in, in a frame: the main choice between seeing the scene and
  seeing the layer. `entry_size` lets them in by clumps.
- `catch_up` lets more in where the layer differs from the scene. Without it, what is near leaves long
  smears as you walk. With it the scene stays readable at a low `entry`.
- `speed` is steps a frame, and `cell_px` the size of the layer's pixels; lengths are in those.
- `start` begins with a copy of the scene, black, or its mean colour. Changing `restart`, either
  way, begins again. What comes into view later gets the same, once the [camera is followed](#following-the-camera).
- Chances and speeds are for a frame, so everything goes faster at a higher frame rate.

What was found:

- **Equal shares for the hues.** Cut at 0, 120 and 240 degrees, the last third holds 0 to 6 % of the
  pixels of the test scenes' first shots, which are sand and sky. So the borders are drawn from the
  frame's own hues, each kind getting as many of its pixels. With the fixed thirds a smaller part of
  RuinsVista takes part in the war. Greys have no steady hue and go by their lightness.
- **Clusters need something to gather.** In a view that stands still everything is soon beside its like, and
  the layer is nearly the plain scene. So in the scenes the attraction swings to its opposite and
  back every 4 s (`breath_seconds`): the picture dissolves and gathers again.
- **Curls need quiet.** Single pixels that get in break up the spirals of the hue wars. With `entry` 0.003 and no
  `catch_up` they cover the screen, but the scene is hardly seen; the scenes have a middle way.
- **Snakes that keep to their colour** show the scene best of all, though nothing else gets in.

How it works: two textures hold the layer, as Oklab colours, and each pass reads one and writes the
other, so all cells change at once. In a swap, both cells of a pair work out the same answer from the
same random number, so no colour is lost. The snakes are a buffer of heads that paint straight into the
layer. `MEDIUM_SET`, `MEDIUM_TIMES` and `MEDIUM_CHECK` override settings, write GPU times, and
check that swaps lose nothing (use it with `entry=0.0`). After editing a `.glslinc` here, delete
`.godot/imported/medium_*` before `--import`.

**What it costs.** GPU times on an RTX 3090 in ms for the RuinsVista flythrough, the median of about 320
frames, the lower of two runs. Other programs were using the card, and the runs differ by up to four times,
so take these as rough. The clusters were timed before `breath_seconds`, with `reach` 3. The layer takes 16 bytes a cell, about 33 MB at 1080p with `cell_px` 1,
and stays at that when behaviours, sizes and view scales are switched.

| | 1080p | 4K |
| --- | --- | --- |
| Clusters (8 steps, cells of 2) | 0.7 | 1.3 |
| Diffusion (4 steps) | 0.7 | 2.8 |
| Falling (4 steps, cells of 2) | 0.4 | 1.5 |
| Sliding | 0.4 | 2.0 |
| Chaos (4 steps) | 0.9 | 2.4 |
| Snakes, 1600 | 0.5 | 2.1 |
| Snakes with corners, 1500 | 0.2 | 1.8 |
| Hue wars (a step every other frame) | 0.6 | 1.6 |
| Frost (cells of 3) | 0.2 | 1.5 |

`cell_px` is in pixels of a 1080-high frame, so at 4K a cell is twice as many pixels wide.

**In motion**, a clip's change from frame to frame as measured for [pixel sorting](#pixel-sorting-streaks-masks-and-other-ways).
The clips run the 20 s flythrough in 5 s at 30 frames a second, so the scene moves about 8 times as far
from frame to frame as at a walk with 60: the smears are much longer than in the menu.

| RuinsVista, 720p, 5 s | Median change a frame, grey levels | Pixels changing by over 16 levels, median |
| --- | --- | --- |
| Untouched | 2.41 | 4.1 % |
| Clusters | 1.48 | 1.0 % |
| Diffusion | 5.61 | 9.4 % |
| Falling | 2.13 | 2.6 % |
| Sliding | 9.93 | 16.1 % |
| Chaos | 9.99 | 16.4 % |
| Snakes | 4.17 | 7.0 % |
| Snakes with corners | 3.96 | 6.1 % |
| Hue wars | 2.35 | 2.3 % |
| Frost | 1.06 | 1.3 % |

Sliding and chaos carry their grain along every frame, so they shimmer most. Several change less than the
scene itself, as the layer lags behind it.

**Wandering cells** (`CELLS`). The [Voronoi partition](#voronoi-partition) moves its cells onto the picture's edges; these wander by
themselves. A point rests, picks a place within `move_distance` and goes there, straight or in a bend (`curve`). On
the way its colour changes evenly from the one it left with to the one of where it is going, and takes no notice of what it passes.

- The colour is the mean of 32 places of the scene around the point, as far as a cell of the usual size reaches, or the plane that fits
  them best (`fill`). `colour_speed` 1 has it ready just as the point arrives. At rest it follows the scene by `refresh`.
- A new place is the one of eight tries with the most room, as far as `evenness` counts. Without that points crowd, and cells differ
  much more in size. Only when all of them leave at once (`rest_seconds` 0 with trips of a frame or two) do they crowd all the same, as they all
  run for the same room.
- `gap` is equally wide everywhere, as it is measured to the nearest border and not to that of the second nearest point. It is in the layer's
  cells like all lengths, so in a small window gaps look wider.
- `entry`, `entry_size` and `catch_up` do nothing here. `speed` is how fast time passes for the points: 1 in the scenes.
- With the [camera followed](#following-the-camera) points go along with the scene, and those that leave the screen appear where there is
  room, growing from nothing. Behind something near that moves aside, cells are crowded for a while.
- Under FSR 2 the gaps of moving cells are torn, as it is not told that they move.

The points are sorted into buckets by the Voronoi partition's `voronoi_grid.glsl` and found with its `voronoi_search.glslinc`. After
editing that or `medium_cells.glslinc`, delete `.godot/imported/medium_cells*`. GPU time as above, on a card with no other load, the lower of two runs: 1.3 ms at 1080p and
1.5 at 4K for either look, and 3.9 at both with 4096 points, most of it for choosing new places (1.2 with `evenness` 0, 1080p). In the clip of RuinsVista the median change is
5.6 grey levels a frame with means and 5.9 with gradients, and 5.5 and 5.6 % of the pixels change by over 16: the black gaps that move.

### Screen medium by depth

The scene's depth buffer leads the pixels of the [screen medium](#screen-medium): they can move along
its slope, and move more or less near the camera than far from it. `Screenshots/medium_depth_looks.jpg` shows
the looks below, and `Screenshots/<look>/DesertCamp/walk.mp4` each of them at eye height and a slow walk.

No post-process writes the depth, so it is the scene's own wherever the effect stands in a stack.
Gaussian splats and transparent things write none: they count as what is behind them.

```
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumDepthFarther --set behaviour=8 --set entry=0.03 --set catch_up=0.2 --set speed=1.5 --set depth_strength=0.7 --set far_boost=2.0
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumDepthNearer --set behaviour=8 --set entry=0.03 --set catch_up=0.2 --set speed=1.5 --set depth_way=1 --set depth_strength=0.7 --set far_boost=2.0
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumDepthAround --set behaviour=8 --set entry=0.02 --set catch_up=0.2 --set speed=2.0 --set depth_way=2 --set depth_smooth_px=40.0 --set depth_strength=0.7
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumDepthContours --set behaviour=5 --set entry=0.0 --set speed=3.0 --set pattern=4 --set depth_way=2 --set snake_width=7.0 --set snakes=8000 --set snake_length=120.0
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumDepthWave --set behaviour=4 --set entry=0.03 --set speed=6.0 --set swirl=1.5 --set depth_wave=1.0 --set wave_length=4.0
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumOutlines --set behaviour=4 --set entry=0.02 --set swirl=1.0 --set keep_outlines=0.1
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumFarCluster --set speed=8.0 --set reach=4 --set breath_seconds=4.0 --set cell_px=2 --set entry=0.01 --set catch_up=0.2 --set depth_strength=1.0 --set far_boost=1.5
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumFarDiffuse --set attraction=-1.0 --set reach=4 --set entry=0.06 --set depth_strength=1.0 --set far_boost=3.0
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumFarFall --set behaviour=2 --set entry=0.05 --set catch_up=0.5 --set entry_size=6 --set cell_px=2 --set depth_strength=1.0 --set far_boost=1.5
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumFarSlide --set behaviour=3 --set entry=0.06 --set speed=1.5 --set depth_strength=1.0 --set far_boost=2.0
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumFarChaos --set behaviour=4 --set entry=0.05 --set swirl=0.5 --set depth_strength=1.0 --set far_boost=1.5
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumFarSnakes --set behaviour=5 --set entry=0.003 --set depth_strength=1.0 --set far_boost=1.5 --set catch_up=0.5
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumFarCorners --set behaviour=5 --set entry=0.01 --set pattern=0 --set snake_width=7.0 --set snake_length=160.0 --set snakes=1500 --set depth_strength=1.0 --set far_boost=1.5
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/Medium/screen_medium_effect.gd res://Scenes/Experiments/MediumFarHueWars --set behaviour=6 --set entry=0.004 --set catch_up=0.5 --set speed=0.5 --set depth_strength=1.0 --set far_boost=1.5
godot --headless --path . -s res://Tools/apply_postfx.gd -- res://Experiments/PixelSort/crawl/pixel_crawl_effect.gd res://Scenes/Experiments/PixelSortCrawlFar --set depth_strength=1.0 --set far_boost=2.0
```

**Along the depth.** The behaviour `DEPTH_FLOW` moves every pixel along the slope of the depth.

- `depth_way`: `FARTHER` sends them off the edges of things and up the ground, so that things swell;
  `NEARER` brings what is behind in over the edges, and things wear thin; `AROUND` circles things, along lines
  of equal distance.
- `speed` is the cells a frame. With `slope_speed` at 1 it goes by the steepness, so that edges are fast and
  open ground slow.
- `depth_smooth_px` blurs the depth before the slope is taken. At 0 nothing gets past an edge by more than a pixel or
  two, and things keep their shapes. At 24, the usual, they get round, soft halos; at 80 hardly a shape is left.
- What has no slope rests: the sky, and walls seen square on.
- The snakes have a `pattern` for it, `ALONG_DEPTH`. With `AROUND` they draw the scene like an engraving.

**Strength by depth** goes for every behaviour, and `PixelCrawlEffect` has it too.

- `depth_strength` 1 keeps near things still and as they are, -1 far ones, and 0 is as it was before.
  `near_m` and `far_m` are where movement begins and where it is full. In between, the distance counts by its logarithm.
- `far_boost` makes movement far away that many times as strong. It costs as many more steps.
- Holding still would not be enough, as the old pixels would stay. So where movement is weak more of the scene is let in,
  and all of it where there is none: nearer than `near_m` the picture is the frame's. Where a near thing has just
  moved out of the way, the scene gets in anew, or it would leave a trail of itself.
- Falling grains come to rest on near things, and melt.

**Other uses of the depth.**

- `keep_outlines`: pixels do not cross a jump in depth, so each thing melts inside its own outline. This keeps
  the scene the clearest of all. The jump is measured against the surface on either side, so ground seen at a low angle does not
  count as one. A cell where another thing comes to be takes the scene's pixel again, or the outlines would smear when walking.
  Where a thing stands on the ground the depth does not jump, and there the two run into each other.
- `depth_wave`: movement comes in waves that run away from the camera, and the scene heals behind them. `wave_length` is in
  doublings of the distance.
- `view` shows how strongly pixels move, or which way the depth sends them: useful for choosing `near_m` and `far_m`.

What was found:

- **Frost gains least** from the strength, as its crystals grow mostly in the sky anyway. It has the settings but no scenes of its
  own here. With a high `far_boost` the crystals run together.
- **Hue wars between bands of distance** instead of hues were tried and dropped: hardly different from
  the hues, but with straight lines across the ground where one band ends.
- **Seen from high above**, as in the benchmark flights, everything is far, and little is left of the difference. The
  distances suit a walk; raise them for a view from the air.
- **Snakes along contours** lag behind when walking, as nothing but the snakes brings in new pixels. A higher
  `speed` follows better and flickers more.

How it works: `medium_depth.glsl` writes a texture with the way, the strength and 1 / distance for each cell, which the other
passes read. The slope is taken from the logarithm of the distance, on a grid that gets coarser the wider the blur.
In a swap, the weaker of the two places decides, so still no colour is lost. The depth takes 24 bytes a cell more, about 50 MB at 1080p, and only
once a setting needs it. After editing `Experiments/Medium/depth_*.glslinc`, delete `.godot/imported/pixel_crawl*` as well.

**What it costs.** GPU times on an RTX 3090 in ms for the RuinsVista flight, the median, the lower of two runs. Take
them as rough: other programs were using the card, and it kept its clocks low where there was little to do, so 1080p looks nearly as
dear as 4K. The two looks without depth were timed along with the others, to compare; at 4K the plain sorting took twice
what it did in the [table of the sorts](#pixel-sorting-streaks-masks-and-other-ways).

| | 1080p | 4K |
| --- | --- | --- |
| Chaos, without depth | 0.7 | 0.7 |
| Away from you | 0.4 | 0.5 |
| Around things | 0.4 | 0.5 |
| Snakes along contours | 0.4 | 0.6 |
| Waves | 0.9 | 1.0 |
| Inside the outlines | 0.8 | 0.9 |
| Far: clusters | 0.8 | 0.9 |
| Far: diffusion | 2.0 | 2.0 |
| Far: sliding | 0.4 | 0.6 |
| Far: hue wars | 0.6 | 0.8 |
| Sorting spread over time, without depth | 1.5 | 12.9 |
| Far: sorting spread over time | 2.6 | 18.3 |

**In motion**, as measured for the [screen medium](#screen-medium), in a clip that moves about 8 times as fast as in
the menu:

| RuinsVista, 720p, 5 s | Median change a frame, grey levels | Pixels changing by over 16 levels, median |
| --- | --- | --- |
| Untouched | 2.43 | 4.2 % |
| Away from you | 6.16 | 9.3 % |
| Towards you | 7.02 | 11.1 % |
| Around things | 6.28 | 9.5 % |
| Snakes along contours | 12.11 | 15.6 % |
| Waves | 6.58 | 9.0 % |
| Inside the outlines | 7.11 | 11.7 % |
| Far: clusters | 6.14 | 7.8 % |
| Far: diffusion | 6.27 | 8.3 % |
| Far: falling | 1.13 | 1.4 % |
| Far: sliding | 8.80 | 13.8 % |
| Far: chaos | 9.39 | 15.1 % |
| Far: snakes | 5.09 | 6.3 % |
| Far: snakes with corners | 4.38 | 5.5 % |
| Far: hue wars | 1.12 | 1.2 % |
| Far: sorting spread over time | 4.76 | 5.9 % |

### Following the camera

When the camera turns, the picture that the [screen medium](#screen-medium) keeps stays on the screen while the scene
runs away under it, and the two lose each other at once. `follow_turns` moves the medium along, and `follow_moves` does
so when the camera moves through space. `ScreenMediumEffect` has both, for every look with and without depth, and so does
`PixelCrawlEffect`. They are off in all scenes. In the menu they are in the settings (Tab).

| `follow_turns` | |
| --- | --- |
| `OFF` | as before |
| `SCROLL` | the medium moves as one, by whole cells. It fits near the middle of the screen; towards the sides the scene moves faster than that (about 2.8 times, with a field of view of 75 degrees), and it lags |
| `BEND` | every cell moves as the scene does at its place. It fits all over; some cells are doubled or dropped, which cannot be seen in the grain |

`BEND` is the better one in nearly all looks. It follows left and right as well as up and down. With an orthographic camera
nothing is followed.

`follow_moves` is on or off and goes with any `follow_turns`. Each cell moves by how far away the scene is there, so walking forward, back
and sideways, and rising, are all followed.

- A place that comes out from behind something is told by the depth of the frame before, and is filled anew. Otherwise things would leave a trail
  on what is behind them.
- Walking forward enlarges the picture, so cells get doubled, and the grain is coarser on near things until new pixels have come in.
- What moves by itself is not followed, nor is glass, which is not in the depth buffer.
- The layer moves by whole cells, all rounded alike in a frame, so in a slow walk with large cells it goes in small steps.

**What comes into view** at the edges, and from behind things with `follow_moves`, gets what `start` says: the scene, or black or its mean
colour, where the scene then comes in at the pace of `entry`. The crawl always takes the scene.

**How far the medium is from the scene**, in grey levels of 255, in a steady turn of 90 degrees a second in RuinsVista. The middle third
of the width / the outer two. The last column is the same look with the camera at rest, before the turn: what the look itself changes. A
turn can come out below it, as what it has just brought into view is the plain scene, and the view is another by then.

| | `OFF` | `SCROLL` | `BEND` | At rest |
| --- | --- | --- | --- | --- |
| Clusters | 28.8 / 26.2 | 18.8 / 15.3 | 17.0 / 14.4 | 11.2 / 9.3 |
| Diffusion | 25.7 / 21.9 | 13.7 / 11.6 | 12.2 / 10.4 | 9.1 / 6.9 |
| Falling | 17.3 / 14.5 | 5.5 / 5.2 | 1.0 / 1.3 | 3.2 / 2.0 |
| Sliding | 25.8 / 22.4 | 13.4 / 10.5 | 10.7 / 9.4 | 10.3 / 8.1 |
| Chaos | 26.1 / 22.7 | 15.0 / 11.6 | 13.5 / 10.2 | 9.5 / 7.2 |
| Snakes | 37.2 / 35.2 | 21.5 / 17.2 | 17.4 / 13.4 | 22.4 / 21.2 |
| Snakes with corners | 42.1 / 39.6 | 27.1 / 22.6 | 25.0 / 20.3 | 29.2 / 26.6 |
| Hue wars | 36.5 / 31.4 | 13.7 / 11.7 | 4.8 / 5.9 | 12.8 / 10.9 |
| Frost | 15.7 / 14.9 | 5.5 / 5.3 | 1.8 / 2.3 | 2.1 / 4.6 |
| Away from you | 23.1 / 19.7 | 16.2 / 15.0 | 15.3 / 13.3 | 12.2 / 8.8 |
| Towards you | 21.6 / 20.5 | 16.5 / 13.9 | 15.2 / 13.0 | 13.0 / 8.9 |
| Around things | 24.1 / 20.6 | 10.4 / 9.7 | 8.2 / 6.7 | 8.2 / 5.5 |
| Snakes along contours | 45.7 / 41.9 | 31.9 / 26.9 | 32.4 / 24.7 | 31.9 / 30.5 |
| Waves | 7.1 / 4.8 | 7.6 / 6.7 | 7.6 / 6.7 | 11.2 / 6.4 |
| Inside the outlines | 20.0 / 14.7 | 16.8 / 12.6 | 16.1 / 12.4 | 11.9 / 10.0 |
| Sorting spread over time | 20.7 / 19.2 | 19.2 / 18.1 | 19.1 / 17.8 | 13.3 / 10.7 |

- At 30 degrees a second the middle gains less, as the entry keeps up by itself there.
- The crawl gains little: it takes in 40 % of the frame anew each frame, so it hardly lags, and most of its difference is the sorting.
- The waves by depth gain nothing in numbers. Without following, places whose distance changed take the scene anew, which hides the medium
  in a turn. With it the waves go on.

**Walking**, `follow_moves` off and on, in DesertCamp, where things are near: forward at 5 m/s, and sideways at 2 m/s. At rest is the same
start with the camera still; the view is another after walking, so it can be above the others.

| | Forward, off | On | Sideways, off | On | At rest |
| --- | --- | --- | --- | --- | --- |
| Clusters | 47.3 / 39.7 | 38.0 / 34.0 | 33.9 / 26.6 | 28.0 / 24.7 | 30.4 / 19.9 |
| Diffusion | 38.5 / 33.7 | 29.2 / 25.4 | 27.8 / 22.6 | 24.2 / 21.2 | 27.8 / 17.3 |
| Falling | 22.7 / 21.9 | 9.7 / 6.4 | 15.6 / 12.6 | 5.6 / 5.4 | 6.2 / 3.8 |
| Sliding | 36.1 / 32.8 | 25.5 / 21.9 | 28.9 / 22.8 | 21.7 / 21.4 | 25.4 / 18.5 |
| Chaos | 38.5 / 34.2 | 28.5 / 23.9 | 28.8 / 22.6 | 23.4 / 20.2 | 28.2 / 17.0 |
| Snakes | 48.5 / 43.2 | 27.4 / 27.9 | 37.4 / 33.2 | 26.6 / 27.3 | 28.9 / 27.3 |
| Snakes with corners | 55.5 / 48.4 | 40.8 / 39.3 | 46.5 / 41.4 | 39.7 / 37.5 | 45.2 / 36.5 |
| Hue wars | 45.7 / 42.6 | 29.4 / 29.6 | 35.1 / 31.0 | 23.5 / 23.2 | 24.7 / 22.2 |
| Frost | 20.2 / 23.8 | 7.5 / 7.3 | 13.5 / 14.5 | 8.1 / 8.1 | 5.3 / 7.1 |
| Snakes along contours | 56.3 / 48.1 | 40.3 / 38.3 | 50.1 / 42.7 | 44.9 / 40.1 | 46.1 / 37.8 |
| Away from you | 15.0 / 14.2 | 16.0 / 14.2 | 14.5 / 17.6 | 16.7 / 18.2 | 20.7 / 16.9 |
| Inside the outlines | 25.0 / 24.5 | 26.2 / 25.6 | 22.3 / 22.3 | 22.1 / 22.6 | 28.3 / 19.4 |
| Sorting spread over time | 37.3 / 33.1 | 36.7 / 31.1 | 29.5 / 30.2 | 29.2 / 30.2 | 36.7 / 24.7 |

- The looks with strength by depth gain little or nothing: what is near, and would move most, holds still in them and is the plain scene anyway.
- In RuinsVista the first view is far from everything, and there walking makes no difference either way.
- With nothing but the following at work (`STILL`, `entry` 0), a second of walking at 5 m/s leaves 9.2 / 7.9 instead of 50.9 / 41.0 in DesertCamp.

How it works: where a turn takes a place depends on the camera's rotation alone and not on the distance, so `camera_turn.gd` has it exactly
as a 3 x 3 matrix, and `medium_enter.glsl`, which reads the old layer and writes the new one anyway, reads it there. So it costs nothing that
could be measured (0.1 ms at 1080p for the pass either way). A movement adds a vector times 1 / distance, which the medium takes from
`medium_depth.glsl`, for this frame and the one before. That costs about 0.1 to 0.25 ms at 1080p, and 24 bytes a cell where a look does not use
the depth already. The crawl needs a pass of its own, under 0.1 ms at 1080p and 0.1 to 0.4 at 4K for a turn, and
8 bytes a pixel. With `follow_moves` the whole effect took 0.6 to 0.7 ms more at 1080p, on a card that other programs were using too. A scroll carries what is left of a cell over to the next frame. `BEND` rounds all cells alike, with an
offset that changes evenly from frame to frame, so that a slow turn does not drift. Snakes and eddies go along, the eddies with turns only.

```
godot --path . --fixed-fps 60 -s res://Experiments/Medium/tools/turn_test.gd -- [--scene <name>] [--only <A,B>] [--part <i>/<n>] [--rate 30,90] [--axis pitch] [--moves] [--walk <m/s>] [--strafe <m/s>] [--rise <m/s>] [--shots <dir>]
```

After editing `Experiments/Medium/camera_turn.glslinc`, delete `.godot/imported/medium_*` and `pixel_crawl*`.

## Neural impostors

Each mesh drawn as one camera-facing quad whose shader evaluates a small network trained
on that mesh. Its code is in `Experiments/NeuralImpostor/`. The first step
renders the training dataset: every unique mesh of a scene, seen from 512 directions over
the whole sphere plus 32 held-out ones, as unshaded albedo with coverage (PNG), and
object-space normal and depth (EXR). It runs windowed:

```
godot --path . -s res://Experiments/NeuralImpostor/tools/render_dataset.gd -- res://Scenes/Baseline/PropShowcase/PropShowcase.tscn --under Props
python Experiments/NeuralImpostor/tools/check_dataset.py Experiments/NeuralImpostor/data --sheet
```

The dataset goes to `Experiments/NeuralImpostor/data/<mesh>/`, which Godot and git ignore.
It is regenerated, not committed. The header of `render_dataset.gd` gives the format: what
each file holds, and how a pixel maps to its ray. The checker needs `opencv-python` and
`numpy`.

The second step trains one small MLP per mesh (PyTorch with CUDA, about 2 minutes a mesh
on an RTX 3090) and exports its weights:

```
python Experiments/NeuralImpostor/train/train.py Experiments/NeuralImpostor/data [--only <mesh>]
```

For each mesh, `Experiments/NeuralImpostor/weights/<mesh>/` gets `weights.bin` (float RGBA
texels), `net.json` (architecture, layer layout, object frame, validation metrics) and
`ref_NNNN.png`, the network's own output for four held-out views, which the Godot shader
must reproduce. These are committed. Previews of each mesh go to
`data/_preview/<mesh>/`: `sheet.png` (ground truth beside prediction) and `orbit.png` (a
full orbit over both poles). The header of `train.py` gives the input encoding and the
weight layout.

Next, each mesh gets an occupancy texture: which rays can hit it at all. It is built from
the dataset, and the shader uses it to skip the network on empty rays:

```
python Experiments/NeuralImpostor/tools/build_occupancy.py Experiments/NeuralImpostor/data [--only <mesh>]
```

It writes `occupancy.png` into the mesh's weights folder: 16 x 16 octahedral direction
cells of 32 x 32 texels over the disc of `p`, 512 x 512 texels. It also adds
`"occupancy"` to `net.json`. The texture errs on the side of keeping rays: it is dilated
by how far a ray can drift within its direction cell. The builder fails a mesh if any
covered pixel of the dataset lands on an empty texel. It also prints the share of rays
inside the sphere that come out empty, and the share of the network's own coverage it
cuts (about 0). The header of `build_occupancy.py` gives the layout and the argument.

The third step draws them. `NeuralImpostor` (`neural_impostor.gd`, a `MeshInstance3D`)
takes a weights folder, and is given the transform of the mesh it stands in for. Its
quad turns to face the camera, and its shader (`neural_impostor.gdshader`) runs the
network on each pixel's ray. Godot then lights the predicted albedo, normal and depth:
any light lights it, it receives shadows, and it casts them from the light's rays.
`NeuralImpostor.weights_dir_for(mesh)` finds a mesh's folder.

```
godot --headless --path . -s res://Experiments/NeuralImpostor/tools/import_weights.gd
godot --path . -s res://Experiments/NeuralImpostor/tools/check_parity.gd -- [--only <mesh>] [--sheet <dir>]
godot --path . -s res://Experiments/NeuralImpostor/tools/impostor_test.gd -- orbit [--prop <name>]
godot --path . -s res://Experiments/NeuralImpostor/tools/impostor_test.gd -- bench
```

- `import_weights` saves each folder's weights as `weights.res`, a float texture the
  scenes reference, and its occupancy as `occupancy.res`. Run it again after training a
  mesh again or building its occupancy.
- `check_parity` renders every mesh unshaded from its four reference views and compares
  the result with `ref_NNNN.png`. It should differ by at most a few levels in 255.
- `impostor_test orbit` shows a PropShowcase prop beside its impostor in that scene's
  light, from 36 cameras. `bench` gives the GPU time of the impostors. Both write to
  `Screenshots/neural_impostor/`.

The network is evaluated by straight-line code in `net_eval.gdshaderinc`, which
`tools/gen_net_shader.py` generates for one architecture (64 wide, 3 hidden layers). The
rest of the shader is `neural_impostor_body.gdshaderinc`, shared by every architecture.
`neural_impostor_w32.gdshader` is the same shader for 32-wide nets, with
`net_eval_w32.gdshaderinc`. `NeuralImpostor` picks the shader by `net.json`'s width, from
its `SHADERS` table. To add another architecture, generate its net_eval
(`gen_net_shader.py --width N --out ...`), add a three-line shader that includes it and the
body, and add both to `SHADERS`.

The impostors are expensive. Each one runs the network (about 12k multiply-adds) for every
pixel inside its bounding sphere, and so do the depth prepass, each overlapping sphere and
each shadow cascade. Early depth testing cannot skip any of this work, because the shader
writes its own depth (but see "Conservative depth" below: it now can, for fragments
hidden behind nearer geometry). On an RTX 3090 at 1920x1080, one impostor filling the screen costs
about 10 ms. The 13 PropShowcase props cost 22-88 ms as impostors, against 1-2 ms as
meshes. The occupancy test brings that down to 15-49 ms, and 7.5 ms for one impostor at
full screen (`shader_bench.json`; `bench` also times each case with the test off). It
skips only the empty rays, so a prop that covers the screen still pays for the network on
every pixel it covers.

### 32-wide nets

`Experiments/NeuralImpostor/weights_w32/` holds the same 13 meshes trained with 3 hidden
layers of 32 instead of 64: about a third of the multiply-adds a pixel. Each folder's
`occupancy.png` is a copy of the 64-wide one, because it depends on the mesh, not on the
net. The 32-wide copy of PropShowcase is `Scenes/Experiments/NeuralImpostorW32/`, and its
captures are in `Screenshots/neural_impostor_w32/`.
`PropShowcase_64_vs_32.png` there shows each shot with 64-wide nets beside 32-wide ones.

```
python Experiments/NeuralImpostor/train/train.py Experiments/NeuralImpostor/data --width 32 --out Experiments/NeuralImpostor/weights_w32
godot --headless --path . -s res://Experiments/NeuralImpostor/tools/import_weights.gd -- res://Experiments/NeuralImpostor/weights_w32
godot --path . -s res://Experiments/NeuralImpostor/tools/check_parity.gd -- --root res://Experiments/NeuralImpostor/weights_w32
godot --path . -s res://Experiments/NeuralImpostor/tools/impostor_test.gd -- bench --weights res://Experiments/NeuralImpostor/weights_w32 --out res://Screenshots/neural_impostor_w32
godot --headless --path . -s res://Experiments/NeuralImpostor/tools/apply_impostors.gd -- --only PropShowcase --weights res://Experiments/NeuralImpostor/weights_w32 --out res://Scenes/Experiments/NeuralImpostorW32 --force
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/NeuralImpostorW32 --out res://Screenshots/neural_impostor_w32 --bench
```

They are 2.5-3.5 times as fast. In the same session, with both widths benched back to
back on a loaded desktop, the 13 impostors took 8.6 / 12.8 / 23.3 / 23.5 ms on shots A-D,
against 19.7 / 32.3 / 67.9 / 68.7 ms 64-wide. The BenchPath took 9.7 ms GPU against
33.5 ms. The 64-wide rerun is in `Screenshots/neural_impostor_w32/rerun_64/`. On average
they lose 0.046 IoU, 1.2 dB of albedo and 3 degrees of normal. From afar the two look
alike. Up close, the 32-wide nets round shapes off and merge detail: the bus becomes an
egg with one blue smear for its windows, the washing station's thin arch shrinks to a
horn, and its stripes turn into a green wash.

### Conservative depth and the depth prepass

The quad lies in the plane that touches the bounding sphere on the eye's side, not through
its centre, so every surface the network predicts is at or behind it. The shader also
clamps `DEPTH` to the quad's own depth, for the few rays where `tanh` puts a surface just
outside the sphere. When the eye is inside the sphere, or so close that the near plane
would cut the quad, the quad covers the whole view just past the near plane instead.

The impostor can then declare the fork's `render_mode depth_behind`: the depth it writes
only moves a fragment farther. The GPU then keeps early depth testing, and rejects the
impostor's fragments behind nearer geometry before the network runs.
`NeuralImpostor.conservative_depth` (on by default) adds the mode. Off draws the same
picture without early-Z. The mode works on Vulkan only; D3D12, the project's driver on
Windows, ignores it. So bench with `--rendering-driver vulkan`:

```
godot --path . --rendering-driver vulkan -s res://Experiments/NeuralImpostor/tools/impostor_test.gd -- bench [--weights <root>] [--no-prepass] --out <dir>
godot --path . --rendering-driver vulkan -s res://Experiments/NeuralImpostor/tools/check_parity.gd -- [--root <root>] [--no-conservative]
godot --path . --rendering-driver vulkan -s res://Experiments/NeuralImpostor/tools/close_range_test.gd -- <out.png>
```

`bench` now also times every impostor case without the mode
(`impostor_no_conservative_ms`). `--no-prepass` turns Godot's depth prepass off for the run.
`orbit` and `check_parity` take `--no-conservative`. `close_range_test` shows the barrel
from 3 radii down to inside its sphere, with the mode on (left) and off (right).

Results are on an RTX 3090 at 1920x1080 on Vulkan, in
`Screenshots/neural_impostor_convdepth/run{1,2}/<w64|w32>_<prepass|noprepass>/`. Each cell is
GPU ms with the mode / without it, measured in the same run. The two runs were made back
to back on a loaded desktop, and the absolute times drift by up to 40% from one to the
other:

| width | prepass | run | full screen | A | B | C | D |
|---|---|---|---|---|---|---|---|
| 64 | on | 1 | 7.0 / 7.1 | 14.6 / 15.2 | 25.6 / 25.9 | 74.5 / 76.1 | 47.2 / 52.4 |
| 64 | on | 2 | 9.8 / 9.9 | 20.0 / 20.5 | 34.0 / 34.2 | 102.5 / 104.4 | 67.0 / 73.1 |
| 64 | off | 1 | 4.4 / 4.0 | 10.1 / 10.7 | 20.3 / 24.0 | 53.1 / 53.2 | 37.4 / 37.3 |
| 64 | off | 2 | 6.4 / 6.7 | 13.5 / 14.9 | 26.1 / 26.6 | 58.4 / 59.2 | 40.7 / 41.6 |
| 32 | on | 1 | 4.0 / 3.2 | 6.4 / 6.5 | 11.0 / 10.9 | 27.3 / 34.1 | 19.1 / 20.6 |
| 32 | on | 2 | 4.6 / 4.6 | 8.8 / 9.0 | 13.4 / 13.4 | 33.0 / 33.3 | 21.1 / 23.7 |
| 32 | off | 1 | 2.7 / 2.6 | 4.6 / 5.2 | 9.6 / 10.3 | 20.2 / 20.7 | 14.7 / 14.8 |
| 32 | off | 2 | 2.9 / 3.2 | 5.9 / 6.1 | 9.7 / 9.8 | 19.4 / 20.4 | 14.2 / 14.3 |

- **The mode wins little here.** Shot D, where impostors stand behind each other, gains
  7-11% with the prepass on. The other shots gain 0-4%, within the noise. Rejection only
  happens where the impostor's front plane is behind geometry already in the depth buffer.
  In PropShowcase the props stand apart, so few impostor pixels are hidden. Most of the
  cost is visible pixels and shadow maps, which the mode cannot touch. It is never worse
  beyond the noise, so it stays on.
- **The prepass is the bigger cost.** Turning it off cuts the 64-wide impostors by 20-43%
  (shot C: 74.5 to 53.1 ms in run 1, 102.5 to 58.4 ms in run 2; full screen 7.0 to 4.4 ms).
  It cuts the 32-wide ones by 13-41% (shot C: 27.3 to 20.2 ms in run 1). With the prepass on, every
  visible impostor fragment runs the network in the prepass and again in the colour pass.
- `check_parity` matches with the mode on and off, on both widths (at most 1 level, at most
  0.024% coverage mismatch). `orbit` images with the mode on and off differ by less than
  two runs without it differ from each other.

### Impostors outside the depth prepass

The fork's `render_mode depth_prepass_disabled` takes an opaque material out of the
Forward+ depth prepass. The material then writes its depth in the colour pass, testing
LESS_OR_EQUAL there instead of EQUAL. The rest of the scene keeps the prepass. The
impostor's network then runs once per covered pixel instead of twice. With `depth_behind`
the impostor still tests early against everything the prepass drew.
`NeuralImpostor.depth_prepass` adds the mode when it is off, and **off is the default**.

The tools draw the impostors in the prepass unless told otherwise, so their times compare
with the runs above. `impostor_test.gd orbit` and `check_parity.gd` take
`--impostor-no-prepass` and `--no-prepass` respectively. `bench` times every impostor case
both ways in the same run (`impostor_no_prepass_ms`). It also saves each PropShowcase shot
both ways, `propshowcase_<shot>.png` and `propshowcase_<shot>_no_prepass.png`.

```
godot --path . --rendering-driver vulkan -s res://Experiments/NeuralImpostor/tools/impostor_test.gd -- bench [--weights <root>] [--no-prepass] --out <dir>
godot --path . --rendering-driver vulkan -s res://Experiments/NeuralImpostor/tools/impostor_test.gd -- orbit --impostor-no-prepass --out <dir>
godot --path . --rendering-driver vulkan -s res://Experiments/NeuralImpostor/tools/check_parity.gd -- [--root <root>] --no-prepass
```

Results are on an RTX 3090 at 1920x1080 on Vulkan, in
`Screenshots/neural_impostor_noprepass/<w64|w32>_<prepass|noprepass>/`. Each cell is GPU
ms with the impostors in the prepass / out of it, in the same run. The "whole scene off"
rows are separate runs with `--no-prepass`, with nothing in the prepass, so both of their
cases time the same thing. Their two numbers show the noise, up to 20% here (shot D):

| width | prepass | full screen | A | B | C | D |
|---|---|---|---|---|---|---|
| 64 | on | 6.9 / 4.2 | 14.9 / 10.4 | 26.2 / 20.9 | 71.8 / 44.2 | 45.9 / 34.7 |
| 64 | whole scene off | 5.9 / 5.5 | 15.1 / 15.2 | 23.6 / 22.9 | 51.7 / 51.1 | 35.7 / 44.0 |
| 32 | on | 3.9 / 2.9 | 7.8 / 5.1 | 11.1 / 10.6 | 29.2 / 16.6 | 19.7 / 12.5 |
| 32 | whole scene off | 2.4 / 2.9 | 5.3 / 5.4 | 8.9 / 9.5 | 20.0 / 20.2 | 12.7 / 13.8 |

- **Leaving only the impostors out saves as much as turning the prepass off everywhere.**
  The 64-wide impostors take 20-39% less (shot C 71.8 to 44.2 ms), and the 32-wide ones
  25-43% (shot C 29.2 to 16.6 ms). The exception is the 32-wide shot B, at 4%, within the
  noise. The rest of the scene keeps its prepass, and with it its SSAO, SSR and early-Z.
- **The cost: SSAO does not see the impostors.** They are missing from the prepass's
  depth and normal-roughness buffers. They receive no ambient occlusion, so their creases
  and undersides come out a little lighter. They cast none onto the ground, so they lose
  the soft contact darkening at their base. SSR and SSIL would miss them the same way.
  - Only the impostors and the ground beneath them change. In
    `ssao_shot_D.png` (in the prepass, out of it, difference x6), the bright outlines in
    the sky are the clouds, which drift between any two frames. The two images of a
    "whole scene off" run differ there just as much.
  - `orbit_close_compare.png` shows the barrel. Its inside is lighter, and so is the sand
    where it touches the ground. Real shadows from the sun and the point light are
    unchanged: shadow maps are separate passes.
  - Over all 36 orbit views, 0.1% of pixels differ by more than 8 levels, at most 35.
- `check_parity` matches out of the prepass on both widths: at most 1 level, and at most
  0.024% of pixels whose coverage differs.
- The mode only acts in Forward+; Mobile and Compatibility ignore it. Scenes whose look
  depends on SSAO around the props can set `depth_prepass = true` on their impostors. The
  captures in `Screenshots/neural_impostor/` were made in the prepass, before this change.

The fourth step stands the impostors in for the meshes of a copy of a scene, and captures
it like the baseline:

```
godot --headless --path . -s res://Experiments/NeuralImpostor/tools/apply_impostors.gd -- --only PropShowcase [--report] [--force]
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/NeuralImpostor --out res://Screenshots/neural_impostor --bench
```

`apply_impostors` copies the scene into `Scenes/Experiments/NeuralImpostor/<Scene>/`, and
beside every `MeshInstance3D` whose mesh has weights adds a `NeuralImpostor`
(`<mesh>_Impostor`) with the same transform, and hides the mesh. The prefabs stay
instances, marked editable in the copy. Meshes without weights stay as meshes, and the
tool lists them. `--report` only lists which meshes of each scene have weights. Only
PropShowcase is trained in full; the other scenes share a few of its meshes, but most of
theirs have no weights yet.

### The whole pipeline, in order

```
godot --path . -s res://Experiments/NeuralImpostor/tools/render_dataset.gd -- res://Scenes/Baseline/PropShowcase/PropShowcase.tscn --under Props
python Experiments/NeuralImpostor/train/train.py Experiments/NeuralImpostor/data
python Experiments/NeuralImpostor/tools/build_occupancy.py Experiments/NeuralImpostor/data
godot --headless --path . -s res://Experiments/NeuralImpostor/tools/import_weights.gd
godot --headless --path . -s res://Experiments/NeuralImpostor/tools/apply_impostors.gd -- --only PropShowcase --force
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/NeuralImpostor --out res://Screenshots/neural_impostor --bench
```

### Network variants

This is a sweep for looks, not fidelity. Each variant changes how the network reads its
ray, what it computes with, or what else it is given, to see which distortions look
interesting. Three props are trained per variant: the barrel, the skull and the bird. Each
is drawn in PropShowcase's light from the same six shots, one row per variant, in
`Screenshots/neural_impostor_variants/`.

`train/variants.py` defines the variants. It is one table, which `train.py` and
`gen_net_shader.py` both read:

| variant | what changes |
|---|---|
| `silu`, `abs` | the hidden activation |
| `tri` | a triangle wave of period 2 as the activation: every neuron folds its input |
| `quant` | relu rounded down to steps of 1/4, trained through the rounding (straight-through gradient) |
| `sine` | SIREN: `sin` activations, `sin(30 x)` on the first layer, on the raw ray with no Fourier features |
| `hifreq`, `lofreq`, `viewfreq` | 10 position octaves; 1 position octave and none of `d`; 6 direction octaves |
| `twoplane` | the ray as its hits on the planes z = -1 and z = +1 (a light-field parametrisation), clamped to [-3, 3], and `d.z` |
| `spherical` | `d` as (theta, phi), `p` in a frame turned with `d` about y; phi jumps behind the object, a seam |
| `tiny` | 16 wide, 6 hidden layers deep |
| `extra` | one more input `e`: in training the ray is turned by `e * 0.5` rad about y, so the net learns the mesh turned by `e` |

Two more are drawn from the base nets in `weights/` with only the shader changed:
`warp` scales every Fourier frequency by `1 + 0.3 sin(0.7 t)`, and `rquant` rounds the
hidden activations down to steps of 0.5 (`quant_step`) at render time only.

The extra input `e` comes from `extra_source`, a uniform of the variant's net_eval: 0 is
time (`sin(extra_speed * TIME)`), 1 is the instance's `extra_seed` (an instance uniform), and
2 is the world position, in bands (`sin(extra_freq * dot(world, ...) + extra_speed * TIME)`).
In each case `e` is multiplied by `extra_gain`, 2 by default. Past 1 the net extrapolates
beyond any turn it learned. A first try gave `e` no meaning in training, so the extra input
was pure noise there. The net learned to zero its weights: even `e = 100` changed 1-2% of the
output.

```
python Experiments/NeuralImpostor/train/train.py Experiments/NeuralImpostor/data --variant <name> --only <mesh,...>
python Experiments/NeuralImpostor/tools/gen_net_shader.py --all-variants
godot --path . -s res://Experiments/NeuralImpostor/tools/check_parity.gd -- --root res://Experiments/NeuralImpostor/weights_variants/<name>
godot --path . -s res://Experiments/NeuralImpostor/tools/variant_gallery.gd -- [--props a,b] [--looks a,b]
python Experiments/NeuralImpostor/tools/variant_sheet.py
```

- `train.py --variant` writes to `weights_variants/<name>/<mesh>/`, and its previews to
  `data/_preview_variants/`. `net.json` records `variant`, `encoding_kind` and `extra`.
  The export check runs every variant's packed weights against the model. For `quant`,
  at most 1% of rays may differ, because a pre-activation on a step boundary rounds either
  way.
- `gen_net_shader.py --variant <name>` (or `--all-variants`) writes
  `variants/<name>/net_eval.gdshaderinc` and a shader that includes it and the shared body.
  Its NET_ARCH line adds `variant`, `encoding`, `extra` and, for the render-only variants,
  `render`. Without `--variant` the generator's output is byte for byte what it was.
- `NeuralImpostor` draws a `net.json` that names a variant with that variant's shader,
  and checks it against the shader's NET_ARCH line. Its `variant` property overrides the
  shader, for `warp` and `rquant` on the base nets.
- `variant_gallery` renders each look of each prop: the prop itself (`mesh`), `base`, the
  trained variants, `extra_time`, `extra_world`, `warp` and `rquant`. The output goes to
  `data/_gallery/`. Looks that move with time also get 6 frames 1.5 s apart. The
  occupancy test is off for every look, so a variant may draw where the mesh has nothing.
- `variant_sheet` writes `gallery_<prop>.jpg` (a labelled row per look),
  `time_<prop>.jpg` (the moving looks over time), `overview.jpg` (the close shot of every
  look for the three props) and `metrics.md` (IoU, PSNR and the rest from `net.json`, as a
  side note).

What they look like (`overview.jpg`, close shots):

- **The trained variants mostly look like the base net.** Each is fitted to the same views
  of the same mesh, so a different activation or encoding mostly lands on the same smooth,
  rounded fit. The differences are small:
  - `silu` is a little cleaner;
  - `abs` and `tri` are lumpier;
  - `sine` and `lofreq` are softer, like soap;
  - `hifreq` and `viewfreq` streak the barrel's bands;
  - `quant` frays every edge into grain.
- **Some trained variants do lose the shape.**
  - `tiny` (2.4k parameters) turns each prop into a clay blob: the barrel is a plain pot.
  - `twoplane` smears the skull into a ghost of its own back, because a two-plane ray
    barely tells front from back (IoU 0.44-0.64).
  - `spherical`'s seam shows as a jump in the orbit (x14-x91), not in these shots.
- **The strong distortions come from driving a trained net outside what it was trained on,
  at render time.**
  - `rquant` shatters every prop into flakes, like foliage or a broken mosaic: the barrel
    becomes a bush.
  - `extra_world` gives the parts of a prop different turns: the barrel opens up, the
    skull melts sideways, the bird becomes a lopsided blob.
  - `extra_time` sways the whole prop back and forth, deforming it at the ends of its swing.
  - `warp` makes the prop swell and shrink as the frequencies drift (`time_*.jpg`).

The trained activations and encodings give less than expected. Changing the shader is
cheap and gives far more, as does an input the net learned a meaning for and is then fed
past it. The validation metrics are in `metrics.md`. All variants but `twoplane` and
`tiny` stay within about 0.05 IoU and 2 dB of the base net.

Every trained variant passes `check_parity`. For `quant` the check counts the pixels that
jump a whole step, at most 0.24% of a view, instead of the largest difference.

### Vertex/pixel split

The network is split in two. The quad is drawn as a grid of n x n cells. A **vertex net**
runs once per grid vertex, on that vertex's ray, and gives K values. The GPU interpolates
them across each triangle of the grid, and a much smaller **pixel net** turns them, with
the pixel's own ray, into the usual 8 outputs. The vertex net has train.py's encoding and
2 hidden layers of 64. The pixel net sees the K values, `d`, `p` and one octave of sin/cos
of `p`, and has 2 hidden layers of 16: 704 multiply-adds a pixel for n16_k8, against 4096
for the 32-wide nets and 12288 for the 64-wide ones. This is a look first, not a cut: what
matters is the distortion the interpolation gives.

The two nets are trained together, through the interpolation. For each pixel's ray,
`train_vnet.py` finds the grid cell and the triangle of it the pixel lies in, runs the
vertex net on the triangle's three corner rays, blends the outputs barycentrically, as the
GPU does, and runs the pixel net on the result. The grid has to sit where training put it,
so the shader lays the quad along the object frame's axes for the direction to the eye,
the axes of `render_dataset.gd`'s cameras: right = cross(up0, d), up0 = +y, or +z near
the poles. So the grid turns with the object, not with the camera's roll. Each cell is
split along the diagonal from its (-x, -y) corner to its (+x, +y) corner, the order of
Godot's `PlaneMesh` indices (`primitive_meshes.cpp`). The dataset's views are orthographic,
so the parity check matches training exactly. The game's camera is perspective: near it,
a vertex's ray is no longer on the training grid, and what the pixel net gets drifts from
what it learned.

`train/vnet.py` names a configuration by its tokens: `n` cells a side, `k` values handed
over (4, 8 or 12: up to three vec4 varyings), `p` and `l` the pixel net's width and
layers, `f` its octaves of `p`. `n16_k8` is the default.

```
python Experiments/NeuralImpostor/train/train_vnet.py Experiments/NeuralImpostor/data --config n16_k8[,n8_k4,...] [--only <mesh,...>]
python Experiments/NeuralImpostor/tools/gen_net_shader.py --vnet n16_k8[,n8_k4,...]
godot --headless --path . -s res://Experiments/NeuralImpostor/tools/import_weights.gd -- res://Experiments/NeuralImpostor/weights_vnet/n16_k8
godot --path . --rendering-driver vulkan -s res://Experiments/NeuralImpostor/tools/check_parity.gd -- --root res://Experiments/NeuralImpostor/weights_vnet/n16_k8
```

- `train_vnet.py` writes `weights_vnet/<config>/<mesh>/`: one `weights.bin` with both
  nets (the pixel net from the row after the vertex net's), `net.json` with `vnet`,
  `vertex_layout`, `pixel_layout` and `pixel_base`, the reference views through the grid,
  and the mesh's `occupancy.png`, copied from `weights/<mesh>/` (it depends on the
  dataset, not on the net). Previews go to `data/_preview_vnet/<config>/`.
- `gen_net_shader.py --vnet` writes `vnet/<shader>/`, one folder per configuration but
  `n`, which does not change the code (`vnet/k8_p16_l2_f1/` serves n8_k8, n16_k8 and
  n32_k8). It defines `NET_VNET`; the shared body then lays the quad along the object
  frame, runs `eval_vnet` in `vertex()` into three vec4 varyings, and `eval_pnet` in
  `fragment()`. Without `--vnet` the generator's output is byte for byte what it was.
- `NeuralImpostor` draws a `net.json` with `vnet` by its shader, on a `QuadMesh`
  subdivided n - 1 times each way, after checking it against the shader's NET_ARCH line.
  `grid_cells` draws it on another grid than it was trained on.
- `variant_gallery.gd` takes looks `vnet_<config>`, `vnet_<config>@<n>` (drawn on n
  cells) and `w32`; `variant_sheet.py --looks ... --out ...` puts them together.

What was trained and captured:

- **The sweep, on the barrel**: nine configurations at 6000 steps, in
  `weights_vnet_sweep/<config>/`. Their row of six shots each, beside the base and
  32-wide nets, is in `Screenshots/neural_impostor_vnet/sweep_barrel/`, with `metrics.md`.
- **n16_k8 on all 13 meshes** (15000 steps, as the other nets) in `weights_vnet/n16_k8/`,
  drawn in the PropShowcase copy `Scenes/Experiments/NeuralImpostorVnet/`. Its captures
  are in `Screenshots/neural_impostor_vnet/PropShowcase/`, and
  `PropShowcase_64_32_vnet.jpg` puts each shot beside the 64- and 32-wide ones. The
  barrel's orbit is in `orbit/`.
- **n8_k4 on the barrel, skull and bird**, in `weights_vnet/n8_k4/`, for the gallery:
  `gallery_<prop>.jpg` and `overview.jpg` hold `base`, `w32`, the two configs, and each
  drawn on other grids (`@2`, `@4`, `@8`, `@64` for n16_k8, `@2` and `@32` for n8_k4).

```
python Experiments/NeuralImpostor/train/train_vnet.py Experiments/NeuralImpostor/data --only EA04_Prop_Barrel_01a_EA04_Prop_Barrel_01a --steps 6000 --out Experiments/NeuralImpostor/weights_vnet_sweep --config n16_k8,n16_k4,n16_k12,n8_k4,n8_k8,n32_k8,n32_k12,n16_k8_p32,n16_k8_f0
godot --path . -s res://Experiments/NeuralImpostor/tools/variant_gallery.gd -- --props EA04_Prop_Barrel_01a --vnet-root res://Experiments/NeuralImpostor/weights_vnet_sweep --out res://Experiments/NeuralImpostor/data/_gallery_vnet_sweep --looks base,w32,vnet_n8_k4,...
python Experiments/NeuralImpostor/tools/variant_sheet.py --frames Experiments/NeuralImpostor/data/_gallery_vnet_sweep --vnet-root Experiments/NeuralImpostor/weights_vnet_sweep --props EA04_Prop_Barrel_01a --out Screenshots/neural_impostor_vnet/sweep_barrel --looks base,w32,vnet_n8_k4,...
python Experiments/NeuralImpostor/train/train_vnet.py Experiments/NeuralImpostor/data --config n16_k8
godot --headless --path . -s res://Experiments/NeuralImpostor/tools/apply_impostors.gd -- --only PropShowcase --weights res://Experiments/NeuralImpostor/weights_vnet/n16_k8 --out res://Scenes/Experiments/NeuralImpostorVnet --force
godot --path . --rendering-driver vulkan res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/NeuralImpostorVnet --out res://Screenshots/neural_impostor_vnet
godot --path . --rendering-driver vulkan -s res://Experiments/NeuralImpostor/tools/impostor_test.gd -- bench --weights res://Experiments/NeuralImpostor/weights_vnet/n16_k8 --out <dir>
```

**What it looks like.** Every configuration trades the base net's detail for a soft,
clay-like body. What sets it apart from the 32-wide nets is the outline and the patches:
- **Edges run straight.** Silhouettes and colour boundaries are runs of straight edges
  with sharp corners, and dark patches come out as triangles and wedges. Where the 32-wide
  net melts the washing station's arch into a horn, n16_k8 keeps a squared-off frame
  (`PropShowcase_64_32_vnet.jpg`, shot B).
- **Close up, boundaries are hatched.** Along the bus's windows and patches runs a fine
  sawtooth (shot C), where the small pixel net switches between what neighbouring cells
  handed it.
- **The grid's size sets how faceted it is.** n8 grids give lumpy, faceted props: the
  barrel's hole turns into a pentagon in n8_k4's preview. n32 grids come close to the base
  net. K (4 to 12 values) and a wider pixel net change the fidelity a little and the look
  hardly at all.
- **The strongest looks come from a grid other than the one trained on**, as with the
  network variants: driving the net outside what it learned.
  - **Fewer cells** cut a prop into a few flat facets. On 2 cells (8 triangles) every
    prop becomes a flat-shaded, low-poly gem: the bird is a dark crystal, the skull a pale
    shard. On 4 cells it is chunky origami, and the barrel breaks into curved shards like a
    broken pot.
  - **More cells** than trained on (n8_k4 drawn on 32) shred the outline into ragged,
    torn-paper edges and crumbly texture.
  - Drawn on 64 cells, n16_k8 looks like itself: past the trained size the grid only
    samples the same smooth vertex output more finely.
- **Perspective drifts it.** Close to the camera the vertex rays leave the training grid;
  the bus in shot C is lumpier than in its orthographic previews. The grid turns with the
  direction to the eye, so moving around a prop may shift its facets from frame to frame.
  train_vnet's orbit jump (the largest change between neighbouring frames of an orbit,
  against the median) is x1.3-2.1 for n16_k8, no worse than the base nets' x1.2-2.3; a
  sheet of still frames cannot show it either way. Within 8 degrees of straight up or down
  the grid's frame switches from +y to +z, as the dataset's cameras do, so the facets
  jump there (by construction; not captured).

**Fidelity**, `val` over the 13 meshes (IoU / albedo dB / normal degrees / depth): 64-wide
0.884 / 30.1 / 13.6 / 0.038, 32-wide 0.838 / 29.0 / 16.6 / 0.054, n16_k8 0.866 / 28.9 /
16.6 / 0.049. On the barrel the sweep spans IoU 0.81 (n8_k4) to 0.86 (n32_k8): the grid
matters more than K or the pixel net's width.

**Cost.** GPU ms of PropShowcase's 13 impostors on an RTX 3090 at 1920x1080, Vulkan, with
the impostors in the prepass / out of it (`impostor_test bench`), 32-wide and n16_k8 run
back to back, twice. Other jobs were using the GPU, so the runs differ by up to 30%; the
JSONs are in `Screenshots/neural_impostor_vnet/bench/run{1,2}/`. The full-screen column is
one barrel filling the screen, minus the empty frame:

| net | run | full screen | A | B | C | D |
|---|---|---|---|---|---|---|
| 32 wide | 1 | 2.1 / 2.1 | 6.8 / 6.6 | 13.5 / 16.5 | 42.6 / 21.8 | 27.5 / 15.5 |
| n16_k8 | 1 | 0.6 / 0.1 | 4.2 / 4.0 | 5.4 / 3.9 | 10.0 / 6.6 | 6.5 / 5.9 |
| 32 wide | 2 | 3.5 / 1.5 | 10.1 / 7.8 | 15.7 / 12.2 | 38.1 / 26.2 | 23.7 / 19.3 |
| n16_k8 | 2 | 0.6 / 0.6 | 4.3 / 4.0 | 4.7 / 4.2 | 9.3 / 7.3 | 7.0 / 5.3 |

The split is 2.5-4 times as fast as the 32-wide nets on shots B-D, and close to the
meshes themselves (2-3.4 ms in the same runs). The vertex net is 8192 multiply-adds, two
thirds of the 64-wide net, but only for 289 vertices an impostor; the pixel net is 704. The
32-wide row of the noprepass section above (7.8 / 11.1 / 29.2 / 19.7 ms in the prepass)
was taken on a quieter GPU, so compare within these runs.

Every trained net, all 13 of n16_k8, the three of n8_k4 and the sweep's, passes
`check_parity` at 1 level in 255. The check does see the grid: drawn with each cell split
along the other diagonal, 15-18% of the bus's covered pixels differ by more than 4 levels.

#### Vertex offsets

A config with the token `o1` (`n16_k8_o1`, `n8_k4_o1`) also lets the vertex net move each
vertex in the quad's plane, so the grid bends. Its last two outputs `r` give the offset
`0.2 * tanh(r)` along (right, up), in units of the quad's half-size: up to 1.6 cells of an
n16 grid, 0.8 of an n8 grid. The border vertices stay put, so the bent grid still covers
the whole quad. The vertex net runs on the undisplaced vertex's ray. The fragment's ray is
then the true one at the displaced point, so the pixel net needs no change. The offset
takes 2 more outputs, so `k` may be 4 or 8 with offsets, not 12. The shader folder is
`vnet/<shader>_o1/` (`k8_p16_l2_f1_o1`). It defines `NET_VNET_OFFSET` and
`uniform float offset_gain`, which scales the offsets at render time: 1 as trained, 0 the
flat grid, more or negative for distortions. `NeuralImpostor.offset_gain` sets it.

**Training.** A pixel of a bent grid no longer knows its cell, so `train_vnet.py` samples
the grid's own parameter space instead of pixels:
- A step takes 64 train views (`--views`), runs the vertex net once on every vertex of
  each, and draws points in the triangles, half of them in cells the view's mesh covers.
- A point lands where the bent triangle puts it, and reads its target from the view's
  images there with `grid_sample`, so the loss reaches the offsets.
- Each point counts for its triangle's screen area over its rest area, so the loss still
  stands for the screen. Without that, the net could shrink the cells over the hard parts.
- Triangles smaller than a tenth of their rest area, or folded over, are penalised
  (`--fold 10`, `--fold-eps 0.1`).
- `--sil` adds a pull of the vertices near the outline (within 2 cells) onto it, from a
  distance transform of each view's alpha edge.

The offsets start at zero, from the flat grid. The metrics, the previews and the reference
views rasterise the bent grid as the GPU draws it (`VNet.render_bent`: each pixel takes
the first triangle in the mesh's order that covers it). `check_parity` therefore holds as
before: n16_k8_o1 and n8_k4_o1 pass at 1 level in 255 on all three meshes, identity and
moved. A step costs about what the base's does, 15000 steps in 4.5 minutes a mesh. The
preview folder also gets `grid.png`: the held-out views with the bent grid drawn over the
prediction and over the mesh.

```
python Experiments/NeuralImpostor/train/train_vnet.py Experiments/NeuralImpostor/data --config n16_k8_o1,n8_k4_o1 --only <barrel,skull,bird>
python Experiments/NeuralImpostor/train/train_vnet.py Experiments/NeuralImpostor/data --config n16_k8_o1 --only EA04_Prop_Barrel_01a_EA04_Prop_Barrel_01a --sil 1 --out Experiments/NeuralImpostor/weights_vnet_sweep/sil1
python Experiments/NeuralImpostor/tools/gen_net_shader.py --vnet n16_k8_o1,n8_k4_o1
godot --path . --rendering-driver vulkan -s res://Experiments/NeuralImpostor/tools/check_parity.gd -- --root res://Experiments/NeuralImpostor/weights_vnet/n16_k8_o1
godot --path . -s res://Experiments/NeuralImpostor/tools/variant_gallery.gd -- --out res://Experiments/NeuralImpostor/data/_gallery_vnet_offset --looks vnet_n16_k8,vnet_n16_k8_o1~0,vnet_n16_k8_o1,vnet_n16_k8_o1~2,vnet_n16_k8_o1~4,vnet_n16_k8_o1~-1,vnet_n16_k8+grid,vnet_n16_k8_o1+grid,...
python Experiments/NeuralImpostor/tools/variant_sheet.py --frames Experiments/NeuralImpostor/data/_gallery_vnet_offset --label-width 330 --looks ... --out Screenshots/neural_impostor_vnet/offset
```

`variant_gallery.gd` takes two more suffixes on a `vnet_<config>` look, after `@<n>`:
- `~<gain>` draws the offsets times that gain;
- `+grid` draws the grid's cells over the impostor (the body's `grid_lines` and `grid_n`
  uniforms, for any vnet shader), so the bending shows.

What is in `Screenshots/neural_impostor_vnet/offset/`:
- `gallery_<prop>.jpg` and `overview.jpg`: the barrel, skull and bird. Each has the base
  n16_k8, n16_k8_o1 at gains 0, 1, 2, 4 and -1, both with their cells drawn, then n8_k4
  against n8_k4_o1 at gains 1 and 3.
- `grid_barrel_n16_k8_o1.png` and `grid_skull_n8_k4_o1.png`: the training previews of the
  bent grid.
- `sil_sweep/`: the barrel at `--sil` 0, 0.1 and 1 (at gain 1, with cells, at gain 4), and
  `grid_barrel_sil1.png`.

**What it does.** The grid learns to run its edges along the outline. In `grid.png` the
barrel's sides and the rim of its hole are traced by bent cell edges, where the flat grid
cut across them with its staircase of triangles. That is the gain in IoU:

| mesh | n16_k8 | n16_k8_o1 | n8_k4 | n8_k4_o1 |
|---|---|---|---|---|
| barrel | 0.855 / 18.3 | 0.883 / 18.8 | 0.814 / 17.6 | 0.865 / 17.9 |
| skull | 0.827 / 25.5 | 0.856 / 25.5 | 0.786 / 25.5 | 0.818 / 25.5 |
| bird | 0.888 / 16.4 | 0.914 / 17.4 | 0.853 / 15.3 | 0.909 / 15.3 |

(IoU / albedo dB, `val`; normals improve a little and depth is mixed, `metrics.md`.) With
offsets, n8_k4 comes close to the flat n16_k8 on silhouettes.

The offsets are large: 1.3-1.4 cells on average for n16 (out of 1.6 along each axis), and
n8's sit at their cap (0.8-1.1 cells). Under 0.05% of the held-out views' triangles fold.
The vertices away from the mesh move too, where the loss does not care: harmless, since
nothing is drawn there, but it is what `offset_gain` exaggerates.

**The look:**
- **Gain 1** is close to the flat grid's look, its outlines a little tighter and truer.
- **Gain 0** is the offset-trained features on the flat grid: lumpier than the base, its
  outline swollen (the bird's body most of all).
- **Gain 2** grows fins and sharp torn flaps out of the outline (the barrel's close shot).
- **Gain 4** breaks a prop into a few folded shards. The barrel becomes a crumpled, winged
  shape, the bird a thin sliver, and the skull nearly folds away to nothing.
- **Gain -1** inflates it, a rounded balloon.
- **n8_k4_o1 at gain 3** chips the skull into floating flakes.
- **With `--sil`** the cells crowd into concentric rings along the outline, and the empty
  cells outside fan out in a starburst (`sil_sweep/grid_barrel_sil1.png`). In the render
  it is a little softer: IoU 0.876 at 0.1 and at 1, against 0.883 without. The default
  stays 0.

**Caveats:**
- The orbit jump is higher for the skull (x3.3 for n16_k8_o1, x5.0 for n8_k4_o1, against
  x1.7 and x2.1). The offsets change with the view, and a fold opening or closing between
  neighbouring frames shows as a jump. The barrel and bird are at x1.9-2.3, as the base.
- Close to a perspective camera the vertex rays leave the training grid, as for the base,
  and the offsets carry that drift into the outline. Inside the bounding sphere (the
  near-plane cover) the offsets are off.
- Overlapping (folded) triangles are drawn in whatever order the GPU's depth test leaves
  them at equal depth. `render_bent` takes the first, so with a fold the parity check could
  differ there. None of the checked views had one.

**Cost.** Offsets add 2 outputs to the vertex net, 128 multiply-adds a vertex, about 37k
an impostor at n16: nothing next to the pixel net. One barrel filling the screen at
1920x1080 on the RTX 3090 (`impostor_test bench`, `offset/bench/run{1,2}/`), impostor minus
empty frame: n16_k8 0.5 and -0.2 ms, n16_k8_o1 0.8 and 0.7 ms. Other jobs were on the GPU,
and the empty frame itself ranged from 0.9 to 2.7 ms, so the runs show no difference beyond
the noise. Only 3 meshes have o1 nets, so the bench's PropShowcase shots are not
comparable, and were not kept.

## Gaussian splats

Scenes, or their objects, drawn as clouds of 3D Gaussian splats. The renderer is GDGS
(`addons/gdgs/`, vendored with a few local patches, MIT). Its compute backend projects the splats every
frame, radix-sorts them on the GPU by tile and depth, blends them tile by tile, and
composites the result over the frame through a `CompositorEffect`, tested against the
scene's depth. So meshes hide splats and splats hide meshes, and it works inside the
capture tool's SubViewport. The editor plugin is **not** enabled, and nothing depends on
it. It would add an importer for splat files, gizmos, and editor panels for relighting
and collision. Our code is in `Experiments/GaussianSplat/`.

- `GaussianSplat` (`gaussian_splat.gd`, a `Node3D`) draws a splat file (`source_path`: a
  standard 3DGS `.ply`, `.splat`, `.sog` or `.compressed.ply`) in its own local space.
  - Pass `set_canonical()` a GDGS canonical dictionary instead, for generated clouds.
  - `y_down_source` turns upright files in COLMAP's y-down convention.
  - `size_scale` and `opacity_scale` scale every splat; `max_splats` keeps every n-th one.
  - The file is decoded at run time in GDScript (about 5 s for a million splats). The
    decode is cached for the session.
- The splats only show when the scene's WorldEnvironment has GDGS's
  `GaussianCompositorEffect` in its Compositor. Add it in code with
  `GaussianSplat.add_effect(env)`, or in a saved copy with the `add_splat_effect` tool
  below.
- `SplatClouds` (`splat_clouds.gd`) makes test clouds: `nested_spheres` (a translucent
  striped shell round an opaque ball, which shows sorting errors) and `box_volume` (for
  timing). Its `set_color` writes an sRGB colour as the degree-0 SH term.
- The splat colours are sRGB, as in 3DGS. GDGS converts them to linear before
  compositing, which runs before glow and tonemapping. The splats are unlit: what is
  baked into their colour is what shows.
- Splat files go in `Experiments/GaussianSplat/data/`, which Godot and git ignore.

```
python Experiments/GaussianSplat/tools/fetch_sample.py
godot --path . -s res://Experiments/GaussianSplat/tools/splat_test.gd -- look
godot --path . -s res://Experiments/GaussianSplat/tools/splat_test.gd -- bench
godot --headless --path . -s res://Experiments/GaussianSplat/tools/add_splat_effect.gd -- <copy.tscn> [--splat <file> --at x,y,z [--y-down]]
```

- `fetch_sample` downloads GDGS's sample, a bonsai of 271k splats, as `data/demo.sog`.
- `splat_test look` puts the test spheres (half sunk into the ground and pushed into a
  barrel) and the sample into PropShowcase's light. It writes an orbit, a fine orbit one
  degree a frame (for popping), a close frame and an occlusion frame to
  `Screenshots/gaussian_splat/`.
- `splat_test bench` times 100k, 500k and 1M splats filling a 1920x1080 frame
  (`renderer_bench.json`). On an RTX 3090 they cost 0.6, 1.2 and 1.9 ms over the empty
  frame.
- `add_splat_effect` readies a copy made with `Tools/copy_scene.gd` for splats, and can
  place a `GaussianSplat` in it. The copy then captures like any other.

### Splats from meshes

`Scenes/Experiments/GaussianSplat/PropShowcase/` is PropShowcase with every prop drawn as
splats made from its mesh. The ground and the sky stay meshes.

```
godot --path . -s res://Experiments/GaussianSplat/tools/mesh_to_splats.gd -- res://Scenes/Baseline/PropShowcase/PropShowcase.tscn --under Props
godot --headless --path . -s res://Experiments/GaussianSplat/tools/apply_splats.gd -- [--force]
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/GaussianSplat --out res://Screenshots/gaussian_splat --bench
```

- `mesh_to_splats` (run windowed: a headless run has no mesh data) writes one `.ply` per
  unique mesh, in the mesh's object space, to `data/meshes/<Scene>/`, with a
  `manifest.json` naming the nodes each file stands in for. The `.ply` files are ignored
  (80 MB for PropShowcase), so run it before opening the copy; it takes about 4 s.
  - Each mesh is sampled area-uniformly, `--density` splats per m² (default 4000), at most
    `--cap` per mesh (default 300k; a larger mesh is sampled more sparsely).
  - Each sample is one flat Gaussian in its triangle's plane, sized to the sample spacing
    (`--size`, `--thin`).
  - Its colour is the albedo texel at its UV times the material colour (and the vertex
    colour where the material uses it). Texels an alpha scissor would cut are dropped.
  - The splats are unlit, so the scene's sun (N·L) and ambient colour are baked into the
    colour, in linear light. `--flat` stores plain albedo instead. `--shadows` bakes
    the sun's shadows too (see below). `--report` lists meshes, materials and areas only.
- `apply_splats` copies the manifest's scene, hides each listed mesh, and puts a
  `GaussianSplat` named `<mesh>_Splats` beside it with the same transform. It adds the
  compositor effect too.
- `apply_splats --mesh-shadows` keeps each replaced mesh as a shadow caster only, instead
  of hiding it, so the props cast onto the ground. Such a mesh writes no depth to the main
  pass, so it hides no splats and needs no bias.
- At the defaults PropShowcase has 1.19M splats. The tower (753 m²) and the bus (170 m²)
  hit the cap; everything else is at 4000/m². Stills and `bench.json` are in
  `Screenshots/gaussian_splat/`.
- Density sweep (density and cap scaled together; Shot_B_Raft and the bench in
  `Screenshots/gaussian_splat_d<factor>/`), RTX 3090, 1920x1080, bench path GPU time:

  | Density | Splats | GPU ms | Look |
  | --- | --- | --- | --- |
  | baseline meshes | - | 1.86 | - |
  | 0.25x (1000/m²) | 0.30M | 2.29 | soft, lumpy edges; the sampling pattern shows as diagonal rows |
  | 1x (4000/m²) | 1.19M | 4.16 | close; fine scaly texture and ragged edges up close |
  | 4x (16000/m²) | 4.76M | 11.14 | hard to tell from the mesh, but loading takes minutes (GDScript decode) |

### Splat shadows

The splat copy alone has no shadows: the meshes are hidden, so nothing casts onto the
ground, and the baked light is only N·L. There are two remedies, and they combine:

```
godot --path . -s res://Experiments/GaussianSplat/tools/mesh_to_splats.gd -- res://Scenes/Baseline/PropShowcase/PropShowcase.tscn --under Props --shadows --out res://Experiments/GaussianSplat/data/meshes_shadowed/PropShowcase
godot --headless --path . -s res://Experiments/GaussianSplat/tools/apply_splats.gd -- --out res://Scenes/Experiments/GaussianSplatShadowMesh --mesh-shadows
godot --headless --path . -s res://Experiments/GaussianSplat/tools/apply_splats.gd -- --data res://Experiments/GaussianSplat/data/meshes_shadowed/PropShowcase --out res://Scenes/Experiments/GaussianSplatShadowBaked
godot --headless --path . -s res://Experiments/GaussianSplat/tools/apply_splats.gd -- --data res://Experiments/GaussianSplat/data/meshes_shadowed/PropShowcase --out res://Scenes/Experiments/GaussianSplatShadowBoth --mesh-shadows
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/GaussianSplatShadow<Variant> --out res://Screenshots/gaussian_splat_shadows/<variant> --bench
python Experiments/GaussianSplat/tools/shadow_sheet.py . Shot_B_Raft Screenshots/gaussian_splat_shadows/compare_Shot_B_Raft.png 0.4
```

- **Mesh shadows** (`apply_splats --mesh-shadows`): the hidden meshes stay in the shadow
  maps (`SHADOWS_ONLY`), so the ground gets the baseline's shadows exactly. The splats
  themselves receive none, as they are unlit.
- **Baked shadows** (`mesh_to_splats --shadows`): every shadow-casting mesh of the scene
  (the ground too) gets a Jolt trimesh collider, and each sunlit sample casts a ray
  towards the sun from `--shadow-bias` (default 1 cm) off its face; a hit leaves only the
  ambient. Every node gets its own file, as the light now depends on position. For
  PropShowcase: 622k rays, 36.6% blocked, 5.2 s in all (4 s without). Alpha-scissored
  meshes would shadow as solid triangles.
- **Both** is the closest to the baseline. Sheets of the five (baseline, plain, mesh,
  baked, both) per shot: `Screenshots/gaussian_splat_shadows/compare_<Shot>.png`.
- GPU time on the bench path, RTX 3090, 1920x1080: mesh 3.70 ms, baked 3.71 ms, both
  3.75 ms, against 4.16 ms for the plain copy, an earlier run (the bench varies by about
  ±1 ms between runs). So the shadow pass adds nothing measurable. The baseline is 1.86 ms.

### Splat looks

A `SplatStyle` (`splat_style.gd`, a Resource) restyles every splat of a scene. Set it as
the `style` of the scene's `GaussianCompositorEffect` (a local patch of GDGS). The
shaders apply it every frame, so it can be tuned live in the editor, with no new splat
file. The defaults change nothing, and with no style the output matches upstream GDGS
(checked: it differs from an unpatched capture by no more than two unpatched runs
differ from each other).

- **Size:** `size_scale`, and a floor and a ceiling on each screen axis's sigma in pixels
  (`min_pixels`, `max_pixels`). `opacity_scale`.
- **Count:** `keep_fraction` draws a fixed hashed subset. With `compensate`, the kept
  splats grow by 1/sqrt(fraction) so the surface stays covered.
- **Anisotropy:** `KEEP` (stretched by `elongation`), `ROUND` (same screen area),
  `SCREEN` (strokes at `stroke_angle` on screen), or `SURFACE` (strokes along world up laid
  into each splat's plane, turned by `stroke_angle`; flat tops fall back to world x). In
  the stroke modes, `elongation` sets the stroke's length to width ratio, at equal area.
- **Colour:** `color_mode` SH / DEPTH (cold to warm over `depth_near`..`depth_far`) /
  NORMAL (view space), blended by `color_mix`. Then `saturation`, `hue_jitter` (per
  splat), `palette` (nearest of up to 8 sRGB colours), and `levels` per channel.
- **Kernel:** `GAUSSIAN`, `DISC` (hard edge at 2 sigma), or `RING` (the outer `ring_width`
  of the disc).

Large splats ask for more sort-buffer room than GDGS reserves (10 tile entries a splat on
average). The overflow guard (a local patch) drops what does not fit, so a look that grows
splats a lot should also thin them with `keep_fraction`, as `blobs` does.

```
godot --path . -s res://Experiments/GaussianSplat/tools/mesh_to_splats.gd -- res://Scenes/Baseline/Blockout/Blockout.tscn --exclude Ground --density 400 --cap 100000
godot --headless --path . -s res://Experiments/GaussianSplat/tools/apply_splats.gd -- --data res://Experiments/GaussianSplat/data/meshes/Blockout [--force]
godot --path . res://Experiments/GaussianSplat/tools/capture_looks.tscn -- --scenes res://Scenes/Experiments/GaussianSplat [--looks a,b]
python Experiments/GaussianSplat/tools/contact_sheet.py PropShowcase Shot_B_Raft
godot --headless --path . -s res://Experiments/GaussianSplat/tools/apply_look.gd -- <copy.tscn> <look.tres | none>
```

- The presets are in `Experiments/GaussianSplat/looks/`; each one's
  `metadata/description` says what it does.
- `Scenes/Experiments/GaussianSplat/Blockout/` is Blockout as splats: every block but the
  ground, at 400 splats/m² (1.65M splats; the blocks are large). Run the first two
  commands before opening it. Grove is not converted: its EZ-Tree trees use
  ShaderMaterials, which `mesh_to_splats` draws grey, with their leaves uncut.
- `capture_looks` loads each scene once and switches the looks between shots. It writes
  `Screenshots/gaussian_splat_<look>/<Scene>/<Shot>.png`, plus each shot's GPU time
  (noisy: about ±1 ms between identical runs) in `Screenshots/gaussian_splat_looks.json`.
  With `--looks none`, it captures with no style.
- `contact_sheet` lays one shot of the baseline, the plain splats and every look side by
  side: `Screenshots/gaussian_splat_looks_<Scene>_<Shot>.png`.
- `apply_look` sets a preset on a saved copy, so that it opens with that look in the
  editor.
- The unstyled Blockout stills are in `Screenshots/gaussian_splat/Blockout/`.

### Trained splats

`Scenes/Experiments/GaussianSplatTrained/PropShowcase/` is PropShowcase drawn entirely as
splats trained with gsplat (nerfstudio) from renders of the baseline scene. Every mesh is
hidden, the ground included, and one `GaussianSplat` at the identity stands in for them.
Only the sky stays, as it is the environment's background. The poses are known, so no
COLMAP is needed, and the seed points come from depth renders, not from structure from
motion.

```
godot --path . -s res://Experiments/GaussianSplat/tools/render_views.gd -- res://Scenes/Baseline/PropShowcase/PropShowcase.tscn
python Experiments/GaussianSplat/train/train_splats.py Experiments/GaussianSplat/data/views/PropShowcase
godot --headless --path . -s res://Experiments/GaussianSplat/tools/apply_trained.gd -- PropShowcase [--force]
godot --path . -s res://Experiments/GaussianSplat/tools/render_views.gd -- --replay Experiments/GaussianSplat/data/views/PropShowcase/transforms.json res://Scenes/Experiments/GaussianSplatTrained/PropShowcase/PropShowcase.tscn --out Experiments/GaussianSplat/data/replay/PropShowcase
python Experiments/GaussianSplat/train/compare_views.py Experiments/GaussianSplat/data/views/PropShowcase Experiments/GaussianSplat/data/replay/PropShowcase --json Screenshots/gaussian_splat_trained/godot_psnr.json --sheet Screenshots/gaussian_splat_trained/heldout.png
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/GaussianSplatTrained --out res://Screenshots/gaussian_splat_trained --bench
```

- **`render_views`** (windowed, about 75 s) renders 527 cameras at 1280x720 into
  `data/views/<Scene>/` (830 MB, ignored):
  - 160 on shells round the objects, 60 along the BenchPath, 8 round each object, and 200
    near the ground. Every 10th camera is held out for validation. The scene's `Shot_*`
    cameras are rendered too, but never trained on.
  - Per camera it writes four images: the final frame (`images/`), the same frame before
    tonemapping (`linear/`, EXR), the sky alone (`sky/`), and, for every 4th camera,
    depth (`depth/`).
  - It also writes a `transforms.json` in the nerfstudio convention: camera to world in
    OpenGL axes, in the scene's own y-up world.
  - The script's header gives the details. `--replay` renders a scene from the cameras of
    an existing `transforms.json`.
- **What is fitted.** GDGS composites splats before tonemapping and glow. It blends their
  sRGB-encoded colours, converts the result to linear, and lays it over the frame, which is
  the sky here.
  - Each training step does the same over the view's sky render, and compares the result
    with the linear frame.
  - The comparison is made after the scene's ACES tonemapper (its exposure and white, as
    in Godot's shader) and sRGB, with 0.8 L1 + 0.2 (1 - SSIM).
  - The trainer's evaluation culls splats as GDGS does: a splat whose centre lies off
    screen by more than 20% is not drawn. gsplat would draw it, and a large ground splat
    just beside a low camera projects to a smear over the whole frame.
  - Training draws those smears all the same (`--gdgs-cull` culls them). The smears
    penalise large ground splats near low cameras, and that keeps GDGS's low views clear.
    With the cull in training, the trainer's held-out PSNR rose 1.3 dB, but in Godot it
    fell 0.8 dB, and up to 8 dB on the lowest views.
  - No camera is placed below the ground. One that was saw through the one-sided ground
    plane, and taught the ground's splats to be transparent.
  - No camera stands inside a mesh's box either: an object's, or a large one's (over
    `--max-object`) that is not flat, such as a terrain piece. RuinsVista's 300 m mesas
    held low cameras, whose frames showed their dark undersides and trained splats up to
    866 m across.
- **Training** uses gsplat's default strategy (3DGS clone, split and prune), 30k steps,
  SH degree 1, in a frame normalised to the cameras.
  - Its MCMC strategy is there (`--strategy mcmc`) but fails on these views. Each splat is
    out of view most of the time, so the opacity regulariser fades it, relocation then
    grows it, and the held-out PSNR falls after about 2k steps.
  - The output goes to `data/trained/<Scene>/`: `splats.ply` (standard 3DGS), `metrics.json`
    and `preview/`. The trainer's header gives the details.
- **`compare_views`** measures the copy end to end in Godot, through GDGS, tonemapping and
  glow: PSNR and SSIM of the replayed held-out and shot frames against the reference
  frames.

Results (RTX 3090):

| | |
| --- | --- |
| Splats | 644k (seeded from 300k depth points), `splats.ply` 64 MB |
| Training | 25 min for 30k steps (1509 s of GPU time in the steps, 43 s to load the views), peak 6.1 GB |
| Held-out views (52), trainer | PSNR 32.04 dB, SSIM 0.977 |
| Held-out views (52), in Godot | PSNR 30.00 dB, SSIM 0.969 (worst view 24.4 dB, a camera 0.2 m above the ground) |
| Shot captures against the baseline captures, 1920x1080 (A / B / C / D) | 33.5 / 31.9 / 29.5 / 27.7 dB |
| Training views (every 10th), trainer | PSNR 35.3 dB |
| Bench path GPU time | 5.18 ms (baseline meshes 1.86 ms; 1.19M mesh-made splats 4.16 ms) |

- `Screenshots/gaussian_splat_trained/` holds the stills and `bench.json`. It also has
  `baseline_vs_trained.png` (baseline left, splats right), `heldout.png` (reference
  above, Godot below), `godot_psnr.json` (per frame) and `train_metrics.json` (the
  trainer's `metrics.json`).
- Unlike the mesh-made splats, the trained ones carry the scene's shadows, ambient
  occlusion and the far ground out to the horizon.
- They lose fine detail: the bus's windows and tyres, thin edges, the shadow edges. Close
  to the ground the sand gets a faint blotchy texture. The lowest views (cameras 0.2 m up)
  are the worst, at 24-27 dB.
- The trainer scores 2-3 dB above Godot on the same views. It compares linear frames
  through the tonemapper, with no glow and no MSAA; Godot compares final frames.
- The `.ply` is not committed. Run the first three commands before opening the copy.

#### RuinsVista

`Scenes/Experiments/GaussianSplatTrained/RuinsVista/` is the same for RuinsVista: the fort,
rocks and cacti spread over about 430 x 480 m, far mesas, and cloud meshes 55-90 m up,
all one `GaussianSplat`. The commands are those above with `RuinsVista`, but for
`render_views` and the trainer:

```
godot --path . -s res://Experiments/GaussianSplat/tools/render_views.gd -- res://Scenes/Baseline/RuinsVista/RuinsVista.tscn --shell 180 --shells 0.25,0.5,0.9 --path 80 --prop 2 --low 240
python Experiments/GaussianSplat/train/train_splats.py Experiments/GaussianSplat/data/views/RuinsVista --seeds 500000
```

- **Camera layout.** The object box spans 430 x 480 m, so the default shells (0.55, 0.85
  and 1.3 times its half-diagonal of 321 m) stand 180-420 m out. That is too far for the
  fort, which is 50 m across at the centre. `--shells 0.25,0.5,0.9` brings them to
  80-290 m.
  - The scene has 111 objects (90 of them rocks and cacti), so `--prop 2` instead of 8
    keeps the view count at 696. The trainer holds every view on the GPU in half floats
    (11 MB a view at 1280x720).
  - The four smaller clouds are objects too (under 100 m) and get prop cameras of their
    own. The cloud ring is not.
- 696 views (1.5 GB) took 100 s.
- Training with the defaults (30k steps) grows only to 648k splats: densification stops
  at 15k steps.

| | |
| --- | --- |
| Splats | 648k (seeded from 500k depth points), `splats.ply` 64 MB |
| Training | 32 min for 30k steps (1905 s of GPU time, 60 s to load the views), peak 7.9 GB |
| Held-out views (69), trainer | PSNR 27.20 dB, SSIM 0.965 |
| Held-out views (69), in Godot | PSNR 26.95 dB, SSIM 0.960 (path 33.5, shell 28.3, low 26.0, prop 24.3 dB; worst 15.6 dB, a low camera) |
| Shot captures against the baseline captures, 1920x1080 (A / B / C / D) | 32.9 / 27.0 / 28.2 / 32.4 dB |
| Training views (every 10th), trainer | PSNR 32.2 dB |
| Bench path GPU time | 4.42 ms (baseline meshes 1.84 ms) |

- The files are in `Screenshots/gaussian_splat_trained/`: the stills in `RuinsVista/`,
  `RuinsVista_baseline_vs_trained.png`, `RuinsVista_heldout.png`,
  `RuinsVista_godot_psnr.json`, `RuinsVista_train_metrics.json`, and a `RuinsVista`
  entry in `bench.json`.
- The wide shots hold up (A and D, 32-33 dB): the fort's silhouette, the clouds, the far
  mesas and the horizon.
- Close up they fall apart (B, at the gate, 27 dB). The shaded wall smears, and the grey
  rocks smudge where they meet the sand.
- Colour drifts over the large flat areas: the sand takes a faint pink or green tint, and
  the grey rocks a purple one, which SH degree 1 fits as view-dependent colour.
- Thin things fade: cacti, and the cracks in the walls.
- Held-out views score 5 dB below the training views, against 3 dB for PropShowcase.
  Most cameras see the 400 m of scene from far away, so each surface is seen by few of
  them.

#### Installing gsplat

No prebuilt gsplat wheel matches Python 3.14 with torch 2.9.1+cu130, so it is built from
source. What worked on this machine (Visual Studio 18 with the MSVC 14.44 toolset, CUDA
13.1, RTX 3090):

```
python -m pip install ninja jaxtyping rich
curl -L -o gsplat-1.5.3.tar.gz https://files.pythonhosted.org/packages/6d/94/a0963873708223385ac926112dc3e40ab08297784ac53d95309b4cb5a801/gsplat-1.5.3.tar.gz
Experiments\GaussianSplat\train\gsplat_env.bat python -m pip install --no-build-isolation --no-deps gsplat-1.5.3.tar.gz
python -c "import gsplat.csrc"
```

(The tarball is gsplat 1.5.3's source distribution on PyPI.)

- `gsplat_env.bat` sets up the build environment, then runs the command:
  - it loads MSVC 14.44 (`vcvars64.bat -vcvars_ver=14.44`);
  - it points `CUDA_HOME` at CUDA 13.1, whose major version matches torch's cu130 (the 12.0
    on PATH does not);
  - it builds for the 3090's architecture only (`TORCH_CUDA_ARCH_LIST=8.6`).
- The build takes about half an hour. The extension is `gsplat/csrc.pyd` in the user
  site-packages.
- `--no-build-isolation` lets the build see the installed torch. Without it, pip cannot
  even read the package's requirements.
- **JIT does not work.** gsplat's own wheel (`py3-none-any`) compiles its CUDA code the
  first time it is imported. On Windows that compile fails, because gsplat passes the GCC
  flag `-Wno-attributes` to `cl` (error D8021). The source build's `setup.py` handles
  Windows, so build from source instead.
- The trainer then needs only `python`, with `numpy`, `opencv-python` and `torch`.

## Neural splats

The neural impostors and the splats combined: each mesh drawn as one Gaussian splat
whose shader runs a small network, as the impostor's quad does, refined into more splats,
each with its own network, as the camera nears. Its code is in `Experiments/NeuralSplat/`.
It starts from the impostors' dataset (`Experiments/NeuralImpostor/data/`, see above).

The first step builds each mesh's tree of splats:

```
python Experiments/NeuralSplat/tools/build_tree.py [--only <mesh>] [--sheet]
```

- The root is one splat for the whole mesh. Each node splits its part of the surface in
  four by k-means. Three levels by default: 1 + 4 + 16 splats; `--levels` and `--branch`
  change that.
- A node's splat is the smallest ellipsoid holding its part of the surface, read as the
  3-sigma ellipsoid of a Gaussian. It is tighter than the bounding sphere the impostor
  uses: 0.1 to 0.67 of its volume for the PropShowcase props.
- A surface point belongs to the child whose centroid is nearest among its siblings',
  level by level from the root. `tools/splat_tree.py` holds that rule, and every tool
  that labels points uses it.
- It writes `Experiments/NeuralSplat/weights/<mesh>/tree.json`, which is committed. The
  headers of `build_tree.py` and `splat_tree.py` give its fields and the splat's
  whitened frame. `--sheet` draws the tree to
  `Experiments/NeuralSplat/data/_preview/<mesh>/tree.png`.

The second step renders each node's training views. These are the impostor dataset's
images, framed on the node's sphere:

```
godot --path . -s res://Experiments/NeuralImpostor/tools/render_dataset.gd -- res://Scenes/Baseline/PropShowcase/PropShowcase.tscn --under Props --trees res://Experiments/NeuralSplat/weights
python Experiments/NeuralSplat/tools/check_tree.py [--only <mesh>] [--sheet]
```

- The views go to `Experiments/NeuralSplat/data/<mesh>/node_NN/`, which Godot and git
  ignore. The root's views are the impostor dataset itself.
- Each node gets 256 + 16 views at 192 px (`--node-views`, `--node-val`, `--node-size`).
  The whole mesh is drawn, so other parts can stand in front of the node's own.
- This takes about 3 minutes and 1 GB per mesh: about 40 minutes and 12 GB for the 13
  props.
- `check_tree` finds whose part each covered pixel's surface point is. It reports each
  node's own share, overall and among the rays that cross its splat. It fails a mesh if
  an own pixel lies more than 2% outside its splat (`--tol`). That happens on a few
  edge-on slivers, which the root's 256 px views sample more coarsely than a node's
  closer views do. `--sheet` writes `nodes.png`: a view of every node, its own pixels
  tinted and its splat outlined.
- Within a leaf's splat, only about a third of the covered rays (14-72%) hit its own
  part. The rest hit neighbouring parts, so they are trained as empty.

The third step trains a network for every node, all the nodes of a mesh at once (PyTorch
with CUDA, about 5 minutes a mesh on the RTX 3090, half of it reading the views):

```
python Experiments/NeuralSplat/train/train_splats.py [--only <mesh>]
python Experiments/NeuralImpostor/tools/gen_net_shader.py --row-base --out Experiments/NeuralSplat/net_eval_rows.gdshaderinc
```

- Each node's network is the impostor's (56 inputs, 3 x 64 ReLU, 8 outputs), with its
  encoding, loss and weight layout imported from the impostor's `train.py`. It sees the
  ray in the node's whitened frame, where the splat is the unit sphere, and learns only
  the rays that cross its splat. A ray whose first hit lies in another node's part is
  trained as empty.
- The nets of a mesh form one batched MLP. Each step takes 4096 rays from every node
  (`--batch`), half of them from its own hits. 15000 steps.
- It writes into the mesh's weights folder, next to `tree.json`:
  - `weights.bin`, one float RGBA texture, 256 texels a row, holding every node's
    network. Each node starts on a new row, 13 rows a node.
  - `tree.json`, with each node's `row`, its held-out metrics and its reference views
    added, plus `net` (level 0's architecture and layout), `net_levels` (each level's)
    and `levels_val`.
  - `ref_NN_VVVV.png`: node NN's output on two of its held-out views, for checking the
    Godot shader against.
- Running `build_tree.py` again rewrites `tree.json` and drops all of this, so train
  again after it.
- `levels.png` in `Experiments/NeuralSplat/data/_preview/<mesh>/` puts the levels side
  by side. Each row is a held-out view: three of the whole mesh, then three close-ups
  framed on deepest-level nodes. The columns are the ground truth, the impostor's single
  network, and the mesh drawn from each level's splats (nearest hit wins), albedo then
  normals. The log prints the same comparison as numbers.
- `net_eval_rows.gdshaderinc` is the impostor's `net_eval`, with one more argument,
  `int row_base`, added to every weight fetch's row. One shader can then read any
  node's network from the mesh's one texture.

The fourth step draws them. `NeuralSplat` (`neural_splat.gd`, a `Node3D`) takes a mesh's
weights folder, and is given the transform of the mesh it stands in for. It makes one quad
per tree node. Its shader (`neural_splat.gdshader`) puts each quad over its splat's
silhouette and runs that node's network on each pixel's ray. Godot then lights the
predicted albedo, normal and depth, as it does for the impostor.
`NeuralSplat.weights_dir_for(mesh)` finds a mesh's folder.

```
godot --headless --path . -s res://Experiments/NeuralSplat/tools/import_weights.gd
godot --path . -s res://Experiments/NeuralSplat/tools/check_parity.gd -- [--only <mesh>] [--sheet]
godot --path . -s res://Experiments/NeuralSplat/tools/splat_test.gd -- orbit|dolly|bench|seams [--prop <name>[,<name>...]]
```

- **The cut.** Every frame, from the root down, a node gives way to its children while
  its splat's projected diameter exceeds `split_px` (216 px, a fifth of a 1080 px view).
  Over the band above it (`fade_band`, 25% of `split_px`), the node and its children
  are both drawn, cross-faded by a screen-space dither. Each pixel draws one level or
  the other, with no blending and no sorting. The shadow pass uses the camera's cut.
  `force_level` draws one level everywhere, and `debug_level` tints each splat by its
  level and outlines it.
- **Godot's `visibility_range` fade is not used.** It is set by distance, the same for
  every camera and resolution. Its fade also goes through the instance's transparency,
  which moves the splat into the alpha-blended pass.
- **Per node, instance uniforms:** the whitening matrix, the node's texture row and its
  dither range. One material per mesh serves every node and every instance, or two
  when the leaves have a smaller network (see "Smaller leaf networks").
- **The quad is exact.** In the whitened frame, the eye's tangent cone touches the unit
  sphere along a circle. The parallelogram around that circle, mapped back to the
  mesh's space, projects onto the silhouette. When the camera is inside a splat, or
  nearly so, the quad covers the whole view instead.
- **Cracks.** Along the border between sibling splats, both networks often say "empty".
  That leaves cracks: 0.3-0.75% of the mesh's inside at level 2. Below the root, the
  shader counts a pixel as covered when the alpha logit exceeds -`coverage_bias`
  (default 2), not 0. That closes nearly all of them (0.02% left). The cost is a
  silhouette 2-3% wider at level 2 and 4-6% at level 1 (`splat_test seams`,
  `seams.json`).
- `import_weights` saves each folder's `weights.bin` as `weights.res`.
- `check_parity` renders every node alone, unshaded, from its two reference views,
  with `coverage_bias` 0. It should differ from `ref_NN_VVVV.png` by at most a few
  levels in 255. All 1092 views of the 13 props differ by 1 at most.
- `splat_test` writes to `Screenshots/neural_splat/`. Its modes:
  - `orbit` shows a prop beside its splats.
  - `dolly` moves the camera from far away to the prop's surface, and logs the cut and
    the change from frame to frame of the splats and of the mesh. A pop would show as
    a change well above the mesh's where the cut changes; none does.
  - `bench` times one prop at full screen with each level forced, the automatic cut
    and the impostor.
  - `seams` measures the cracks.

At full screen on the RTX 3090 (`splat_bench.json`), a whole prop drawn as its root
splat costs about what its impostor does. The barrel takes 7.9 ms against 8.8 ms, and
the bus 11.6 ms against 12.4 ms. The washing station is the exception: 20.8 ms against
14.4 ms, since its root ellipsoid is mostly empty and the impostor skips empty rays.
Fully refined, the 16 leaves cost about twice as much on the solid props (15.5 ms,
25.6 ms). Their ellipsoids overlap, and every one runs its network on each pixel it
covers. On the sparse washing station they cost less (11.7 ms). By the training's own
figures (`levels_val`), level 2 is closer to the mesh than the impostor: on the barrel,
coverage IoU 0.95 against 0.87, and albedo PSNR 24.5 against 19.8 dB. Up close, surface
detail still melts, since each leaf's network is trained on 192 px views.

The fifth step stands the splats in for the meshes of a copy of a scene, and captures it
like the baseline:

```
godot --headless --path . -s res://Experiments/NeuralSplat/tools/apply_splats.gd -- --only PropShowcase [--report] [--force]
godot --headless --path . -s res://Experiments/NeuralSplat/tools/apply_splats.gd -- --only PropShowcase --debug-level --out res://Scenes/Experiments/NeuralSplatLevels [--force]
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/NeuralSplat --out res://Screenshots/neural_splat --bench
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/NeuralSplatLevels --out res://Screenshots/neural_splat_levels
python Experiments/NeuralSplat/tools/side_by_side.py PropShowcase baseline=Screenshots/baseline impostor=Screenshots/neural_impostor splat=Screenshots/neural_splat levels=Screenshots/neural_splat_levels --out Screenshots/neural_splat/PropShowcase_side_by_side.png --width 480
```

- `apply_splats` works as `apply_impostors` does. It copies the scene into
  `Scenes/Experiments/NeuralSplat/<Scene>/`, adds a `NeuralSplat` (`<mesh>_Splat`)
  beside every `MeshInstance3D` whose mesh has a trained tree, and hides the mesh.
  `--debug-level` sets `debug_level` on every splat of the copy; give it its own `--out`.
  It refuses to replace a copy without `--force`.
- `side_by_side.py` puts the captures of several runs side by side, a row a shot.
  `PropShowcase_side_by_side.png` has the baseline, the impostors, the splats and the
  splats tinted by level (red root, green level 1, blue leaves).

On PropShowcase the splats keep what the single network melts: the bus's headlights,
bumper, wheels and window frames, the washing station's separate boards and its arch,
the tower's broken top. The costs are a screen-door stipple where a splat is fading
between levels, the borders between splats showing as faint creases on flat panels, and
some smearing where a leaf's network runs out of detail (the washing station's base, the
bus's roof rack). The cut follows screen size: in the overview, the tower is already
drawn as leaves and the bus and rocks as level 1, while the small props stay roots.

Along PropShowcase's BenchPath (RTX 3090, 1920x1080, GPU ms, `bench.json`; two runs each,
the same session):

| | baseline | impostors (with occupancy) | neural splats |
|---|---|---|---|
| avg GPU ms | 1.9-2.6 | 32.2 | 56.9-72.0 |
| p99 frame ms | 4-9 | 48 | 236-259 |

The splats cost about twice what the impostors do, as the full-screen bench predicted:
up close the leaves overlap and each runs its network over its whole ellipsoid, with no
occupancy test. The p99 spikes (4 fps at the 1% low) were not traced frame by frame. They
are most likely where the path passes nearest a large prop and its 16 leaves fill the
screen, which is the full-screen bench's worst case.

### Early-out networks and the depth prepass

Two attempts to bring level 2 down to the impostor's cost, after the per-node occupancy
textures (`tools/build_occupancy.py`) cut 13-42% of it:

```
python Experiments/NeuralSplat/train/train_earlyout.py [--only <mesh>] [--width 16] [--layers 2] [--recall 0.999]
python Experiments/NeuralImpostor/tools/gen_net_shader.py --row-base --width 16 --layers 2 --freqs 4 --dir-freqs 1 --outputs 4 --func eval_early --sampler early_weights --out Experiments/NeuralSplat/early_eval_rows.gdshaderinc
godot --headless --path . -s res://Experiments/NeuralSplat/tools/import_weights.gd
godot --path . -s res://Experiments/NeuralSplat/tools/check_parity.gd -- --early [--occupancy]
godot --path . -s res://Experiments/NeuralSplat/tools/splat_test.gd -- bench [--no-prepass] --out <dir>
```

- **Early-out networks.** `train_earlyout.py` gives every node a small network, 2 x 16
  on a cheaper encoding (36 inputs, not 56), that predicts the alpha only. It is distilled
  from the node's full network, on random rays that pass the node's occupancy test, so
  neither the dataset nor a new training is needed. Its cut is set so that it keeps
  99.9% of the rays the full network covers (at `coverage_bias` 2). It writes `early.bin`
  and `tree.json`'s `early`. With `use_early_out` (off by default), the shader runs it
  after the occupancy test and discards the rays it rejects before the full network runs.
  It is about 7% of the full network's multiply-adds.
- What it finds: at level 2, 41% of the rays that pass the occupancy test come out empty.
  The early-out removes 23% of those on the barrel and 37% on the bus, so 9-15% of the
  rays. Those rays lie along the thin, dilated slivers around the visible surface, where
  a small network is least sure. Wider nets remove more, but cost as much more: 2 x 32
  removes 42% of the empty rays on the barrel at 24% of the full network's cost.
  `check_parity --early` passes on both meshes, with occupancy on or off (coverage
  mismatch at most 0.04%).
- **The network runs twice per pixel.** With Godot's depth prepass on (the default), the
  prepass runs the full fragment shader, network included, for every opaque material.
  The opaque colour pass then tests depth for equality, but the shader writes `DEPTH`, so
  the GPU cannot test before the fragment shader: every fragment that passes the
  occupancy test runs the network again. `splat_test bench --no-prepass` turns the
  prepass off for the run.

At full screen on the RTX 3090 (GPU ms; `Screenshots/neural_splat/bench_prepass/` and
`bench_noprepass/`; each pair of columns from the same run, since the bus's absolute
times drifted by up to a third from one run to the next):

| prepass | prop | impostor | L2 | L2 + early-out | L2, no occupancy |
|---|---|---|---|---|---|
| on | barrel | 8.1 | 11.3 | 12.4 | 15.2 |
| on | bus | 12.1 | 19.4 | 18.0 | 29.9 |
| off | barrel | 6.9 | 9.8 | 9.6 | 12.8 |
| off | bus | 8.8 | 11.7 | 11.0 | 17.1 |

The early-out moves level 2 by -7% to +9%: about what it costs, as the multiply-add count
predicts. On a GPU a discard only saves time where a whole warp of pixels discards, and
these rays are scattered along the edges. Turning the prepass off saves 14-40% on level 2,
but the impostor (which writes `DEPTH` too) gains about as much. Neither brings level 2
down to the impostor. That would take each leaf's own network to cost less, since the
leaves overlap.

### Smaller leaf networks

Neither the early-out nor the prepass made level 2 cheap, because the leaves overlap:
about 1.5-2 leaf networks still run per covered pixel. So the leaves get a smaller
network instead. A leaf sees a small part of the mesh, in 192 px views, and needs less
than the root's 3 x 64.

```
python Experiments/NeuralSplat/train/train_splats.py --level-arch 64x3,64x3,32x3 [--only <mesh>]
python Experiments/NeuralImpostor/tools/gen_net_shader.py --row-base --width 32 --layers 3 --out Experiments/NeuralSplat/net_eval_leaf.gdshaderinc
godot --headless --path . -s res://Experiments/NeuralSplat/tools/import_weights.gd
godot --path . -s res://Experiments/NeuralSplat/tools/check_parity.gd
godot --path . -s res://Experiments/NeuralSplat/tools/splat_test.gd -- bench [--no-prepass] [--root <weights root>] --out <dir>
```

- **`--level-arch`** gives each level its own width x layers, and optionally fewer
  frequencies (`32x2/4`). It is a comma-separated list, one entry per level, and the last
  entry repeats for deeper levels. Left empty, every level gets `--width` x `--layers`,
  as before. The trainer batches the nodes of each architecture together.
- **`tree.json`** keeps `net` as level 0's network, with the texture's size. `net_levels`
  gives each level's architecture, layout and rows per node. Trees trained before have no
  `net_levels`, and every level reads `net`. `splat_tree.node_net` gives a node's
  network, and `train_earlyout.py` and `build_occupancy.py` read it from there.
- **The shader.** `net_eval_leaf.gdshaderinc` is generated like `net_eval_rows`, with the
  same function and sampler names. `NeuralSplat` matches each level's network against
  the two includes. It draws the levels that match the leaf include with their own
  material, whose shader includes that file in place of `net_eval_rows`. That makes two
  materials per mesh, and no branch in the shader. It is generated for 3 x 32 now. The
  committed weights still use 3 x 64 everywhere, so their leaves use `net_eval_rows`.
- **`splat_test --root`** reads the weights folders from another root, so trainings can
  be compared without replacing the committed ones.
- `check_parity` passes with 3 x 32 leaves on the barrel and the bus (168 views, 1 level
  in 255 at most), and with 2 x 32 leaves on 4 frequencies on the bus.

Tested on the barrel and the bus, with levels 0 and 1 kept at 3 x 64 and only the
leaves changed. Quality is the training's own `levels_val` for level 2 on the far views:
coverage IoU, albedo PSNR and normal error. Multiply-adds are per pixel and network:

| leaves | multiply-adds | barrel IoU | albedo | normal | bus IoU | albedo | normal |
|---|---|---|---|---|---|---|---|
| impostor (one net) | 12288 | 0.872 | 19.8 dB | 23.2 deg | 0.932 | 18.8 dB | 15.9 deg |
| 3 x 64 (committed) | 12288 | 0.946 | 24.5 | 12.9 | 0.973 | 24.7 | 8.0 |
| 2 x 48 | 5376 | 0.929 | 22.7 | 16.3 | 0.965 | 22.3 | 10.3 |
| 3 x 32 | 4096 | 0.925 | 22.7 | 16.7 | 0.962 | 22.3 | 10.6 |
| 2 x 32 | 3072 | 0.918 | 21.8 | 18.3 | 0.957 | 21.3 | 11.5 |
| 2 x 32, 4 frequencies | 2688 | 0.918 | 21.8 | 18.2 | 0.957 | 21.1 | 11.7 |

The next table is GPU ms at full screen on the RTX 3090, as level 2 against the impostor
(`Screenshots/neural_splat/bench_leafnets/`, a folder per leaf network, `64x3`, `48x2`,
`32x3` and `32x2f4`, each with `prepass/` and `noprepass/`). Each pair of
numbers comes from one run. The impostor's time drifted from 9 to 17 ms between runs,
so compare within a cell:

| leaves | barrel, prepass | bus, prepass | barrel, no prepass | bus, no prepass |
|---|---|---|---|---|
| 3 x 64 (committed) | 15.8 / 9.1 | 19.8 / 14.4 | 13.3 / 9.2 | 12.9 / 9.7 |
| 2 x 48 | 11.2 / 11.1 | 11.7 / 15.6 | 9.1 / 7.8 | 9.3 / 9.3 |
| 3 x 32 | 8.2 / 12.5 | 9.7 / 17.6 | 5.6 / 7.9 | 7.0 / 11.2 |
| 2 x 32, 4 frequencies | 5.9 / 13.6 | 5.5 / 13.2 | 4.4 / 6.9 | 4.2 / 9.4 |

- **Every smaller leaf brings level 2 to the impostor or below.** With 3 x 32 it costs
  55-75% of the impostor and stays well above it in quality. On the barrel, albedo PSNR
  is 22.7 dB against the impostor's 19.8 and the committed leaves' 24.5. The normal error
  is 16.7 degrees, against 23.2 and 12.9. 2 x 32 on 4 frequencies costs 30-60% of the
  impostor and loses about 1 dB more.
- **Time follows the multiply-adds.** 2 x 48 has the quality of 3 x 32 but costs more,
  so depth pays better than width at this size. Four frequencies instead of six change
  the quality by less than 0.3 dB.
- **What is lost** is fine detail up close. On the bus, the mirror, the roof rack and
  the headlights soften (`bench_Cucumber_bus_01a.png` in `64x3/` and `32x2f4/`). Level 1
  and the root are unchanged.
- With two architectures, the training steps took about 4 minutes a mesh instead of 2.3. The
  extra time was not looked into.

### The whole pipeline, in order

It starts from the impostors' dataset, `render_dataset.gd` without `--trees` (see
Neural impostors).

```
python Experiments/NeuralSplat/tools/build_tree.py
godot --path . -s res://Experiments/NeuralImpostor/tools/render_dataset.gd -- res://Scenes/Baseline/PropShowcase/PropShowcase.tscn --under Props --trees res://Experiments/NeuralSplat/weights
python Experiments/NeuralSplat/tools/check_tree.py
python Experiments/NeuralSplat/train/train_splats.py
godot --headless --path . -s res://Experiments/NeuralSplat/tools/import_weights.gd
godot --path . -s res://Experiments/NeuralSplat/tools/check_parity.gd
godot --headless --path . -s res://Experiments/NeuralSplat/tools/apply_splats.gd -- --only PropShowcase --force
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/NeuralSplat --out res://Screenshots/neural_splat --bench
```

## Ray marching

`Experiments/RayMarch/` carves fractals into plain solids. Each solid's own mesh is drawn
as usual, but only as a hull. From where a pixel's ray enters it, the shader marches the
solid's distance field with a fractal cut into it, and hands Godot the albedo, normal and
depth it finds. Forward+ then culls, lights and shadows the solid like any mesh. All of
Blockout is drawn this way, the ground included. `Screenshots/raymarch/overview.jpg`
shows its four shots.

```
godot --headless --path . -s res://Experiments/RayMarch/tools/apply_raymarch.gd -- [--only Blockout] [--theme <name>] [--preset <name>] [--plain-ground] [--force]
godot --path . res://Tools/capture/capture.tscn -- --scenes res://Scenes/Experiments/RayMarch --out res://Screenshots/raymarch
godot --path . -s res://Experiments/RayMarch/tools/raymarch_test.gd -- sheet|kinds|colors|sweep|drift|walk|overstep|closeup|steps|shadows|motion|fsr1|dolly|bench|looks_bench|step_count|drift_bench|upscale_bench --out <dir>
```

`apply_raymarch` copies the scene and gives every primitive mesh a `ShaderMaterial`; the
meshes and their colliders stay. `RayMarchSolid.material_for(mesh, albedo, preset)` makes
such a material in code. `--theme kaleidoscope`, `glow` or `clockwork` makes the scene in
other looks, in a folder of its own (see Looks), `sets` with fractals of other kinds, and `vertigo`, `overgrown`, `cathedral` or
`frenzy` in ones that change as you walk (see Drift); the default, `stone`, is the one
described here first.

- **Solids** (`sdf_solids.gdshaderinc`): box, sphere, cylinder and cone, torus, capsule,
  prism, each with its exact distance. Other meshes are left as they are.
- **Folds** (`sdf_folds.gdshaderinc`): three families. `MENGER` is the Menger sponge,
  `KALEIDO` mirrors in diagonal planes, `BOXSPHERE` is the Mandelbox. Others are not folds of a
  cube (see Fractal sets that stand free).
- **Mappings** (`sdf_mappings.gdshaderinc`): the mirrors the cells are seen through (see
  Looks).
- **Shaders:** `shaders/<solid>_<family>.gdshader`, one small wrapper for each pair, written
  by `tools/gen_shaders.py`. The code is in `raymarch_body.gdshaderinc`. These have the
  mirrored grid only. The `_mapped` ones can take any mapping, and that choice at every step
  costs 8-15% more. The `_drift` ones do that too, and change from ray to ray (see Drift).
- **Presets** (`presets/*.tres`, `RayMarchPreset`): the family, its scale, offset and
  rotation, the cell size, how deep it carves, and how the colours come from the mesh's
  albedo. `sheet.jpg` shows each preset on each solid.

What the design rests on:

- **The fractal only carves**, and only a shell `shell_depth` deep. Nothing sticks out of
  the mesh, and below the shell the solid is whole. Pieces can still end up floating.
- **Cells are mirrored into each other**, and a whole number of them fits the solid, so the
  pattern reflects at a box's faces.
- **Folds that only mirror keep the distance a true bound**, so `MENGER` and `KALEIDO` take
  full steps. The Mandelbox's sphere fold stretches space, its distance is an estimate, and
  it takes 0.7 of each step.
- **Levels fade out** once their detail is smaller than `detail_pixels`.
- **The solids stay out of the depth prepass** (`depth_prepass_disabled`), or each pixel
  would march twice. SSAO does not see them; the shader takes its occlusion from the
  distance field instead.

### What it costs

| GPU ms, 1920x1080, RTX 3090, D3D12 | A Plaza | B Street | C Aerial | Close-up |
|---|---|---|---|---|
| Baseline, plain meshes | 1.0 | 1.0 | 1.1 | 1.1 |
| **The scene as saved** (mixed presets, cheap shadows) | 5.1 | 3.4 | 2.8 | 4.4 |
| Menger, 4 levels | 3.5 | 2.9 | 2.6 | 2.8 |
| 6 levels | 3.3 | 2.7 | 2.1 | 4.0 |
| 8 levels | 3.9 | 2.8 | 2.2 | 4.0 |
| Kaleidoscopic, 4 levels | 4.2 | 3.8 | 2.8 | 3.5 |
| 6 levels | 4.7 | 4.2 | 2.2 | 4.3 |
| 8 levels | 4.8 | 5.0 | 2.2 | 4.6 |
| Mandelbox, 4 levels | 5.1 | 3.6 | 2.7 | 4.6 |
| 6 levels | 5.2 | 4.1 | 2.5 | 5.3 |
| 8 levels | 5.3 | 3.9 | 2.4 | 6.5 |
| As saved, no shadows cast | 3.5 | 2.5 | 2.3 | 4.3 |
| As saved, full shadows | 6.5 | 5.1 | 3.6 | 5.7 |
| As saved, plain mesh's shadows | 3.9 | 2.9 | 1.9 | 4.2 |
| As saved, in the depth prepass | 6.8 | 4.8 | 2.9 | 7.3 |

The close-up has the camera 25 cm from a building, so that it fills the view. The family rows
put one preset on every solid but the ground. `closeup.jpg` and `steps.jpg` show the steps
taken, blue for few and red for the cap of 96.

- **It runs in real time with room to spare on this card:** 2.8 to 5.1 ms for the scene as
  saved, against about 1 ms for the plain blockout. No upscaling is needed here for speed. A
  card a third as fast would need roughly 8-15 ms, by simple scaling, not measured.
- **Levels are cheap at a distance**, because those too small to see are dropped. Close up,
  going from 4 levels to 8 costs 33-44% more.
- **The Mandelbox is the dearest family**, 6.5 ms close up at 8 levels.
- **The depth prepass costs 2-68% more**, so the solids stay out of it.
- **Cheap shadows cost up to 1.6 ms, full ones up to 3 ms.** The plain mesh's cost 0.2-1.2 ms
  less than the cheap ones.

The machine's GPU was shared with other programs during the runs, which can multiply a
frame's time. `bench` therefore times the plain baseline just before and after each burst,
and keeps the burst only if both were near its undisturbed time (`--floor`). Each number
is the median of the 2 or 3 bursts that passed; they differ by 0.3 ms in most cases, and by
1 ms at worst, so small differences in the table mean nothing. `raymarch_bench.json` has
the spread of each. For the same reason there is no `bench.json` of the flythrough, which
cannot tell a disturbed frame from a slow one.

**A ray that misses is thrown away after the march's loop**, not inside it: a `discard` in the loop slows all of
it. The picture is the same but for rounding. Against the discard inside, both taking turns in one run at
1920x1080, the GPU time is 15 to 23% less for the walls, 10 to 21% for the gallery, 23 to 36% for the carved
models, 5 to 28% for a free set filling the view and 2 to 10% for the Citadel, whose rays mostly hit. The
tables of the solids, sets, prefabs, carved models and trees on this page were measured before this.

### Looks

`Screenshots/raymarch/themes.jpg` shows Blockout in three more themes, a row each:
kaleidoscope, glow and clockwork. In the menu the first two are under Ray marching > Carved
buildings, and clockwork under Ray marching > Moving and changing.

**Kinds of mirrors** (`kinds.jpg`, lettered; `mapping` in a preset). A to E are the same
fractal, and only the mirrors around it change:

| | What it mirrors | Where it works |
|---|---|---|
| A `GRID` | cells mirrored into each other | every solid |
| B `REPEAT` | nothing: the cells are repeated, and break at their borders | every solid; differs from A only with a rotation in the folds |
| C `WEDGES` | a kaleidoscope of `sectors` wedges round the y axis | columns and tori best |
| D `POLYHEDRAL` | a kaleidoscope round the centre, by an icosahedron's (or cube's, tetrahedron's) planes | spheres best; a long column keeps little in its middle |
| E `SURFACE` | the pattern mirrors at the solid's own surface and follows its curve | box, sphere, straight cylinder, capsule; the others get A |
| F | diagonal planes inside each level: the `KALEIDO` family | |
| G | a sphere inside each level: the `BOXSPHERE` family | |
| H | the surface itself is a mirror (`metallic`), of the sky and not of other solids | flat faces show one flat piece of sky |

C and D are folds made of reflections, not polar coordinates, so nothing is stretched and the
distance stays true. E stretches a little on round solids, and takes up to 30% shorter steps
for it.

**Colours** (`colors.jpg`): from the mesh's colour by orbit traps; a cosine palette
(`PALETTE`); the same in flat bands by iteration (`BANDS`); and light in the creases
(`crease_energy`), which goes with any of them.

**Coefficients:** `sweep_menger.jpg`, `sweep_kaleido.jpg` and `sweep_mandelbox.jpg` change one
at a time. Worth knowing:

- Too small a scale closes the holes and leaves a plain solid with a pattern painted on:
  below about 2.5 for Menger and the Mandelbox, 2 for `KALEIDO` without a rotation. Too large
  a one leaves loose crumbs.
- A few degrees of rotation change the character most. In `KALEIDO`, some directions carve
  nearly everything away.
- Cells smaller than about 0.5 m look like plain texture from a few metres away.

**The named looks** (`looks.jpg`), each on every solid of Blockout but the ground:

| GPU ms, 1920x1080, RTX 3090, D3D12 | Mirrors, family | A Plaza | B Street | C Aerial | Close-up |
|---|---|---|---|---|---|
| Baseline, plain meshes |  | 1.1 | 1.0 | 1.0 | 1.0 |
| rosette | D, Mandelbox | 6.5 | 4.8 | 2.8 | 8.5 |
| pinwheel | E, Menger | 4.0 | 3.5 | 2.3 | 3.9 |
| reef | E, Mandelbox | 5.2 | 4.4 | 2.9 | 6.6 |
| clockwork, moving | C, Menger | 5.1 | 4.2 | 2.5 | 5.3 |
| breathing, moving | E, kaleidoscopic | 4.4 | 3.7 | 2.4 | 4.8 |
| chrome | E + H, Menger | 4.3 | 3.5 | 2.4 | 3.2 |
| ember | A, Mandelbox | 5.1 | 4.2 | 2.6 | 6.4 |
| circuit | A, kaleidoscopic | 4.2 | 3.3 | 2.5 | 3.6 |
| **Theme stone** (as before) | A | 4.9 | 3.2 | 2.5 | 5.3 |
| **Theme kaleidoscope** | D and E | 5.1 | 4.1 | 2.8 | 4.4 |
| **Theme glow** | A | 4.3 | 3.4 | 2.3 | 4.0 |
| **Theme clockwork** | C, E and H | 4.7 | 3.2 | 2.5 | 4.4 |

- **They cost about what the first presets do.** The Mandelbox ones are the dearest, close up
  above all.
- The numbers come from `looks_bench`, timed as above. The bursts differ by about 1 ms, and
  by 3.5 ms at worst (rosette close up), so only the larger differences mean anything.
- **Motion:** `clockwork` turns its folds 4 degrees a second and `breathing` swells 4 times a
  minute (`clockwork.mp4`). In a still view 0.2% of the pixels change by more than 30 levels
  in a frame, with no jumps. An animated look needs `PALETTE`, not `BANDS`: with bands, a
  whole wall changes colour within a second. FSR 2 left no trails that could be seen.
- **Holes:** `overstep` compares each mapping and preset with steps a quarter as long. No
  mapping loses parts of the surface. What differs is fine detail and thin colour bands,
  most in `pinwheel`.
- Glowing creases fade out with the levels, so far solids go dark. The light they give falls
  on nothing around them.

### Drift: fractals that change as you walk

`Screenshots/raymarch/drift_themes.jpg` shows four more themes, a row each, and
`drift_walk.mp4` a walk through them. In the menu Overgrown is under Ray marching > Carved
buildings, and the other three under Ray marching > Moving and changing:

- **Vertigo:** the distance from the camera turns, screws and bends the stone, so every
  building changes as you walk towards it. It stands still when you do.
- **Overgrown:** no symmetry and no two walls alike; some blocks are whole and some gone. It
  hardly moves.
- **Cathedral:** kaleidoscope mirrors, light from within in the palette's colours, and slow
  motion. Waves of light run towards you.
- **Frenzy:** all of it at once, and fast.

**How it works** (`sdf_drift.gdshaderinc`, the Drift group of a preset). Each ray gets one
number, the drift, where it enters the hull:

`drift = drift_distance * metres from the camera + drift_noise * noise(place) + drift_seed * (the solid's own number) + drift_speed * TIME`

It moves what the preset gives an amount for: the folds' rotation and offset, a screw and a
bend of the whole pattern, the place in the palette, and waves of light in the creases.
`drift.jpg` shows them one at a time.

- **It is fixed along the ray, so nothing can be stepped through.** Every fold is still a
  reflection and the pattern's own move is rigid. The bend that is seen comes from
  neighbouring rays with slightly different drifts. `overstep --close` finds no holes, 25 cm
  from a wall, along it, and down the street; only pixels at the edges of details differ.
- **The solid and its collider stay as they are.** Only the pattern carved into it moves.
- **A screw or a bend slants the pattern by about 25 degrees at most, each.** More smears it. On a
  wide solid that leaves little of the screw.
- **Cells that differ** (`cell_variety`, `cells_whole`, `cells_missing`) work with the two grids
  only. Their seams look like stacked blocks.
- **Shadows** are a little off: the sun's rays enter the hull elsewhere than the eye's, so
  they have another drift. Pushing the caster 0.15 m away from the light hides nearly all of
  the speckles; a few are left on small, strongly bent solids such as the tree of Overgrown.
- **A solid that moves** changes all the way, as its number comes from where it stands. Give
  its material `drift_own_seed`, from 0 to 1.
- The ground is left out, and so are the prefabs of joined solids.

**What it costs:** 1.1 to 1.3 times stone's GPU time, averaged over the four shots. GPU ms at
1920x1080 on an RTX 3090, in brackets against stone:

| Theme | A Plaza | B Street | C Aerial | Close-up |
|---|---|---|---|---|
| stone | 7.6 | 4.9 | 3.5 | 6.1 |
| glow | 6.6 (0.87) | 4.6 (0.94) | 3.2 (0.92) | 5.8 (0.94) |
| **vertigo** | 9.3 (1.22) | 6.1 (1.26) | 3.9 (1.12) | 7.5 (1.23) |
| **overgrown** | 11.1 (1.46) | 7.0 (1.44) | 3.8 (1.10) | 8.3 (1.34) |
| **cathedral** | 8.5 (1.12) | 6.7 (1.38) | 4.5 (1.30) | 7.9 (1.28) |
| **frenzy** | 8.5 (1.12) | 5.7 (1.17) | 4.0 (1.15) | 5.5 (0.89) |

Other programs were using the card, and `drift_bench` found no quiet moment. So these are the
fastest frames of 106 rounds, four `--busy` runs taken together (`drift_bench_busy.json`).
Stone reads 1.15 to 1.56 times what it took on a quiet card (`looks_bench.json`), so go by the
brackets, and by those roughly: the two longest runs differ by 10% in the median and by up to
47% in single numbers.

A drift by itself costs about a fifth: `clockwork` with one too small to see took 7 to 30% longer
than without, depending on the shot. These are the steps a
pixel of a solid takes on average, without the shadows' (`step_count`):

| Theme | A Plaza | B Street | C Aerial | Close-up |
|---|---|---|---|---|
| stone | 3.0 | 2.2 | 1.0 | 9.4 |
| kaleidoscope | 2.3 | 2.5 | 1.0 | 7.3 |
| glow | 1.3 | 2.5 | 0.9 | 4.5 |
| clockwork | 1.5 | 1.9 | 1.0 | 6.4 |
| **vertigo** | 2.2 | 2.3 | 1.1 | 8.3 |
| **overgrown** | 3.1 | 3.0 | 1.0 | 10.1 |
| **cathedral** | 2.3 | 2.6 | 1.0 | 9.4 |
| **frenzy** | 2.4 | 2.8 | 1.2 | 4.8 |

**Motion** (`walk`, 4.5 m/s, 60 frames a second): no frame changes much more of the picture
than those around it. In a walk, vertigo changes 19% of the pixels strongly each frame, where
stone changes 12%. With a still camera frenzy changes 2.4%, cathedral 0.3% and the other two
nothing that shows. No large area flashes when standing still. While walking close past them, the
bright patches of cathedral and frenzy flicker in 15 to 24 of 144 parts of the picture, as
those of glow do (22).

### What it looks like in motion

`Screenshots/raymarch/Blockout/bench.mp4` is a 10 s flythrough. The `dolly` mode moves the
camera 1 cm a frame, and `tools/shimmer.py` compares it with a render supersampled 4x4.
"Flicker" is the mean change, between frames, of the difference to that reference, in
levels of 255:

| detail_pixels, detail_grazing | Shot A error / flicker | Shot B error / flicker |
|---|---|---|
| 1, 0 | 11.6 / 7.6 | 11.2 / 5.6 |
| 2, 0 | 12.6 / 7.5 | 13.3 / 5.5 |
| **2, 0.5** (default) | 13.1 / 7.4 | 14.1 / 5.4 |
| 2, 1 | 13.8 / 7.2 | 15.0 / 5.2 |
| 4, 0.5 | 14.8 / 7.0 | 17.1 / 5.1 |

**Fading the detail hardly calms the picture.** The strongest setting takes 7-10% off the
flicker and loses visible detail. About 4-6% of the pixels still jump by more than 30 levels
from frame to frame. The likely cause is the hard edges of the holes, which nothing smooths:
MSAA only works on the edges of triangles. Temporal antialiasing does more: see below.

### Antialiasing and upscaling

**Which to use** depends on what matters:

- **FSR 1 for scenes that change**, such as drifting or animated themes: it works from the one
  frame, so it leaves no trails, smears or fraying. At 4K start at 0.5, about a third of
  native's GPU time; 0.33, about a quarter, when that is not enough. It loses carving as the
  scale falls, flickers about as much as native in a slow move, and clearly more in a fast
  one.
- **FSR 2 for the calmest and fullest picture** where little changes but the camera: at 1.0
  where there is time to spare, at 0.67 for 4K.

In the play scene, U goes through them; native stays the default, so that scenes look as they
were made.

`Screenshots/raymarch/upscale.jpg` has three pairs of rows: a slow camera move, one of 10 cm
a frame, and a ball that slides and turns before a still camera. Each pair shows the smooth
reference, native and TAA, then FSR 2 at 1.0, FSR 2 at 0.5 and FSR 1 at 0.5.
`upscale.mp4` is part of the flythrough at half speed: native, FSR 2 at 1.0, FSR 2 at 0.67.

Error / flicker, 960x540, as above, but against a supersampled reference with the levels that
native shows ("smooth"), so that missing detail does not count. The flicker is what to
compare. The error favours native a little, as the reference is as crisp as it is:

| | A, 1 cm a frame | B, 1 cm a frame | A, 10 cm a frame | Moving ball |
|---|---|---|---|---|
| Native | 7.9 / 5.8 | 6.7 / 3.9 | 8.2 / 11.5 | 10.6 / 1.8 |
| TAA | 8.2 / 4.2 | 7.1 / 2.9 | 8.6 / 11.2 | 11.0 / 2.1 |
| **FSR 2 at 1.0** | 8.4 / 4.9 | 7.4 / 3.5 | 8.7 / 11.3 | 11.0 / 2.8 |
| FSR 2 at 0.77 | 8.6 / 4.7 | 7.6 / 3.3 | 9.3 / 12.2 | 11.9 / 2.4 |
| FSR 2 at 0.67 | 8.8 / 4.9 | 7.8 / 3.4 | 9.6 / 12.6 | 12.3 / 2.4 |
| FSR 2 at 0.5 | 8.8 / 4.8 | 8.1 / 3.5 | 9.9 / 12.8 | 13.0 / 2.5 |
| FSR 2 at 0.5, shader not told | 13.8 / 5.4 | 13.7 / 3.7 | 14.6 / 17.1 | 19.8 / 2.4 |
| FSR 1 at 0.77 | 12.1 / 7.4 | 10.7 / 5.2 | 12.3 / 16.3 | 16.4 / 2.7 |
| FSR 1 at 0.67 | 13.0 / 7.2 | 11.8 / 5.0 | 13.3 / 17.2 | 17.7 / 2.8 |
| FSR 1 at 0.5 | 14.6 / 6.7 | 14.0 / 4.4 | 14.9 / 18.0 | 20.4 / 2.7 |
| FSR 1 at 0.4 | 16.2 / 6.4 | 15.7 / 4.2 | 16.5 / 19.1 | 22.8 / 2.5 |
| FSR 1 at 0.33 | 17.6 / 6.2 | 16.8 / 4.0 | 17.9 / 19.8 | 24.6 / 2.4 |

- **The shader has to know the scale** (`view_scale`). `VIEWPORT_SIZE` is the size drawn, so
  at 0.5 the levels fade as if the picture were small, and most of the carving goes. FSR 2
  puts the detail together from several frames, so it is drawn for the finished picture.
- **FSR 2 calms a slow move by 11-18%**, at any scale, and the pixels that jump by more
  than 30 levels fall from 3.4-4.7% to 1.8-3.0%. It does not end the shimmer.
- **TAA calms it more, 26-27%, but blurs** as soon as the camera moves fast. Godot
  takes a still object's motion from its mesh under TAA, here the hull, which is wrong for
  what lies deep in the carving. Under FSR 2 it comes from the depth, which is the marched
  surface.
- **Below 1.0, FSR 2 frays** at edges that a fast move uncovers. It clears up when the camera
  slows down.
- **A moving solid smears** under FSR 2 at 0.5, and a little at 1.0. Its motion is the
  hull's, and a shader cannot write its own. Nothing in the scenes moves yet.
- **FSR 1 is no calmer than native**: it has only the one frame, loses the fine detail and
  sharpens what is left. In a slow move there is less to flicker the lower the scale, so its
  flicker falls while its error grows; in a fast one it stays far above native's.
- At rest the FSR 2 pictures show nearly all of native's detail even at 0.5. The rest of the
  view, sky and flat ground, shows no harm from it, so marching the solids alone at a low
  resolution is not worth its trouble.

### FSR 1 down to 0.33

`Screenshots/raymarch/fsr1.jpg` is one part of Shot A at 3840x2160, pixel for pixel, in four
themes: native, FSR 1 at 0.5, the same with the shader told part of the scale ("mid", below),
then both at 0.33. At 0.5 stone and clockwork stay close to native, a little smoother, and
kaleidoscope's ground comes out pinker; glow has already lost the thin lit lines of its
ground. At 0.33 much of the carving goes: glow's far
columns turn mostly black.

**Telling the shader the scale** (`view_scale`, which only FSR 2 gets) would keep more of it.
Halfway ("mid", the square root of the scale) lowers the error and raises the flicker, so
neither way is plainly better, and FSR 1 is left as it was. Error / flicker on slow moves in
Shot A and Shot B, animation held still:

| | Stone A | Stone B | Glow A | Glow B | Kaleidoscope A | Kaleidoscope B | Clockwork A | Clockwork B |
|---|---|---|---|---|---|---|---|---|
| Native | 7.9 / 5.8 | 6.7 / 3.9 | 10.4 / 4.8 | 12.0 / 3.9 | 8.1 / 7.2 | 7.3 / 4.9 | 6.6 / 6.0 | 5.5 / 4.4 |
| FSR 1 at 0.5 | 14.6 / 6.7 | 14.0 / 4.4 | 16.5 / 4.6 | 25.0 / 3.6 | 15.1 / 7.6 | 16.4 / 5.6 | 10.5 / 6.7 | 8.8 / 4.9 |
| 0.5, mid | 12.4 / 7.1 | 11.5 / 4.9 | 14.6 / 5.0 | 19.3 / 4.3 | 12.8 / 8.2 | 13.1 / 6.2 | 9.8 / 7.3 | 8.3 / 5.3 |
| FSR 1 at 0.33 | 17.6 / 6.2 | 16.8 / 4.0 | 17.7 / 4.3 | 29.4 / 2.8 | 18.5 / 7.0 | 20.0 / 4.9 | 11.6 / 6.1 | 9.6 / 4.2 |
| 0.33, mid | 14.3 / 6.9 | 13.6 / 4.7 | 16.1 / 4.8 | 22.9 / 3.9 | 14.6 / 7.7 | 15.7 / 5.8 | 10.5 / 6.9 | 8.9 / 5.0 |

**Sharpness** (`fsr_sharpness`, 0 the sharpest, 0.2 by default) is left alone. At 0.5, going
to 1.0 takes 4-12% off the flicker and 0 adds 3-11%, and the three look almost the same.

GPU ms at 3840x2160 with a training run and an editor on the same RTX 3090: each the fastest
frame of 37 rounds (`upscale_4k_busy.json`). They read about 1.4 times higher than on a quieter
card (below), so compare them only with each other:

| | A Plaza | B Street | C Aerial | Close-up |
|---|---|---|---|---|
| Stone, native | 22.3 | 13.7 | 10.3 | 22.7 |
| Stone, FSR 2 at 0.67 | 14.9 | 11.8 | 9.6 | 17.5 |
| Stone, FSR 1 at 0.67 | 11.9 | 7.8 | 6.1 | 11.6 |
| Stone, FSR 1 at 0.5 | 7.2 | 5.0 | 4.0 | 8.1 |
| Stone, FSR 1 at 0.33 | 5.5 | 3.8 | 2.9 | 4.7 |
| Glow, native | 21.2 | 14.5 | 11.6 | 15.9 |
| Kaleidoscope, native | 23.3 | 15.7 | 10.8 | 20.0 |
| Clockwork, native | 19.2 | 13.0 | 12.0 | 18.1 |

**What else the card is busy with matters more than the theme.** In the play scene, at the
spawn, in a 4K window with those programs running, native ran at 10-25 frames a second and
FSR 1 at 0.33 at 42-118, the lowest of each in kaleidoscope.

GPU ms of the scene as saved, RTX 3090, D3D12, on a quieter card (`upscale_bench.json`):

| | A Plaza | B Street | C Aerial | Close-up |
|---|---|---|---|---|
| 1080p, native | 5.2 | 3.3 | 1.9 | 4.3 |
| TAA | 5.0 | 4.0 | 2.9 | 5.2 |
| **FSR 2 at 1.0** | 5.2 | 3.8 | 3.4 | 5.4 |
| FSR 2 at 0.77 | 4.2 | 3.1 | 2.8 | 3.9 |
| FSR 2 at 0.67 | 3.7 | 2.8 | 2.2 | 3.3 |
| FSR 2 at 0.5 | 3.2 | 2.3 | 2.1 | 2.8 |
| FSR 1 at 0.77 | 3.3 | 2.5 | 1.9 | 3.2 |
| FSR 1 at 0.67 | 3.1 | 2.2 | 1.6 | 2.8 |
| FSR 1 at 0.5 | 2.0 | 1.8 | 1.1 | 1.9 |
| 2160p, native | 15.4 | 10.3 | 9.2 | 16.9 |
| **FSR 2 at 0.67** | 11.0 | 7.8 | 6.1 | 10.6 |
| FSR 2 at 0.5 | 7.8 | 5.9 | 4.7 | 7.4 |

- **At 1080p FSR 2 at 1.0 costs up to 1.4 ms**, and 0.67 saves 0.5-1.5 ms, or nothing in the
  aerial view, where there is little to march.
- **At 4K it matters:** 9-17 ms native, 6-11 ms at 0.67 (25-38% less), 5-8 ms at 0.5.
- Each number is the median of 3 bursts, timed as above on a shared GPU. The bursts differ by
  up to 1.3 ms at 1080p, and at 4K by 0.3-3 ms, 5 ms for native C, so differences under a
  millisecond mean little.

### Shadows and occlusion

`shadows.jpg` shows Shot A with full shadows, cheap ones (top row), the plain mesh's, and
with the solids in the depth prepass (bottom row).

- **Cheap** (`shadow_mode` 1, the default): 3 levels and 32 steps. Hard to tell from full.
- **Full** (0): the shadow pass marches as the picture does.
- **Plain mesh** (2): does not march. The shadow is cast from `shell_depth` inside the hull.
  It loses the gaps between the pieces, most visibly under the trees.
- **In the prepass**, SSAO adds little that the field's own occlusion does not have.

### Limits

- Close up, the bottom of the carving is a bare, dark, flat wall (`closeup.jpg`).
- A node scaled unevenly gets the wrong amount of detail along some axes.
- A camera inside a solid sees through it, as with any mesh.
- Each of these solids is marched alone, so they overlap but cannot blend or cut each other.
  Prefabs, below, are for that.

### Prefabs of several solids

`Scenes/Experiments/RayMarchCsg/Citadel` is a small map of six prefabs, in the menu
under Ray marching > Joined solids and models as "Citadel of joined solids". `Screenshots/raymarch_csg/overview.jpg` shows it, and `prefabs.jpg`
each prefab before and after the carving. In a prefab several solids are cut out of each other
and melted together, then marched as one, in one mesh.

```
godot --headless --path . -s res://Experiments/RayMarch/tools/gen_prefabs.gd -- [--only a,b] [--define]
godot --headless --path . -s res://Experiments/RayMarch/tools/build_csg_map.gd
godot --path . -s res://Experiments/RayMarch/tools/csg_test.gd -- sheet|overstep|steps|closeup|bench [--out <dir>]
```

- **What a prefab is** (`RayMarchPrefab`, `prefabs/<name>/<name>.tres`): up to 4 groups. A
  group (`RayMarchGroup`) has one preset, one colour and a list of solids. A solid
  (`RayMarchCsgSolid`) is a primitive mesh with a place, an operation (union, subtraction,
  intersection), a `smoothness` that rounds the join, and `copies` in a row or grid. `cutters`
  cut every group, and `blend` rounds the joins between groups.
- **To change one**, edit its `.tres` and run `gen_prefabs`, which writes the shader, the hull,
  the collider and `<name>.tscn` beside it. The first six are defined in
  `tools/prefab_library.gd`; `--define` writes their `.tres` again, over any edits.
- **The shader is written for each prefab**, a line for each solid. A loop over a list of
  solids took 1.6 times as long, 2.4 times without a fractal. Sizes, places and coefficients
  are uniforms and can be changed live, though the hull and collider need `gen_prefabs`.
- **Cuts come before the carving**, so the cut faces are carved too. Copies count as one
  solid: the hall's 15 columns cost what one does.
- **The hull is made by Godot's CSG nodes.** A bounding box would not do: the camera is often
  inside it, in an arch or a hall. Smooth joins bulge out by up to a quarter of their
  smoothness, so the hull is grown for them, and rays may start a little outside the solid
  (`hull_margin`). `gen_prefabs` measures how far, and fails if a solid reaches out of its hull.
- **The collider is the uncarved solids**, with sharp joins. `collider_only` adds what is not
  drawn, such as the ramp over the stairs, whose steps the walker cannot climb.

| GPU ms, 1920x1080, RTX 3090, D3D12 | A Gate | B Hall | C Aerial | D Bridge | E Dome | Close-up |
|---|---|---|---|---|---|---|
| Plain meshes | 1.2 | 1.2 | 1.1 | 1.2 | 1.3 | 1.0 |
| Solids marched, not carved | 4.9 | 5.2 | 2.9 | 3.2 | 5.7 | 5.2 |
| **The scene as saved** | 8.2 | 10.9 | 4.5 | 6.2 | 10.4 | 10.4 |
| As saved, plain mesh's shadows | 5.6 | 8.3 | 3.5 | 4.0 | 7.5 | 7.8 |

- **It costs about twice what Blockout does**, 4.5-11 ms, and still runs in real time on this
  card. The dearest views are inside the hall and close to a wall.
- **Marching the joined solids is half to two thirds of it**, before any fractal.
- **Shadows cost 1-3 ms more than the plain mesh's.**
- Each number is the median of 3 bursts, timed as above. They differ by up to 1.4 ms, and by
  2.1 ms for A as saved.
- Leaving the fractals out while a ray is still outside the solids saves 5-14%.

What to know when making one:

- The cells are fitted to a group's first solid, and so is the depth of the carving. Put the
  solid that shows most first. For walls thinner than it, set the group's `shell_depth`.
- One group with a Mandelbox preset shortens the steps of the whole prefab to 0.7.
- The `SURFACE` mapping is for single solids; a group gets the grid instead.
- A prism cannot be in a smooth union: its hull is not grown.
- Copies must not touch each other.

### Carved models

`Scenes/Experiments/RayMarchMesh/PropShowcase` carves the pack's models with the same folds, in
the menu under Ray marching > Joined solids and models as "Carved models". `Screenshots/raymarch_mesh/overview.jpg` shows its shots, and
`props.jpg` each model in four rows: plain, its baked field alone, carved, and the cheap version
described below.

```
godot --path . -s res://Experiments/RayMarch/tools/bake_fields.gd -- [--mesh <file> | --only <mesh>,<mesh>] [--texels <n>] [--out <dir>]
godot --headless --path . -s res://Experiments/RayMarch/tools/apply_raymarch.gd -- --only PropShowcase --out res://Scenes/Experiments/RayMarchMesh [--force]
godot --path . -s res://Experiments/RayMarch/tools/mesh_test.gd -- sheet|fields|overstep|steps|closeup|motion|bench [--out <dir>]
```

- **The solid is a baked distance field** (`RayMarchField`, `fields/`): a 3D texture of 64 or 96
  texels along the model's longest side, and another with the colour of the model's texture
  nearest to each texel. The bake runs on the GPU, 0.1 to 3 s a model. All eleven fields take
  5.6 MB.
- **The mesh does not have to be closed.** The winding number tells what is inside, so open
  bottoms and models of several parts will do. What counts is how thick it is.
- **Where the field and the mesh differ, the mesh is right.** Its own face, normal and texture
  are drawn wherever the carving left the surface, so silhouettes and flat faces stay sharp.
  Where the model is too thin for the field, it is drawn plain.
- **Colour:** the model's texture on its surface, the baked colours in the carving, both with the
  preset's traps. The texture where the ray came in would slide over the carving as the camera
  moves.
- **To carve another model of PropShowcase**, add it to `MESHES` in `bake_fields.gd` and to
  `PROPS` in `apply_raymarch.gd`, with a preset, a cell size and a depth to suit its size, and run
  both. Any other mesh of the project is baked with `--mesh <file>`, for a `FractalObject` (below).

Which models can be carved. "Thin" is the part of the surface where the solid is less than 2
texels thick, at 96 texels:

| | Open edges | Thin | |
|---|---|---|---|
| Fireplace, cauldron, cactus, rocks, stone, tower | 0-25 | 0-1% | carved |
| Skull, bird | 0, 32 | 3-4% | carved |
| Trunk | 0 | 10% | carved |
| Barrel | 28 | 22% | carved |
| Raft | 12 | 40% | carved; its thinnest parts stay plain |
| Bus | 108 | 81% | left plain: a hollow shell of thin panels, open to the outside |
| Washing line | 6 | 97% | left plain: cloth and rope |

| GPU ms, 1920x1080, RTX 3090, D3D12 | A Overview | B Raft | C Bus | D Low | Close-up |
|---|---|---|---|---|---|
| Plain meshes | 1.1 | 1.1 | 1.1 | 1.0 | 1.1 |
| Fields marched, not carved | 1.5 | 1.8 | 2.1 | 2.2 | 2.2 |
| **The scene as saved** | 2.3 | 3.0 | 3.5 | 3.2 | 9.9 |
| As saved, plain mesh's shadows | 1.8 | 2.4 | 3.1 | 2.8 | 9.1 |
| Vertices pushed in, 0.85 million triangles | 6.3 | 3.5 | 4.3 | 6.0 | 1.9 |
| The same, 6.2 million triangles | 72 | 33 | 43 | 73 | 16 |

- **It costs 1 to 2.5 ms more than the plain scene** in the four shots. Close to the tower, whose
  Mandelbox fills the view (`closeup.jpg`), it takes 9.9 ms.
- **Pushing vertices in is no cheaper**, except close up. The same folds move the vertices of a
  finely cut mesh, straight inwards. At 6.2 million triangles, as `props.jpg` shows it, it is
  still ragged and has no holes, and costs 11 to 31 times as much in the four shots. At 0.85
  million it is coarser than that, and still costs more than the marching there.
- **48 texels are nearly as good as 96** (`fields.jpg`): the fractal itself is not baked, so only
  the thin parts gain from more. The field is off by at most half a texel at the points checked.
- Each number is the median of 3 bursts, timed as above. They differ by up to 0.9 ms, by 1.4 ms
  close up and for the 0.85 million triangles, and by 13 ms for the 6.2 million.
- With steps a quarter as long, 0.05-0.55% of the pixels change, so the march misses next to
  nothing.

Limits: thin parts, such as the bird's legs and the skull's horns, are carved right through and
come apart. The walker collides with the uncarved model. Decals stay whole over the carving.

### A fractal object for other games

`FractalObject` (`fractal_object.gd`) is a node, a `MeshInstance3D` that carves itself: a mesh, a
preset, and for a mesh that is not a primitive its baked field. It goes into any Forward+ scene
beside ordinary meshes, and into other Godot projects as an addon.
`Scenes/Experiments/RayMarchObject/RuinsVista` is RuinsVista with a few before the gate, in the menu
under Ray marching > Free-standing fractals as "Fractal objects in an ordinary scene": one floats and turns, one is a box you can push, three
share a preset with different seeds, one carves itself as you come near, and one is a carved model.
`Screenshots/raymarch_object/` has its shots, `demo.mp4`, and `meet.jpg`, where plain bars go
through a carved box and shade it.

```
python Experiments/RayMarch/tools/export_addon.py <project> [--stock]
godot --path . -s res://Experiments/RayMarch/tools/bake_fields.gd -- --mesh <file> [--texels <n>]
godot --headless --path . -s res://Experiments/RayMarch/tools/build_object_demo.gd
godot --path . -s res://Experiments/RayMarch/tools/object_test.gd -- check|intensity|meet|motion|bench [--out <dir>]
```

- **The export** writes `<project>/addons/fractal_object/`: the node, shaders, presets, the baker,
  an example scene and a README (`addon_README.md`), with every path pointed there. The code is
  kept here only, so change it here and export again. In a project with nothing else in it, the
  example runs on the fork's build without errors.
- **`--stock`** leaves out `depth_prepass_disabled` and `depth_behind`, which only our fork has, so
  each pixel is marched twice (see "In the depth prepass" under What it costs). That copy also runs
  on the fork's build. **It has not been run on a stock Godot**, as none was at hand. By the
  engine's history, the other things it uses came by 4.5.
- **The mesh's own materials are not touched.** The carved ones go to the renderer alone, so no
  scene saves them.
- **`intensity`** goes from the plain mesh to all of the preset (`intensity.jpg`), and is cheap to
  animate. At 0 the mesh is drawn as if the node were not there.
- **`pattern_seed`** tells objects of one preset apart, if that has a `drift_seed`. It does not
  depend on where the object stands, so a moving one keeps its pattern.
- **`collider`** makes one of the plain mesh: a shape of the physics body above it, or a body of
  its own that moves with the node.

| GPU ms, 1920x1080, RTX 3090, D3D12 | A Wide | B Gate | C Aerial | E Fractals | F Skull | G Near |
|---|---|---|---|---|---|---|
| Without the objects | 1.3 | 1.2 | 1.2 | 1.2 | 1.3 | 1.5 |
| As plain meshes | 1.2 | 1.1 | 1.1 | 1.2 | 1.3 | 1.3 |
| **Carved** | 1.5 | 2.0 | 1.1 | 2.2 | 2.8 | 2.0 |

All seven objects together cost 0.5 to 1.6 ms close by, and 0.3 ms or less from afar. The GPU was
busy with other programs, so each number is the fastest frame of 63 bursts; the first two rows,
which should be the same or rise, show that they are good to about 0.2 ms (`object_bench.json`).

Limits: Forward+ only, and even scale only. Collisions are with the plain shape. A camera inside
sees through it. The primitives take one colour and no texture. FSR 2 knows how the object
moves but not how its pattern does, so a pattern in motion smears.

### Fractal sets that stand free

`Screenshots/raymarch_sets/overview.jpg` shows two scenes with fractals of other kinds, in the
menu under Ray marching > Free-standing fractals and Ray marching > Carved buildings, and
`Gallery/bench.mp4` a flight through the first:

- **Gallery of fractal sets** (`Scenes/Experiments/RayMarchGallery`): 22 of them on plinths, and a
  giant at the end that changes as you walk up to it.
- **Fractal sets in the walls** (`Scenes/Experiments/RayMarchSets`): Blockout with the same sets in
  the cells its other fractals are carved into (`apply_raymarch --theme sets`).

```
godot --path . -s res://Experiments/RayMarch/tools/bake_paths.gd -- [--only lorenz,aizawa] [--texels <n>]
godot --headless --path . -s res://Experiments/RayMarch/tools/build_gallery.gd
godot --path . -s res://Experiments/RayMarch/tools/sets_test.gd -- check|sheet|overstep|grow|motion|bench [--out <dir>] [--preset <a,b>] [--short <part>]
```

`sheet.jpg` shows every preset but those of the next two sections. The families (`sdf_sets.gdshaderinc`):

| Family | What it is | `fold_offset` means |
|---|---|---|
| `BULB` | the Mandelbulb | the power, and what is added to its two angles, which makes it writhe |
| `JULIA` | a slice of a quaternion Julia set | the constant: along the upright axis, across it, out of the slice |
| `KLEINIAN` | a pseudo-Kleinian set, like coral or sponge | the box it folds in |
| `PATH` | a tube along a baked path: the Lorenz, Aizawa, Thomas and Halvorsen attractors | nothing |

- **Standing free** (`free_standing` in a preset, `sdf_free.gdshaderinc`): the mesh, a box or a
  sphere, is only the room the set is looked for in. It is lit, shadowed and hidden as any mesh.
  `FractalObject` takes these presets too: `intensity` then grows the set from nothing
  (`grow.jpg`), and its collider is the whole box or sphere.
- **In a wall:** the first three families work in a preset that does not stand free, as the folds do.
- **Combined:** `skin` carves a set's surface with another preset's folds (`bulb_carved`,
  `julia_carved`), and `core_blend` melts it into a rounded box (`julia_grown`). A drift moves the
  shape of the whole object by its distance from the camera (`bulb_near`).
- **Attractors** have no distance formula. `bake_paths.gd` follows a point along each and bakes the
  way to its path into a 3D texture, 2.5 to 3.2 MB each. Strands too close for the grid are pushed
  apart, so where the path is crowded it is not quite the true one. `path_radius` ends at about 0.02.
  `run_rate` sends lights along the path.

| GPU ms, 1920x1080, RTX 3090, D3D12: one set filling the view | |
|---|---|
| Ground and sky alone | 0.9 |
| Attractors | 1.4 to 1.5 |
| Julia sets | 2.3 to 2.4, carved 3.3 |
| Coral and sponge | 2.3 to 2.6 |
| Mandelbulbs | 2.9 to 3.4 |
| The same sets in a wall | 2.4 to 3.0 |

| GPU ms, least and most of the scene's shots | 1920x1080 | 3840x2160 | 3840x2160, FSR 1 at 0.5 |
|---|---|---|---|
| Plain Blockout | 1.8 to 2.1 | 6.6 to 7.3 | 3.2 to 3.4 |
| **Gallery**, before it grew by the next section's | 5.3 to 6.5 | 12.1 to 17.7 | 6.5 to 7.7 |
| **Sets in the walls** | 3.7 to 8.5 | 14.5 to 26.5 | 4.9 to 9.8 |

Each number is the fastest frame of many bursts, 64 a set and 15 a scene, as other programs used
some of the GPU (`sets_bench_sets.json`, `sets_bench_scenes.json`).

**Holes:** all these distances are estimates, so the presets take 0.6 to 0.8 of each step.
`overstep` finds at most 2.5% of the pixels changed by steps a quarter as long, at the edges of fine
detail; no part of a set is missing.

Limits: a camera inside the box or sphere sees nothing of the set. A power that is not whole leaves a
seam on the Mandelbulb's back. The shadow of an attractor is grainy, as its tube is hardly wider than
the shadow map's texels. Prefabs of joined solids take the three families of folds only.

### Richer attractors

`Screenshots/raymarch_attractors/sheet.jpg` shows 13 presets that go further than one plain tube. All
but `chen_lines` are in the gallery of fractal sets; the plain attractors stay as presets.

| Presets | What they are |
|---|---|
| `lorenz_lines`, `aizawa_lines`, `thomas_lines`, `halvorsen_lines`, `dadras_lines`, `chen_lines`, `wings_lines` | two or three lines each, broken into pieces, thin where the point runs fast |
| `lorenz_carved`, `thomas_carved` | a thick tube carved by a Menger sponge; the second gives light from inside |
| `julia_halvorsen` | a Julia set that an attractor's tube melts into |
| `bulb_aizawa` | a Mandelbulb with a channel cut for the tube that runs through it |
| `julia_flow`, `bulb_flow` | a set whose space an attractor's flow has carried along |

- **Lines, gaps and thickness** are baked: a path in `PATHS` of `bake_paths.gd` says how many starts it
  has, how long its pieces and gaps are, and how thin it gets (`thin`, `taper`). Left out of the bake, a
  gap needs no care in the shader, and its ends are round. The field's second texture has the number of
  the line and the thickness beside the place along the path. `line_phase` moves the palette and the
  lights on from line to line.
- **Room:** two texels must stay free between tubes, or specks are seen there. So the lines, 0.04 thick
  at most, are pushed 0.085 apart on a grid of 144, and the bake prints how much of the path is still
  too crowded. The preset's `path_radius` should be the path's `radius`: where strands of unlike
  thickness meet, the bake has chosen the nearer surface by it.
- **A thick tube** needs a path of its own, with few strands far apart (`lorenz_thick`). Its preset takes a
  `skin`, as `BULB` and `JULIA` do. The light then comes from what is carved out.
- **A path beside a set:** a `BULB` or `JULIA` preset with a `path` too (`free_<hull>_<set>_path.gdshader`).
  `path_blend` melts the two, `path_channel` cuts a channel that much wider than the tube, and
  `path_phase` gives the tube other colours. Use a box as the hull: a sphere cuts the path's ends off.
- **Carried along** (`flow_time`, `free_<hull>_<set>_flow.gdshader`): each point moves for a while by the
  Thomas attractor's rule for speed, without its friction, before the set is asked. That rule is three
  sines, whose slope is never over 1, so the distance has a bound everywhere. The other attractors' rules
  have none. `warp_waves`, `warp_seed` and `warp_rate` work as for the bending below.

| GPU ms, 1920x1080, RTX 3090, D3D12: one filling the view | |
|---|---|
| Ground and sky alone | 1.0 |
| The plain attractors | 1.5 to 1.6 |
| Broken lines | 1.4 to 1.8 |
| Carved tubes | 1.6 to 1.9 |
| Carried along | 2.6 to 2.9 (`julia` 2.5, `bulb` 2.8) |
| `julia_halvorsen`, `bulb_aizawa` | 2.9, 3.6 |

The gallery's shots take 3.8 to 5.4 ms at 1920x1080, 8.3 to 13.6 at 3840x2160, and 4.4 to 5.7 with FSR 1
at 0.5, where plain Blockout took 1.2 to 1.4, 4.1 to 4.9 and 2.1 to 2.8 in the same run
(`sets_bench_sets.json` and `sets_bench_scenes.json` there).

With steps 20 times as short at most 2% of the pixels change, at the edges of `lorenz_carved`'s holes
(0.8% for the lines).

**Limits:** a field of lines takes 20 to 37 MB of video memory, a plain one about 10; on disk 3 to 9 MB.
From 25 m the thin lines flicker somewhat more than the plain tubes (in a slow move 33% of the pixels of
`lorenz_lines` jump against 27% of `lorenz`, 12% of `aizawa_lines` against 7%). Their shadows are grainy.

### Fractals that are no kaleidoscope

`Screenshots/raymarch_uneven/overview.jpg` shows a second gallery, `Scenes/Experiments/RayMarchUneven`,
in the menu under Ray marching > Free-standing fractals > Gallery of uneven fractals. Its 12 sets and
the giant at the end look the same through no mirror: their levels differ, or what they repeat goes
along a line. `sheet.jpg` there shows the 13 presets. `build_gallery.gd` builds both galleries.

| Family | What it is | Presets |
|---|---|---|
| `SEAHORSE` | flat Julia sets stacked up, whose constant moves on the way: spirals grow, split and melt into each other | `seahorse`, `seahorse_shell`, `seahorse_twist`, `seahorse_beads` |
| `UNEVEN` | another kind of fold at each level, each with a turn and a shift of its own | `uneven_crag`, `uneven_growth`, `uneven_reef` |
| `SPIRAL` | beads along a spiral, each bead another such spiral or left whole | `spiral_curls`, `spiral_pearls` |
| `CHAIN` | circles that touch, with spirals between them, as in the book "Indra's Pearls" | `chain`, `chain_bent` |
| `BULB`, `JULIA`, bent | the old sets in space that three waves bend | `bulb_bent`, `julia_bent` |

- **`SEAHORSE`:** `fold_offset` is the constant halfway up and how far the slices turn. `stack_path` and
  `stack_bend` move the constant; steps of 0.01 to 0.1 are much already. Good places are the edges of
  the Mandelbrot set: -0.75 + 0.13i (seahorses), 0.284 + 0.012i (elephants), -0.4 + 0.57i. `stack_foot` is
  how many levels there are at the foot: few make a stout trunk that splits on its way up.
- **`UNEVEN`:** `level_kinds` lists the folds (`BOX`, `SURF`, `POWER`, `MIRROR`), begun again after the
  last. `level_seed` draws the turns and shifts, and `level_variety` says how large they are. Another seed
  is another rock; many are loose dust, so look at a sheet.
- **`SPIRAL`:** the turn from bead to bead, how much smaller each is, and how far the spiral is drawn out.
  Beads are made small enough never to reach into the next round, which its distance relies on.
- **Bending** (`warp_height`, `warp_waves`, `warp_seed`, `warp_rate`) works on these four families, `BULB`
  and `JULIA`, standing free and without a skin (`free_<hull>_<set>_warp.gdshader`). The distance is
  divided by the most that the waves can stretch space, so steps get shorter: 1.9 times for `julia_bent`.

They stand free only. In a wall, mirrored cells make a kaleidoscope of them again, and cells that are
not mirrored show their seams.

| GPU ms, 1920x1080, RTX 3090, D3D12: one set filling the view | |
|---|---|
| Ground and sky alone | 1.0 |
| `SPIRAL` | 2.7 to 3.2 |
| `CHAIN` | 3.6, bent 5.8 |
| `SEAHORSE` | 3.9 to 5.8 |
| `UNEVEN` | 5.6 to 7.1 |
| `julia_bent`, `bulb_bent` | 3.5, 4.7 |
| For comparison, `julia` and `bulb` in the same run | 2.9, 3.4 |

The whole gallery takes 5.6 to 8.0 ms at its shots, 15.0 to 21.7 at 3840x2160, and 6.7 to 8.8 there with
FSR 1 at 0.5; the first gallery took 4.8 to 6.2, 12.5 to 18.7 and 6.0 to 7.5 in the same run
(`sets_bench_sets.json`, `sets_bench_scenes.json`).

**Holes:** `overstep --short 0.05`, with steps 20 times as short, changes at most 3.7% of the pixels from
close by and 1.5% of the whole set, at the edges of fine detail. `chain_bent` and `uneven_growth` are the worst.

**Limits:** from afar `uneven_crag` and `uneven_growth` flicker somewhat more than `coral` (in a slow move
at 25 m, 22% and 20% of the pixels jump, against 18%); the others flicker less. `uneven_crag` reaches its
hull, and is cut off round there. The shadows of thin stems are grainy, as the attractors' are.

### Trees out of folds

`Screenshots/raymarch_trees/overview.jpg` shows **Grove of marched trees**
(`Scenes/Experiments/RayMarchTrees`, in the menu under Ray marching > Plants and
creatures), and `Grove/bench.mp4` a walk through it: 12 trees, each one box and a formula, with every leaf and needle there up close, wind,
and light through the leaves. `sheet.jpg` has every preset from four sides beside an EZ-Tree tree,
and `near.jpg` each from 0.6 to 50 m.

```
godot --path . -s res://Experiments/RayMarch/tools/bake_trees.gd -- [--only tree_broad,tree_fir]
godot --headless --path . -s res://Experiments/RayMarch/tools/build_grove.gd
godot --path . -s res://Experiments/RayMarch/tools/tree_test.gd -- check|sheet|near|seeds|fit|overstep|motion|dolly|bench [--out <dir>] [--preset <a,b>]
```

| Preset | What it is |
|---|---|
| `tree_broad`, `tree_autumn` | a broad-leaved tree, green and in autumn |
| `tree_bare` | the same way of growing without leaves, and with one more level of twigs |
| `tree_fir` | layers of sloping branches with needles |
| `tree_strange` | crooked, violet, with leaves that glow |

**To use one:** give a `FractalObject` the preset and a box of its `hull_size`, standing on the
ground. `pattern_seed` picks one of three trees, `intensity` grows it, and the collider is the
trunk alone. A camera may go in under the crown: the box's back is drawn by a second pass
(`*_inside.gdshader`). A new tree is a new `tree_seed` (`tree_test.gd -- seeds` shows twelve).
**After any change to a tree's shape, bake its field again**; colours and wind need no baking.

**How it works** (`sdf_tree.gdshaderinc`, `raymarch_tree.gdshaderinc`, `raymarch_tree_preset.gd`):

- **Folds that turn, not mirror.** At each fork space is cut into three wedges round the branch, and
  the wedge a place is in is turned onto one branch. Which wedge it was goes into a number, and that
  number gives the branch its own angle, length and bend. So a tree of seven levels costs seven
  steps of a loop, and no two of its branches are alike.
- **The price is at the wedges' sides:** the distance knows nothing of the next wedge, so no step goes
  past a side, and what grows over one is cut off. Branches that lead back over their parent's
  foot lean out less for that reason (`inward`).
- **Leaves** sit in cells along the last twigs, three round it. Further away the last twigs go one by
  one and the leaves left grow, down to `levels_least`.
- **A coarse baked field** (three trees in one 3D texture of 9 cm texels, 0.7 to 1.7 MB) carries a ray through
  the open parts of the crown, and gives the shade inside it. The folds are asked only close to
  something.
- **Wind** bends the whole tree, sends waves through it, and swings the last twigs and the leaves. The
  shadow is marched in the same wind.

**Folds or a baked skeleton?** The plan was to fall back on a skeleton baked into a texture if the
folds looked like a kaleidoscope. They do not, so it was not built. The folds give leaves at any
distance and new trees from a number, for next to no memory. What they do not give is speed:

| GPU ms, 1920x1080, RTX 3090, D3D12 | filling the view | under the crown | from 30 m |
|---|---|---|---|
| Ground and sky alone | 0.9 | 0.8 | 0.9 |
| `tree_broad` | 7.1 | 11.4 | 2.4 |
| `tree_autumn` | 6.9 | 10.6 | 2.4 |
| `tree_bare` | 4.6 | 10.5 | 2.1 |
| `tree_fir` | 3.1 | 7.6 | 1.4 |
| `tree_strange` | 9.0 | 11.4 | 2.6 |
| EZ-Tree, polygons | 1.0 | 1.1 | 0.9 |

| GPU ms, the grove | Entry | Under a crown | Middle | Strange tree | From above |
|---|---|---|---|---|---|
| 1920x1080 | 9.1 | 15.0 | 11.7 | 7.4 | 7.5 |
| 3840x2160 | 26.2 | 48.0 | 32.8 | 18.8 | 18.6 |
| 3840x2160, FSR 1 at 0.5 | 9.7 | 15.7 | 12.3 | 8.1 | 8.0 |
| 1920x1080, an EZ-Tree tree for each | 1.3 | 1.3 | 1.3 | 1.1 | 1.2 |

Each number is the fastest frame of 14 bursts, as other programs used some of the GPU
(`trees_bench.json`). Since the `discard` left the march's loop (see What it costs, above) one tree takes 2 to
15% less than here, and the grove 3 to 8% less. So a marched tree is for a few that are looked at closely or are meant to be
odd; a forest is for polygons. Rays through a crown differ a lot in length, and the
longest of a group of pixels sets its time. That is why `max_steps` is as low as 64: a ray that
runs out shows what is behind the tree.

**Checked:**

- `overstep`, against steps a quarter as long, finds 0.2 to 1.2% of the pixels changed with the whole tree
  in view. Close to a crown it is 2.2 to 5.5%, mostly where rays ran out in the leaves. The fir
  has up to 9.6% near its trunk, where small gaps between its needles close.
- **Flicker** (`dolly`, then `shimmer.py`): the pixels that jump by over 30 levels between frames that
  the 4x4 reference does not, in a slow move at 10 to 50 m. Without anti-aliasing 1.7 to 5.6%, with TAA 0.8 to 3.4%, with
  FSR 2 0.6 to 2.1%. The strange tree is the worst and the fir the best. Use one of the two.
- **Motion** (`motion`, read with `motion.py`): 4 s in the wind for each tree and a walk in under a
  crown and out again, with no held or missing frame.

Limits:

- A few thin twigs still end cut off or hang loose, which shows on the bare tree from close by.
- The box must have the proportions of `hull_size`, and the scale must be even.
- TAA and FSR 2 are told nothing of the wind, so twigs that move fast smear a little.
- Forward+ only, as with all marched objects.

### Ferns, tendrils and creatures

`Screenshots/raymarch_life/overview.jpg` shows **Garden of living things**
(`Scenes/Experiments/RayMarchLife`, in the menu under Ray marching > Plants and
creatures), and `Garden/bench.mp4` a walk through it: ferns, flowers and creatures that sway, breathe and open as you come near, on the
ground and rooted in the carved walls and columns. `sheet.jpg` has every preset shut, half open and
open, and `near.jpg` each from 0.3 to 20 m.

```
godot --headless --path . -s res://Experiments/RayMarch/tools/build_garden.gd
godot --path . -s res://Experiments/RayMarch/tools/life_test.gd -- check|sheet|near|seeds|fit|overstep|motion|dolly|bench [--out <dir>] [--preset <a,b>]
```

**On a Mac** a shader may have 31 varyings, of which the engine takes 15; Windows allows 32. One too many, and
the thing is a plain white box. Those with arms have exactly 31, so a new varying needs another to go: `check`
fails on Windows too if a `life_*` shader has more. The one shader error it prints at its start is meant to be.

| Preset | `kind` | What it is |
|---|---|---|
| `life_fern`, `life_fern_night` | `FERN` | a fern that uncurls, and a violet one with lights running to its tips |
| `life_tendril` | `TENDRIL` | curling tendrils with leaves |
| `life_vine` | `VINE` | a vine that climbs round a column; the column is another object |
| `life_romanesco`, `life_buds_ember` | `BUDS` | buds made of buds, on a golden-angle spiral |
| `life_cauliflower`, `life_broccoli`, `life_sunflower`, `life_allium`, `life_pine_cone` | `HEAD` | parts made of parts: round ones on a dome of several heads, the florets of a disc with petals round it, flowers all over a ball, and the scales of a closed pine cone |
| `life_succulent`, `life_lotus` | `ROSETTE` | thick petals, and a flower on a stalk |
| `life_anemone` | `CREATURE` | arms on a column; shy, it shuts as you come near |
| `life_jelly` | `CREATURE` | a bell that beats, with arms hanging from it |
| `life_hydra` | `CREATURE` | its body has the Mandelbox's folds for a skin |
| `life_dragon_tail` | `CREATURE` | one long arm out of the ground, with scales and a crest |
| `life_basilisk` | `CREATURE` | banded scales on its arms and its body |
| `life_pangolin` | `CREATURE` | large raised scales; shy, it rolls up as you come near |
| `life_furball` | `CREATURE` | a round body with long fur and two eyes that follow you; it wakes and fluffs up as you come near |
| `life_caterpillar` | `CREATURE` | a furry caterpillar in rings of two colours; waves run through it, and it lifts its head and looks at you |
| `life_moss` | `CREATURE` | a cushion of moss for the ground, or for a wall with the box turned |
| `life_seahorse`, `life_sea_dragon`, `life_ammonite`, `life_crawler`, `life_colony`, `life_glowchain` | `CHAIN` | bodies of rings: see "Chains of rings" below |
| `coral_breath` | a `RayMarchPreset` | the coral of the sets above, breathing |

**To use one:** give a `FractalObject` the preset and a box of its `hull_size`, standing on the ground.
On a wall, turn the box so that its y axis points away from the wall. `pattern_seed` makes
another one of the kind, and `intensity` grows it from nothing. The collider is the stem or body alone.
A camera may go into the box.

**To make a new one:** copy the nearest preset and change its numbers; `kind` says which group of them
counts. Nothing is baked. Then run `fit`, which fails if it is cut off by its box, and `overstep`.

**How it works** (`sdf_life.gdshaderinc`, `raymarch_life.gdshaderinc`, `raymarch_life_preset.gd`):

- **Arms are chains of arcs.** An arm has 6 arcs, and the way to an arc is exact. The vertex shader
  works out the arcs once for each ring of arms, and each pixel folds space round the axis onto the
  arms nearest to it. Leaves and leaflets are repeated along the arm, so their number costs nothing.
- **Movement goes from the root to the tip.** Each arc bends a little later than the one before it,
  so a sway travels outwards. The lights along an arm run the same way.
- **Opening** bends all arcs at once. `open_near` and `open_far` are the camera's distances at which it is
  open and shut; with the larger one as `open_near` it is shy. Both 0 leave it at `open_most`.
- **Buds** need no loop over the spiral: a place's angle and height say which two buds are nearest, and
  the same is done again inside a bud, `bud_levels` times.
- **Light comes through** what is thin (`through_color`, Godot's backlight).

| GPU ms, 1920x1080, RTX 3090, D3D12 | filling the view | from 0.5 m | from afar |
|---|---|---|---|
| Ground and sky alone | 0.8 | 0.8 | 1.0 |
| `life_vine` | 2.1 | 9.3 | 0.9 |
| `life_buds_ember`, `life_romanesco` | 2.0, 2.8 | 4.2, 8.7 | 1.1, 1.1 |
| `life_lotus`, `life_succulent` | 5.2, 7.8 | 17.7, 23.0 | 1.5, 2.2 |
| `life_fern`, `life_fern_night` | 6.6, 9.1 | 16.5, 20.1 | 1.8, 1.8 |
| `life_jelly`, `life_hydra`, `life_anemone` | 7.2, 9.3, 10.1 | 15.3, 15.0, 18.6 | 1.5, 1.9, 2.3 |
| `life_tendril` | 10.5 | 18.7 | 1.9 |

| GPU ms, the garden | Gate | Wall | Buds | Pool | Reef | Hydra | From above |
|---|---|---|---|---|---|---|---|
| 1920x1080 | 9.6 | 9.1 | 8.3 | 5.4 | 9.3 | 6.4 | 5.5 |
| 3840x2160 | 25.0 | 24.6 | 21.3 | 13.9 | 23.5 | 18.7 | 14.4 |
| 3840x2160, FSR 1 at 0.5 | 10.2 | 10.0 | 9.4 | 6.4 | 10.3 | 7.2 | 6.5 |

Each number is the fastest frame of 7 rounds of bursts, as other programs used some of the GPU
(`life_bench.json`). They are cheap from afar and dear with the nose in them, like the trees.

**Checked:**

- `overstep`, against steps a quarter as long, finds 0.1 to 0.9% of the pixels changed with the whole
  thing in view, and 0.2 to 3.4% close to it. The romanesco and the night fern are the worst.
- `fit`: none is cut off by its box, shut, half open or open. It looks at 7 seeds of each, at 16 fixed
  moments over the whole sway (`life_moment`), so its answer is the same each time. All presets take
  about 3 minutes; `--preset` splits them.
- **Flicker** (`dolly`, then `shimmer.py`), of fern, tendril, vine, romanesco, lotus and anemone: the
  pixels that jump by over 30 levels between frames that the 4x4 reference does not, in a slow move at 3 to
  20 m. Without anti-aliasing 0.5 to 1.1%, with TAA 0.1 to 0.7%, with FSR 2 0.1 to 0.3%. The romanesco
  is far worse, 2.5 to 3.0%, and neither helps it much (2.1 to 2.9%).
- **Motion** (`motion`, read with `motion.py`): 3 s still and a walk up to each that opens, with no
  held or missing frame and no sudden jump of the picture. The night fern and
  the ember buds were not among them.

Limits:

- **Use a sharp sun** (`light_angular_distance` 0), as the garden does. Godot's blurred sun shadows
  leave dots on small casters; a plain ellipsoid mesh has them too.
- The box must have the proportions of `hull_size`, and the scale must be even.
- An arm bends by 6 arcs and no more, as the graphics card passes only so much from vertex to pixel.
- The leaves of a vine and the arms of a ring do not know of each other, and may go through one another.
- TAA and FSR 2 are told nothing of the movement, so what moves fast smears a little.
- Forward+ only, as with all marched objects.

### Chains of rings

`Screenshots/raymarch_life/chains.jpg` shows six living things that repeat along a line instead of round a middle, and `reef.jpg` and
`Reef/bench.mp4` the **Reef of chains** they live in (`Scenes/Experiments/RayMarchReef`, in the menu under Ray marching > Plants and
creatures). `tools/build_garden.gd` builds it along with the garden.

| Preset | What it is |
|---|---|
| `life_seahorse` | bony rings with ridges and thorny knobs, a fin on its back, a head with a snout and a crown |
| `life_sea_dragon` | the same, longer, with leaves all along that wave |
| `life_ammonite` | a ribbed shell, with a soft head and arms at its mouth |
| `life_crawler` | plates, and a pair of legs on each, which step one after the other |
| `life_colony` | a curled stem with curled arms, smaller ones on those, and again; it unrolls as you come near |
| `life_glowchain` | a curled chain that glows between its rings, with a crest of small ones |

**How it works** (`sdf_chain.gdshaderinc`; the preset's group "Chain"):

- **Two spines grow back to back** from the hip, one to the head and one to the tail, of 6 arcs each. How far each arc bends, open and
  shut, and how thick it is there are lists in the preset, so a belly, a neck and a curled tail are only numbers. A length of 0 leaves a half
  out. This takes the same 31 varyings as the arms of the others.
- **Rings** stand closer and closer to the tip. `ring_high`, `corner_high` and `knob_high` are the bones, `ring_round` makes waves of
  the sharp edges, and with `thorn_high` some knobs have thorns.
- **What grows at the rings** (`side_kind`): curled chains, leaves or legs, on every `side_every`-th ring, in one, two or four rows.
- **A curled chain is the end of a spine once more**, moved, turned and made smaller, and so are those on it. So the shape repeats itself
  as in the seahorses of the Mandelbrot set, costs no more varyings, and all of it unrolls at once.
- They look to the box's x. `solid_part` is an upright cylinder round the box's middle.

**To make a new one,** copy the nearest and change its lists; more than 0 in `spine_open` bends the head's half to x and the tail's half away from it.
`life_test.gd -- fit` says how large its box must be.

| GPU ms, 1920x1080, the ground included, the GPU slowed by heat to a third | filling the view | far | from 0.4 m |
|---|---|---|---|
| `life_seahorse` | 3.7 (measured cooler) | 3.0 | 37 |
| `life_glowchain` | 14 | 4.9 | 47 |
| `life_sea_dragon` | 13 | 4.4 | 105 |
| `life_crawler` | 12 | 5.0 | 83 |
| `life_ammonite` | 16 | 5.1 | 69 |
| `life_colony` | 27 | 4.1 | 92 to 115 |
| for comparison: `life_fern`, `life_anemone` | 18, 19 | 5.9, 6.3 | 47, 51 |

Compare within this table only: cool, the fern takes 6.6 ms filling the view, about a third of this. The walk through the reef took 1.8 times as long as the garden's.

**Checked:** `check`, with the varyings; `fit`; `overstep`, at most 0.12% of the pixels off with all in view and 1.1% close to it (the sea dragon,
the others at most 0.4%); `holes`, 1 to 53 places in 12 pictures. **Flicker** from 3 to 20 m: 0.4 to 1.3% of the pixels without anti-aliasing, 0.1 to 0.7% with FSR 2. A `wrap_texels`
of 64 pays for all but the ammonite, 10 to 45% close by. As impostors they are closer to the marched ones than those are to themselves half a pixel aside.

Limits:

- The bones are thin and steep, so rays along the body need short steps: `BONES_STEEP` in the shader. With less, pieces of them go missing.
- In the crease between two turns of the ammonite's shell a few specks show from under half a metre, and light comes through between its ribs.
- Only the nearest three rings are asked for what grows on them, five where that is long. Longer and closer, pieces would be cut off.
- The crawler's legs reach for the height of its box's floor, not for the ground of the scene.

### Longer steps for living things

A living form's march takes 0.85 of the distance its formula gives (`relaxation`), as some formulas say a little too much.
`life_anemone`, `life_jelly`, `life_hydra`, `life_lotus` and `life_succulent` take all of it: 11 to 16% less GPU time
from 0.4 m (6 to 12% filling the view), and close up fewer pixels off than before.

| GPU ms from 0.4 m, 1920x1080, the ground included | 0.85 | 1.0 |
|---|---|---|
| `life_anemone` | 29.5 | 25.7 |
| `life_jelly` | 26.0 | 21.8 |
| `life_hydra` | 31.3 | 27.5 |
| `life_lotus` | 45.0 | 40.3 |
| `life_succulent` | 59.0 | 51.9 |

In the garden the pool and the reef take about 8% less, the other views 0 to 7%, which is hardly more than noise.

- **Not for the others.** The romanesco, the tendril, the fern and the ember buds get up to 1.7 times as many pixels off. The
  pangolin, the dragon's tail and the vine gain under 10%.
- **Tried and left out:** stepping 1.2 to 1.6 times as far, and going back where the empty balls of two places do not
  meet. 1.2 gains 0 to 9%; at 1.4 and more, going back costs what is gained. A faster `creep`, or fewer steps, spare next to
  nothing and make the edges worse.

### Missing pieces of living things

Close up, pieces of the tendril's leaves, the ferns' fronds and the jelly's arms used to go missing for moments. There were
three reasons:

- **The tendril's leaves lean, and the rows they were looked for in did not.** Now the rows lean too, and the leaves have their
  whole tips, which were cut straight before.
- **A third arm can be nearer than the two at a place's angle**, as arms slant to their sides. With `arms_asked = 3` a preset
  asks that one too, where it may matter and the camera is within about 8 m (at 1080p). `life_tendril`, `life_fern` and
  `life_fern_night` do. The others gain little by it and ask two.
- **Rays along edges counted as hits too soon.** `creep` is 0.01 instead of 0.04 for all living forms, and with a wrap a
  third more steps are allowed.

`life_test.gd -- holes` counts places of 16 x 16 pixels with a quarter of them off, in 12 pictures close by, against an exact march:

| without a wrap | two arms asked | three |
|---|---|---|
| `life_tendril` | 68 | 21 |
| `life_fern` | 48 | 4 |
| `life_fern_night` | 34 | 14 |

It costs these three 14 to 26% more GPU time from 0.4 m, 35 to 40% filling the view, and nothing that can be told from afar.

### A tight wrap for living things

Most rays through a form's box hit nothing, and find that out by asking its costly formula. With
`wrap_texels` in a `RayMarchLifePreset`, a coarse grid over the box says how far a ray may safely go, and
the formula is only asked close to the thing. `life_fern`, `life_fern_night`, `life_anemone`, `life_jelly`, `life_basilisk`,
`life_tendril` and `life_hydra` have one, of 64 points along the longest side; the default is 0, none. A `FERN`, `TENDRIL`,
`BUDS` and a `CREATURE` without fur can have one. It pays for what is spread out, with arms: the dragon's tail, the pangolin,
the romanesco and the ember buds are compact, gain nothing or lose, and go without.

```
godot --path . -s res://Experiments/RayMarch/tools/life_test.gd -- wrap|still|walk|holes|count|cost [--preset <a,b>] [--wrap 32,64,96] [--cells 6,9] [--views far,close] [--vary relaxation=1.0,creep=0.1] [--against arms_asked=3]
```

- **It is drawn anew each frame**, in the pose of that frame (`raymarch_wrap.gd`, `life_wrap.gdshaderinc`), by the
  same formula: 0.1 to 0.25 ms for 64 points, about 1 MB. So it fits however the arms bend.
- **It says for which pose it is.** Where that is not the one being drawn (a second camera, the editor, the
  first frame), the thing is marched as without it.
- **It is coarser the smaller the thing is in the picture**, 9 pixels to a cell, and below 120 pixels there is none. Only the
  part of the texture that the grid needs is drawn. The wraps of 30 things take 6 to 9% of the time of drawing them.
- **Fewer steps.** The way there takes no steps of the march now, so its limit is up to a third lower for the same quality.

| GPU ms, 1920x1080, one thing on the ground | the ground | without | with 64 |
|---|---|---|---|
| `life_fern`, filling the view | 1.0 | 7.4 | 6.2 |
| from afar | 1.1 | 2.3 | 2.0 |
| from 0.4 m | 1.3 | 30.3 | 18.0 |
| 30 of them | 1.2 | 12.5 | 10.8 |
| `life_anemone`, filling the view | 1.2 | 20.2 | 11.1 |
| from afar | 1.3 | 4.0 | 3.1 |
| from 0.4 m | 1.9 | 63.2 | 31.4 |
| 30 of them | 2.2 | 50.3 | 34.0 |
| `life_romanesco`, filling the view | 0.9 | 3.6 | 4.4 |
| from 0.4 m | 1.5 | 19.1 | 17.5 |
| `life_jelly`, filling the view | 6.1 | 25.4 | 19.3 |
| from 0.4 m | 8.6 | 59.8 | 37.3 |
| 30 of them | 2.8 | 63.9 | 41.3 |
| `life_basilisk`, filling the view | 6.2 | 30.3 | 22.6 |
| from 0.4 m | 8.2 | 65.0 | 48.5 |
| 30 of them | 2.3 | 47.8 | 29.9 |
| `life_fern_night`, from 0.4 m | 2.9 | 41.0 | 26.6 |
| 30 of them | 1.9 | 19.5 | 14.8 |
| `life_tendril`, filling the view | 3.7 | 38.3 | 20.4 |
| from 0.4 m | 8.1 | 68.7 | 35.3 |
| 30 of them | 5.8 | 45.4 | 28.1 |
| `life_hydra`, filling the view | 4.3 | 31.9 | 24.2 |
| from 0.4 m | 7.6 | 60.4 | 43.9 |
| 30 of them | 4.4 | 43.6 | 30.2 |

From afar, about 160 pixels large, these five are as fast with as without. In the garden their wraps take a quarter to a third
off the views of the hydra, the basilisk and the reef, and add 2 to 5% to the one from above.

The medians of rounds that take all in turn, on a shared and hot GPU: compare them within a row, not with other tables.

- **Asked 2 to 4 times less often, but not 2 to 4 times faster.** Far from the thing the formula is cheap; what costs
  is asking it close by, along the edges, and no grid saves that. The romanesco is compact, and gains next to nothing.
- **The picture** (`wrap`), against a march of steps a quarter as long: with 64 points as many pixels are off as
  without, or fewer (the fern filling the view 0.23% both, the anemone 0.19 against 0.20%).
- **On a walk** up to each as it moves (`walk`), against such a reference, a wrap cuts a piece off a leaf or an arm in fewer places
  than the march without one does. Both do it: the forms' own distances are a little too long in places, the tendril's leaves most.
- **A `discard` inside the march's loop slows all of it.** It comes after the loop now, for every living thing, with the
  same picture but for rounding. In the garden that alone takes off 10 to 21%, and the wraps up to 11% more;
  seen from above, where all is small, they cost 4% instead.

### A first pass for living things

From close by, rays spend much of their time on the way to the thing. With `first_pass` in a `RayMarchLifePreset`, a picture a third of
the size each way first finds how far all the rays near each other may go at once (`raymarch_first.gd`, `life_first.gdshaderinc`,
`granule_first.gdshaderinc`), and the full rays start there. The passes of all things in a view are drawn in one picture (`raymarch_first_atlas.gd`). It works beside a wrap too. It is on for `life_lotus`, `life_succulent`, `life_vine`,
`life_seahorse`, `life_sea_dragon`, `life_ammonite`, `life_tendril`, `life_dragon_tail`, `life_romanesco`, `life_fern`, `life_fern_night`, `life_basilisk`, `life_cauliflower`,
`life_broccoli`, `life_sunflower`, `life_allium` and `life_pine_cone`; the default is off. Fur, and a `CREATURE` with a `skin`, cannot have it.

GPU ms at 1920x1080, one thing on the ground, the pass itself and the ground included; and in how many places of 16 x 16 pixels something is
missing in 12 pictures (`holes`):

| | from 0.4 m, without | with | | in its box, without | with | | places missing, without | with |
|---|---|---|---|---|---|---|---|---|
| `life_succulent` | 59.0 | 33.1 | -44% | 50.3 | 34.6 | -31% | 50 | 15 |
| `life_lotus` | 47.4 | 27.5 | -42% | 53.1 | 36.4 | -31% | 18 | 1 |
| `life_vine` | 37.7 | 23.9 | -37% | 27.4 | 18.6 | -32% | 37 | 4 |
| `life_seahorse` | 63.1 | 47.5 | -25% | 48.9 | 36.0 | -26% | 19 | 17 |
| `life_sea_dragon` | 109.1 | 86.3 | -21% | 71.7 | 59.4 | -17% | 29 | 23 |
| `life_ammonite` | 37.9 | 30.6 | -19% | 20.9 | 15.8 | -24% | 53 | 52 |
| `life_tendril` | 49.7 | 40.4 | -19% | 41.2 | 38.9 | -6% | 18 | 6 |
| `life_dragon_tail` | 11.2 | 9.4 | -16% | 7.8 | 7.2 | -8% | 0 | 0 |
| `life_romanesco` | 31.6 | 27.0 | -14% | 25.4 | 21.9 | -14% | 254 | 172 |
| `life_fern` | 48.5 | 42.3 | -13% | 60.2 | 54.6 | -9% | 10 | 1 |
| `life_basilisk` | 39.2 | 34.9 | -11% | 58.9 | 52.8 | -10% | 2 | 1 |
| `life_fern_night` | 49.5 | 44.2 | -11% | 94.9 | 73.8 | -22% | 18 | 18 |

The GPU was hot and shared with other work: compare within a row. Two timings of the same differed by up to about 8%.

- **Fewer pieces go missing**, as rays no longer use up their steps on the way.
- **Only from close by.** It is drawn from where the thing is 1.6 times as large as the view is high (`LEAST`). Where a form only just fills the
  view, the pass cost as much as it saved, or up to 40% more, beside a wrap most of all.
- **In one picture** each thing has a rectangle, as large as its box is on the screen at a third of the size, laid out anew in each frame. It has room for nine times the whole view (16 MB at 1080p);
  what finds none is marched without a pass. That changed what a hundred cost, not one: timed again, the limit stays.
- **It goes by `trap.z` as the march does**: the distance is that of the nearest arms alone, and that says how far the others are at least.
- **Without it, for a reason:** `life_buds_ember` saves 5%, `life_pangolin` 6%, the furs 2 to 6%, `life_glowchain` 12% from 0.4 m but loses 17% in its box, `life_hydra` and
  `life_jelly` gain nothing sure from 0.4 m. `life_anemone` and `life_colony` lose more pieces with it (9 places for 5, 48 for 20); `life_crawler` too (2 for 1).
- **In place of the wrap** it is worse than beside it for all but the seahorse, where the two are level.
- To compare: `life_test.gd -- cost|holes|walk --preset <a,b> --vary first_pass=false`, or `=true` for one without.

### Impostors for hundreds of living things

With `impostor` on, a `FractalObject` with a living preset is drawn as a picture of itself once it is less than 140 pixels
large. **Meadow of hundreds** (`Scenes/Experiments/RayMarchMeadow`, in the menu under Ray marching > Plants and creatures) has 340 of
them, 60 of these moss. `Screenshots/raymarch_impostors/compare.jpg` shows them marched and as impostors, and `Meadow/bench.mp4` a walk through.

```
godot --headless --path . -s res://Experiments/RayMarch/tools/build_meadow.gd
godot --path . -s res://Experiments/RayMarch/tools/impostor_test.gd -- check|stills|light|motion|change|cost|crowd|walk [--out <dir>] [--preset <a,b>] [--pixels 140,80] [--set below_pixels=200.0]
```

**To use it:** tick `impostor`. The first such object makes a `RayMarchImpostors` node by itself; put one into the scene to change its
settings: `below_pixels`, `fade_time`, `most_wrong`, `texels_a_frame`, `fineness`, `atlas_size`, `sun`.

**How it works** (`raymarch_impostors.gd`, `life_capture.gdshaderinc`, `life_impostor.gdshaderinc`):

- **The same formulas draw the picture** (`life_surface.gdshaderinc` is shared), with a ray for each texel: colour, normal, depth, glow,
  roughness, occlusion and the light that goes through. No light is in it, so sun, shadows and other meshes work on it as on the marched one.
- **From where the camera is, not from fixed sides.** A thing has an older and a newer picture and shows the one fading into the other. When the
  newer is about a third of a pixel wrong, by how the view has turned and how the thing sways, the older one is drawn anew. The worst go first, up
  to 60000 texels a frame. The depth in the picture mends small turns of the view in between.
- **A third picture from the sun** gives the shadow its true shape.
- **One atlas and one draw call** for all, 64 MB at 2048 x 2048. The meadow's things use 1.2 to 4 of its 4.2 million texels, so 0.07 to 0.23 MB each.
  Where it is full, new pictures get coarser, and those that are finer than that are drawn anew, to make room.
- **Fur** has a light of its own, along the hairs, so its impostors have a shader of their own too (`life_impostor_fur.gdshader`, one more draw call
  where there is any) and their pictures hold which way the hairs go. With ordinary light they were 1.1 to 2.3 times as light as the marched ones
  from most sides; so they are within 3% (`light`).
- **A vine's** picture keeps its depth, so its column hides what is behind it as it does of the marched one.
- **The change over** takes 0.3 s: each pixel goes from one to the other at a time of its own. It goes back only at 1.15 times the size.

| GPU ms, 1920x1080, RTX 3090, 340 things | ground alone | all marched | with impostors | impostors among them |
|---|---|---|---|---|
| Shot A, on the path | 1.4 | 11.0 | 6.0 | 332 |
| Shot B, the middle | 0.8 | 12.2 | 7.0 | 320 |
| Shot C, looking back | 0.8 | 8.8 | 4.8 | 324 |
| Shot D, low | 0.8 | 7.0 | 3.7 | 307 |
| Shot E, from above | 0.8 | 9.1 | 2.8 | 334 |
| A walk of 80 m in 10 s, the middle frame, without the moss | | 17.7 | 8.4 | |
| its slowest frame | | 26.9 | 18.5 | |

| GPU ms, 120 of one kind, about 100 pixels large, swaying (`crowd`) | ground alone | all marched | impostors | of that new pictures |
|---|---|---|---|---|
| `life_furball` | 0.3 | 2.8 | 0.6 | 0.03 |
| `life_caterpillar` | 0.3 | 2.1 | 0.7 | 0.24 |
| `life_moss` | 0.3 | 1.7 | 0.7 | 0.20 |
| `life_vine`, with columns | 0.3 | 2.0 | 0.7 | 0.21 |

Fur and vines are cheap to march from afar, so they gain less than most: 120 ferns (`life_fern`) go from 10.4 to 0.9 ms. This is with
`--set atlas_size=4096`: so many so large fill the usual atlas, and their pictures would be coarser.

- **The impostors take about 1 ms in all**, 0.5 to 0.6 of it for new pictures (up to 1 ms with the GPU hot). The rest of the time is the 6 to 33 things
  still marched. On the CPU they take 1.6 to 1.7 ms with the moss, 0.9 to 1.2 without; on the walk, without it, 1.4 and at most 2.5.
- **`below_pixels = 200`** has 5 to 12 fewer things marched, and in the shots took 15 to 57% of the time of marching all, against 29 to 67% with 140. The pictures
  are as close, but the swap of a large one is easier to see.
- **How close:** at 140 pixels the marched and the pictured one differ in fewer pixels than the marched one does from itself seen
  half a pixel to the side, for all presets but two (`stills`): the furball (2.8 against 2.3%) and the moss (1.8 against 1.3%), whose edges are smooth in the picture, not grainy. At 80 and 40 pixels so for most; the pangolin differs more, and at 40 the tendril and the
  ember buds a little. With a picture taken 3 degrees off it holds for nearly all; at 8 degrees gaps open between leaves, but it is drawn anew long before.
- **On the walk** no frame changes more pixels than the same frame marched does (0.92 times as many at most).

The walk and the shots were timed at different heats of the GPU: compare within a row.

Limits:

- One camera, the viewport's current one, and one sun. Other lights are lit by, but their shadows have the shape that the sun sees.
- When the view turns fast round a thing (30 degrees a second), the frames in which its picture is swapped change about twice as many pixels as a marched one's.

### A least frame rate up close

A living thing that fills the screen is the slowest there is to draw. For that there is a mode that lowers the resolution, by FSR 1,
only while frames come late: press U until the overlay says **"auto, 60 fps"** (or `--view 8`). It is off until chosen. The overlay
shows the scale of the moment. In a scene of your own, and in the addon, it is the node `AutoResolution`, with `target_fps` and `lowest` (0.5).

```
godot --path . -s res://Experiments/RayMarch/tools/auto_test.gd -- check|walk|stand|swap|look [--scene <Garden|Meadow>] [--preset <name>] [--vsync] [--out <dir>]
```

- **Down** when frames come late over 12 frames and the GPU's time is why, in one go to the first of 0.77, 0.67 and 0.5 that should do.
- **Up** a step after a second in which the time to expect there was well short, or as a try after 4 seconds with no late frame. If the
  step up fails within 2 seconds, it waits twice as long before the next, up to 16 seconds.
- **On a Mac** the GPU's time cannot be read, as Metal has no timestamps in Godot. There it goes by late frames and tries alone, a step at a time. Tested
  on Windows with `ignore_gpu_time`, not on a Mac.
- **Impostors** keep to the full size while it is on (`RayMarchImpostors.fixed_scale`): else each step would have many drawn anew at once.

Up to a thing from 8 m to 0.4 m at 3 m/s, 4 s there, and back, twice each in turns (`walk --vsync`), 1080p, RTX 3090. The GPU was hot and ran at about a third
of its highest clock, so these are slower than the times elsewhere here:

| frames over 20 ms, and the time that 95% stay under | native | auto | auto, without the GPU's time |
|---|---|---|---|
| Meadow, `life_anemone` | 397 of 791, 36.1 ms | 52 of 1074, 19.9 ms | 58 of 1071, 20.3 ms |
| Garden, `life_fern` | 392 of 874, 28.4 ms | 5 of 1087, 17.8 ms | 13 of 1080, 18.4 ms |

- **What it looks like:** as FSR 1 at that scale, softer, and at 0.5 with coarser speckles in the shadows. A step changes 3 to 6% of the pixels in the middle of the picture by more than 12%, where
  a slow move changes about 0.8%; the picture gets no lighter or darker, by less than 1%. So it is seen as a change of sharpness, not as a flash.
- **The frame of a change** takes 6 to 9 ms longer, for the new buffers, whichever step it is. So 0.77 stays, though fewer steps would mean fewer such frames.
- **Standing still** for 20 s (`stand`), it changed 2 to 7 times, most of these the tries, which last about 0.4 s when they fail.
- **A coarser hit** (`hit_pixels`) is not used as a step before the resolution: 1 instead of 0.5 saves 9% and puts 5% of the pixels off, 2 saves
  19% and puts 9.6% off, where FSR 1 at 0.77 has 6.6% off and saves about 30%.
- Where something other than the GPU is slow, it leaves the size alone. Without the GPU's time it cannot tell, and goes down in vain.

### An impostor right up close: tried, not worth it

The idea: draw the near thing into a picture as large as the screen, a quarter of it anew each frame, and show the last whole picture moved
to the new view by its depth. The trial has one still picture and no parts yet. It stopped there, by rules set beforehand. Nothing uses its shaders
(`tools/near_*.gdshaderinc`). `Screenshots/raymarch_near/trial.jpg`: marched, FSR 1 at 0.77, the picture taken 3 degrees off, and the same with its gaps marched.

```
godot --path . -s res://Experiments/RayMarch/tools/near_test.gd -- stills|cost [--out <dir>] [--preset <a,b>] [--away <m,m>] [--turn <n>] [--degrees <n,n>] [--steps <n,n>] [--fsr <n>] [--margin <n>]
```

GPU time in percent of marching at full size, 1080p, RTX 3090, ground and shadow included: showing the picture, plus a quarter of drawing one. In brackets, how many
of the thing's pixels are off by more than 12%. The picture is 3 degrees old, as in a creep at 0.2 m/s from 0.4 m. Each from two sides:

| | the picture, gaps marched | FSR 1 at 0.67 | FSR 1 at 0.77 |
|---|---|---|---|
| `life_fern`, from 0.4 m | 79, 77 (4.9, 8.5) | 45, 45 (7.7, 11.1) | 59, 61 (6.6, 8.9) |
| `life_fern`, from 1 m | 67, 71 (3.4, 2.6) | 54, 54 (6.3, 4.6) | 66, 65 (5.6, 4.3) |
| `life_anemone`, from 0.4 m | 47, 50 (0.3, 0.3) | 49, 52 (0.8, 0.5) | 63, 69 (0.7, 0.4) |
| `life_anemone`, from 1 m | 63, 56 (2.1, 1.1) | 53, 52 (1.6, 1.7) | 65, 83 (1.3, 1.4) |

- **Without marching the gaps** it is cheap, but 3 to 28% of the pixels are off at 3 degrees: the ground shows between leaves and arms.
- **With them marched** it looks right even at 25 degrees, but that costs much: behind a fern from 0.4 m a quarter to a third of all pixels are gaps.
- **Drawing the picture** takes 0.75 to 1.45 times as long as marching the thing, so its quarter alone is 19 to 36% of that.
- Not tried, and likely to make it worse: swaying, and the change from one picture to the next.

### Granules: one bud for all of them

A fractal is made of parts that look like the whole. So one such part is drawn once, as height, slope, occlusion and what its colours are made of,
and that picture is used for all of them. It is for forms whose parts are truly alike: `granules` on a `FractalObject` with a preset of the kind `BUDS`
(`life_romanesco`, `life_buds_ember`) or `HEAD` (`life_cauliflower`, `life_broccoli`, `life_sunflower`, `life_allium`, `life_pine_cone`). It is off by default.

**The scene to compare**: `Scenes/Experiments/RayMarchGranules/Comparison`, in the menu under Ray marching > Plants and creatures. Each form stands twice in the
same place, with a line down the screen: marched on its left, granules on its right (`Screenshots/raymarch_granules/scene.jpg`).

| Key | Does |
| --- | --- |
| G | divided, all marched, all granules |
| Q, E | move the line |
| B | times both ways in turns, undivided, from where the camera is |
| 1 | all of them |
| 2 to 9, 0 | each from 40 cm: pine cone, flower ball, sunflower, broccoli, cauliflower, romanesco, ember buds, and the two walls |

The two walls there show the tiles of the trial, which do not pay (below).

**Which forms suit it.** One that passes all five:

1. The same part over and over, only moved, turned and scaled.
2. A formula says where each part stands: a spiral, a grid.
3. Each part is a relief on a smooth body, without holes to see through.
4. Many levels of detail: one picture replaces them all.
5. The formula costs more than reading a picture.

| | |
|---|---|
| Suited, and made | romanesco, ember buds, cauliflower, broccoli, sunflower, flower ball, closed pine cone |
| Suited, not tried | raspberries, cacti with warts, some corals |
| Perhaps | succulents, lotus, dahlias: the petals are alike, but thin and with deep gaps. Scales and warts, which are cheap already |
| Not suited | ferns, tendrils, anemones (3); folded walls (5); Mandelbulb and Julia sets (1) |

**How it works**

- **The picture** (`granule_buds.gdshaderinc`, `granule_buds_draw.gdshader`): rolled out by the angle and the logarithm of the way from the tip, a cone's buds stand on
  a grid and all look the same. One cell of it, 512 texels wide, stands for them all. Closer than a texel, the bud's own buds are found by the formula, and the same picture is read for those.
- **A head's picture** (`granule_head.gdshaderinc`, `granule_head_draw.gdshader`) is of one whole round part, by the direction from its middle, as a globe is laid out on a map. So it holds for a part seen
  from any side. The part nearest to a point is found by a formula from the spiral they all stand on.
- **It is drawn when the game runs** (`raymarch_granule.gd`), once for all things of the same shape, and again if the shape changes. Until it is there the thing is marched as without.
  The frame that reads it back takes about 0.05 to 0.1 s, a head's up to 0.2 s. The very first time on a machine, compiling the shader for a head's picture takes about 3 s more.
- **The first pass** (`life_first.gdshaderinc`, `granule_first.gdshaderinc`), at a third of the size each way, follows a ray for all the pixels it covers, as far as nothing is near. The full rays
  start there. It is drawn only while the thing is at least 0.3 times as large as the view is high: that is for scenes full of them, and one alone loses up to 0.1 ms by it until it fills the view. Forms without granules can have one of their own (above).
- **The seams** between buds are about a pixel wide when marched, however near one is. So they are drawn into each mipmap, as wide as its texels (`granule_seam`).
- **No wrap** (`wrap_texels`) goes with it, and in the editor all is marched.

GPU time in percent of marching at full size, 1080p, RTX 3090, ground and shadow included. In brackets, how many of the thing's pixels are off by more than 12%:

| | granules | first pass alone | FSR 1 at 0.67 | FSR 1 at 0.5 |
|---|---|---|---|---|
| `life_romanesco`, from 0.1 m | 36 (29) | 85 (8) | 48 (17) | 29 (24) |
| `life_romanesco`, from 0.4 m | 46 (24) | 86 (6) | 52 (16) | 33 (22) |
| `life_romanesco`, from 1 m | 47 (26) | 91 (5) | 54 (19) | 35 (26) |
| `life_buds_ember`, from 0.1 m | 37 (11) | 79 (0.5) | 47 (5) | 29 (9) |
| `life_buds_ember`, from 0.4 m | 51 (10) | 84 (0.6) | 50 (6) | 32 (8) |
| `life_buds_ember`, from 1 m | 56 (10) | 88 (0.5) | 53 (5) | 33 (8) |
| `life_cauliflower`, from 0.1 m | 37 (13) | 95 (0.6) | 48 (7) | 28 (15) |
| `life_cauliflower`, from 0.4 m | 37 (8) | 83 (0.4) | 49 (8) | 28 (14) |
| `life_cauliflower`, from 1 m | 48 (5) | 102 (0.1) | 58 (3) | 41 (4) |
| `life_broccoli`, from 0.1 m | 46 (11) | 85 (0.1) | 50 (3) | 30 (7) |
| `life_broccoli`, from 0.4 m | 40 (6) | 78 (0.2) | 48 (2) | 30 (3) |
| `life_broccoli`, from 1 m | 51 (6) | 100 (0.1) | 61 (3) | 44 (5) |
| `life_sunflower`, from 0.1 m | 29 (8) | 89 (0.2) | 52 (1) | 32 (2) |
| `life_sunflower`, from 0.4 m | 28 (13) | 92 (0.2) | 52 (4) | 32 (7) |
| `life_sunflower`, from 1 m | 31 (11) | 82 (0.4) | 52 (7) | 31 (15) |
| `life_allium`, from 0.1 m | 28 (7) | 86 (0.3) | 46 (2) | 28 (4) |
| `life_allium`, from 0.4 m | 19 (10) | 89 (0.7) | 49 (5) | 30 (8) |
| `life_allium`, from 1 m | 26 (11) | 104 (0.5) | 59 (7) | 39 (11) |
| `life_pine_cone`, from 0.1 m | 31 (2) | 87 (0.1) | 47 (1) | 28 (2) |
| `life_pine_cone`, from 0.4 m | 22 (5) | 90 (0.3) | 49 (4) | 29 (6) |
| `life_pine_cone`, from 1 m | 25 (8) | 104 (0.2) | 55 (5) | 38 (7) |

Shifting the marched picture by half a pixel puts 8 to 14% off on the romanesco, and 1 to 3% on the ember buds. The GPU was shared: compare within a row. The cauliflower, the
broccoli and the sunflower were timed in a later run than the buds; in it the romanesco took 31, 40 and 43% with granules. The flower ball and the pine cone were timed in a third.

- **The look** (`buds.jpg`: marched, FSR 1 at 0.67, granules): every bud is in its place and sharp. It is not the same picture. Wide dark gaps between large buds are
  partly closed, and steep sides show streaks.
- **The ember buds** gain only right up close. There the buds at a rim stand on streaked pillars, as a height map cannot be hollow underneath, and the dark undersides are missing.
- **The heads** (`forms.jpg`: marched, FSR 1 at 0.67, granules, from 0.4 m) are heavy to march: 40, 45 and 31 ms from 0.4 m for the cauliflower, the broccoli and the sunflower, about three times
  the romanesco. With granules it is 15, 18 and 9 ms. The sunflower's florets then show fewer of their smallest parts, and the broccoli's more than marching does. From 0.1 m there are
  small streaks where parts meet. A few half-open florets of the sunflower look see-through, marched too.
- **The flower ball and the pine cone** (`ball_cone.jpg`: marched, FSR 1 at 0.67, granules, both from 0.4 m and the flower ball from 0.1 m) gain the most: from 0.4 m 53 and 69 ms marched, 10 and 15 ms with
  granules. A flower's petals and a scale's face are a relief of their own (`part_form`), with smaller flowers or scales on its middle. Closer than the picture's texels the relief is asked of the formula, with its normal
  and occlusion. The scales are solid underneath, as a picture by direction cannot show a hollow: a cone that has opened, or an artichoke with loose leaves, is not tried. The dark gaps between them show grainy shadow, marched too.
- **More detail** is there to be had: `granule_blur` at 0.35 shows more small buds than marching does (`deeper.jpg`, from 0.1 m, marched and granules), for 43% of the marched time.
- **In motion** nothing swims, as the granules are fixed to the thing. The romanesco flickers as much as the marched one (19.0 against 19.2, each against its own larger picture; FSR 1 at 0.67: 26.0).
  The heads flicker more than marched ones: the cauliflower 17.9 against 13.1, the broccoli 9.5 against 5.4, the sunflower 7.4 against 4.0. FSR 1 at 0.67: 19.0, 7.5 and 8.1.
  The flower ball: 7.9 against 5.1, and FSR 1 8.8. The pine cone: 3.8 against 3.7, and FSR 1 6.4.
  The buds' own buds do not breathe.

**Tried for walls, not worth it** (`walls.jpg`: `bulb_wall` marched and in tiles; `kaleido` marched, in tiles, and from a picture in three directions). A patch of the real
wall is laid over a coarse one in overlapping round tiles, turned at random; where they overlap, the higher one is seen. From 0.4 m the bulb took 78% of the marched time and the kaleidoscope 92%, where FSR 1 at 0.67
took 54 and 70%. Those times varied by a third and more: their order is sure, the numbers are not. The bulb's tiles look like rock without a seam, but lose its colours and its
pattern, and the kaleidoscope's boxes break up. The picture in three directions is nearly exact, but takes 113%: a fold is cheaper than reading it.

```
godot --path . -s res://Experiments/RayMarch/tools/granule_test.gd -- check|stills|cost|motion|bake [--out <dir>] [--preset <a,b>] [--away <m,m>] [--rounds <n>] [--turn <n>] [--at <x,y>] [--only <a,b>] [--param <name>=<value>,...]
```

`check` holds `granules` to what is said here. `bulb_wall` is seen with `--at 0,1`. `tools/build_granules.gd` builds the scene; its head says how the walls' patches beside it were made. **Not tried**: a Mac, where the
scene times whole frames if the GPU's time cannot be read, and the thing's shadow in particular.

### A gorge of granules

`Scenes/Experiments/RayMarchGranuleGorge/Gorge`, in the menu under Ray marching > Plants and creatures, has 413 forms on the floor and the slopes of a bending gorge, 411 of
them with granules (`Screenshots/raymarch_granules/gorge.jpg`). They cover 58 to 75% of the screen in the views along the path, sky included, and nearly all of it from close by.
G draws all of them marched, and with granules again. `tools/build_granule_gorge.gd` builds it, and fails if the walk comes into a form's box: from inside a box all of it is marched.

GPU ms at 1080p on an RTX 3090, the middle of three places on the path, all ways in turns. Other work took part of the GPU, so compare the rows, not with other tables:

| | the picture | first passes before it |
|---|---|---|
| granules, simple shadows | 38 | 4 |
| the same, FSR 1 at 0.67 | 17 | 3 |
| granules, each form's own shadow | 93 | 4 |
| marched, simple shadows | 96 | 1 |
| the same, FSR 1 at 0.67 | 39 | 1 |

- **Shadows cost more than the picture**: each form is marched once more for the sun, and FSR 1 saves nothing there. With `shadows` at `SIMPLE` a few balls, an egg, a disc or a cone cast it
  (`raymarch_shadow.gd`), for forms of the kinds `HEAD` and `BUDS`. The small shadows of the bumps on each other are gone; a flat romanesco's is plainly a cone's.
- **First passes share one picture** (`raymarch_first_atlas.gd`). With a viewport for each, one cost 0.1 to 0.2 ms however small, and those of all near forms as much as they saved. Now they begin at
  0.3 of the view's height, not at 0.6, and whole frames are 7 to 9% shorter. Laying out about 60 of them takes 2 to 2.5 ms of the CPU's time, on a busy machine.

  | ms, three places on the path, 1080p | the picture | passes | whole frame |
  |---|---|---|---|
  | no first passes | 28.6, 22.1, 20.6 | 0 | 29.8, 24.2, 22.1 |
  | a viewport for each, from 0.2 (80 to 97 forms) | 19.1, 16.7, 16.5 | 14.4, 8.2, 8.7 | 37.3, 29.6, 26.3 |
  | a viewport for each, from 0.6 (about 20) | 26.8, 20.5, 19.6 | 1.9, 1.8, 1.9 | 30.2, 24.4, 22.9 |
  | one picture, from 0.2 (75 to 91) | 22.9, 18.6, 18.1 | 2.8, 2.0, 1.8 | 27.2, 21.9, 21.3 |
  | **one picture, from 0.3 (56 to 63)** | 23.3, 18.9, 19.2 | 2.4, 1.9, 1.7 | 27.5, 22.2, 21.5 |

  Go by the whole frame: the rays take equally many steps with either way at the same limit, yet with a viewport for each the picture's own time reads lower.
- **All copies of a form share one picture**, whatever their size, colours and seed.

### A small relief on smooth skin

Petals and bare skin turn smooth when the camera is within half a metre. `relief` in a `RayMarchLifePreset` lays a small pattern on them: a picture that repeats, and
again on itself at a quarter of the size, twice. It is for the kinds `ROSETTE` and `CREATURE`, the latter without fur; it is not meant for scales, and was not tried on them. It is off in every preset.

| In the group "Relief" | |
|---|---|
| `relief` | `NONE`, `PORES`, `BUDS`, `CRACKS`: the pictures in `reliefs/` |
| `relief_wide` | how wide one repeat of the picture is |
| `relief_steep` | how steep it is; 0.3 to 0.5 suits petals, which have veins of their own |
| `relief_dark` | how dark its hollows are |

**The scene to compare**: `Scenes/Experiments/RayMarchReliefs/Comparison`, in the menu under Ray marching > Plants and creatures as "Finer skin up close". A lotus, a succulent and an anemone,
plain on the left of the line and with a relief on its right (`Screenshots/raymarch_micro/scene.jpg`). Keys 2 to 4 are from 40 cm, 5 to 7 from 10 cm; G, Q, E and B as in the granules' scene.

- **How it works** (`life_relief.gdshaderinc`): the ray finds the form as before. Then the picture is read where it hit, by the form's own coordinates, so it goes with the form as it sways.
  Each picture has the height, the slope and how open the place is. Eight short steps along the look shift the near levels, so that bumps hide what is behind them.
- **The cost** is 0 to 2 points of the marched time, in the table below: at most about 3% of what the form takes with its first pass.
- **The look** (`relief.jpg`: without and with, from 0.4 m and from 0.1 m) is invented: the formula has no such detail. The outline stays smooth. The cells are stretched towards the rims of petals.
  It fades with distance and is gone from about 1 m on at 1080p. Pores looked unpleasant on the succulent.
- **In motion**, a slow move from 0.4 m, each against its own larger picture: the lotus flickers 0.73 with it and 0.64 without, the succulent 1.43 and 1.03, the anemone 2.08 and 0.84. So on the anemone it flickers clearly more, at the steepness used in the scene.
- **A table of 64 directions**, with the shift worked out beforehand for each, was tried in place of the eight steps. It works, but it was no faster (the anemone from 0.1 m: 82% of marching,
  80% with the steps), it is blurrier, and it takes about 20 MB for each picture instead of 0.6.

```
godot --headless --path . -s res://Experiments/RayMarch/tools/bake_reliefs.gd [-- --preview <dir>]
```

draws the pictures again, in about 7 s. `life_test.gd -- check` holds the relief to being there up close and to staying off fur. `tools/build_granules.gd` builds the scene.

### One ray for a block of pixels

**A trial: nothing uses it.** Up close, the pixels beside each other see nearly the same surface. So a small pass sends one ray for a block of 8 x 8 pixels, and keeps how far it went, the normal and
the occlusion. Each pixel then guesses its place from the four blocks around it and asks the formula there once. If the surface is within 3 pixels' width of the guess, it is taken; otherwise the pixel is marched.

How many of a form's pixels have a guess within 4 pixels' width, in percent, for blocks 4, 8 and 16 pixels wide:

| | from 0.4 m | from 1 m |
|---|---|---|
| `life_lotus` | 97, 94, 87 | 90, 80, 61 |
| `life_succulent` | 95, 89, 77 | 89, 77, 52 |
| `life_anemone` | 97, 94, 85 | 91, 81, 63 |
| `life_dragon_tail` | 90, 79, 63 | |
| `life_romanesco` | 87, 75, 55 | |
| `bulb_wall` | 95, 89, 78 | |
| `kaleido` | 89, 80, 70 | |

The place alone is not enough where the surface is rough: with blocks of 8 the normal is right too for only 37% of the dragon's tail and 28% of the romanesco.

GPU time in percent of marching at full size, 1080p, RTX 3090, ground and shadow included. In the fill each pixel works out its own normal, and has its occlusion from the blocks:

| | first pass | first pass, relief | fill | FSR 1 at 0.67 | first pass, FSR 1 | fill, FSR 1 |
|---|---|---|---|---|---|---|
| `life_lotus`, from 0.1 m | 69 | 70 | 52 | 50 | 38 | 31 |
| `life_lotus`, from 0.4 m | 73 | 75 | 58 | 55 | 48 | 42 |
| `life_lotus`, from 1 m | 83 | 85 | 76 | 57 | 56 | 54 |
| `life_succulent`, from 0.1 m | 72 | 74 | 57 | 47 | 40 | 34 |
| `life_succulent`, from 0.4 m | 71 | 73 | 60 | 51 | 43 | 37 |
| `life_succulent`, from 1 m | 104 | 106 | 86 | 60 | 64 | 61 |
| `life_anemone`, from 0.1 m | 72 | 72 | 56 | 49 | 42 | 38 |
| `life_anemone`, from 0.4 m | 86 | 86 | 83 | 53 | 54 | 53 |
| `life_anemone`, from 1 m | 100 | 100 | 104 | 55 | 62 | 64 |

The anemone is timed without its wrap, which the fill was not combined with.

- **It is slower than FSR 1 at 0.67 everywhere**, so by the rule set for this trial it failed.
- **But it is as good as marched** (`fill.jpg`: marched, filled, where it was filled in green, FSR 1 at 0.67): 0.2 to 0.9% of the thing's pixels are off by more than 12%, and 0.5 to 1.5% with FSR 1.
  Up to 0.4 m it takes 15 to 25% less than the first pass on the lotus and the succulent, and adds to what FSR 1 saves. On the anemone it is 22% from 0.1 m, but 3% from 0.4 m.
- **What it still costs** is along the edges, where the blocks do not agree and every pixel is marched.
- **In motion** it flickers more than marching: the lotus 0.96 against 0.64, the succulent 2.09 against 1.03, the anemone 1.24 against 0.84.
- **On walls**, from 0.4 m, `bulb_wall` gains nothing (99 to 101%) and `kaleido` takes 85%, where FSR 1 at 0.67 takes 55 to 58%.
- **Tried, no better**: blocks of 16, which are slower, and of 3 to 6; a second, finer pass for the edges alone; the normal from the blocks too, which takes 3 to 6 points less but blurs the fine relief.

```
godot --path . -s res://Experiments/RayMarch/tools/micro_test.gd -- stills|cost|motion|count_blocks [--out <dir>] [--preset <a,b>] [--away <m,m>] [--rounds <n>] [--sides <n,n>] [--only <a,b>] [--param <name>=<value>,...]
```

`micro_count.py` makes the first table from what `count_blocks` writes. **Not tried**, for the relief and the fill: a Mac.

### Ever finer detail up close

`Screenshots/raymarch_detail/close.jpg`: trees and plants go on growing detail as the camera nears, down
to about a pixel. A fir's needle is a twig with needles of its own, and so are those. Leaves get teeth on
their teeth, and veins with cells between finer veins. A fern's leaflets have leaflets, and buds
have more buds. `creatures.jpg`, `scales.jpg` and `fur.jpg` there: creatures, below. To look at it in a test scene, turn the mouse wheel down: it slows the walker, to 0.02
of its speed.

```
godot --path . -s res://Experiments/RayMarch/tools/close_test.gd -- sheet|overstep|approach|motion|bench [--out <dir>] [--preset <a,b>] [--part <leaf|arm|body|wood>] [--away <m,m>] [--high <pixels>]
```

`detail_levels` in a tree's or living thing's preset is how many levels there are: 3, and 0 for none.
Bark has cracks that go on in the same way, below.

**How it works** (`sdf_detail.gdshaderinc`):

- **Two sizes of a pixel.** The older levels go by one number for the whole object, so that its shadow has the
  same shape. The new ones go by a pixel's width at the place itself (`fine`, `near`).
- **They grow** from nothing as a pixel gets small enough for them, so none pops up.
- **They are asked for only near the surface.** Further off, the distance less the most they stand out is
  a safe step.
- **Shadows and occlusion leave them out.** They are smaller than the distance that a shadow starts behind the
  surface, so nothing shades itself. A tree's baked field stays right too.

| GPU time against the shaders before | 6 m | 2 m | 0.5 m | 0.2 m | 0.1 m | 0.05 m |
|---|---|---|---|---|---|---|
| `tree_fir` | 0.98 | 1.14 | 1.09 | 1.23 | 1.33 | 1.53 |
| `tree_broad` | 1.03 | 1.03 | 1.06 | 1.13 | 1.17 | 0.95 |
| `life_fern` | 1.02 | 0.98 | 0.90 | 0.98 | 1.14 | 1.20 |
| `life_succulent` | 1.08 | 1.13 | 1.19 | 1.33 | 1.48 | 1.59 |
| `life_romanesco` | 1.00 | 1.09 | 1.07 | 1.10 | 1.33 | 1.77 |
| `life_vine` | 1.13 | 1.22 | 1.25 | 1.27 | 1.25 | 1.28 |

These are ratios of medians, old and new in turn, 1080p. The GPU was hot, slowed down and shared at the time,
so there are no milliseconds to go with them.

**Creatures** have a pattern for their arms and one for their body, `arm_detail` and `body_detail` in the preset:

| | Arms | Body |
|---|---|---|
| `life_anemone` | warts, with warts on them | suckers, with a ring of suckers in each, and so on |
| `life_jelly` | small arms that curl, with smaller ones on them | winding canals with finer nets between; they let less light through |
| `life_hydra` | suckers on the outer side | up to three more levels of its skin's own folds |

- **They move with what they grow on.** The cells are counted along and round the arm, or on the body with
  its pulse taken out. The hydra's skin does that too now, so it no longer slides as the body swells.
- **The cells are square everywhere,** by a map that keeps angles: along an arm that gets thinner, over its
  round tip, over the bell, and inside a sucker, where they go round its middle and shrink towards it.
- **They are added after arm and body have melted together,** to the nearer of the two, and fade out along
  the seam. Small arms get shorter where another arm may be as near, so parts of an arm can be bare.
- A tip's light and the spots' light break up into the warts and suckers.

| GPU time against the shaders before | 6 m | 2 m | 0.5 m | 0.2 m | 0.1 m | 0.05 m |
|---|---|---|---|---|---|---|
| `life_anemone`, arm | 1.02 | 0.99 | 1.19 | 1.23 | 1.26 | 1.25 |
| `life_anemone`, body | 1.02 | 0.91 | 1.28 | 1.33 | 1.38 | 1.38 |
| `life_jelly`, arm | 1.04 | 1.03 | 1.26 | 1.26 | 1.33 | 1.42 |
| `life_jelly`, body | 0.98 | 1.00 | 1.35 | 1.40 | 1.47 | 1.43 |
| `life_hydra`, arm | 1.01 | 0.94 | 1.21 | 1.17 | 1.23 | 1.33 |
| `life_hydra`, body | 0.99 | 0.89 | 1.06 | 1.10 | 1.12 | 1.33 |

Old and new in turn in one process, one or two rounds, 1080p, on a GPU as hot and shared as before. An
earlier round had up to 1.19 at 2 m. A camera in the box of a creature, a fern or a tree has twice
the steps (`max_steps`), or the background shows along the edges of its arms and leaves.

**Bark** has real cracks, cut into the wood (`Screenshots/raymarch_detail/bark.jpg`: on the left the painted
bark from 0.3 m, then the cracks from 3, 1, 0.3 and 0.1 m; the vine from 0.15 m, and from 1 to 0.06 m). Plates are cut by finer cracks,
each about a third as large as the last, six times over. The first come in some 6 to 18 m away, and take the
place of the painted ones.

| Preset | Its bark |
|---|---|
| `tree_broad`, `tree_bare` | long furrows, coarser on the bare tree |
| `tree_fir` | short plates, on the trunk only |
| `tree_autumn` | pale and smooth with dark lines across, like a birch |
| `tree_strange` | plates that wind round it, with light in the cracks |
| `life_vine` | fine cracks along its strands |

The numbers are in the preset's group "Bark": `bark_cell` and `bark_long` are a plate's width and length, `bark_relief` how deep
the cracks are, `bark_crack` how wide, `bark_lines` turns plates into lines across, `bark_twist` winds them, and
`bark_floor` and `bark_glow` colour the cracks. `bark_relief` 0 leaves the painted bark. Nothing has to be baked again.

- **They only go inwards** (`barked()`), so the plain wood is a safe step, and field and shadow stay as they were.
- **The ridges look woven,** as the cracks along the wood swing to both sides, each its own way, by less than half a plate.
- **They close round a branch,** with a whole number of plates, and fade out where two branches join.
- Wood thinner than 1 cm has none, and all of them are there from 3 cm on.
- Now and then a hairline shows along a seam between branches, mostly where one was before.

| GPU time against the shaders before | under the crown | 2 m | 0.5 m | 0.1 m |
|---|---|---|---|---|
| `tree_broad` | 1.09 | 1.08 | 1.20 | 1.44 |
| `tree_bare` | 1.13 | 1.12 | 1.20 | 1.47 |
| `tree_fir` | 0.98 | 0.97 | 0.99 | 1.77 |
| `tree_autumn` | 1.07 | 1.10 | 1.15 | 1.29 |
| `tree_strange` | 1.11 | 1.16 | 1.23 | 1.43 |
| `life_vine` | | 1.24 | 1.26 | 1.71 |

Looking at the trunk, or the vine's stem; old and new in turn, 1080p, on a GPU that was slowed down and shared.

**Scales** are real plates that overlap, not a relief (`Screenshots/raymarch_detail/scales.jpg`: `life_dragon_tail`, `life_basilisk`'s
arms and its body, and `life_pangolin`, from 3, 1, 0.3 and 0.1 m). They are "Scales" in `arm_detail` and `body_detail`:

| In the preset's group "Scales" | |
|---|---|
| `scale_count` | how many go round an arm, and round the body: whole numbers |
| `scale_row`, `scale_tilt`, `scale_point` | from one row to the next, how far the free ends are lifted, and how pointed they are |
| `scale_keel`, `scale_crest` | a ridge down each, and how much more those along an arm's outer side stand up |
| `scale_rings` | what is on each: small scales with smaller ones on them, 0, or the rings it grew by, 1 |
| `scale_bands` | bands of the other colour along it; 0 gives each scale some of it by chance |
| `scale_shine`, `scale_shine_color` | another colour where one looks along the scales |

- **Three rows and two columns are asked** at each place (`scale_plates()`), and the nearest plate wins. Every other row is shifted by
  half a scale. They close round it, and move with what they are on.
- **They get shorter on the inside of a bend** and longer on its outside, by how much the spine bends there. That goes
  smoothly from one arc to the next, or a line would show where two arcs meet. There are none on an arm's round root.
- **From afar** they sink into the skin, and only the bands and the shine are left. Shadows are the plain skin's.
- **One arm alone** works now: `arm_count` can be 1.

| GPU time with scales against none | 6 m | 2 m | 0.5 m | 0.2 m | 0.1 m | 0.05 m |
|---|---|---|---|---|---|---|
| `life_dragon_tail` | 1.16 | 1.47 | 1.50 | 1.86 | 2.36 | 2.49 |
| `life_basilisk` | 1.05 | 1.07 | 1.43 | 1.61 | 1.77 | 1.94 |
| `life_pangolin` | 1.22 | 1.26 | 2.91 | 3.85 | 4.34 | 1.71 |

They are the dearest detail there is, but one arm costs little to begin with. The other creatures look as before, and
take about 5% longer up close, as their shader is larger. All measured at 1080p on a GPU that was slowed down and shared.

`overstep` finds up to 1.2% of the pixels changed on the tail, 0.3% on the pangolin and 3.3% on the basilisk, from 0.1 m: thin lines
where scales are seen from the side. On the way up to them they flicker less than the plain skin does.

**Fur** (`life_furball`; `Screenshots/raymarch_detail/fur.jpg`, first row: from 3, 1, 0.3, 0.1 and 0.04 m). It is not a surface: a ray
marches to the outside of a layer over the skin, and from there on gathers hairs, front to back. A creature with a `fur_length` above 0
has fur, and uses a shader of its own (`sdf_fur.gdshaderinc`, `raymarch_fur.gdshaderinc`), so the others cost what they did. `fur_shape`
says what it is, each again with its own shader: a round body with two eyes, a long one along an arm, or a cushion on the ground.

- **There is one hair in each cell of the skin.** What combs, clumps and bends the hairs moves a place in the layer back to its hair's
  root, so their number costs nothing. The cells lie on the six faces of a cube round the body and are nearly equal everywhere.
- **Up close hairs are met one by one,** by their distance. **From afar,** where a hair is thinner than a pixel, a ray only asks how dense
  they are there. It goes smoothly from one to the other.
- **The outline is soft by chance:** a ray that leaves with half its cover is there in every other pixel. With TAA or FSR 2 the pattern
  changes each frame and they make a soft edge of it. Without them it is a fine dither that stands still.
- **Light** falls on hairs as on threads (Kajiya and Kay), in a `light()` that only this shader has. Roots are darker, as the hair above
  takes light away. Its shadow is that of a smooth body half as thick as the hair makes it.
- **Up close** hairs split in three at the tip and have rings, by `detail_levels`.

The group "Fur" in the preset has length, number, thickness, comb, curl, clumps, waves and shine. Colours are `leaf_color` at the
roots, `leaf_tip_color`, and `leaf_other_color` in patches; `glow_color` is the eyes'.

| Tried on the same ball (rows 2 to 4 of the picture, from 5, 1.5, 0.5, 0.2 and 0.1 m) | 5 m | 1.5 m | 0.5 m | 0.2 m | 0.1 m |
|---|---|---|---|---|---|
| A, hairs one by one at any distance: a hard dark edge from afar | 1.6 | 3.6 | 7.9 | 11.0 | 11.7 |
| B, even steps through the layer: soft from afar, misses the hairs up close | 1.2 | 1.9 | 4.3 | 5.1 | 4.7 |
| Both, as it is now | 1.2 | 2.2 | 8.0 | 11.1 | 11.8 |

GPU time against the same ball without hair, 1080p, before the split tips and rings. The finished one, in the same run as others, on a GPU
held at 210 MHz and shared, so only the ratios count: 84 ms at its dearest, 0.2 m away; `life_pangolin` 66, `life_anemone` 167 at its dearest.

Checked: 96 steps against 500 change at most 0.6% of the pixels. In a slow move at 3 to 20 m, against a reference with the same
detail, 0.3 to 0.5% of the pixels jump without anti-aliasing and 0.2 to 0.4% with TAA or FSR 2, where the romanesco has 0.8 to 1.0% and 0.2 to 1.2%.

**A caterpillar and moss** (`life_caterpillar`, `life_moss`; `Screenshots/raymarch_detail/fur_wearers.jpg`). They share how hairs are combed,
drawn and lit with the furball. What is their own is the distance to their skin and the cells the hairs' roots are in:

- **The caterpillar** (`fur_shape` ARM) is a tube round an arm's spine, with a ball at its end and a head. All that is on its skin goes by
  the place along the spine and round it, not by that in space, so hairs and rings stay where they are as it bends.
- **Its cells** are a whole number round it, each row shifted against the last, or the rows would show. Both ends have the ball's cells.
- **It crawls on the spot:** `life_sway` is how steep the `arm_waves` that run through it are, and `arm_curl` how far it lifts its head.
  `fur_bands` and `fur_tuft` make the rings of longer hair.
- **The moss** (`fur_shape` CUSHION) is a height over the ground with lumps, which make its rim uneven too, and a grid of cells.

| GPU ms at 1080p, GPU held at 210 MHz and shared: only the ratios count | 2 m | 0.5 m | 0.2 m | 0.1 m |
|---|---|---|---|---|
| `life_furball` | 2.3 | 25 | 74 | 47 |
| `life_caterpillar`, with 96 steps | 4.3 | 17 | 168 | 95 |
| `life_moss`, with 96 steps | 1.9 | 5.3 | 26 | 23 |
| `life_pangolin` | 8.0 | 16 | 57 | 46 |
| `life_anemone` | 54 | 124 | 140 | 144 |

They have 128 steps now, which took up to 1.2 times as long. With 96, rays that run along a hump ended among its hairs and drew a
hard edge; from about 0.25 m, 13% of the caterpillar's pixels were off. With 128 it is 3%, and next to none from further away.
At 3 to 20 m 0.1 to 0.35% of the pixels jump without anti-aliasing, and 0.02 to 0.22% with TAA or FSR 2.

Limits: hairs do not throw shadows on each other or on the ground one by one, and a caterpillar bends up and down only, not to its sides.

## Rebuilding the baseline scenes

`Tools/build_baseline_scenes.gd` wrote the baseline scenes and records their layout:

```
godot --headless --path . -s res://Tools/build_baseline_scenes.gd [-- Name ...]
```

Running it again **overwrites** the scenes, including edits made in the editor. The
baseline screenshots have to be captured again after any change to a baseline scene.
