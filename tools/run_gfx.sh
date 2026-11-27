#!/usr/bin/env bash
# Run Godot with the real renderer (software Vulkan under Xvfb) for screenshots
# on a machine without a GPU (adapted from SirensWentQuiet's tools/capture.sh).
# Usage: GODOT=/path/to/godot tools/run_gfx.sh -s res://tools/shots.gd -- <args>
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
unset VK_DRIVER_FILES
export VK_ICD_FILENAMES="${VK_ICD_FILENAMES:-/opt/lavapipe/lvp_icd.json}"
export LP_NUM_THREADS="${LP_NUM_THREADS:-4}"
exec timeout "${RUN_TIMEOUT:-600}" xvfb-run -a -s "-screen 0 1600x900x24" \
  "${GODOT:-godot}" --path "$ROOT" --resolution "${RES:-1280x720}" "$@"
