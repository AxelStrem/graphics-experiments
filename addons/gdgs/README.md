# GDGS (vendored)

Gaussian splat renderer for Godot by ReconWorldLab, MIT (see `LICENSE`). Taken from
https://github.com/ReconWorldLab/godot-gaussian-splatting at commit
`c22024b33a24e06d8629c654825fabd0485b2dba` (plugin version 3.3.0): the `addons/gdgs` folder
only, without the upstream samples, docs and tests.

## Local patches

Each one is marked `Local patch (graphics-experiments)` in the code. List any change here,
so it can be reapplied after an update.

1. **Splat style** (`Experiments/GaussianSplat/splat_style.gd`, the splat looks). It changes
   the Compute backend only, not Raster.
   - `runtime/compositor/gaussian_compositor_effect.gd`: an exported `style` (any Resource
     with `pack() -> PackedFloat32Array`), packed every frame and passed on.
   - `runtime/render/compute/gaussian_render_manager.gd`, `gaussian_renderer.gd`: pass the
     packed floats on, and write them after the 8 scalars of the projection uniforms
     (`STYLE_IDENTITY` when there is no style). `gaussian_gpu_state_cache.gd`: the uniform
     buffer is `GaussianRenderer.UNIFORMS_BYTES` long, not 32.
   - `shaders/gsplat_projection.glsl`: the style block in `Uniforms`, and a hashed subset of
     the splats (count). The size is scaled, and the 2D covariance reshaped (anisotropy,
     pixel limits). The colour is changed (mode, saturation, hue jitter, palette, levels).
     The kernel goes to the render pass in `depth_data.yz`. With the identity block,
     nothing changes.
   - `shaders/gsplat_render.glsl`: the hard disc and ring kernels.
2. **Sort-buffer guard** (`shaders/gsplat_projection.glsl`). A splat whose tiles do not
   fit in the sort buffers (`MAX_SORT_ELEMENTS_PER_SPLAT` entries a splat) gives back its
   reservation and is dropped. Before this, very large splats overran the buffers.

The `.glsl` files are imported resources: after changing one, re-import (`godot --headless
--path . --import`, or open the editor). A plain run uses the old import.

## How the project uses it

- Only the runtime is used: `GaussianSplatNode` and the Compute backend, through the
  project's own `GaussianSplat` node (`Experiments/GaussianSplat/gaussian_splat.gd`). That
  node decodes splat files with the decoders under `importers/` at run time.
- The editor plugin (`plugin.cfg`) is **not** enabled, so there is no import of splat
  files, no gizmo, and no relighting or collision panels.
- The backend setting `gdgs/rendering/backend` is unset, so it is "Auto", which picks
  Compute on our Forward+ D3D12 project.
