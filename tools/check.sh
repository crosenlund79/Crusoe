#!/usr/bin/env bash
# Refresh the class cache (import) and parse-check every script.
set -uo pipefail
cd "$(dirname "$0")/.."
G="${GODOT:-godot}"
timeout 300 "$G" --headless --path . --import > /tmp/crusoe_import.txt 2>&1
timeout 120 "$G" --headless --path . -s res://tools/check_scripts.gd > /tmp/crusoe_check.txt 2>&1
grep -E "SCRIPT ERROR|reload \(|FAIL|failures" /tmp/crusoe_check.txt | head -40
grep -q "failures: 0" /tmp/crusoe_check.txt
