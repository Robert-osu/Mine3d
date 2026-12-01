# Mine3d — Development Specification

> Living project context and action plan. Update this document when architecture, constraints, priorities, or decisions change.
> Last reviewed: 2026-12-01
> Active work branch: `feature/transvoxel-visual-prototype`
> Base branch: `refactor/project-cleanup`

## 1. Project summary

Mine3d is a multiplayer voxel game built with Godot 4.7.2. The world is a large spherical planet. Players move over its surface under planet-centred gravity and can mine/destroy blocks. The server is authoritative for multiplayer simulation and world mutations.

The project prioritizes a responsive player experience, safe collision while the world streams, efficient incremental terrain updates, and reliable multiplayer synchronization.

## 2. Confirmed architecture (repository snapshot)

The repository currently separates planet functionality under `World/Planet/`:

- `planet.gd` — planet node and high-level world integration.
- `planet_block_store.gd` — block data storage.
- `planet_chunk_manager.gd` — chunk lifecycle/streaming coordination.
- `planet_chunk_geometry.gd` — chunk geometry responsibilities.
- `planet_coordinates.gd` — coordinate conversions.
- `planet_section_manager.gd` — section lifecycle and update coordination.
- `planet_section_geometry.gd` — section geometry responsibilities.
- `planet_section_mesher.gd` — section mesh generation.

Networking is split across `Network/Network.gd` and `Network/Modules/`, including connection, mining, movement simulation, remote-player replication, server simulation, voxel collision, world networking, and bot management. Protocol definitions live under `Network/Protocol/`.

Treat this as a path map, not a guarantee that every implementation detail is current. Inspect the active branch before changing code.

## 3. Terrain and performance constraints

Known design constraints from project development:

- Voxel blocks are cubic and individually destructible.
- Chunk size: 32×32×32 blocks.
- Section size: 8×8×8 blocks; four sections per chunk along each axis.
- Block size: 1 world unit.
- The planet is spherical, with gravity directed toward its centre.
- Interior block data is retained for mining/world integrity, while only relevant exposed surface geometry should be rendered.
- Mining one block should not require rebuilding an entire chunk. Prefer updating the affected section and the necessary neighboring sections.
- Terrain edits must survive chunk/section unload and reload.
- Background generation/meshing results can become stale; validate their request/version before applying them.
- Empty section results must correctly clear old visual geometry and collision geometry.

Historical issues that must remain regression targets:
- Players falling through terrain when moving into incompletely streamed areas or obstacles.
- Visual/collision gaps after section updates or mining.
- Blocks that appear to be destroyed and then reappear, or mining requests rejected unexpectedly.
- Lost edits after unloading/reloading chunks.
- Excessive distant chunk loading or poor prioritization around a moving player.

## 4. Multiplayer constraints

- The server is authoritative for player movement and world mutations.
- Clients send input rather than treating client-reported positions as authoritative.
- Local prediction/reconciliation should remain responsive; avoid visible hard snaps.
- Remote players should be replicated/interpolated smoothly.
- Do not change the existing network protocol unless a concrete requirement makes it necessary.
- Validate client requests on the server and protect queues/workloads from abuse.
- Late-joining clients must receive the world edits needed to reconstruct the current world state.

## 5. Development roadmap

Work through these stages in order. Each stage should be isolated, tested, and reviewed before moving on.

### Stage 1 — Chunk Scheduler

- First perform a comparative audit of mature external implementations; do not assume a custom scheduler is the preferred solution.
- Inspect source code, license, maintenance/activity, Godot compatibility, test coverage, and measured performance before selecting a candidate.
- Prefer reusing/adapting a proven scheduler or worker-queue implementation where its design fits our cubic, destructible, spherical world.
- Only implement a custom component where no suitable reusable implementation exists or integration cost/risk outweighs the benefit.
- Evaluate prioritization by player distance, movement direction, and velocity; prefetch ahead and reduce priority behind.
- Evaluate collision readiness separately from visual readiness and stale-result/version protection.
- Preserve existing chunk/section lifecycle and unload behavior unless evidence supports a change.
- Benchmark the candidate against the current implementation using the same project workload before adoption.

### Stage 2 — Collision Pipeline

- Audit the relationship between block data, visual meshes, and collision shapes.
- Keep collision updates correct and timely without unnecessary rebuilds.
- Ensure empty sections clear obsolete collision and visual geometry.
- Prevent movement into areas where required collision data is not ready.
- Add regression coverage for mining, streaming boundaries, and fast movement.

### Stage 3 — Network Interest Management

- Send relevant world updates only to clients that need them.
- Avoid unnecessary broadcasts and duplicate traffic.
- Batch updates where safe.
- Add sensible server-side limits for request rates and queue growth.
- Preserve authoritative validation and the current protocol unless explicitly justified.

### Stage 4 — World Delta Synchronization

- Maintain one authoritative server path for applying world edits.
- Persist edits across chunk/section unload and reload.
- Synchronize the necessary section deltas to late joiners.
- Use section versions/revisions to reject stale updates.
- Test reconnects, concurrent mining, and edits near section/chunk boundaries.

### Stage 5 — Native Voxel Mesher (only if profiling justifies it)

- Profile the current GDScript mesher and identify actual bottlenecks.
- Prototype C++/Rust only for measured hot paths.
- Keep the current section-based architecture initially.
- Do not introduce a full terrain-system rewrite or LOD system as part of this stage.

### Stage 5A — Smooth visual surface prototype (Voxel Tools)

**Goal:** evaluate the ready-made Voxel Tools C++ Transvoxel mesher as a visual-only component for Mine3d. This is a controlled integration spike, not approval to replace the current terrain system.

**Gameplay and architecture decisions (confirmed 2026-12-01):**

- Mining remains strictly block-based: one mined cell is removed as a whole.
- The visual surface may become continuous, rounded, and locally irregular around the resulting boundary. This first prototype does not promise physically smooth excavation or smooth collision.
- `PlanetBlockStore`, block IDs, persistent block deltas, server-authoritative mining, and the existing network protocol remain the source of truth and must not be migrated to SDF.
- Existing `VoxelCollision` remains unchanged initially. Record and inspect any visual/physics mismatch; do not silently replace collision behavior.
- Keep Mine3d's chunk/section lifecycle and 8×8×8 section update granularity. Rebuild only affected sections and required neighbors.
- Use Voxel Tools only as a meshing dependency/API where feasible. Do not adopt its terrain manager, storage, streaming, networking, or world ownership as part of this experiment.

**Prototype sequence:**

1. Pin and inspect a specific Voxel Tools release/commit and its MIT license. Verify the actual GDExtension package, supported platforms, Godot 4.7.2 compatibility, class registration, and runtime dependencies. Prefer the official prebuilt GDExtension; do not require a custom Godot engine build.
2. Verify the exact `VoxelMesherTransvoxel` and `VoxelBuffer` API from that pinned version, including SDF channel format, mesher invocation, returned mesh/material behavior, thread-safety constraints, and padding requirements. Treat previously quoted API signatures and buffer dimensions as hypotheses until confirmed against source.
3. Build a standalone test scene/project first. Feed a small synthetic block field into a temporary SDF buffer and call the ready-made mesher directly, without creating a `VoxelTerrain`.
4. Implement/test the block-occupancy-to-SDF conversion. The conversion must produce meaningful signed distances and interpolated boundary values; do not merely map solid/air to two binary values. Keep this SDF transient and derived from authoritative block data.
5. Test flat faces, corners, isolated blocks, narrow features, caves/overhangs, irregular noise, and mined-cell removal. Determine whether the resulting surface has the intended natural rocky appearance rather than an overly rounded blob.
6. Test adjacent 8³ sections using the exact halo/padding required by the pinned mesher. Verify seam-free output, deterministic boundary samples, correct invalidation of neighboring sections, and no stale async result application.
7. Only after the standalone test passes, integrate behind a feature flag into Mine3d's section meshing path. Preserve the current mesher as a fallback.
8. Benchmark both meshers on identical captured section inputs. Record CPU time, allocations/memory, vertex and triangle counts, remesh latency after mining, and visual/collision discrepancies. Test both isolated mining and repeated edits.
9. Test on the project's standard Godot 4.7.2 build and intended deployment platforms. Run existing headless/server and mining/streaming regression checks before considering adoption.

