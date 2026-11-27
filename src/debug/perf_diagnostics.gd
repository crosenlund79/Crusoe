class_name PerfDiagnostics
extends CanvasLayer
## Performance diagnostics for playtesting (deliberately plain):
##   F3  overlay: FPS, frame / CPU / GPU times, draw calls, primitives,
##       memory, terrain chunks, vegetation, pending remeshes
##   F4  quality preset (Low / Medium / High / Ultra): shadows, SSAO, glow,
##       vegetation LOD distance. Anti-aliasing is a launch option:
##       --aa=off | fxaa | msaa4 (default) | msaa8
##   F5  dig a ball of terrain where you look, F6 fill one (edit experiment)
##   F7  isolate subsystems: hide vegetation / terrain / ocean / shadows /
##       post effects, to see what costs what on your GPU
##   F8  benchmark: fixed viewpoints in calm and storm, 4 s each; writes a
##       report next to the executable (benchmarks/) or in user://
## `--benchmark` on the command line runs F8 at start and quits.

const ISOLATION := ["Everything", "No vegetation", "No terrain", "No ocean", "No shadows", "No post effects (SSAO, glow)", "Sky only"]
const BENCH_VIEWS := [["beach", 0], ["forest", 0], ["overlook", 0], ["lagoon", 0], ["beach", 2], ["overlook", 2]]
const SETTLE := 1.5
const MEASURE := 4.0

var game: Node
var quality := 2
var isolation := 0
var _label: Label
var _panel: PanelContainer
var _shown := false
var _acc := 0.0
var _frames := 0
var _worst := 0.0
var _fps := 0.0
var _frame_ms := 0.0
var _worst_ms := 0.0
var _vp: RID
var _bench := {}
var _bench_result := ""
var _last_edit := ""
var _text_t := 0.0


func _ready() -> void:
	layer = 50
	_panel = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.62)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	_panel.add_theme_stylebox_override("panel", sb)
	_panel.position = Vector2(12, 12)
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label = Label.new()
	_label.add_theme_font_size_override("font_size", 15)
	_label.add_theme_color_override("font_color", Color(0.85, 1.0, 0.85))
	_panel.add_child(_label)
	add_child(_panel)
	_panel.visible = false
	_vp = get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(_vp, true)


const LOD_SCALE := [0.6, 0.8, 1.0, 1.4]


func setup(g: Node) -> void:
	game = g
	_apply_quality()
	if "--benchmark" in OS.get_cmdline_user_args() or "--benchmark" in OS.get_cmdline_args():
		_shown = true
		_panel.visible = true
		start_benchmark(true)


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo) or game == null or not game.loaded:
		return
	match event.physical_keycode:
		KEY_F3:
			_shown = not _shown
			_panel.visible = _shown
		KEY_F4:
			quality = (quality + 1) % 4
			_apply_quality()
			game.overlay.toast("Quality: %s" % game.sky.QUALITY[quality])
		KEY_F5:
			_edit(true)
		KEY_F6:
			_edit(false)
		KEY_F7:
			isolation = (isolation + 1) % ISOLATION.size()
			_apply_isolation()
			game.overlay.toast("Showing: %s" % ISOLATION[isolation])
		KEY_F8:
			if _bench.is_empty():
				_shown = true
				_panel.visible = true
				start_benchmark(false)


func _apply_quality() -> void:
	game.sky.apply_quality(quality)
	game.vegetation.set_lod_scale(LOD_SCALE[quality])
	if isolation != 0:
		_apply_isolation()


func _apply_isolation() -> void:
	var i := isolation
	game.vegetation.visible = i != 1 and i != 6
	game.terrain.visible = i != 2 and i != 6
	game.ocean.visible = i != 3 and i != 6
	game.wreckage.visible = i != 6
	game.companion.visible = i != 6
	game.sky.sun.shadow_enabled = i != 4 and i != 6 and quality > 0
	game.sky.env.ssao_enabled = i != 5 and i != 6 and quality >= 2
	game.sky.env.glow_enabled = i != 5 and i != 6 and quality >= 1


func _edit(dig: bool) -> void:
	var cam: Camera3D = game.player.camera
	var from := cam.global_position
	var to := from - cam.global_basis.z * 14.0
	var q := PhysicsRayQueryParameters3D.create(from, to, 1)
	var hit := cam.get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		game.overlay.toast("Look at the ground (within 14 m)")
		return
	var t := Time.get_ticks_usec()
	var n: int
	if dig:
		n = game.terrain.dig(hit["position"] - hit["normal"] * 0.3, 1.6)
	else:
		n = game.terrain.fill(hit["position"] + hit["normal"] * 0.6, 1.3, TerrainData.ROCK)
	var edit_ms := (Time.get_ticks_usec() - t) / 1000.0
	t = Time.get_ticks_usec()
	game.terrain.rebuild_dirty()
	var queue_ms := (Time.get_ticks_usec() - t) / 1000.0
	_last_edit = "%s %d cells: edit %.1f ms, snapshot+queue %.1f ms (main thread)" % ["dug" if dig else "filled", n, edit_ms, queue_ms]


