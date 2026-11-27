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
- **Testing framework (GUT or GdUnit4) and commands:** User directed smoke testing only for Mission 001: `tools/smoke.gd` (headless) and `tools/check.sh`; no framework chosen yet
- **Target platforms:** Windows x64 portable build via GitHub Actions (user-requested for Mission 001)
- **Asset override notes:** Runtime `custom/` folder overrides required; see `assets/README.md`

## Current approved development objective

**Status: Mission 001, Checkpoint A (visual prototype) in delivery.**

- **User approval (reference / summary):** User message "Mission 001 — A Shore Unknown" (2026-11-27), then "Change to delivery strategy" introducing Checkpoint A; Checkpoint B only after explicit approval.
- **Objective:** Checkpoint A — playable visual prototype of the island.
- **In scope:** Voxel terrain + collision; ocean, sky, weather, lighting; vegetation; wreckage and opening beach; companion; first-person movement/look/collision; weather hotkeys; a way to exit; launch straight into the game; Windows x64 Actions build.
- **Out of scope (Checkpoint B, pending approval, not cancelled):** Tree interaction, harvesting, resources + HUD, environmental audio, menus and settings, F10 developer menu, remaining Mission 001 requirements.
- **Acceptance criteria / done when:** Smoke test passes; pushed; Windows artifact built and downloadable; user playtests visually.
- **Relevant module tests:** `tools/smoke.gd` (boot, intro, walk/step-up, jump, weather keys, swimming).
- **Relevant integration/manual checks:** User visual playtest of the Windows build.

## Proposals awaiting user approval

None. Keep proposals clearly separate from confirmed decisions and active work. Do not promote them to tasks automatically.
