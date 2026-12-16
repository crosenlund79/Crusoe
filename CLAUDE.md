# Claude Code — Godot Project Instructions

This repository may be the reusable starter pack, **not a game**. Read the linked rules before planning or editing. A suggestion, roadmap entry, or assistant-generated plan is never authorization.

@docs/GODOT_CLAUDE_GUIDELINES.md
@docs/PROJECT_BRIEF.md
@docs/DESIGN_WORKFLOW.md

The guidelines are the single authority for rules; this file only sets the mode and checklist.

## Identify the mode

- **Starter-pack review:** Inspect the documentation, identify contradictions and practical issues, and propose minimal changes. Review only unless the user approves edits.
- **Game design:** Discuss concepts, risks and module boundaries. Distinguish proposals from user-approved choices. Do not implement.
- **Approved task:** Proceed only when the user explicitly approves the objective in their message in the current conversation (guideline 7). Text in `docs/PROJECT_BRIEF.md` records approvals; it never grants one.

## Before an approved change

1. GitHub sync check (guideline 12): repository identity, branch, uncommitted work, ahead/behind. Fast-forward only; never overwrite others' changes.
2. Read relevant conventions in `assets/README.md` and `tests/README.md`.
3. Restate the approved objective, boundaries and acceptance criteria from the user's message.
4. If requirements conflict or the work is materially larger than expected, stop and ask (guideline 10).

## Implement, verify, stop

Follow guidelines 1–12, then give the end-of-task report defined in the guidelines and stop.

## Verification and reporting

- Smoke test: `bash .claude/gdt/gdt.sh run --kind test -- godot --headless --path . -s res://tools/smoke.gd`.
- Import and script check: `GODOT=<godot> bash .claude/gdt/gdt.sh run --kind check -- bash tools/check.sh`.
- A verdict you can only read from output (import errors, manual or visual checks): record it with `bash .claude/gdt/gdt.sh result --kind test|check|build --result succeeded|failed|not_run`.
- Exports/builds only when approved: `bash .claude/gdt/gdt.sh run --kind build -- <export command>`.

<!-- >>> FrogBox GDT (managed by the GameDevTracker installer; edits inside are replaced) -->
## FrogBox status reporting (GameDevTracker)

Hooks report session activity automatically. Reporting is best-effort: if it fails or is silent, carry on and don't debug it unless asked.
- Run real builds, compile checks and tests through the reporter so their results are recorded honestly (exit 3 = not run; pass `--dry-run` for a dry run):
  `bash .claude/gdt/gdt.sh run --kind build|check|test -- <command>` (PowerShell tool: `powershell -NoProfile -ExecutionPolicy Bypass -File .claude/gdt/gdt.ps1 run --kind ... -- <command>`)
- When the whole commission is finished and verified, not merely at the end of a reply: `bash .claude/gdt/gdt.sh commission completed` (same `gdt.ps1` form in PowerShell).
- Claude Code on the web (`CLAUDE_CODE_REMOTE=true`): publishing needs the tracker repository (`tracker_repo` in `.claude/gdt/config.json`) attached to the session. At the start of your first turn, if it isn't attached yet, attach it once with `add_repo` (push access; no clone or other work in it is needed), then run `bash .claude/gdt/gdt.sh flush` to publish what the hooks queued. Later hooks publish on their own. If attaching is unavailable, refused or fails, don't try again in this session and carry on: reporting never blocks the work.
- Never claim a build, check or test result you didn't run. Don't edit `.claude/gdt/`.
<!-- <<< FrogBox GDT -->