func _process(delta: float) -> void:
	_acc += delta
	_frames += 1
	_worst = maxf(_worst, delta)
	if _acc >= 0.5:
		_fps = _frames / _acc
		_frame_ms = _acc / _frames * 1000.0
		_worst_ms = _worst * 1000.0
		_acc = 0.0
		_frames = 0
		_worst = 0.0
	if not _bench.is_empty():
		_bench_step(delta)
	_text_t -= delta
	if _shown and game != null and game.loaded and _text_t <= 0.0:
		_text_t = 0.25
		_label.text = _text()


func _rinfo(kind: int, what: int) -> int:
	return RenderingServer.viewport_get_render_info(_vp, kind, what)


func gpu_ms() -> float:
	return RenderingServer.viewport_get_measured_render_time_gpu(_vp)


func render_cpu_ms() -> float:
	return RenderingServer.viewport_get_measured_render_time_cpu(_vp) + RenderingServer.get_frame_setup_time_cpu()


func _text() -> String:
	var V := RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE
	var S := RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW
	var DC := RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME
	var PR := RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME
	var OB := RenderingServer.VIEWPORT_RENDER_INFO_OBJECTS_IN_FRAME
	var ts: Dictionary = game.terrain.stats
	var vs: Dictionary = game.vegetation.stats
	var w: WeatherState = game.weather
	var lines := PackedStringArray()
	lines.append("FPS %.0f   frame %.2f ms (worst %.1f ms in last 0.5 s)" % [_fps, _frame_ms, _worst_ms])
	lines.append("CPU: game logic %.2f ms, physics %.2f ms, render submit %.2f ms   GPU %.2f ms" % [
		Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0, Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
		render_cpu_ms(), gpu_ms()])
	lines.append("Draw calls %d (view %d, shadows %d)   objects %d" % [_rinfo(V, DC) + _rinfo(S, DC), _rinfo(V, DC), _rinfo(S, DC), _rinfo(V, OB)])
	lines.append("Primitives %s (view %s, shadows %s)" % [_k(_rinfo(V, PR) + _rinfo(S, PR)), _k(_rinfo(V, PR)), _k(_rinfo(S, PR))])
	lines.append("Memory: static %.0f MB, video %.0f MB, nodes %d" % [Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0,
		Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, Performance.get_monitor(Performance.OBJECT_NODE_COUNT)])
	lines.append("Terrain: %d chunks (%d drawn, %d in view), %s quads (from %s faces), remesh pending %d, last %.1f ms worker + %.1f ms apply, edits %d" % [
		ts["chunks"], ts["render_chunks"], ts["visible"], _k(ts["quads"]), _k(ts["raw_faces"]), ts["pending"], ts["last_mesh_ms"], ts["last_apply_ms"], game.terrain.data.edits])
	lines.append("Vegetation: %d instances in %d tiles, %d LOD multimeshes" % [vs["instances"], vs["tiles"], vs["multimeshes"]])
	lines.append("Weather: %s, wind %.2f, waves %.2f m, rain %.2f" % [WeatherState.PRESET_NAMES[w.preset], w.wind, w.wave_height, w.rain])
	lines.append("Quality: %s (vegetation LOD x%.1f)   AA: %s   Showing: %s" % [game.sky.QUALITY[quality], LOD_SCALE[quality], game.aa_mode, ISOLATION[isolation]])
	if _last_edit != "":
		lines.append("Edit: " + _last_edit)
	if not _bench.is_empty():
		lines.append("BENCHMARK running: %s (%d/%d)" % [_bench["label"], _bench["i"] + 1, BENCH_VIEWS.size()])
	elif _bench_result != "":
		lines.append(_bench_result)
	lines.append("F3 overlay  F4 quality  F5 dig  F6 fill  F7 isolate  F8 benchmark")
	return "\n".join(lines)


static func _k(n: int) -> String:
	if n >= 1000000:
		return "%.2fM" % (n / 1000000.0)
	if n >= 1000:
		return "%.0fK" % (n / 1000.0)
	return str(n)


# ------------------------------------------------------------ benchmark

func start_benchmark(quit_after: bool) -> void:
	_bench = {"i": -1, "t": 0.0, "rows": [], "quit": quit_after, "label": "", "samples": PackedFloat32Array(),
		"gpu": 0.0, "cpu": 0.0, "n": 0, "dc": 0, "prims": 0, "saved_weather": game.weather.preset}
	game.player.in_intro = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_next_view()