**Acceptance criteria:**

- Runs with the official standard Godot 4.7.2 build and the selected GDExtension package; no custom engine build required.
- Existing block storage, save persistence, mining authority, and network protocol are unchanged.
- A mined block disappears and the derived smooth visual surface updates correctly.
- Neighboring section boundaries remain crack-free under generation, edits, unload/reload, and asynchronous rebuilds.
- No regression in collision safety; any intentional visual/physics offset is measured and explicitly accepted.
- Performance and memory costs are measured against the current GDScript mesher on the same workload. No performance improvement is assumed in advance.
- The current mesher remains available until the candidate passes functional and performance acceptance.

**Out of scope for this prototype:** smooth-volume mining, persistent SDF storage, SDF delta replication, replacement of `VoxelCollision`, LOD, planet/world-manager replacement, and network protocol changes.

### Stage 6 — Automated Performance and Regression Tests

- Deterministic generation and stable world state.
- Chunk/section load and unload correctness.
- Collision safety at streaming boundaries.
- Mining, persistence, and section-neighbor updates.
- Multiplayer synchronization and late joining.
- Headless load tests with bots, including 64–100 simulated players where practical.
- Record baseline and post-change timings/queue metrics.

## 6. Reuse-first engineering policy

The default strategy is to reuse the most reliable and performant existing implementation rather than reinventing it.

For each roadmap stage:

1. Identify relevant external repositories, libraries, addons, and engine-native facilities.
2. Compare actual source implementations rather than relying on README claims alone.
3. Check license compatibility, maintenance, supported Godot version/platforms, dependencies, API fit, and known limitations.
4. Prefer a directly reusable component when it fits; otherwise adapt only the smallest useful subsystem.
5. Benchmark and run regression tests in Mine3d before replacing existing code.
6. Keep the current implementation if no candidate demonstrates a clear reliability/performance advantage.
7. Do not import an entire framework or rewrite the terrain architecture just because a repository has an attractive feature list.

Reference repositories and intended use:

- `FrostyyTiger/Kubik`: study and potentially reuse/adapt proven patterns for streaming, worker pipelines, data/mesher separation, host-authoritative mutation, probes, and performance tests. It is not a ready-made block-destruction system.
- `lmf-git/StreamlinedPlanetaryTerrainGodot`: investigate its planetary streaming, octree, Rust worker pool, meshing, edits, and multiplayer integration. Validate project maturity, licensing, and compatibility before considering code reuse; its terrain representation may not fit our cubic blocks.
- `Zylann/godot_voxel` (Voxel Tools): first-class candidate for an isolated streaming/meshing prototype. It provides editable blocky voxel terrain, threaded generation, chunk paging, and collision support under MIT. Its GDExtension distribution supports official Godot builds, but the maintainer warns that the extension edition has had less testing than the module edition. It does not provide Mine3d's server-authoritative multiplayer or planet-centred custom movement; blocky mesh granularity (16/32) also differs from Mine3d's 8³ sections. Do not adopt without measuring edit/remesh cost and validating spherical generation + delta persistence.
- `Zylann/solar_system_demo`: reference for spherical voxel planets, persistent edits, caves, and large-scale/origin-shift techniques. It is built on Voxel Tools and is useful as a planet-generation example.
- `christinoleo/voxel-addon`: reference for separating a Rust core from Godot GDExtension bindings and parallel processing. Its smooth SDF terrain is not a drop-in replacement for our block terrain.

These are candidates to investigate, not pre-approved dependencies. Record the decision and evidence for each adopted or rejected component.

## 7. Stage 1 audit — initial findings (2026-12-01)

### Mine3d current behavior

- `planet_chunk_manager.gd` maintains a unique chunk queue and chooses the nearest item by scanning the full queue. The cached priority is squared distance to the current chunk centres; there is no movement-direction/velocity bias or predictive prefetch.
- The chunk worker limit and section worker limit are configured separately (`max_parallel_chunks` and `max_parallel_section_jobs`), so the total number of active terrain jobs is not governed by one shared budget.
- Chunk generation and section meshing are separate stages. A chunk is marked `generated` only after all its initial section results have been applied on the main thread.
- Chunk work is protected by request IDs and section work by request IDs plus per-section versions. Results for unloaded chunks or superseded section versions are discarded.
- `is_chunk_ready_at()` currently means the chunk's initial visual sections have finished applying. The custom `VoxelCollision` path queries `Planet.is_solid()` and the persistent block-delta store directly rather than depending on a generated physics mesh; do not conflate this with mesh readiness. `has_collision_at()` is a stricter helper that also checks chunk generation and visible-solid status.
- The existing scheduler and worker pipeline are Mine3d-specific rather than a standalone reusable queue library. Keep them as the baseline for A/B tests.

### External candidates

- **Voxel Tools (`Zylann/godot_voxel`) — strongest off-the-shelf candidate to prototype.** MIT-licensed, mature C++ voxel terrain system with blocky meshing, editable voxels, background generation, streaming, and collision support. A GDExtension package exists for official Godot 4.5+ builds, so a custom engine build is not mandatory; however, its maintainer explicitly says the GDExtension edition has received less testing than the module edition. It offers a ready-made terrain pipeline, but its standard mesh-block granularity is 16 or 32 voxels, not Mine3d's 8³ sections. It also does not replace Mine3d's server-authoritative networking or custom spherical-gravity collision. Prototype only; do not replace current code yet.
- **Kubik — strongest source-code reference for scheduler design, not a drop-in scheduler.** MIT-licensed and actively developed, with a substantial tested codebase and Godot 4.7.2 support. Useful patterns include a shared in-flight cap, nearest-first queue with optional movement-heading bias, separate visual/collision readiness, collision work queue with urgent-near handling and a frame-time budget, bounded per-frame installation, explicit loaded/in-flight/queued sets, and performance/regression probes. Its world scheduler is deeply coupled to a 2D heightmap/column world, so only small independent patterns should be adapted. The repository's current game does not provide a ready-made block destruction/placement system.
- **StreamlinedPlanetaryTerrainGodot — reject for code reuse at this time.** It is conceptually close (planetary streaming, Rust worker pool, multiplayer, edits), but the inspected repository has a single initial commit dated 2026-06-12, no declared repository license, and uses an octree/SDF/Transvoxel terrain model rather than Mine3d's cubic block model. Treat it as research material only unless its maturity and licensing change.

### Initial recommendation

1. Keep Mine3d's current implementation unchanged as the baseline.
2. Run a small Voxel Tools GDExtension spike against the same spherical block-generation workload. Measure load latency, mining/remesh latency, memory, collision correctness, and platform/build friction. Preserve the existing authoritative delta store and network protocol in the prototype.
3. In parallel, use Kubik as the source for narrowly scoped scheduler improvements only if profiling shows a measurable gap. Do not port its full world manager.
4. Do not import StreamlinedPlanetaryTerrainGodot source code without an explicit compatible license and stronger maintenance evidence.

No scheduler or terrain code has been changed as part of this audit.

## 8. Working rules

