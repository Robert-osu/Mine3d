# Mine3d — Development Specification

> Living project context and action plan. Update this document when architecture, constraints, priorities, or decisions change.
> Last reviewed: 2026-12-01
> Active work branch: `feature/planet-streaming-roadmap`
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
- `Zylann/solar_system_demo`: reference for spherical voxel planets, persistent edits, caves, and large-scale/origin-shift techniques. Its Voxel Tools dependency requires a custom Godot build.
- `christinoleo/voxel-addon`: reference for separating a Rust core from Godot GDExtension bindings and parallel processing. Its smooth SDF terrain is not a drop-in replacement for our block terrain.

These are candidates to investigate, not pre-approved dependencies. Record the decision and evidence for each adopted or rejected component.

## 7. Working rules

1. Inspect the active branch and relevant callers before editing.
2. Make small, focused changes; avoid unrelated cleanup.
3. Explain the intended behavior change before substantial edits.
4. Ask the project owner when a gameplay or architecture decision is ambiguous.
5. Do not silently change gameplay rules, protocol semantics, save formats, or public APIs.
6. Run the most relevant available checks after each change. Do not claim tests passed unless they were actually run.
7. Report changed files, rationale, test commands/results, and remaining risks.
8. If a regression appears, stop the roadmap and fix it before proceeding.
9. Update this specification when a decision changes the roadmap or a confirmed architecture fact.

## 8. Current task

**Active stage:** Stage 1 — Chunk Scheduler.

**First action:** compare the relevant external implementations (especially Kubik and StreamlinedPlanetaryTerrainGodot) with our current `World/Planet/planet_chunk_manager.gd`, `World/Planet/planet_section_manager.gd`, and `World/Planet/planet.gd`. Trace scheduling, queue priorities, worker limits, stale-result checks, collision readiness, licenses, and integration costs. Recommend the strongest reusable option before writing replacement code.

**No implementation changes are implied by this specification alone.** The audit should establish the actual current behavior first.

## 9. Open decisions

Record answers here when confirmed by the project owner:

- What should happen if a player reaches a location before its collision data is ready?
- Should scheduler priority be based on the local player only, or on all relevant players on the server?
- Which performance target (frame time, chunk-ready latency, maximum queue size) should be treated as the primary acceptance criterion?
