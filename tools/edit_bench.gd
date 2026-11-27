extends SceneTree
## Terrain modification experiment (headless): dig and fill balls at several
## places, measure main-thread edit + snapshot cost, worker meshing time,
## main-thread apply (mesh + collision swap) and frames until visible; then
## verify a player standing on a dug spot falls into the new hole.

func _initialize() -> void:
	create_timer(400).timeout.connect(func() -> void: print("EDIT timeout"); quit(3))
	_run()


func _run() -> void:
	await process_frame
	var game: Node = load("res://src/main/game.tscn").instantiate()
	game.skip_intro = true
	root.add_child(game)
	await game.ready_to_play
	var t: Terrain = game.terrain
	var s: Vector3 = game.terrain.features["start"]
	var spots := [s + Vector3(0, 0, -6), s + Vector3(-20, 0, -25), Vector3(-30, 0, 10), game.terrain.features["cave"] + Vector3(2, 0, 0), Vector3(-6, 0, -20), Vector3(40, 0, 0)]
	for i in spots.size():
		var p: Vector3 = spots[i]
		p.y = t.data.ground_y(p.x, p.z)
		var dig := i % 2 == 0
		var t0 := Time.get_ticks_usec()
		var n: int = t.dig(p, 2.0) if dig else t.fill(p + Vector3(0, 1.0, 0), 1.5, TerrainData.ROCK)
		var t1 := Time.get_ticks_usec()
		var chunks := t.data.dirty.size()
		t.rebuild_dirty()
		var t2 := Time.get_ticks_usec()
		var frames := 0
		while t.stats["pending"] > 0:
			await process_frame
			frames += 1
		print("EDIT %s %4d cells, %d chunks: edit %.2f ms, snapshot+queue %.2f ms (main), worker mesh %.1f ms (last chunk), apply %.2f ms (main, per chunk), visible after %d frames" % [
			"dig " if dig else "fill", n, chunks, (t1 - t0) / 1000.0, (t2 - t1) / 1000.0, t.stats["last_mesh_ms"], t.stats["last_apply_ms"], frames])
	# collision follows the edit: stand on a fresh spot, dig under the player
	var p: Player = game.player
	var q := s + Vector3(-8, 0, -2)
	q.y = t.data.ground_y(q.x, q.z)
	p.global_position = q + Vector3(0, 0.05, 0)
	p.velocity = Vector3.ZERO
	for i in 20:
		await physics_frame
	var y0 := p.global_position.y
	t.dig(q, 2.2)
	t.rebuild_dirty()
	while t.stats["pending"] > 0:
		await process_frame
	for i in 60:
		await physics_frame
	print("EDIT player fell %.2f m into the dug hole (expect > 1)" % (y0 - p.global_position.y))
	print("EDIT total cell edits %d" % t.data.edits)
	quit()
