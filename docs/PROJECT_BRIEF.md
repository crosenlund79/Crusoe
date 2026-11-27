# Project Brief — Single design and task handoff record

Active game: **Crusoe** (Mission 001). This file **records** decisions and approvals; it never grants them. Only the user can approve scope, in their message in the current conversation. **Undecided = ask, don't choose.**

## Game decisions (user-confirmed only)

- **Game title:** Working title "Crusoe" (repository name); Mission 001 is titled "A Shore Unknown"
- **Godot version (pin minor, e.g. 4.x):** 4.7 (4.7.2-stable, as VoxelRacing and SirensWentQuiet)
- **Premise / core player loop:** Stranded on a small tropical island in French Polynesia after a maritime accident; classic survival-crafting with one end goal: get off the island. Nature is the danger; not horror, no supernatural elements
- **Perspective / art direction:** First person; voxel world that must still look beautiful (turquoise lagoon, beaches, dense tropical vegetation, volcanic interior)
- **Confirmed mechanics and constraints:** Small handcrafted/procedurally assisted island with water in every direction; terrain must stay editable (future excavation/building); weather state drives wind, waves, vegetation, sky; eventual host-authoritative co-op multiplayer kept in mind; companion survivor present but its role is undecided
- **Explicitly out of scope:** For Mission 001: hunger/thirst, crafting trees, inventory management, excavation gameplay, mining, smelting, building, wildlife AI, combat, companion AI, story/quests, escape mechanics, full multiplayer, save/load
- **Existing modules / boundaries:** See README layout (terrain, voxel, ocean, weather, vegetation, props, characters, player, ui, common)
- **Testing framework (GUT or GdUnit4) and commands:** User directed smoke / performance testing only for Mission 001: `tools/smoke.gd`, `tools/edit_bench.gd` (headless), `tools/bench.gd` (rendered) and `tools/check.sh`; no framework chosen yet
- **Target platforms:** Windows x64 portable build via GitHub Actions (user-requested for Mission 001)
- **Asset override notes:** Runtime `custom/` folder overrides required; see `assets/README.md`

## Current approved development objective

**Status: Mission 001 — Performance First, delivered for playtesting.**

- **User approval (reference / summary):** User message "Mission 001 — Performance First" (2026-11-27): remaining gameplay suspended; full technical freedom to improve performance and establish a viable foundation; recoverable checkpoint first; diagnostics overlay; Windows build; stop for playtest.
- **Objective:** Substantial, measured performance improvement with an architecture that supports editing, persistence and multiplayer later.
- **In scope:** Profiling, terrain / vegetation / rendering rework, threading, diagnostics overlay (F3) and benchmark, terrain-edit experiment, Windows build.
- **Out of scope:** Remaining Mission 001 gameplay (Checkpoint B items: tree interaction, harvesting, resources + HUD, audio, menus / settings, F10 menu) — pending, not cancelled.
- **Acceptance criteria / done when:** Measured before/after improvement documented (`docs/PERFORMANCE.md`); smoke test passes; pushed; Windows artifact available; user playtests performance.
- **Relevant module tests:** `tools/smoke.gd`, `tools/edit_bench.gd`, `tools/mesh_census.gd`, `tools/bench.gd`.
- **Relevant integration/manual checks:** User playtest with F3 / F8 on real hardware.

Previous objective: Checkpoint A (visual prototype) delivered at commit `7b69b06`.

## Proposals awaiting user approval

None. Keep proposals clearly separate from confirmed decisions and active work. Do not promote them to tasks automatically.
