extends SceneTree
## Static census of the geometry the game builds: triangles per terrain chunk
## set, per vegetation model, per prop, and instance counts (headless).

func _initialize() -> void:
	create_timer(300).timeout.connect(quit.bind(2))
	_run()


func _tris(m: Mesh) -> int:
	if m == null:
		return 0
	var t := 0
	for s in m.get_surface_count():
		var a := m.surface_get_arrays(s)
		t += (a[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3 if a[Mesh.ARRAY_INDEX] != null else (a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
	return t


func _run() -> void:
	await process_frame
	var game: Node = load("res://src/main/game.tscn").instantiate()
	game.skip_intro = true
	root.add_child(game)
	await game.ready_to_play
	var terrain_tris := 0
	var chunks := 0
	var coll_tris := 0
	for c in game.terrain.get_children():
		if c is MeshInstance3D:
			terrain_tris += _tris(c.mesh)
			chunks += 1
		elif c is StaticBody3D:
			var sh: Shape3D = c.get_child(0).shape
			if sh is ConcavePolygonShape3D:
				coll_tris += (sh as ConcavePolygonShape3D).get_faces().size() / 3
	print("terrain chunks %d, render tris %d, collision tris %d" % [chunks, terrain_tris, coll_tris])
	if "stats" in game.vegetation:
		print("vegetation stats ", game.vegetation.stats)
	print("nodes ", Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var veg: Node = game.vegetation
	var total := 0
	for kind in veg.meshes:
		var per := []
		for lods in veg.meshes[kind]:
			var row := []
			for m in lods:
				row.append(_tris(m))
			per.append(row[0])
			if per.size() == 1:
				print("   %s LOD tris %s" % [kind, str(row)])
		var count := 0
		for t in veg.trees:
			if t["kind"] == kind: count += 1
		for it in veg.items:
			if it["kind"] == kind: count += 1
		var avg := 0
		for x in per: avg += x
		avg /= max(1, per.size())
		total += avg * count
		print("veg %-10s instances %5d  tris/model %s  -> %d tris" % [kind, count, str(per), avg * count])
	print("vegetation total tris (all instances) %d" % total)
	var ocean_tris := _tris(game.ocean._mi.mesh)
	print("ocean tris %d" % ocean_tris)
	var props := 0
	for c in game.wreckage.get_children():
		if c is MeshInstance3D: props += _tris(c.mesh)
	print("wreckage tris %d" % props)
	quit()
