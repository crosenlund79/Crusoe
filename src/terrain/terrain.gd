class_name Terrain
extends Node3D
## Renders and collides the island's TerrainData in 32^3 chunks: one
## MeshInstance3D (greedy-meshed render surface) and one StaticBody3D
## (ConcavePolygonShape3D of the same quads) per chunk that has faces.
##
## Loading: generation on a thread, then all chunks meshed on the
## WorkerThreadPool. Play: edits (TerrainData.set_m via dig / fill) mark
## chunks dirty; rebuild_dirty() snapshots each dirty chunk on the main
## thread (~1 ms), meshes it on a worker, and swaps mesh + collision in when
## ready, a few per frame. Collision of an edited chunk updates in the same
## swap, so nothing can fall through a half-built chunk.

signal progress(fraction: float, text: String)

const LAYER_TERRAIN := 1
const APPLY_BUDGET_MS := 4.0

var data: TerrainData
var features := {}
var material: ShaderMaterial
var _chunks := {}      # Vector3i -> {"mesh": MeshInstance3D or null, "body": StaticBody3D}
var _jobs := []        # in-flight rebuilds: {"k", "task", "r"}
var _seq := {}         # Vector3i -> newest request number (drop stale results)
var _req := 0

## Diagnostics.
var stats := {"chunks": 0, "render_chunks": 0, "visible": 0, "quads": 0, "raw_faces": 0,
	"pending": 0, "last_mesh_ms": 0.0, "last_apply_ms": 0.0, "rebuilt": 0, "load_mesh_ms": 0}
var _vis_t := 0.0


func _init() -> void:
	material = ShaderMaterial.new()
	material.shader = preload("res://src/terrain/terrain.gdshader")


## Generate and build everything. Await it.
func build() -> void:
	progress.emit(0.02, "The tide is turning...")
	var gen := IslandGenerator.new()
	var th := Thread.new()
	th.start(gen.generate)
	while th.is_alive():
		await get_tree().process_frame
	data = th.wait_to_finish()
	features = gen.features
	progress.emit(0.35, "Sand, stone and coral...")
	var jobs := []
	for cx in TerrainData.CX:
		for cz in TerrainData.CZ:
			for cy in TerrainData.CY:
				var k := Vector3i(cx, cy, cz)
				var rng := TerrainMesher.chunk_range(data, k)
				if not rng.is_empty():
					jobs.append({"k": k, "y0": rng[0], "y1": rng[1]})
	var t0 := Time.get_ticks_msec()
	# nothing edits the volume while loading: workers may snapshot it directly
	var task := WorkerThreadPool.add_group_task(func(i: int) -> void:
		var j: Dictionary = jobs[i]
		j["r"] = TerrainMesher.build(data.snapshot(j["k"]), j["k"], j["y0"], j["y1"]), jobs.size())
	while not WorkerThreadPool.is_group_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_group_task_completion(task)
	stats["load_mesh_ms"] = Time.get_ticks_msec() - t0
	print("Terrain: meshed %d chunks in %d ms" % [jobs.size(), stats["load_mesh_ms"]])
	progress.emit(0.7, "Washing ashore...")
	var t1 := Time.get_ticks_msec()
	var n := 0
	for j in jobs:
		_apply(j["k"], j["r"])
		n += 1
		if Time.get_ticks_msec() - t1 > 30:
			progress.emit(0.7 + 0.2 * float(n) / jobs.size(), "Washing ashore...")
			await get_tree().process_frame
			t1 = Time.get_ticks_msec()
	data.dirty.clear()
	_count()


func _apply(k: Vector3i, r: Dictionary) -> void:
	var faces: PackedVector3Array = r["faces"]
	var render: Array = r["render"]
	var ch: Dictionary = _chunks.get(k, {})
	if faces.is_empty():
		if not ch.is_empty():
			if ch["mesh"]:
				ch["mesh"].queue_free()
			ch["body"].queue_free()
			_chunks.erase(k)
		return
	if ch.is_empty():
		var body := StaticBody3D.new()
		body.collision_layer = LAYER_TERRAIN
		body.collision_mask = 0
		body.set_meta("terrain", true)
		body.add_child(CollisionShape3D.new())
		add_child(body)
		ch = {"mesh": null, "body": body}
		_chunks[k] = ch
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	(ch["body"].get_child(0) as CollisionShape3D).shape = shape
	if render.is_empty():
		if ch["mesh"]:
			ch["mesh"].queue_free()
			ch["mesh"] = null
	else:
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, render)
		mesh.surface_set_material(0, material)
		if ch["mesh"] == null:
			var mi := MeshInstance3D.new()
			mi.name = "Chunk_%d_%d_%d" % [k.x, k.y, k.z]
			add_child(mi)
			ch["mesh"] = mi
		ch["mesh"].mesh = mesh
	ch["quads"] = r["quads"]
	ch["raw"] = r["raw_faces"]


