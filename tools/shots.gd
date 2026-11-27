extends SceneTree
## Dev check: start the game, wait for the island, then take screenshots from
## named viewpoints. Args: <out prefix> [view,view,...] [weather]
## Views: start, island, summit, cave, bay, lagoon, companion

var game: Node


func _initialize() -> void:
	create_timer(420).timeout.connect(quit.bind(2))
	_run()


func _run() -> void:
	await process_frame
	var args := OS.get_cmdline_user_args()
	var out: String = args[0] if args.size() > 0 else "/tmp/shot"
	var views: PackedStringArray = (args[1] if args.size() > 1 else "start,island").split(",")
	var wx: String = args[2] if args.size() > 2 else "calm"
	game = load("res://src/main/game.tscn").instantiate()
	game.skip_intro = true
	root.add_child(game)
	await game.ready_to_play
	if "--hide-ocean" in OS.get_cmdline_user_args():
		game.ocean.visible = false
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--quality="):
			game.diagnostics.quality = int(a.trim_prefix("--quality="))
			game.sky.apply_quality(game.diagnostics.quality)
	if "--no-veg" in OS.get_cmdline_user_args():
		game.vegetation.visible = false
	var w: WeatherState = game.weather
	w.set_preset({"calm": 0, "windy": 1, "storm": 2}[wx], true)
	if args.size() > 3:
		w.time_of_day = float(args[3])
	var cam := Camera3D.new()
	cam.far = 15000.0
	cam.fov = 70.0
	game.add_child(cam)
	cam.current = true
	var f: Dictionary = game.terrain.features
	for v in views:
		var pose := _pose(v, f)
		cam.global_position = pose[0]
		cam.look_at(pose[1])
		for i in 8:
			await process_frame
		await RenderingServer.frame_post_draw
		var path := "%s_%s_%s.png" % [out, v, wx]
		root.get_texture().get_image().save_png(path)
		print("shot ", path)
	quit()


func _pose(v: String, f: Dictionary) -> Array:
	var s: Vector3 = f["start"]
	match v:
		"start":
			return [s + Vector3(0, 1.7, 0), s + Vector3(-3, 0.5, 30)]
		"back":
			return [s + Vector3(0, 1.7, 0), s + Vector3(0, 8, -40)]
		"island":
			return [Vector3(140, 70, 190), Vector3(0, 8, 0)]
		"bay":
			return [s + Vector3(10, 12, 60), s + Vector3(0, 2, -10)]
		"summit":
			var p: Vector3 = f["summit"]
			return [p + Vector3(0, 2.0, 0), p + Vector3(60, -30, 120)]
		"cave":
			var c: Vector3 = f["cave"]
			return [c + Vector3(-9, 3, 9), c + Vector3(0, 2, 0)]
		"coast":
			return [s + Vector3(-14, 2.2, 6), s + Vector3(-90, 4, -10)]
		"lagoon":
			return [s + Vector3(-30, 3, 30), s + Vector3(20, -1, 50)]
		"companion":
			var c: Vector3 = game.companion.global_position
			return [c + Vector3(-2.2, 1.5, 2.4), c + Vector3(0, 0.5, 0)]
		"wreck":
			return [s + Vector3(-3, 3.0, -2), s + Vector3(2, 0, 6)]
		"camp":
			var cp: Vector3 = f["camp"]
			return [cp + Vector3(-4, 2.2, 4), cp + Vector3(1, 0.3, -0.5)]
	return [Vector3(0, 100, 100), Vector3.ZERO]