1. Inspect the active branch and relevant callers before editing.
2. Make small, focused changes; avoid unrelated cleanup.
3. Explain the intended behavior change before substantial edits.
4. Ask the project owner when a gameplay or architecture decision is ambiguous.
5. Do not silently change gameplay rules, protocol semantics, save formats, or public APIs.
6. Run the most relevant available checks after each change. Do not claim tests passed unless they were actually run.
7. Report changed files, rationale, test commands/results, and remaining risks.
8. If a regression appears, stop the roadmap and fix it before proceeding.
9. Update this specification when a decision changes the roadmap or a confirmed architecture fact.

## 9. Current task

**Active stage:** Stage 5A — Smooth visual surface prototype (Voxel Tools Transvoxel), followed by a separate planetary-shape experiment.

**Confirmed behavior:** mining remains block-based; only the rendered surface is smoothed in the first experiment. Existing block storage, persistent deltas, server authority, network protocol, and custom collision remain unchanged until a shared canonical terrain-shape function has been designed and regression-tested.

**Completed prototype evidence (user-run on Godot 4.7.2):**

- The official Voxel Tools v1.7x GDExtension registered and `VoxelMesherTransvoxel.build_mesh()` ran successfully.
- Separable EDT matched the bounded reference exactly across the tested topology fixtures and the 32³ scaling case; maximum and mean deviations were zero.
- The real Mine3d capture queried `Planet.is_solid()` and covered a 4×8×8 grid of sections (32×64×64 blocks) at test scale 5 (planet radius 70).
- The global occupancy volume was 41×73×73 (218,489 samples; 102,179 solid). Global EDT was cross-checked against six independently converted section buffers: 7,986 sample comparisons, zero mismatches.
- Latest user-run timings: global SDF conversion 1,732.77 ms; Transvoxel meshing 7.56 ms; 9,154 vertices and 12,326 triangles. Compared with the earlier per-section SDF run (7,095.05 ms), global conversion was about 4.1× faster. Mesh vertex/triangle counts remained unchanged.
- Analytic SDF fixtures passed. Adjacent-section validation reported 363 shared samples, zero mismatches, and matching boundary vertices (4/4; no missing vertices).

**Visual assessment:** the user's latest screenshot shows the captured patch as a mostly uniform, flat-looking tan surface with only slight stepped variation along its outline. The screenshot does not show the whole planet. This is consistent with the current source shape: Mine3d's base occupancy is a mathematical sphere with no geological height/noise field, and the Transvoxel mesher only smooths/polygonizes the supplied occupancy-derived SDF. The successful numerical/seam tests therefore establish technical correctness of the tested conversion path, not the desired natural terrain appearance.

**Next action — separate planetary-shape prototype:**

1. Keep the Transvoxel harness isolated and use it to inspect a substantially larger real-planet surface region (and, where useful, a whole-planet view) so curvature and terrain silhouette can be judged.
2. Prototype deterministic, multi-scale shape variation: broad low-frequency elevation changes that alter the planetary silhouette, medium-scale ridges/valleys and escarpments, and restrained fine detail. Avoid merely adding high-frequency noise or cosmetic displacement to the rendered mesh.
3. Do not choose final amplitudes/frequencies by guesswork. Tune them against the actual planet radius, block size, section size, and desired large-world appearance; record the tested parameters and visual result.
4. Before any production change, design one canonical deterministic shape/occupancy function in world coordinates and route all relevant consumers through it: `Planet.is_solid()`, chunk generation, section snapshots, collision queries, mining validation, and the smooth-surface capture. Do not add independent noise to only the SDF or visual mesh.
5. Keep this shape experiment separate from Transvoxel integration. First validate deterministic results across chunk/section boundaries and confirm that rendering, collision, mining, and persistence agree. Then assess the combined visual result.
6. Do not integrate the addon into the production section pipeline or replace the current mesher until visual quality, seam behavior, threading, memory, and comparative performance have been measured.

No production terrain, collision, mining, storage, or networking code has been changed as part of the completed SDF optimization.

### Multi-scale planetary-shape experiment — implementation pending user run (2026-12-01)

The isolated prototype now contains a first deterministic shape experiment:

- New helper: `tools/transvoxel_prototype/planet_shape_experiment.gd`.
- Shape is evaluated from each block centre's normalized direction from the planet centre. Three seeded `FastNoiseLite` fields produce broad elevation, medium-scale variation/ridges, and restrained fine detail. Default seed: `73421`.
- Current radial amplitude fractions are 0.08 (broad), 0.025 (medium), 0.025 (ridge profile), and 0.008 (fine). The theoretical combined bound is approximately ±0.127R, below the available world half-extent margin of 2/14R for the current spherical planet dimensions. These are initial test values, not accepted final tuning.
- The capture now covers 6×12×12 adjacent sections (48×96×96 blocks) around the +X surface. The global occupancy source is expected to be 57×105×105 samples with the currently verified 1/2 Transvoxel padding and radius-3 SDF halo.
- The viewer camera distance scales with the captured patch extent. Capture metadata records whether the shape experiment was enabled and its seed.
- Set `USE_SHAPE_EXPERIMENT := false` in `capture_planet.gd` to capture the original spherical `Planet.is_solid()` occupancy for an A/B comparison.

**Important boundary:** this experiment changes the captured block occupancy before SDF conversion; it is not a visual-only mesh displacement. However, the helper is currently used only by the isolated capture utility. It does not yet preserve `PlanetBlockStore` deltas or feed collision, mining, chunk generation, or section snapshots. It is therefore not a canonical Mine3d world-shape implementation and must not be merged into production consumers in its current form.

**Next validation required from the user:** run the capture and viewer on Godot 4.7.2, inspect the larger patch from multiple angles, and report the capture/SDF/mesh timings plus a screenshot. Then compare against a baseline capture with `USE_SHAPE_EXPERIMENT := false`. Tune the noise domains and amplitudes based on the visible silhouette and measured block-scale features. Do not proceed to production shape integration until the same pure world-coordinate occupancy rule can be shared by every world consumer and tested across chunk/section boundaries, collision, mining, and persistence.

No production terrain, collision, mining, storage, or networking code has been changed by this shape experiment.

## 10. Open decisions

Record answers here when confirmed by the project owner:

- What should happen if a player reaches a location before its collision data is ready?
- Should scheduler priority be based on the local player only, or on all relevant players on the server?
- Which performance target (frame time, chunk-ready latency, maximum queue size) should be treated as the primary acceptance criterion?

## 11. Voxel Tools smooth-mesher audit log

### Scope and status (2026-12-01)

This audit targets reuse of the ready-made C++ `VoxelMesherTransvoxel` as a visual mesher only. The earlier broad Voxel Tools evaluation in § 7 does not establish that the smooth mesher can directly consume Mine3d's binary block data.

**Initial audit questions and their current status:**

- The pinned v1.7x GDScript API, SDF channel, 32-bit depth, and asymmetric 1/2 padding were verified against upstream source and exercised in the user's Godot 4.7.2 run.
- The official GDExtension loaded and registered the required classes in the user's Godot 4.7.2 environment; the direct `build_mesh()` path ran successfully without a `VoxelTerrain`.
- The captured-data SDF conversion and the tested adjacent-section seam path passed the user-run checks recorded in § 9.
- Safe use of the script-facing mesher wrapper from Mine3d's `WorkerThreadPool` remains unverified. Keep resource creation on the main thread unless separately proven safe.
- Compatibility beyond the tested Linux/Godot 4.7.2 setup, target-platform packaging, full material behavior, memory/allocation cost, and production-scale edit/remesh latency remain unverified.

**Key technical risk:** a signed-distance field derived from binary occupancy can smooth the boundary, but it does not automatically create rich geological detail. Noise/displacement must be deterministic in world coordinates and constrained so it does not introduce section seams, erase narrow features, or change the authoritative block topology. The prototype must compare a plain distance transform, controlled smoothing, and low-amplitude deterministic surface detail.

