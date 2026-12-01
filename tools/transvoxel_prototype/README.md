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

The visual demo still uses the bounded nearest-opposite-voxel search. On startup, `section_sdf_test.gd` runs analytic plane/isolated-cell/one-cell-wall checks, compares two adjacent 8³ section buffers using the runtime-reported padding, and compares generated vertices on their shared boundary. It compares the bounded converter against a separable three-pass squared Euclidean distance transform (EDT) on plane, convex/concave corners, one-cell wall, narrow tunnel, cave/overhang, mined-cell, and irregular-sphere fixtures at 16³, then repeats the sphere case at 32³. Both outputs use the same radius-3 clamp and half-cell offset; the harness reports conversion times, speed ratio, maximum deviation, and mean deviation per fixture. The EDT is a benchmark candidate only and is not yet used by the visual demo.

## Current scope and limitations

- The generated field is a synthetic irregular sphere, not Mine3d's planet snapshot.
- The mined cell is removed from the occupancy source before SDF conversion.
- SDF exists only for this test invocation; no data is saved or replicated.
- No worker-thread call is made. The GDScript-facing `build_mesh()` wrapper creates Godot mesh resources, so its worker-thread safety is not assumed.
- Startup builds a 17³ occupancy source for each 8³ test section (11³ Transvoxel input plus a radius-3 source halo), computes the SDF with the separable EDT, and crops the central 11³ into the VoxelBuffer. It compares the overlapping SDF samples and generated vertices on the shared section plane. This is still a deterministic synthetic fixture, not a proof for captured Mine3d terrain or all topologies.
- Section occupancy is currently synthetic and deterministic, not captured from Mine3d's authoritative block store.
- The visual demo still uses the bounded nearest-opposite search. The EDT is used by the synthetic section-halo/seam fixture and the startup benchmark, but the visible demo mesh still uses the bounded nearest-opposite search. Do not switch the visual demo to EDT until the new halo test has been run and its results reviewed.
- The expanded benchmark covers several synthetic topologies and a 32³ scaling case, but is not a full allocation/memory profile or representative production workload. Captured Mine3d occupancy input and actual section-sized halo/crop measurements remain outstanding.
