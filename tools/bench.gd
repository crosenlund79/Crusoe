extends SceneTree
## Performance baseline / comparison. Loads the game (no intro), then for a
## few fixed viewpoints and weathers measures what the renderer is asked to
## do (draw calls, primitives, objects - visible and shadow passes), CPU-side
## frame costs, memory and node counts. Run with the real renderer:
##   tools/run_gfx.sh -s res://tools/bench.gd -- <label>
## Frame times from a software renderer (lavapipe) are only comparable with
## other runs on the same machine; draw-call / primitive counts are exact.

const VIEWS := ["beach", "forest", "overlook", "lagoon", "storm_beach"]

var game: Node
var out := {}


func _initialize() -> void:
	create_timer(1500).timeout.connect(func() -> void: print("BENCH timeout"); quit(3))
	_run()


func _run() -> void:
	await process_frame
	var label: String = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "run"
	var t0 := Time.get_ticks_msec()
	game = load("res://src/main/game.tscn").instantiate()
	game.skip_intro = true
	root.add_child(game)
	await game.ready_to_play
	out["load_ms"] = Time.get_ticks_msec() - t0
	for i in 10:
		await process_frame
	out["nodes"] = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	out["static_mem_mb"] = snappedf(Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0, 0.1)
	out["video_mem_mb"] = snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 0.1)
	if game.has_method("stats"):
		out["game"] = game.stats()
	var p: Node3D = game.player
	var f: Dictionary = game.terrain.features
	var s: Vector3 = f["start"]
	for v in VIEWS:
		var w: WeatherState = game.weather
		w.set_preset(WeatherState.Preset.STORM if v.begins_with("storm") else WeatherState.Preset.CALM, true)
		var pose := _pose(v, f, s)
		p.global_position = pose[0]
		p.velocity = Vector3.ZERO
		p.face(pose[1] - pose[0])
		var cam: Camera3D = p.camera
		var d: Vector3 = pose[1] - cam.global_position
		p.head.rotation.x = atan2(d.y, Vector2(d.x, d.z).length())
		for i in 15:
			await process_frame
		var acc := {"frame_ms": 0.0, "process_ms": 0.0, "physics_ms": 0.0}
		var n := 12
		var vp := root.get_viewport_rid()
		var info := {}
		for i in n:
			var a := Time.get_ticks_usec()
			await process_frame
			acc["frame_ms"] += (Time.get_ticks_usec() - a) / 1000.0
			acc["process_ms"] += Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
			acc["physics_ms"] += Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
		info["draw_calls"] = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
		info["primitives"] = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
		info["objects"] = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)
		info["vis_draw"] = RenderingServer.viewport_get_render_info(vp, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME)
		info["vis_prims"] = RenderingServer.viewport_get_render_info(vp, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME)
		info["shadow_draw"] = RenderingServer.viewport_get_render_info(vp, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME)
		info["shadow_prims"] = RenderingServer.viewport_get_render_info(vp, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME)
		for k in acc:
			info[k] = snappedf(acc[k] / n, 0.01)
		out[v] = info
		print("view ", v, " ", info)
	print("BENCH ", label, " ", JSON.stringify(out))
	quit()


func _pose(v: String, f: Dictionary, s: Vector3) -> Array:
	match v:
		"beach", "storm_beach":
			return [s, s + Vector3(3.0, 1.0, 12.0)]
		"forest":
			var q := Vector3(-30, 0, 10)
			q.y = game.terrain.data.ground_y(q.x, q.z)
			return [q, q + Vector3(20, 2, -30)]
		"overlook":
			var p: Vector3 = f["summit"]
			return [p + Vector3(0, 0.2, 0), Vector3(20, 0, 90)]
		"lagoon":
			return [s + Vector3(-25, -0.2, 22), s + Vector3(40, 0, 40)]
	return [s, s + Vector3(0, 0, 10)]