**Decision gate:** no dependency is added to the main project and no existing mesher is replaced until the standalone prototype proves API/build compatibility, visual quality, seam correctness, safe async use, and acceptable measured cost.

### Source audit findings — Voxel Tools v1.7x (2026-12-01)

Inspected upstream tag `v1.7x` (GDExtension 1.7 release, published 2026-08-20; source tree commit `4b29b07817230bfc28a542b17e7d39a7ef5fcb91`):

- License: MIT (`LICENSE.md`).
- The release is explicitly named “Voxel Tools GDExtension 1.7 for Godot 4.5+” and provides a prebuilt `GodotVoxelExtension.zip`. The release notes warn that the GDExtension edition has not gone through much testing and may have bugs absent from module builds. Linux x86_64 is included in the extension build workflow. This is promising for the standard Godot distribution, but **Godot 4.7.2 compatibility is not yet runtime-verified**.
- `VoxelMesher` exposes script API `build_mesh(voxel_buffer, materials, additional_data={})`; `VoxelMesherTransvoxel` is registered as a class. A `VoxelTerrain` node is not required for this manual meshing path.
- `VoxelMesherTransvoxel::build()` reads `VoxelBuffer::CHANNEL_SDF`. The official smooth-terrain documentation explicitly states that binary 0/1 occupancy does not produce smooth curves; a signed distance gradient is required. SDF sign convention: negative inside matter, positive outside.
- `VoxelBuffer` exposes `set_channel_depth`, `set_voxel_f`, and `DEPTH_32_BIT`; 32-bit SDF is available for a high-precision prototype. The default SDF channel depth is 16-bit, so the prototype must explicitly select 32-bit if that remains the chosen test configuration.
- Transvoxel source constants are `MIN_PADDING = 1` (negative axes) and `MAX_PADDING = 2` (positive axes). Therefore an 8³ output region requires an 11³ input buffer (8 + 1 + 2), not Mine3d's current 10³ snapshot. The prototype must map the output region and buffer origin correctly and prove matching shared boundary samples.
- Upstream `VoxelMesher::build()` is explicitly documented as callable from multiple threads and the Transvoxel implementation uses thread-local geometry caches. However, the script-facing `build_mesh()` wrapper also instantiates an `ArrayMesh` and calls Godot resource methods. **Thread safety of calling the script wrapper from Mine3d's WorkerThreadPool is not established.** Do not assume the wrapper is safe on worker threads. Test it separately; if necessary, use a small native adapter that invokes the thread-safe mesher build stage and transfers plain mesh arrays to the main thread for Godot resource creation.
- The Transvoxel docs describe mesh generation, not a drop-in replacement for Mine3d's material pipeline. Smooth terrain UVs are not provided as conventional UVs; triplanar/procedural shading is the documented typical approach. Test Mine3d's existing terrain material appearance before designing a material migration.

