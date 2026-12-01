# Mine3d Transvoxel prototype

This is an isolated visual test. It does not modify or depend on Mine3d runtime scripts.

## Dependency

The prototype targets the official Voxel Tools GDExtension release **v1.7x**:

- Upstream: https://github.com/Zylann/godot_voxel
- Release: https://github.com/Zylann/godot_voxel/releases/tag/v1.7x
- License: MIT
- Tested project runtime target: Godot 4.7.2

The prebuilt extension is intentionally not committed to this repository.

Copy the extracted addon from the official release into this directory:

```bash
mkdir -p tools/transvoxel_prototype/addons
cp -a /path/to/extracted/addons/zylann.voxel tools/transvoxel_prototype/addons/
```

For the previously used temporary extraction directory:

```bash
cp -a /tmp/voxel-tools-test/addons/zylann.voxel tools/transvoxel_prototype/addons/
```

The local addon folder is ignored by Git.

## Run

From the repository root:

```bash
godot --path tools/transvoxel_prototype
```

The scene builds a deterministic rocky block-occupancy field, converts it to a transient 32-bit SDF, and calls `VoxelMesherTransvoxel.build_mesh()` directly. It does not create a `VoxelTerrain`.

Press **M** to toggle one mined voxel and rebuild the visual mesh.

The output reports:
- extension class registration;
- Transvoxel padding values returned by the actual runtime;
- occupancy, SDF conversion, and meshing times;
- generated vertex and triangle counts.

The initial SDF conversion uses a bounded nearest-opposite-voxel search. It is a deliberately simple reference implementation for validating the API and visual result, not the final optimized converter. Its search radius, distance approximation, section halo, seam behavior, and performance still need measurement before integration. On startup, the harness also runs `section_sdf_test.gd`: analytic plane/isolated-cell/one-cell-wall checks, followed by two adjacent 8³ section buffers. It compares the shared SDF input samples using the actual padding reported by the loaded mesher and builds both section meshes.

## Current scope and limitations

- The generated field is a synthetic irregular sphere, not Mine3d's planet snapshot.
- The mined cell is removed from the occupancy source before SDF conversion.
- SDF exists only for this test invocation; no data is saved or replicated.
- No worker-thread call is made. The GDScript-facing `build_mesh()` wrapper creates Godot mesh resources, so its worker-thread safety is not assumed.
- Startup compares both the overlapping SDF samples and the generated vertices on the shared section plane. This is a geometric boundary check for the deterministic fixture, not yet a proof for captured Mine3d terrain or all topologies.
- Section occupancy is currently synthetic and deterministic, not captured from Mine3d's authoritative block store.
- The bounded nearest-opposite search is still the only implemented converter; an EDT comparison, captured Mine3d occupancy input, and local Godot 4.7.2 execution remain outstanding.
