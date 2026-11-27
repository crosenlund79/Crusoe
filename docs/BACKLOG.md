# Deferred observations — not approved tasks

Record only observations found during approved work. An item here is **not** permission to implement or add to the current objective.

| Date | Observation | Context |
| --- | --- | --- |
| 2026-11-27 | Vegetation harvest / tree-hit code exists in `src/vegetation/vegetation.gd` but is not wired to input yet | Mission 001 Checkpoint B |
| 2026-11-27 | Software-Vulkan (lavapipe) rendering in the cloud container is too slow to smoke-test walking into dense forest; logic smoke test runs headless instead | Mission 001 testing |
| 2026-11-27 | GitHub Actions workflow and export preset were created at the user's request (Mission 001) | Guideline 4 |
| 2026-11-27 | Changing MSAA / screen-space AA / directional shadow atlas size at runtime, and MSAA 2x at all, broke the ocean's depth-texture read on lavapipe (water opaque); AA is now a launch option without 2x. Verify on real GPUs | Performance First |
| 2026-11-27 | Collision cooking of an edited chunk runs on the main thread (up to ~8 ms) | Performance First |
| 2026-11-27 | Vegetation tiles produce up to ~1 000 draw calls in wide views; merge variants / larger far tiles if render-CPU bound | Performance First |
| 2026-11-27 | Trees, shrubs and pickups standing on dug terrain stay where they were (no reaction to edits yet) | Performance First |
| 2026-11-27 | The session's git proxy refuses tag pushes (HTTP 403); checkpoint tag `backup-20261127-checkpoint-a` exists only locally | Performance First |
