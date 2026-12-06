# GDGS (vendored)

Gaussian splat renderer for Godot by ReconWorldLab, MIT (see `LICENSE`). Taken from
https://github.com/ReconWorldLab/godot-gaussian-splatting at commit
`c22024b33a24e06d8629c654825fabd0485b2dba` (plugin version 3.3.0): the `addons/gdgs` folder
only, without the upstream samples, docs and tests.

## Local patches

None: this copy is upstream as is. List any change here, so it can be reapplied after an
update.

## How the project uses it

- Only the runtime is used: `GaussianSplatNode` and the Compute backend, through the
  project's own `GaussianSplat` node (`Experiments/GaussianSplat/gaussian_splat.gd`). That
  node decodes splat files with the decoders under `importers/` at run time.
- The editor plugin (`plugin.cfg`) is **not** enabled, so there is no import of splat
  files, no gizmo, and no relighting or collision panels.
- The backend setting `gdgs/rendering/backend` is unset, so it is "Auto", which picks
  Compute on our Forward+ D3D12 project.
