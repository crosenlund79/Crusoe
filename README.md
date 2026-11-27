# Crusoe — Mission 001 "A Shore Unknown"

First-person voxel survival prototype set on a small, isolated island in French Polynesia. Godot **4.7.2**, Forward+.

**Current state: Checkpoint A — visual prototype.** You wake on the beach beside the wreckage and an exhausted companion, and can walk, swim and climb the whole island and switch the weather. Resource gathering, HUD, audio, menus and the F10 developer menu are Checkpoint B (pending approval).

## Run

- Editor: open the folder in Godot 4.7.x and press Play (starts straight into the game).
- Windows: download the `Crusoe-windows-x64-<sha>` artifact from the *Windows build* GitHub Actions run, extract, run `Crusoe.exe`. Controls are in the bundled `README.txt` (H / F1 in game).

## Layout

| Folder | Responsibility |
| --- | --- |
| `src/terrain/` | Island generator (heightfield + stamped features), editable voxel volume (`TerrainData`), chunk mesher, chunk meshes + collision, terrain shader |
| `src/voxel/` | Small-model voxel grid/mesher (from VoxelRacing / SirensWentQuiet), `Sculpt` builder, shared voxel model shader |
| `src/ocean/` | Gerstner ocean shader + camera-centred grid, CPU wave model for swimming |
| `src/weather/` | Shared `WeatherState` (global shader uniforms), sky shader, sun/fog/lightning/rain |
| `src/vegetation/` | Palm / tamanu / pandanus / shrub / fern / grass models, placement, MultiMesh tiles (harvest/hit code present, not yet hooked to input) |
| `src/props/` | Wreckage and the old campsite |
| `src/characters/` | Voxel humanoid and the companion |
| `src/player/` | First-person controller (step-up over voxel ledges, wading, swimming) |
| `src/ui/` | Checkpoint A overlay (loading, fade, hints) |
| `src/common/` | Asset resolver (custom/ overrides; used once audio arrives in Checkpoint B) |
| `tools/` | Dev checks: `check.sh` (parse all scripts), `smoke.gd` (headless smoke test), `shots.gd` + `run_gfx.sh` (screenshots with software Vulkan) |

## Checks

```bash
GODOT=/path/to/godot tools/check.sh
godot --headless --path . -s res://tools/smoke.gd
```

Project rules: `CLAUDE.md` and `docs/`.
