CRUSOE - Mission 001 "A Shore Unknown" - performance build
==========================================================

Portable build: extract the folder anywhere and run Crusoe.exe
(Crusoe.console.exe shows a log window). No installation needed.

Controls
  WASD / arrows   walk            Mouse     look
  Shift           sprint          Space     jump / swim up
  1 / 2 / 3       weather: calm / windy / storm
  N               fly mode (Space up, Ctrl down)
  R               back to the starting beach
  F11             fullscreen      H / F1    show controls
  Esc             pause (release mouse); Esc again quits

Performance diagnostics
  F3   performance overlay: FPS, frame time, CPU and GPU time, draw calls,
       primitives (view / shadows), memory, terrain chunks (total / drawn /
       in view), pending terrain remeshes, vegetation instances
  F4   quality preset Low / Medium / High (default) / Ultra:
       shadows, SSAO, glow and vegetation detail distance
  F5   dig a ball of terrain where you look; F6 fill one with rock
       (shows how long the edit and the chunk rebuild took)
  F7   isolate systems: hide vegetation / terrain / ocean / shadows /
       post effects, to see what each costs on your GPU
  F8   benchmark: six fixed viewpoints (calm and storm), 4 seconds each.
       The report is saved in the "benchmarks" folder next to Crusoe.exe
       and shown in the overlay.

  run_benchmark.bat        runs the benchmark at start and quits
  run_benchmark_fxaa.bat   the same with FXAA instead of MSAA 4x

Anti-aliasing is chosen at start: Crusoe.exe -- --aa=off|fxaa|msaa4|msaa8
(default msaa4). For honest numbers, turn vsync off in your GPU driver or
compare GPU ms in the overlay rather than FPS.

Graphics: Forward+ (Vulkan, falling back to Direct3D 12, then OpenGL).

This is an unsigned development build. Windows SmartScreen may warn on the
first start: choose "More info" and then "Run anyway".