func _next_view() -> void:
	_bench["i"] += 1
	if _bench["i"] >= BENCH_VIEWS.size():
		_finish_benchmark()
		return
	var v: Array = BENCH_VIEWS[_bench["i"]]
	game.weather.set_preset(v[1], true)
	_bench["label"] = "%s / %s" % [v[0], WeatherState.PRESET_NAMES[v[1]]]
	_pose(v[0])
	_bench["t"] = 0.0
	_bench["samples"] = PackedFloat32Array()
	_bench["gpu"] = 0.0
	_bench["cpu"] = 0.0
	_bench["logic"] = 0.0
	_bench["n"] = 0
	_bench["dc"] = 0
	_bench["prims"] = 0


func _pose(v: String) -> void:
	var f: Dictionary = game.terrain.features
	var s: Vector3 = f["start"]
	var at: Vector3
	var look: Vector3
	match v:
		"beach":
			at = s
			look = s + Vector3(3.0, 1.0, 12.0)
		"forest":
			at = Vector3(-30, 0, 10)
			at.y = game.terrain.data.ground_y(at.x, at.z)
			look = at + Vector3(20, 2, -30)
		"overlook":
			at = f["summit"] + Vector3(0, 0.2, 0)
			look = Vector3(20, 0, 90)
		"lagoon":
			at = s + Vector3(-25, -0.2, 22)
			look = s + Vector3(40, 0, 40)
	var p: Player = game.player
	p.global_position = at
	p.velocity = Vector3.ZERO
	p.face(look - at)
	var d := look - (at + Vector3(0, Player.EYE, 0))
	p.head.rotation.x = atan2(d.y, Vector2(d.x, d.z).length())
	p.set_physics_process(false)


func _bench_step(delta: float) -> void:
	_bench["t"] += delta
	if _bench["t"] < SETTLE:
		return
	_bench["samples"].append(delta * 1000.0)
	_bench["gpu"] += gpu_ms()
	_bench["cpu"] += render_cpu_ms()
	_bench["logic"] += Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	_bench["n"] += 1
	var V := RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE
	var S := RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW
	_bench["dc"] = maxi(_bench["dc"], _rinfo(V, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME) + _rinfo(S, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME))
	_bench["prims"] = maxi(_bench["prims"], _rinfo(V, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME) + _rinfo(S, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME))
	if _bench["t"] >= SETTLE + MEASURE:
		var ms: PackedFloat32Array = _bench["samples"]
		var sorted := Array(ms)
		sorted.sort()
		var avg := 0.0
		for x in ms:
			avg += x
		avg /= maxf(1.0, ms.size())
		var p99: float = sorted[int(sorted.size() * 0.99)] if sorted.size() > 0 else 0.0
		var n: int = maxi(1, _bench["n"])
		_bench["rows"].append("%-22s avg %6.1f fps  %6.2f ms   1%%-low %6.1f fps   GPU %6.2f ms   render-CPU %5.2f ms   logic %5.2f ms   draws %5d   prims %s" % [
			_bench["label"], 1000.0 / avg, avg, 1000.0 / maxf(p99, 0.001), _bench["gpu"] / n, _bench["cpu"] / n, _bench["logic"] / n, _bench["dc"], _k(_bench["prims"])])
		_next_view()


func _finish_benchmark() -> void:
	var rows: Array = _bench["rows"]
	var head := "Crusoe benchmark %s\nGPU: %s (%s)  CPU: %s x%d  OS: %s\nWindow %s, quality %s, AA %s, vsync %s, Godot %s\n" % [
		Time.get_datetime_string_from_system(), RenderingServer.get_video_adapter_name(), RenderingServer.get_video_adapter_api_version(),
		OS.get_processor_name(), OS.get_processor_count(), OS.get_name(), str(get_viewport().get_visible_rect().size),
		game.sky.QUALITY[quality], game.aa_mode, str(DisplayServer.window_get_vsync_mode()), Engine.get_version_info()["string"]]
	var text := head + "\n".join(rows) + "\n"
	var path := _report_path()
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(text)
		f.close()
	print(text)
	_bench_result = "Benchmark saved: %s\n%s" % [ProjectSettings.globalize_path(path), "\n".join(rows)]
	var quit_after: bool = _bench["quit"]
	game.weather.set_preset(_bench["saved_weather"], true)
	_bench = {}
	game.player.set_physics_process(true)
	game.reset_player()
	if quit_after:
		get_tree().quit()


func _report_path() -> String:
	var stamp := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	if not OS.has_feature("editor"):
		var dir := OS.get_executable_path().get_base_dir().path_join("benchmarks")
		if DirAccess.make_dir_recursive_absolute(dir) == OK:
			return dir.path_join("bench_%s.txt" % stamp)
	DirAccess.make_dir_recursive_absolute("user://benchmarks")
	return "user://benchmarks/bench_%s.txt" % stamp