## Queue re-meshing of every chunk edited since the last call (async).
func rebuild_dirty() -> void:
	for k in data.dirty.keys():
		_req += 1
		_seq[k] = _req
		var rng := TerrainMesher.chunk_range(data, k)
		var snap := data.snapshot(k) if not rng.is_empty() else PackedByteArray()
		var job := {"k": k, "seq": _req, "r": {}}
		if rng.is_empty():
			job["r"] = {"render": [], "faces": PackedVector3Array(), "quads": 0, "raw_faces": 0, "ms": 0.0}
			job["task"] = -1
		else:
			var y0: int = rng[0]
			var y1: int = rng[1]
			job["task"] = WorkerThreadPool.add_task(func() -> void:
				var t := Time.get_ticks_usec()
				var r := TerrainMesher.build(snap, k, y0, y1)
				r["ms"] = (Time.get_ticks_usec() - t) / 1000.0
				job["r"] = r)
		_jobs.append(job)
	data.dirty.clear()
	stats["pending"] = _jobs.size()


func _process(delta: float) -> void:
	if data == null:
		return
	if not data.dirty.is_empty():
		rebuild_dirty()
	if not _jobs.is_empty():
		var t0 := Time.get_ticks_usec()
		var keep := []
		for job in _jobs:
			var done: bool = job["task"] == -1 or WorkerThreadPool.is_task_completed(job["task"])
			if done and (Time.get_ticks_usec() - t0) / 1000.0 < APPLY_BUDGET_MS:
				if job["task"] != -1:
					WorkerThreadPool.wait_for_task_completion(job["task"])
				if _seq.get(job["k"], -1) == job["seq"]:
					var ta := Time.get_ticks_usec()
					_apply(job["k"], job["r"])
					stats["last_apply_ms"] = (Time.get_ticks_usec() - ta) / 1000.0
					stats["last_mesh_ms"] = job["r"].get("ms", 0.0)
					stats["rebuilt"] += 1
			else:
				keep.append(job)
		_jobs = keep
		stats["pending"] = _jobs.size()
		_count()
	_vis_t -= delta
	if _vis_t <= 0.0:
		_vis_t = 0.25
		_count_visible()


func _count() -> void:
	var rc := 0
	var q := 0
	var raw := 0
	for k in _chunks:
		var ch: Dictionary = _chunks[k]
		if ch["mesh"]:
			rc += 1
		q += ch.get("quads", 0)
		raw += ch.get("raw", 0)
	stats["chunks"] = _chunks.size()
	stats["render_chunks"] = rc
	stats["quads"] = q
	stats["raw_faces"] = raw


func _count_visible() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var planes := cam.get_frustum()
	var n := 0
	var size := Vector3.ONE * TerrainData.CHUNK * TerrainData.VS
	for k in _chunks:
		if _chunks[k]["mesh"] == null:
			continue
		var lo := TerrainData.ORIGIN + Vector3(k) * TerrainData.CHUNK * TerrainData.VS
		var inside := true
		for p in planes:
			# the AABB corner furthest along the plane normal
			var c := lo + Vector3(size.x if p.normal.x < 0.0 else 0.0, size.y if p.normal.y < 0.0 else 0.0, size.z if p.normal.z < 0.0 else 0.0)
			if p.distance_to(c) > 0.0:
				inside = false
				break
		if inside:
			n += 1
	stats["visible"] = n


# ------------------------------------------------------------ edits

## Remove a ball of terrain (world centre / radius). Returns cells removed.
func dig(center: Vector3, radius: float) -> int:
	return _sphere(center, radius, TerrainData.AIR)


## Add a ball of material.
func fill(center: Vector3, radius: float, m: int) -> int:
	return _sphere(center, radius, m)


func _sphere(center: Vector3, radius: float, m: int) -> int:
	var lo := TerrainData.world_to_cell(center - Vector3.ONE * radius)
	var hi := TerrainData.world_to_cell(center + Vector3.ONE * radius)
	var n := 0
	for x in range(lo.x, hi.x + 1):
		for z in range(lo.z, hi.z + 1):
			for y in range(lo.y, hi.y + 1):
				var p := TerrainData.cell_min(x, y, z) + Vector3.ONE * TerrainData.VS * 0.5
				if p.distance_to(center) <= radius and data.get_m(x, y, z) != m:
					if m == TerrainData.AIR and y <= 2:
						continue  # keep the bottom of the world
					data.set_m(x, y, z, m)
					n += 1
	return n
