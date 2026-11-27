extends SceneTree
## Checkpoint A smoke test: the game boots, the wake-up plays and ends, the
## player walks (W) and stays on the ground, jumps, the weather keys switch
## presets and the ocean responds. Prints PASS/FAIL lines; exit code 0 = all pass.

var fails := 0


func _initialize() -> void:
	create_timer(400).timeout.connect(func() -> void: print("FAIL timeout"); quit(3))
	_run()


func check(ok: bool, what: String) -> void:
	print(("PASS " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func key(code: Key, down: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = down
	Input.parse_input_event(e)


func _run() -> void:
	await process_frame
	var t0 := Time.get_ticks_msec()
	var game: Node = load("res://src/main/game.tscn").instantiate()
	root.add_child(game)
	await game.ready_to_play
	check(true, "game loaded in %d ms" % (Time.get_ticks_msec() - t0))
	var p: Player = game.player
	check(p.in_intro, "wake-up intro started")
	await create_timer(8.0).timeout
	check(not p.in_intro, "wake-up intro finished")
	for i in 30:
		await physics_frame
	check(p.is_on_floor(), "player standing on the beach (y=%.2f)" % p.global_position.y)
	var start := p.global_position
	# walk inland (turn around first: the start faces the sea)
	p.face(Vector3(0, 0, -1))
	key(KEY_W, true)
	await create_timer(4.0).timeout
	key(KEY_W, false)
	var moved := Vector2(p.global_position.x - start.x, p.global_position.z - start.z).length()
	check(moved > 8.0, "walked %.1f m inland in 4 s" % moved)
	check(p.global_position.y > start.y - 0.3, "did not fall through the ground (dy=%.2f)" % (p.global_position.y - start.y))
	for i in 20:
		await physics_frame
	check(p.is_on_floor(), "on the floor after walking")
	key(KEY_SPACE, true)
	var y0 := p.global_position.y
	var peak := y0
	for i in 30:
		await physics_frame
		peak = maxf(peak, p.global_position.y)
	key(KEY_SPACE, false)
	check(peak - y0 > 0.5, "jump height %.2f m" % (peak - y0))
	# weather: storm via key 3
	var w: WeatherState = game.weather
	var calm_wave := w.wave_height
	key(KEY_3, true)
	await process_frame
	key(KEY_3, false)
	await create_timer(12.0).timeout
	check(w.preset == WeatherState.Preset.STORM, "key 3 selects storm")
	check(w.wind > 0.6 and w.wave_height > calm_wave + 0.5, "storm builds: wind %.2f, waves %.2f -> %.2f m" % [w.wind, calm_wave, w.wave_height])
	key(KEY_1, true)
	await process_frame
	key(KEY_1, false)
	check(w.preset == WeatherState.Preset.CALM, "key 1 selects calm")
	# swimming: drop the player into the lagoon
	var s: Vector3 = game.terrain.features["start"]
	p.global_position = Vector3(s.x, 0.5, s.z + 45.0)
	await create_timer(3.0).timeout
	var wh: float = game.ocean.water_height(p.global_position.x, p.global_position.z)
	check(p.global_position.y > wh - 2.5, "floats in the sea (feet %.2f, water %.2f)" % [p.global_position.y, wh])
	print("SMOKE %s (%d failures)" % ["OK" if fails == 0 else "FAILED", fails])
	quit(0 if fails == 0 else 1)