Upstream references inspected:
- [v1.7x release](https://github.com/Zylann/godot_voxel/releases/tag/v1.7x)
- [Transvoxel API](https://github.com/Zylann/godot_voxel/blob/v1.7x/doc/source/api/VoxelMesherTransvoxel.md)
- [Base mesher API](https://github.com/Zylann/godot_voxel/blob/v1.7x/doc/source/api/VoxelMesher.md)
- [Smooth terrain / SDF documentation](https://github.com/Zylann/godot_voxel/blob/v1.7x/doc/source/smooth_terrain.md)
- [Transvoxel implementation](https://github.com/Zylann/godot_voxel/blob/v1.7x/meshers/transvoxel/voxel_mesher_transvoxel.cpp)
- [Transvoxel padding constants](https://github.com/Zylann/godot_voxel/blob/v1.7x/meshers/transvoxel/transvoxel.h)
- [VoxelBuffer API](https://github.com/Zylann/godot_voxel/blob/v1.7x/doc/source/api/VoxelBuffer.md)

### Mine3d integration findings

- Current `planet_section_manager.gd` creates a `SECTION_SNAPSHOT_SIZE = 10` buffer (8³ plus one voxel on each side). That is insufficient for Transvoxel v1.7x's asymmetric 1/2 padding. The smooth prototype must use its own correctly sized 11³ snapshot and must not silently change the existing blocky mesher's snapshot contract.
- Current `planet_section_mesher.gd` receives a `PackedByteArray` occupancy snapshot and returns plain `PackedVector3Array` geometry data. Current worker flow therefore avoids creating Godot mesh resources inside the worker; preserve this separation unless thread-safety tests prove a safe alternative.
- The current section snapshot generation is based on a binary occupancy field derived from planet geometry plus persistent destroyed-block deltas. This is sufficient as the source for a transient SDF conversion; no persistent SDF data is required.
- An 11³ Transvoxel input is only the sample region required to mesh the 8³ section; it is not necessarily enough source occupancy to calculate a stable signed distance at every sample. If SDF distances are clamped to a finite radius, the converter must read a larger, deterministic occupancy halo (11³ plus the chosen distance radius on every side) and then crop the resulting SDF to the exact 11³ mesher input. The distance clamp/radius and any noise must be based on global voxel coordinates so adjacent sections calculate identical shared samples. The final halo size is a prototype parameter to benchmark, not yet fixed.
- The planet's current terrain material is a single `StandardMaterial3D`. A smooth Transvoxel mesh may need different shading/texture projection; this is a separate acceptance item, not an assumption that the current material will look correct.

**Current audit decision:** Voxel Tools remains a viable candidate for the isolated prototype. The public API, SDF/padding requirements, Godot 4.7.2 class registration, captured-data conversion, and tested same-resolution seam path have been verified. Script-wrapper worker-thread safety, broader platform compatibility, production memory/edit cost, and satisfactory natural terrain appearance remain unverified. No production terrain/runtime integration has been made.



### Standalone prototype harness — branch `feature/transvoxel-visual-prototype` (2026-12-01)

Added an isolated Godot project under `tools/transvoxel_prototype/`:

- Loads the local official Voxel Tools GDExtension directly and verifies the three required classes at runtime.
- Instantiates `VoxelMesherTransvoxel`, queries its actual padding values, creates a `VoxelBuffer` with a 32-bit SDF channel, and calls `build_mesh()` without a `VoxelTerrain`.
- Generates a deterministic irregular spherical block-occupancy field, converts it to a transient bounded signed-distance field, and allows toggling one removed block with the M key.
- Reports occupancy conversion, SDF conversion, and meshing time plus vertex/triangle counts.
- The downloaded addon binaries are intentionally not committed; the local addon directory is Git-ignored and setup instructions are in the prototype README.

The harness has since been run by the user on Godot 4.7.2 using captured Mine3d occupancy. The latest global-SDF validation and measured timings are recorded in § 9. It proves the tested conversion and seam cases only; it does not establish worker-thread safety, full Mine3d material compatibility, production memory cost, or acceptable edit/remesh latency. Mine3d runtime code and its existing mesher remain unchanged.


### Follow-up research — current planet representation and SDF conversion (2026-12-01)

#### Current planet representation confirmed from active branch

- `Planet.is_solid(x, y, z)` defines the base planet as a sphere by testing block-center coordinates against `RADIUS`, then applies `PlanetBlockStore` destroyed-cell deltas.
- `planet_chunk_geometry.gd` independently evaluates the spherical occupancy while scanning chunk snapshots; `planet_section_manager.gd` also builds its own section occupancy snapshot. These paths currently agree on a spherical base shape but duplicate the occupancy rule.
- `planet_section_mesher.gd` emits exposed axis-aligned cube faces from a binary `SECTION_SIZE + 2` snapshot. This is the source of the current cubic surface appearance.
- Mining remains authoritative and block-based: `Planet.destroy_block()` writes the persistent delta, rebuilds the owning section, and schedules neighboring sections where a newly exposed face crosses a section boundary.
- The current visual surface is therefore a polygonization of a spherical block occupancy field, not an already smooth terrain mesh. The base sphere has no geological height/noise field in the inspected code.

#### Consequence for natural-looking terrain

Transvoxel only polygonizes an SDF; it does not invent geological structure. To get a less spherical planet, a separate deterministic terrain-shape function is needed. Candidate approach for a later, explicitly scoped experiment: perturb the base sphere radius using several low-/mid-frequency noise bands sampled from the normalized planet direction, with bounded amplitude. This must be a single pure function shared by:

- `Planet.is_solid()` and collision queries;
- chunk initial occupancy generation in `planet_chunk_geometry.gd`;
- section snapshots in `planet_section_manager.gd`;
- the smooth SDF prototype.

Do not add independent noise implementations in these paths: any disagreement would create invisible collision, streaming, or mining inconsistencies. The shape/noise change is separate from the mesher experiment and must be regression-tested before it is combined with smoothing.

#### SDF conversion research

Official Voxel Tools documentation confirms:

- Binary occupancy alone does not encode a smooth gradient; Transvoxel needs negative values inside, positive values outside, and a zero crossing at the surface.
- SDF values can be clamped away from the surface to keep edits and recomputation local. Exact infinite-range distance values are unnecessary for local meshing.
- The Transvoxel mesher can be invoked directly through `build_mesh()`; its padding must be queried from the actual runtime and supplied around the output region.
- Voxel Tools recommends reusing mesher resources where possible. Its performance documentation warns that intensive 3D loops in GDScript are not scalable and that collision-shape creation/upload has significant main-thread cost.
- Smooth meshes do not automatically provide conventional UVs. The first prototype should use procedural/triplanar shading or a deliberately simple material; a full material/texture pipeline is a separate task.

The current prototype's bounded nearest-opposite-cell search is a reference implementation only. It is not an exact Euclidean signed-distance transform and must not be promoted to production without comparison. Evaluate at least:

1. Existing bounded nearest-opposite-cell estimate (baseline).
2. A separable squared Euclidean distance transform (EDT) for inside/outside samples, followed by a documented boundary offset/clamp.
3. If visual errors remain at corners/diagonals, a more exact distance-to-exposed-voxel-face method or a controlled local reconstruction.

For every candidate, compare flat planes, convex corners, concave corners, one-cell walls, narrow tunnels, isolated cells, caves/overhangs, and a mined cell. Record geometric deviation, preservation of one-cell features, conversion time, allocations, and memory. Do not assume the most mathematically exact method is the best performance/quality trade-off.

#### Section boundary and async requirements

- Existing blocky snapshots are 10³ (8³ plus one sample on either side). The pinned Transvoxel source has asymmetric padding (1 and 2), so its 8³ output requires a distinct 11³ mesher input. Keep the existing blocky snapshot contract unchanged.
- The SDF conversion needs an additional occupancy halo beyond those 11³ samples if the distance calculation is clamped to a non-zero radius. The converter must calculate from global integer coordinates and crop to the exact mesher input, so adjacent sections produce bit-identical shared SDF samples.
- Existing workers currently return plain vertex/normal arrays and create `ArrayMesh`/collision resources on the main thread. Preserve this separation initially. Do not call the script-facing `build_mesh()` from WorkerThreadPool until thread safety has been demonstrated on the exact GDExtension build; source-level thread-local mesher caches do not by themselves prove the full Godot resource wrapper is safe.
- Transvoxel's LOD stitching features are not required for equal-resolution adjacent 8³ sections. First prove same-resolution seam-free output. LOD remains out of scope.

#### Updated research recommendation

1. Keep the current blocky planet and its collision/mining pipeline as the reference implementation.
2. Extend the standalone harness to use captured Mine3d occupancy snapshots, rather than only a synthetic sphere, while remaining isolated from runtime code.
3. Correct the harness input layout to use runtime-reported Transvoxel padding and a separately measured SDF source halo.
4. Compare the SDF conversion candidates and add deterministic adjacent-section seam tests before changing the visual appearance.
5. Only after the SDF/mesher pipeline is technically sound, separately prototype deterministic planetary shape variation. Reuse one occupancy function across rendering, collision, and mining.
6. Keep smooth rendering behind a feature flag and retain the current blocky mesher fallback. No production integration is approved yet.

Research references:
- Voxel Tools smooth terrain / SDF: https://voxel-tools.readthedocs.io/en/latest/smooth_terrain/
- VoxelMesher API and padding: https://voxel-tools.readthedocs.io/en/latest/api/VoxelMesher/
- VoxelMesherTransvoxel API: https://voxel-tools.readthedocs.io/en/latest/api/VoxelMesherTransvoxel/
- Voxel Tools performance guidance: https://voxel-tools.readthedocs.io/en/latest/performance/
- Voxel Tools development/threading architecture: https://voxel-tools.readthedocs.io/en/latest/development/
- Zylann solar-system planet demo: https://github.com/Zylann/solar_system_demo

No Mine3d runtime code was changed as part of this follow-up research.


### SDF test harness extension (2026-12-01)

Added `tools/transvoxel_prototype/section_sdf_test.gd` and invoked it from the standalone scene after the visual smoke test.

The added checks:
- Verify signed values on a flat plane, including the expected half-cell boundary offset.
- Verify sign orientation for an isolated solid voxel and a one-cell-thick wall.
- Build two neighboring 8³ section buffers using the Transvoxel padding queried from the live mesher.
- Generate SDF values from global integer coordinates and compare every shared input sample in the overlap region.
- Call Transvoxel on both section buffers and report vertex counts.

**Interpretation:** identical overlapping SDF samples are a necessary condition for deterministic section boundaries, but they do not prove that the generated meshes are crack-free. Actual boundary-vertex comparison, captured Mine3d occupancy input, EDT-vs-baseline benchmarking, and local Godot 4.7.2 execution remain outstanding. No Mine3d runtime code was changed.


### EDT benchmark result and expanded topology validation (2026-12-01)

The user ran the initial EDT comparison on Godot 4.7.2 and reported:

- Input: synthetic irregular sphere, 24³ (13,824 samples), radius 3.
- Bounded nearest-opposite baseline: 1,774.066 ms.
- Separable squared EDT: 72.959 ms.
- Measured speedup: 24.32×.
- Maximum and mean SDF deviation: both 0.000000; outputs were identical.
- Plane, isolated-cell, and one-cell-wall analytic fixtures passed.
- Adjacent 8³ section buffers had 363 shared input samples with zero mismatches; generated boundary seam vertices matched 4/4 in both directions.

This is strong evidence that the separable EDT is the preferred candidate over the current brute-force baseline for further prototype testing. It is not yet a production decision: the initial result covers one synthetic field and does not measure allocations, memory, real section halos, or captured Mine3d terrain.

The startup benchmark has been expanded to compare both converters on 16³ fixtures for a plane, convex corner, concave corner, one-cell wall, narrow tunnel, cave/overhang, mined cell, and irregular sphere, plus a 32³ irregular-sphere scaling case. Both methods use the same radius-3 cutoff and half-cell offset. Review all user-run timings and deviations before proceeding to captured Mine3d occupancy and realistic section-halo measurements. No runtime terrain code has been changed.

### Expanded EDT benchmark result and realistic section halo (2026-12-01)

The user ran the expanded Godot 4.7.2 harness and reported:

| Fixture | Bounded baseline | EDT | Speedup | Max / mean deviation |
|---|---:|---:|---:|---:|
| Sphere 16³ | 446.751 ms | 18.891 ms | 23.65× | 0 / 0 |
| Plane 16³ | 488.727 ms | 20.725 ms | 23.58× | 0 / 0 |
| Convex corner 16³ | 555.578 ms | 19.030 ms | 29.19× | 0 / 0 |
| Concave corner 16³ | 485.483 ms | 18.008 ms | 26.96× | 0 / 0 |
| One-cell wall 16³ | 467.861 ms | 19.397 ms | 24.12× | 0 / 0 |
| Narrow tunnel 16³ | 514.299 ms | 18.322 ms | 28.07× | 0 / 0 |
| Cave and overhang 16³ | 469.146 ms | 19.911 ms | 23.56× | 0 / 0 |
| Mined cell 16³ | 454.998 ms | 19.423 ms | 23.43× | 0 / 0 |
| Sphere 32³ | 4297.097 ms | 147.491 ms | 29.13× | 0 / 0 |

All analytic sign fixtures passed. The adjacent-section test reported 363 shared SDF input samples with zero mismatches and matching generated seam vertices (4/4 in each direction, no missing vertices).

This supports selecting the separable EDT over the bounded brute-force search for further prototype work. It remains a prototype result: timings are from GDScript and synthetic fields, and do not yet establish production memory/allocation cost or full Mine3d integration performance.

The seam harness has now been extended to model the real input footprint: it creates a 17³ occupancy source for each 8³ section (11³ Transvoxel input plus a radius-3 occupancy halo on every side), computes the two EDT fields over that source volume, and crops the central 11³ SDF region into the VoxelBuffer. This avoids computing distances at the edge of an undersized 11³ source and then silently treating missing neighbors as empty. Both neighboring sections derive occupancy from the same deterministic global-coordinate function.

**User validation result:** the expanded Godot 4.7.2 run passed all analytic fixtures and all eight EDT topology comparisons at 16³ plus the 32³ sphere scaling case. Speedups ranged from 23.43× to 29.19×; maximum and mean deviations were 0.000000 in every case. The adjacent-section run reported 363 shared SDF samples, zero mismatches, and matching generated boundary vertices (4/4 on both sides, no missing vertices). This confirms the tested 17³ occupancy-halo → 11³ mesher-input crop path for the synthetic global-coordinate fixture.

**Next implementation step:** add a capture utility that loads Mine3d's configured main scene, queries the real `Planet.is_solid()` function over a section-sized source volume (including the runtime-reported Transvoxel padding and radius-3 SDF halo), and writes local occupancy plus coordinate metadata. The isolated prototype then converts that capture with EDT and displays the resulting 8³ section. This keeps all production terrain, collision, mining, storage, and networking code unchanged.

**User validation result (2026-12-01):** the capture utility ran successfully on Godot 4.7.2. It loaded the configured Mine3d main scene, found the planet at `SIZE=32000`, `RADIUS=14000`, and captured section origin `(29992, 16000, 16000)`. The occupancy source was 17³ with a radius-3 halo and contained 3468 solid samples out of 4913. The standalone prototype loaded the capture, confirmed all three Voxel Tools classes, and built a mesh with 95 vertices / 128 triangles. Measured times: EDT conversion 36.98 ms; Transvoxel meshing 0.30 ms. The full analytic, topology, scale, and adjacent-section seam harness passed again (zero EDT deviation; 363 shared samples, zero mismatches, boundary vertices 4/4).

**Visual review:** the user reports seeing only a black surface resembling one side of a cube. This is not accepted as a successful visual-quality result. The capture is only one 8³ section. The production planet currently uses a mathematically spherical occupancy function without terrain noise; over an 8-block patch on a radius-14,000 sphere, curvature is effectively imperceptible, so a nearly planar patch is expected. The black appearance is a separate rendering/normal/lighting diagnostic and must not be mistaken for proof of an EDT failure.

A diagnostic view was added to the isolated prototype: it starts with an unshaded warm material to make the generated triangles visible independently of lighting, and F1 toggles between unshaded and per-pixel lit shading. No production runtime code was changed.

**Next steps:** first inspect the unshaded patch and the F1 lit comparison. Then expand the captured tangent patch beyond a single 8³ section while preserving the same authoritative `Planet.is_solid()` source and correctly sized SDF halo. Only after a larger real-data patch is visually sound should deterministic planetary shape variation be prototyped, using one canonical occupancy/shape function shared by rendering, collision, and mining. Do not integrate the addon or replace the production mesher yet.


### Captured surface volume correction (2026-12-01)

The previous 8×8 capture held the radial X section fixed and varied only the tangent Y/Z coordinates. This produced a planar cross-section of the sphere (a disk), not a curved surface patch. The isolated capture now samples a contiguous 4×8×8 3D grid of 8³ sections (32×64×64 blocks) around the +X surface and combines each section at its correct 3D offset. This is intended to include the actual sphere curvature. The change is prototype-only and awaits user runtime/visual validation; production terrain code remains untouched.


### Global SDF conversion experiment (2026-12-01)

The user's 4×8×8 real-planet capture completed on Godot 4.7.2: 256 sections, 160 empty sections, 9,154 vertices, 12,326 triangles, SDF conversion 7,095.05 ms, Transvoxel 15.59 ms. This indicates that SDF preparation, not meshing, dominates the prototype cost. The per-section capture duplicated overlapping 17³ occupancy halos and computed two EDT fields independently for each tile. The prototype is being changed to capture one global occupancy volume (with the full radius-3 halo and asymmetric Transvoxel padding), compute global EDT fields once, and crop 11³ section buffers from that shared field. This is a prototype optimization only. Validation must compare the resulting section SDF values against the previous independent per-section conversion and confirm seam fixtures still pass; no production runtime integration is authorized by this experiment.


### Global SDF conversion experiment (2026-12-01)

The user's 4×8×8 real-planet capture completed on Godot 4.7.2: 256 sections, 160 empty sections, 9,154 vertices, 12,326 triangles, SDF conversion 7,095.05 ms, Transvoxel 15.59 ms. This indicates that SDF preparation, not meshing, dominates the prototype cost. The per-section capture duplicated overlapping 17³ occupancy halos and computed two EDT fields independently for each tile. The prototype now captures one global occupancy volume (with the full radius-3 halo and asymmetric Transvoxel padding), computes global EDT fields once, and crops 11³ section buffers from that shared field. Validation compares six representative section buffers against the previous independent per-section conversion. This is a prototype optimization only; the user's next run must confirm zero mismatches and measure the new timing before it is accepted. No production runtime integration is authorized by this experiment.


### Real-planet global SDF validation and visual review (2026-12-01)

The user ran the global-SDF version of the capture/viewer on Godot 4.7.2:

- Capture: planet scale 5, size 160, radius 70; patch origin (128, 48, 48); 4×8×8 sections covering 32×64×64 blocks.
- Global occupancy source: 41×73×73 = 218,489 samples; 102,179 solid samples.
- Global-vs-independent EDT validation: six representative sections, 7,986 sample comparisons, zero mismatches.
- Captured patch mesh: 256 sections, 160 empty, 9,154 vertices, 12,326 triangles.
- SDF conversion: 1,732.77 ms; Transvoxel: 7.56 ms. The previous per-section SDF path took 7,095.05 ms on the same capture shape, so the measured SDF stage improved by approximately 4.1×. Vertex and triangle counts were unchanged.
- Plane/isolated-cell/one-cell-wall fixtures passed. The adjacent-section seam test reported 363 shared samples, zero SDF mismatches, and matching 4/4 boundary vertices with no missing vertices.
- Godot used Intel UHD Graphics 630 through Mesa after NVIDIA DRI initialization warnings; these warnings did not prevent the reported test run.

The user supplied a screenshot of the viewer. It shows a mostly uniform tan patch with a mildly irregular/stepped outline, not a richly varied mountainous surface. This is a visual-quality observation, not evidence of an SDF or seam failure. The captured geometry still comes from the current spherical `Planet.is_solid()` occupancy rule, which has no geological shape variation. The image is a surface patch, not a full-planet view.

**Confirmed direction for the next isolated experiment:** create large-scale natural planetary irregularity rather than trying to obtain it by changing the smoothing settings. Explore at least three spatial scales: broad low-frequency forms that visibly change the planet silhouette; medium-scale ridges, valleys, and escarpments; and restrained fine surface detail. Parameter values are not yet selected. Shape variation must affect the authoritative world shape, not just the visual SDF. Before production adoption, one deterministic world-coordinate shape/occupancy function must be shared by rendering, collision, chunk/section generation, mining validation, and persistence-related world queries. Keep the existing runtime unchanged while the prototype is evaluated.

The global SDF optimization and its reported tests do not constitute approval to integrate Transvoxel or procedural shape variation into production.

### Canonical occupancy audit before planetary-shape deformation (2026-12-01)

The active `feature/transvoxel-visual-prototype` branch was audited before changing the spherical base-shape formula.

#### Current occupancy call paths

- `Planet.is_solid(x, y, z)` is the correct canonical query for a cell: it checks bounds, the spherical base shape, and then `PlanetBlockStore.is_destroyed_at()`.
- Mining ray traversal (`Planet.get_mined_cell()`) queries `Planet.is_solid()`; `Planet.destroy_block()` validates the target through the same query before writing the persistent destroyed-cell delta. Server mining delegates to these Planet methods.
- `Network/Modules/VoxelCollision.gd` routes capsule overlap, support, and exposed-face checks through `_is_solid_cached()`, which calls `Planet.is_solid()`. Collision therefore already follows the canonical query.
- Two geometry paths duplicate the base sphere formula and apply destroyed deltas separately:
  - `World/Planet/planet_chunk_geometry.gd` builds the initial chunk occupancy snapshot on a worker from `planet_size`, `planet_radius`, and a delta snapshot.
  - `World/Planet/planet_section_manager.gd:create_section_snapshot()` independently tests the sphere and reads `planet.block_store`.
  These are the primary sources of occupancy divergence that must be removed or made to consume a canonical occupancy snapshot.
- `Network/Network.gd:get_player_spawn_surface_point()` independently estimates the spherical surface and searches down a vertical column. This must be adapted to query the deformed occupancy rather than solve the old sphere equation.
- `World/Planet/planet_chunk_manager.gd:chunk_intersects_planet()` uses the undeformed radius as a broad-phase chunk rejection test. It needs a conservative maximum shape radius (or another proven conservative bound) so raised terrain is not streamed out.
- The smooth-surface capture must read `Planet.is_solid()`; it must never substitute a separate shape function after the canonical query.

#### Persistence and multiplayer implications

- `PlanetBlockStore` persists destroyed-cell deltas, not terrain parameters. The current repository has no separate planet-save metadata implementation in the audited paths.
- `WorldNetwork` synchronizes destroyed-section deltas to joining clients. It does not currently transmit a terrain seed or shape configuration.
- Therefore, the first canonical deformation implementation must use a fixed, versioned shape configuration shared by server and clients (including seed and algorithm version). Before worlds can use different generated shapes or survive algorithm changes, the shape configuration must be included in world metadata/save data and the initial network handshake. Existing destroyed-cell coordinates remain valid only when the same shape configuration is used.
- The shape's maximum positive displacement must be bounded so the deformed volume remains inside the existing `SIZE³` coordinate domain, or the planet bounds and chunk coordinate system must be expanded deliberately.

#### Required implementation sequence

1. Define one deterministic, pure base-shape occupancy function in world-coordinate space. It returns base occupancy only; `Planet.is_solid()` remains responsible for bounds and destroyed-cell overrides.
2. Refactor chunk initial generation and section snapshots so they consume that same occupancy definition. Preserve the worker rule: no SceneTree, physics, or mutable Godot resources in workers. Benchmark any move of occupancy sampling onto the main thread before accepting it.
3. Replace spherical spawn placement with a deterministic search over canonical occupied cells and use the actual local surface direction for the spawn offset.
4. Replace the chunk broad-phase sphere rejection with a conservative bound derived from the maximum allowed displacement.
5. Verify server/client shape configuration agreement and record how the seed/version is persisted before enabling non-default worlds.
6. Add regression tests comparing canonical occupancy against chunk snapshots, section snapshots, collision, mining validation, spawn selection, and unload/reload persistence. Only then capture the changed world through `Planet.is_solid()` and evaluate Transvoxel.

#### Prototype correction

The earlier capture-only radial shape helper did not include `PlanetBlockStore` edits and was not a valid Mine3d destructible-world demonstration. The capture utility has been corrected to use only `Planet.is_solid()`. `planet_shape_experiment.gd` remains an unused reference for the candidate multi-scale formula; it is not wired into the runtime or the capture path. Do not use its previous visual output as evidence that Mine3d mining, collision, or networking works on the deformed shape.

No production occupancy, collision, mining, spawn, streaming, persistence, or network runtime code was changed by this audit.


### Canonical occupancy centralization — implementation checkpoint (2026-12-01)

The first refactoring step is committed on `feature/transvoxel-visual-prototype`:

- Added `World/Planet/planet_shape.gd` with a pure static occupancy query. It performs the existing integer sphere test and applies the supplied destroyed-section delta map.
- `Planet.is_solid()` now delegates to that function using the live `PlanetBlockStore.section_deltas`.
- Initial chunk geometry workers call the same function with their immutable chunk delta snapshot.
- Section snapshot generation now calls `Planet.is_solid()` rather than maintaining a second sphere equation and a separate destroyed-block check.
- Added `tools/planet_shape_occupancy_test.gd`, a headless regression test comparing the new function with the previous sphere-plus-delta calculation. It exhaustively checks scale 1 and samples 100,000 cells each at scales 5 and 1000, including destroyed-cell overrides.

This checkpoint deliberately retains the exact spherical base shape. It does not yet enable procedural deformation. The chunk-streaming broad-phase and player spawn still use spherical assumptions and must be updated before any positive or negative radial displacement is enabled.

#### Required validation

Run:

```bash
godot --headless --path . --script res://tools/planet_shape_occupancy_test.gd
```

Then run the existing Transvoxel capture and inspect the output. Compare initial chunk generation and section rebuild behavior in-game. Measure chunk generation time against the previous build: the shared static helper adds a function call to each occupancy sample, so performance must be measured before proceeding.

No Godot execution result is claimed by this commit. The runtime refactor is committed but awaits local validation on the user's Godot 4.7.2 build.


### First canonical destructible radial terrain (2026-12-01)

The first non-spherical terrain implementation is now enabled in the canonical runtime occupancy function.

- `PlanetShape` now defines the planet as a direction-dependent radius:
  `R(direction) = R + elevation(direction)`.
- Elevation combines broad low-frequency landforms, medium ridges/valleys, and restrained fine detail. It uses deterministic, resource-free smooth value noise with fixed `SHAPE_SEED=73421` and `ALGORITHM_VERSION=1`; no shared `FastNoiseLite` Resource is accessed from worker threads.
- The same `PlanetShape.is_base_solid()` is used by `Planet.is_solid()`, initial chunk workers, section snapshots, mining validation, and collision through the existing canonical call paths. Terrain deformation therefore changes real voxel occupancy; it is not a displaced render-only shell.
- A conservative maximum displacement of `0.13 * R` is exposed. The current shape's theoretical elevation bound is within this limit and remains inside the existing `SIZE^3` world bounds (half extent is (16s), base radius (14s)).
- Chunk broad-phase streaming now uses the conservative maximum surface radius.
- Spawn surface estimation now samples the deformed radial function, searches the actual occupied surface column, and places the player above the local deformed radius.
- The seed and algorithm version are fixed in code and therefore identical for peers running this build. The current network protocol still does not negotiate shape metadata; changing seed/algorithm between clients and server is unsupported. A future world-save/handshake implementation must persist and exchange both values before per-world terrain configurations are introduced.
- The shape regression harness now checks deterministic repeatability, radial occupancy against sampled surface radii, non-trivial elevation range, destroyed-cell overrides, and world bounds at scales 1, 5, and 1000.

Run locally:

```bash
godot --headless --path . --script res://tools/planet_shape_occupancy_test.gd
```

Then launch the game and check: spawn placement, running across broad slopes, mining raised and lowered terrain, falling into excavated areas, chunk streaming around the full surface, and reconnecting/reloading around mined sections. Record startup/chunk-generation timings because the noise function adds work only in the narrow surface band but has not yet been benchmarked on the target machine.

This is the first playable terrain-shape checkpoint, not a claim that the user's Godot runtime tests have already passed. Transvoxel remains a separate visual-meshing prototype; production voxel faces still render the same authoritative deformed occupancy.


### Procedural terrain occupancy sampling optimization (2026-12-01)

The initial runtime optimization preserves the terrain formula and exact occupancy output:

- Each initial chunk worker creates a private PlanetShape sampling context. The context precomputes inner/outer radial rejection thresholds once per chunk rather than for every voxel.
- Smooth value-noise lattice values are cached by the exact integer key (seed, x, y, z); the ordinary uncached path still uses the original hash calculation without dictionary lookups. Neighboring voxel samples reuse identical lattice values; no interpolation, quantization, seed, amplitude, or terrain detail is changed.
- The cache is owned by one worker task and is never shared across threads, so no mutex or cross-thread mutable state is introduced.
- The ordinary Planet.is_solid() path remains available and uses the same uncached exact formula. Chunk workers use the cached equivalent.
- The shape regression harness compares every cached occupancy result against the uncached calculation for a complete 34³ chunk sample and reports cache hit/miss counts and timings.

Do not increase worker concurrency yet. First run the regression harness and compare real startup/chunk-generation timings on the target machine. Dictionary lookup overhead may outweigh saved hash calculations on some hardware; retain this cache only if the exact-output test passes and measured chunk generation improves. Record cache hit rate and end-to-end load time before deciding whether further scheduler changes are warranted.

The shape algorithm version remains unchanged because the cached path is intended to produce exactly the same occupancy as the uncached path.


### Section visual streaming and main-thread installation budget (2026-12-01)

The section pipeline now prioritizes queued rebuilds by the nearest active streaming center and sorts initial section installation within a chunk by distance to the active source. Completed worker results are retained in the result queue and installed at most two per frame, rather than draining every result in one frame. This caps one source of main-thread spikes while preserving completed work for subsequent frames.

Runtime debug statistics now include the number of section installs in the last frame and cumulative main-thread geometry installation time. Collision creation is still part of the existing section installation operation at this checkpoint; the separate collision queue, collision-readiness gate, and view-direction weighting remain follow-up work. Do not treat this checkpoint as completion of the full visual/collision split.


### Initial chunk mesh: omit invisible sections (2026-12-01)

The initial chunk mesher now creates section output records only when at least one exposed voxel face exists in that section. Previously it created an entry as soon as it encountered any solid voxel, so fully solid interior sections were returned with empty vertex/normal arrays. Those empty sections still consumed the main-thread `sections_per_frame` installation budget and delayed the chunk's `generated` state even though they had no renderable mesh or collision to install.

The new path checks for an exposed face first, then loads/creates that section's geometry buffers. This preserves the exact occupancy and face-generation rules while removing empty interior sections from the initial installation queue. A chunk with no exposed faces produces an empty section dictionary and can become generated without spending section-install budget.

This optimization applies only to initial chunk generation. It does not alter section rebuild behavior after mining, temporary boundary faces, collision generation for visible faces, or the canonical terrain shape.

**Validation required on Godot 4.7.2:** compare a fresh surface load before/after; verify the visible terrain and collision are unchanged, the number of pending initial sections drops substantially, empty interior chunks become generated without mesh installation, and mining at chunk/section boundaries still exposes neighboring faces. Record generated chunks and pending initial sections over the first 10 seconds. No local runtime result is claimed by this commit.


### Surface streaming: bypass guaranteed-solid and guaranteed-empty chunks (2026-12-01)

The previous initial-mesh optimization removed empty section records, but did not remove the dominant work for chunks whose entire AABB is deep inside the planet. Such chunks still ran a full `34³` occupancy scan and a `32³` face scan before producing no visible geometry.

Chunk streaming now distinguishes three cases using conservative AABB-to-planet-center distance bounds and the terrain's declared minimum/maximum surface radii:

- **Surface-intersecting chunk:** the AABB overlaps the possible terrain shell. Queue normal background occupancy and mesh generation.
- **Guaranteed solid-core chunk:** the farthest AABB point is no farther than the minimum possible surface radius. Keep the logical chunk in `planet.chunks`, but mark it generated immediately without initial mesh/collision work. This is important: interior chunks must remain available so mining can expose cavities and later section rebuilds can create their visible faces.
- **Guaranteed empty chunk:** the closest AABB point is farther than the maximum possible surface radius. Keep it as an already-generated empty chunk; do not scan it.

The normal load-radius test still includes logical chunks inside the planet, so this optimization does not remove the ability to dig inward. It only skips initial visual generation where the occupancy is guaranteed uniform. Chunks that intersect the conservative terrain shell continue through the existing exact occupancy and mesh path.

Validation on Godot 4.7.2 is still required: check that the chunk queue and active chunk workers fall sharply on initial spawn; confirm the surface appears normally; dig inward across a chunk boundary and verify the next interior chunk can produce cavity walls and collision; verify air chunks above the surface do not trigger worker scans. No runtime result is claimed by this change.

### Persistent initial chunk geometry cache (2026-12-01)

The first disk-cache layer is implemented in `World/Planet/planet_geometry_cache.gd`.

- Initial chunk geometry results are stored under `user://mine3d_cache/`, separated by cache format version, terrain algorithm version/seed, planet size, and radius.
- Before scheduling the expensive initial occupancy/face scan, the chunk loader computes a SHA-256 signature from the destroyed-section snapshot covering the chunk and its meshing halo. A matching cache entry supplies the already-built section vertex/normal arrays and bypasses the chunk worker.
- Cache misses use the existing worker generator and write its section data after the result has been accepted by the main thread.
- The cache stores geometry data only. It does not yet persist `section_deltas`, world metadata, player state, or multiplayer world saves. Those remain separate persistence work.
- A cache miss or invalid/corrupt entry falls back to normal generation. The cache is an optimization and is never authoritative for occupancy, mining, or collision.
- The first implementation performs cache file reads and writes on the main thread. If profiling shows disk I/O hitches, move serialization to background tasks without changing cache semantics.
- The cache can be shared between worlds only when their fixed shape configuration and local delta snapshots are identical. Per-world seeds/world IDs must be added to the fingerprint if configurable worlds are introduced.

Validation:

```bash
godot --headless --path . --editor --quit
godot --headless --path . --script res://tools/planet_geometry_cache_test.gd
```

Then launch the game twice with the same planet scale and inspect the debug cache counters. The first run should record misses and writes; the second should record hits. Also mine across a section/chunk boundary, unload/reload the affected area, and confirm the changed geometry is regenerated rather than loaded from a stale cache. Compare the first and second startup surface-appearance times. No runtime validation or speedup is claimed until these tests are run on the target machine.

