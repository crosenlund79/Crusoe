# Mission 001 — Performance First: technical report

Recoverable checkpoint of the visual prototype: commit `7b69b06` (Checkpoint A) on `claude/amazing-cannon-4vwj08`, local tag `backup-20261127-checkpoint-a` (the session's git proxy refused to push tags, HTTP 403; the commit stays in branch history and was not rewritten).

## Measurement setup (and its limits)

- **Machine:** cloud container, Intel Xeon @ 2.30 GHz, 4 cores, 15 GB RAM, **no GPU**. Rendering uses Mesa **lavapipe** (software Vulkan) under Xvfb, Godot 4.7.2, Forward+, 1920×1080.
- **What is exact here:** what the renderer is asked to do: draw calls, primitives (visible pass and shadow passes, from `RenderingServer` / `Viewport` render info), objects, triangle counts of every mesh, node counts, memory, load times, CPU-side game-logic time, terrain edit timings.
- **What is not:** GPU frame time. Software-render frame times are only comparable between runs on this machine; they are **not** frame rates on a real GPU. Headless runs (no rendering) were used only for logic, loading and editing measurements and are never presented as rendered performance.
- **Tools** (in `tools/`): `bench.gd` (fixed viewpoints, render info), `mesh_census.gd` (triangle census), `edit_bench.gd` (terrain modification experiment), `smoke.gd`. In the game: **F3** overlay, **F8** benchmark (see below), for measuring on real hardware.

## What caused the original performance problems

Measured baseline (Checkpoint A, MSAA 4x, High settings):

| View | Primitives / frame (visible + shadow) | Draw calls | Software frame |
|---|---|---|---|
| Beach (opening) | 1.07 M (0.60 + 0.46) | 260 | 875 ms |
| Forest | **24.5 M** (10.5 + 14.1) | 1 062 | 8 509 ms |
| Summit overlook | **40.1 M** (14.9 + 25.2) | 1 295 | 13 974 ms |
| Lagoon | 8.8 M (3.9 + 4.9) | 591 | 3 297 ms |
| Beach, storm | 1.08 M | 261 | 1 135 ms |

Geometry census: **vegetation was 23 M triangles** if every instance is drawn (tamanu trees up to 88 K triangles each, palms 24–31 K, 1 500 shrubs at ~1.4 K), terrain 1.37 M, ocean 0.32 M.

1. **Vegetation drawn at full detail at any distance, into every shadow cascade.** Every tree was its own full-resolution voxel mesh (0.125 m voxels, every leaf voxel exposing 4–6 faces); the porous canopy "holes" tripled tamanu faces. No LOD. Shadow passes re-drew the same full meshes (shadow primitives exceeded visible ones). This was ~90% of the load whenever the camera looked at the island.
2. **Terrain face-per-voxel meshing.** 1.37 M triangles, including the whole flat sea floor beyond the reef that the deep water makes invisible anyway.
3. Smaller items: environment / sky properties re-applied every frame (sky parameter writes can trigger radiance updates), a 320 K-triangle ocean grid, 9 000 rain particles.
4. Combinations: dense vegetation × 4 shadow cascades × MSAA 4x was the multiplier that made the forest and summit views collapse. The opening beach looks out to sea, so it never showed the problem.

## What was investigated, kept or rejected

| Approach | Result |
|---|---|
| Greedy meshing of terrain (merge coplanar same-material faces with equal AO, also along the axis where AO does not vary) | **Kept.** 1.37 M → 0.58 M render triangles, voxel look preserved (per-voxel jitter, bevel and micro detail moved to the shader, computed from world position). |
| Not rendering sea floor deeper than 9 m (collision kept) | **Kept.** 586 → 358 drawn chunks; invisible under the abyss colour anyway. |
| Greedy meshing of vegetation models | Kept but **small gain** (palm 31 K → 30 K, tamanu 28.8 K → 23.8 K): leaves are isolated diagonal voxels, nothing to merge. |
| Removing porous canopy holes | **Kept** (tamanu 85 K → 24 K triangles). Visual compromise, see below. |
| Voxel LODs: the same model rebuilt with 2x / 4x / 8x voxels; leaf cells need 2 of 8 fine leaf cells (thin fronds thin out instead of swelling into blobs) | **Kept.** Palm 30 K → 6.7 K → 1.5 K → 0.4 K. |
| MultiMesh tiles (24 m) per kind / variant / LOD with engine visibility ranges | **Kept.** No per-frame script cost, LOD switching and culling done by the engine; small tiles keep per-cascade shadow culling effective. |
| Shadow proxies (near full-detail trees do not cast; their LOD1 casts, shadow-only) | **Kept.** |
| One island-wide MultiMesh per LOD with script-driven per-instance LOD | **Rejected:** a single huge instance is drawn into every shadow cascade and cannot be frustum-culled. |
| Godot automatic mesh LOD (`lods` index arrays) | **Rejected for now:** needs shared vertex buffers per LOD and per-MultiMesh (not per-instance) LOD selection. |
| Alpha-tested leaf cards / impostors for distant trees | **Not needed** after voxel LODs; kept as an option if a GPU shows fragment-bound foliage. |
| Terrain LOD (coarser chunks in the distance) | **Not needed yet** (terrain is ~0.6 M triangles in the heaviest view); natural next step if the island grows. |
| Native code (GDExtension) or Zylann's voxel module | **Not justified yet:** load-time meshing is 2.2 s on 4 threads and an edited chunk re-meshes in 3–15 ms on a worker thread. The voxel module needs a custom engine build and Windows CI changes. Both remain an option behind the same `TerrainData` / `Terrain` interfaces. |
| Runtime anti-aliasing / shadow-atlas changes for quality presets | **Rejected:** changing MSAA, screen-space AA or the directional shadow atlas size while the ocean exists broke the ocean's depth-texture read (water turned opaque), and **MSAA 2x broke it too**. Anti-aliasing is a launch option (`--aa=off|fxaa|msaa4|msaa8`, default msaa4); presets change only shadows, SSAO, glow and vegetation LOD distance. Seen on lavapipe; not verified on real GPUs. |
| Smaller ocean grid (N 200 → 128), change-only environment / sky updates, 5 000 rain particles | **Kept** (cheap, no visible change). |

## What was implemented

- **`TerrainData`**: chunk-major volume (one contiguous 32 KB block per 32³ chunk; a chunk column is contiguous as well), `snapshot()` copies a chunk plus a one-cell border into a padded 34³ array so meshing runs on worker threads without touching the live data. `set_m()` marks dirty chunks (and neighbours across borders). Volume height raised to 160 cells (80 m, headroom for building).
- **`TerrainMesher`**: greedy mesher on the snapshot (pass 1: exposed faces + corner AO, pass 2: merge), returns render arrays (abyss faces excluded) and collision triangles.
- **`Terrain`**: threaded initial build; `dig()` / `fill()` + `rebuild_dirty()` = asynchronous rebuild queue (snapshot on main thread, mesh on `WorkerThreadPool`, swap mesh + collision together, stale results dropped, 4 ms apply budget per frame).
- **`VoxelMesher`** (models): greedy, per-voxel look in the shader via face coordinates in UV2; `downsample()` for LODs.
- **`Vegetation`**: LOD MultiMesh tiles, shadow proxies, hidden instances for harvest / hit reactions (a temporary node stands in while a tree shakes), `set_lod_scale()`.
- **`PerfDiagnostics`** (F3–F8) and quality presets in `SkyAndLight`.

## Measured after (same machine, same views, MSAA 4x, High)

| View | Primitives / frame | Draw calls | Software frame | Change |
|---|---|---|---|---|
| Beach (opening) | 0.64 M (0.43 + 0.21) | 143 | 606 ms | −40% primitives |
| Forest | **2.94 M** (1.40 + 1.54) | 774 | 1 747 ms | **−88%** primitives, 4.9× faster |
| Summit overlook | **3.12 M** (1.28 + 1.84) | 1 006 | 1 964 ms | **−92%** primitives, 7.1× faster |
| Lagoon | 1.12 M (0.54 + 0.58) | 424 | 908 ms | −87% primitives |
| Beach, storm | 0.65 M | 144 | 737 ms | −40% primitives |

- Load (generation + meshing + models, threaded): 7.7 s → 7.6 s (the extra LOD meshes and greedy pass cost about what the smaller meshes save). Terrain meshing 2.2 s on 4 threads; vegetation models 0.9 s.
- Memory: static 242 → 251 MB (taller voxel volume 79 MB); video 506 → 408 MB.
- Draw calls are still up to ~1 000 in the overlook (tiles × kinds × LOD, visible + 4 cascades); acceptable on desktop Vulkan / D3D12, see remaining bottlenecks.
- Game logic (CPU, `_process`): 0.8–2.9 ms per frame in the benchmark views.

**Terrain modification experiment** (`tools/edit_bench.gd`, also F5 / F6 in game): digging / filling a 1.5–2 m ball touches 1–2 chunks; main thread 0.3–0.6 ms for the edit and 0.8–1.7 ms to snapshot and queue; the worker re-meshes a chunk in 3–15 ms; swapping mesh and collision in costs 0.8–8 ms on the main thread (mostly cooking the trimesh collision); the result is visible 1–4 frames later. A player standing on the spot falls into the new hole (collision follows the edit).

## Why this foundation suits the future game

- **Editable, persistent world:** voxels are the single source of truth; meshes and collision are derived per chunk and rebuilt asynchronously. Persistence and network sync can work per 32 KB chunk (or as a diff against the deterministic generator: only edited chunks need saving or sending).
- **Digging underground / mining:** full 3D volume (caves already carved), ore materials exist, edits rebuild only touched chunks.
- **Construction:** the volume has 80 m of height; placed blocks use the same `set_m` path. Non-voxel buildables can use the vegetation-style instance approach.
- **Harvesting:** vegetation is data (`trees`, `items` arrays with ids) rendered by instancing; removing or shaking an instance is O(LOD count).
- **Multiplayer (host-authoritative):** world state is plain data (voxel chunks, vegetation alive flags, weather floats); clients can mesh locally from replicated chunk data.
- **Headroom:** heaviest views are now ~3 M primitives; vegetation LOD distance, shadows and SSAO scale with presets.

## Visual compromises to evaluate in playtesting

1. **Tamanu canopies are solid** instead of porous (the random holes in the leaf shell are gone).
2. **Distant trees use coarser voxels** (LOD switches at ~26 / 65 / 150 m at High). Palms in the far distance read as chunkier, slightly sparser crowns; LOD changes can pop when walking (no cross-fade).
3. **Near trees cast shadows from their LOD1 copy** (slightly chunkier shadow shapes under nearby trees).
4. Grass and ferns disappear beyond 45–55 m (they did beyond 60–75 m before).
5. Per-voxel colour variation on terrain and models is now computed in the shader (very similar look; sand is a touch calmer).
6. Default shadow distance 150 m (was 220 m; Ultra keeps 220 m).

## Remaining bottlenecks and risks

- **Draw calls** (~1 000 in wide views): many small tiles × kinds × LODs. If a CPU-bound render thread shows up in the F3 overlay ("render submit" ms), merge variants or use larger far-LOD tiles.
- **Collision cooking on the main thread** after an edit (up to ~8 ms for a mountain chunk). Options: smaller collision chunks, collision only near players / creatures, or cooking off-thread.
- **Ocean and sky fragment cost** (full-screen water with refraction and depth reads, procedural clouds at half resolution) could not be measured without a GPU: use F7 "No ocean" to see its cost.
- **Software-renderer quirk:** MSAA 2x / runtime AA changes broke the ocean depth read here; unknown whether real drivers behave the same.
- GDScript meshing is adequate for this island; a much larger world or heavy simultaneous destruction would justify native meshing.

## Expected challenges ahead

- **Terrain editing gameplay:** vegetation and props standing on edited ground need to react (fall, be removed); edit rate limits; undo / persistence format.
- **Construction:** mixing voxel blocks with non-voxel building pieces; structural integrity on top of chunk data.
- **Multiplayer:** chunk replication bandwidth, authority over edits, deterministic generation across versions (generator changes invalidate saved diffs).
- **Wildlife:** navigation on an editable voxel world (navmesh rebuilds per chunk, or voxel-based pathfinding).

## How to measure on your computer

- **F3:** live overlay (FPS, frame / CPU / GPU ms, draw calls, primitives, memory, chunks, vegetation, pending remeshes).
- **F8:** benchmark of six fixed views (calm + storm), 4 s each; report saved to `benchmarks/` next to the executable. `run_benchmark.bat` / `run_benchmark_fxaa.bat` run it at start and quit.
- **F7:** hide vegetation / terrain / ocean / shadows / post effects to see what each costs. **F4:** quality presets.
- Turn vsync off in the driver (or compare GPU ms) for meaningful numbers.
