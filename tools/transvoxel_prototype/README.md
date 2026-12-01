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

The capture script loads the configured Mine3d main scene and samples the authoritative `Planet.is_solid()` occupancy function. It sets the isolated capture instance to `world_scale = 5`, then captures a **4×8×8 grid of adjacent 8³ sections**, producing a 32×64×64-block volume around the +X surface. At scale 5, the planet radius is 70 blocks, so this patch spans a substantial fraction of the local curvature and should make the spherical shape easier to inspect. One global occupancy volume (41×73×73 samples for the current padding and patch dimensions) includes every section's 11³ Transvoxel input plus the radius-3 SDF halo.

The viewer computes EDT independently for each captured section, crops the exact 11³ Transvoxel input, builds each 8³ mesh, and combines the section surfaces into one displayed patch. Since each SDF is derived from the same global occupancy function and exact global integer coordinates, neighboring tiles should receive identical shared samples. The existing adjacent-section fixture still checks generated seam vertices on synthetic topology; review the larger captured patch visually for real-world continuity.

The viewer starts with an unshaded warm material; press **F1** to toggle per-pixel lighting. Captured data is read-only; rerun the capture command after changing the world. If capture files are absent, the viewer falls back to the synthetic diagnostic sphere, where **M** toggles one removed voxel.

## Scope and limitations

- Only the isolated prototype is changed. Mine3d's production planet, block storage, mining, collision, streaming, and networking remain untouched.
- This patch is still the current spherical occupancy, not newly generated geological terrain. At scale 5 the radius is 70 blocks; the captured 32×64×64 volume is intentionally deep enough to include the curved surface across the full tangent patch.
- No worker-thread call is made. The GDScript-facing `build_mesh()` wrapper creates Godot mesh resources, so worker-thread safety is not assumed.
- No production integration, collision replacement, LOD, SDF persistence, or network changes are included.
- The viewer reports global SDF and Transvoxel time, section count, empty section count, vertices, and triangles. Benchmark and visual results must be reviewed on the user's Godot 4.7.2 build before proceeding.
