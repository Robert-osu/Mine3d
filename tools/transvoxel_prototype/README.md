# Mine3d Transvoxel prototype

This is an isolated visual test. It does not modify or depend on Mine3d runtime scripts.

## Dependency

The prototype targets the official Voxel Tools GDExtension release **v1.7x**:

- Upstream: https://github.com/Zylann/godot_voxel
- Release: https://github.com/Zylann/godot_voxel/releases/tag/v1.7x
- License: MIT
- Runtime target: Godot 4.7.2

The prebuilt extension is intentionally not committed to this repository. Copy the extracted `addons/zylann.voxel` folder into this directory as described above in the project history; the local addon folder is Git-ignored.

## Run

From the repository root:

```bash
godot --headless --path . --script res://tools/transvoxel_prototype/capture_planet.gd
godot --path tools/transvoxel_prototype
```

The capture script loads the configured Mine3d main scene and sets only that isolated instance to `world_scale = 5`. It now captures a **6×12×12 grid of adjacent 8³ sections**, producing a 48×96×96-block volume around the +X surface. The larger patch makes broad terrain forms and the curved silhouette easier to judge. One global occupancy volume (57×105×105 samples for the current padding and patch dimensions) includes every section's 11³ Transvoxel input plus the radius-3 SDF halo.

By default, capture uses `planet_shape_experiment.gd` instead of the unmodified spherical occupancy. The helper defines a deterministic, seed-based radial shape from broad elevation, medium-scale variation/ridges, and restrained fine detail. The current seed is `73421`; amplitudes are fractions of the planet radius, so the experiment scales with planet size. The helper generates block occupancy before SDF conversion: this is not a cosmetic mesh displacement. Set `USE_SHAPE_EXPERIMENT` to `false` in `capture_planet.gd` to recapture the original `Planet.is_solid()` sphere for A/B comparison. The experiment is isolated and does not modify production `Planet.is_solid()`, collision, mining, persistence, or networking.

The viewer computes the two EDT fields once over the global rectangular occupancy volume, then crops the exact 11³ Transvoxel input for each section. It cross-checks six representative sections against the previous independent 17³ EDT implementation and reports any sample mismatch before meshing. Each 8³ mesh is placed at its true 3D offset. The adjacent-section fixture still checks generated seam vertices on synthetic topology; review the captured patch visually for real-world continuity.

The viewer starts with an unshaded warm material; press **F1** to toggle per-pixel lighting. Captured data is read-only; rerun the capture command after changing the world. If capture files are absent, the viewer falls back to the synthetic diagnostic sphere, where **M** toggles one removed voxel.

## Scope and limitations

- Only the isolated prototype is changed. Mine3d's production planet, block storage, mining, collision, streaming, and networking remain untouched.
- The shape experiment is a visual/occupancy prototype only. It does not yet preserve or query `PlanetBlockStore` edits, and must not be treated as the canonical production world shape. A production implementation requires one shared deterministic shape function used by generation, `Planet.is_solid()`, collision, mining validation, section snapshots, and persistence.
- No worker-thread call is made. The GDScript-facing `build_mesh()` wrapper creates Godot mesh resources, so worker-thread safety is not assumed.
- No production integration, collision replacement, LOD, SDF persistence, or network changes are included.
- The viewer reports global SDF and Transvoxel time, section count, empty section count, vertices, and triangles. Benchmark and visual results must be reviewed on the user's Godot 4.7.2 build before proceeding.
