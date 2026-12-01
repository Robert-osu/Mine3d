# Mine3d large-world scale prototype

This isolated scene is a **large-world movement/scale smoke test**, configured to match Mine3d's `planet_scale = 1000` values.

## World dimensions

- `planet_scale = 1000`
- `CHUNK_SIZE = 32`
- `PLANET_SIZE = 32,000`
- `PLANET_RADIUS = 14,000`
- `BLOCK_SIZE = 1`
- Surface circumference: approximately 87,965 world units

The planet center is `(16000, 16000, 16000)`, matching Mine3d's coordinate convention. The player uses planet-centred gravity, a CharacterBody3D capsule, WASD movement, and jumping. The third-person camera is mounted above the player pivot, sits 5.5 units behind it, and starts with a downward angle. Horizontal mouse movement yaws the player around the local radial up axis (so the camera and movement heading turn together); vertical mouse movement changes camera pitch.

## Run

Copy the official Voxel Tools v1.7x addon into this folder as described below, then run from the repository root:

```bash
godot --path tools/transvoxel_prototype
```

Controls:
- **WASD** — move
- **Mouse** — camera
- **Space** — jump
- **F** — toggle flashlight
- **Escape** — release mouse; click to capture again
- **F3** — print player coordinates, altitude, speed, and FPS

At spawn there is a temporary 5×5 patch of 1 m cube test blocks with two adjacent blocks intentionally absent in front of the player. This is only a visual/collision demonstration of a shallow mined notch; it is not connected to the real voxel store or mining/network code.

## Important limitations of this scale test

This first large-world scene intentionally uses a single distant procedural sphere mesh and a spherical collision proxy so that the player can traverse the entire 14 km-radius planet without generating billions of voxels. The distant sphere has only low-frequency visual displacement. It is **not** the final near-field Transvoxel terrain, not a chunk-streaming implementation, and not a test of Mine3d's 8³ section meshing, mining, or mesh collision.

The next stage is to combine this large-scale player test with a streamed near-field Transvoxel section ring, then measure chunk generation, SDF conversion, collision readiness, precision, and frame time while moving.

The collision proxy is a perfect sphere, while the distant visual mesh is displaced by up to 1.8 units. This deliberate simplification is for testing large coordinates and spherical movement only. Do not use this scene to judge final terrain/collision alignment.

## Dependency

The prototype still loads the official Voxel Tools GDExtension at startup and checks its class registration. The prebuilt addon binaries are not committed.

```bash
mkdir -p tools/transvoxel_prototype/addons
cp -a /path/to/extracted/addons/zylann.voxel tools/transvoxel_prototype/addons/
```

The local addon directory is ignored by Git.
