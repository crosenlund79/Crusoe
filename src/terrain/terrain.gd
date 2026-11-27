class_name Terrain
extends Node3D
## Renders and collides the island's TerrainData in 32^3 chunks: one
## MeshInstance3D and one StaticBody3D (ConcavePolygonShape3D) per chunk with
## faces, no node per voxel. Generation and meshing run on worker threads.
## Adapted from SirensWentQuiet's VoxelWorld (chunk meshes + trimesh
## collision, dirty-chunk rebuild); rebuild_dirty() is the hook later
## excavation / building will use after TerrainData.set_m().

signal progress(fraction: float, text: String)

const LAYER_TERRAIN := 1

var data: TerrainData
var features := {}
var material: ShaderMaterial
var _chunks := {}   # Vector3i -> {"mesh": MeshInstance3D, "body": StaticBody3D}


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
				jobs.append({"k": Vector3i(cx, cy, cz)})
	var t0 := Time.get_ticks_msec()
	var task := WorkerThreadPool.add_group_task(func(i: int) -> void: _job(jobs[i]), jobs.size())
	while not WorkerThreadPool.is_group_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_group_task_completion(task)
	print("Terrain: meshed %d chunks in %d ms" % [jobs.size(), Time.get_ticks_msec() - t0])
	progress.emit(0.7, "Washing ashore...")
	var t1 := Time.get_ticks_msec()
	var n := 0
	for j in jobs:
		_apply(j)
		n += 1
		if Time.get_ticks_msec() - t1 > 30:
			progress.emit(0.7 + 0.2 * float(n) / jobs.size(), "Washing ashore...")
			await get_tree().process_frame
			t1 = Time.get_ticks_msec()
	data.dirty.clear()


func _job(j: Dictionary) -> void:
	var a := TerrainMesher.build(data, j["k"])
	j["a"] = a
	if a.is_empty():
		return
	var verts: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var inds: PackedInt32Array = a[Mesh.ARRAY_INDEX]
	var faces := PackedVector3Array()
	faces.resize(inds.size())
	for i in inds.size():
		faces[i] = verts[inds[i]]
	j["faces"] = faces


func _apply(j: Dictionary) -> void:
	var k: Vector3i = j["k"]
	var a: Array = j.get("a", [])
	var ch: Dictionary = _chunks.get(k, {})
	if a.is_empty():
		if not ch.is_empty():
			ch["mesh"].queue_free()
			ch["body"].queue_free()
			_chunks.erase(k)
		return
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	mesh.surface_set_material(0, material)
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(j["faces"])
	if ch.is_empty():
		var mi := MeshInstance3D.new()
		mi.name = "Chunk_%d_%d_%d" % [k.x, k.y, k.z]
		add_child(mi)
		var body := StaticBody3D.new()
		body.collision_layer = LAYER_TERRAIN
		body.collision_mask = 0
		body.set_meta("terrain", true)
		var cs := CollisionShape3D.new()
		body.add_child(cs)
		add_child(body)
		ch = {"mesh": mi, "body": body}
		_chunks[k] = ch
	ch["mesh"].mesh = mesh
	(ch["body"].get_child(0) as CollisionShape3D).shape = shape


## Re-mesh and re-collide chunks changed through TerrainData.set_m().
func rebuild_dirty() -> void:
	for k in data.dirty.keys():
		var j := {"k": k}
		_job(j)
		_apply(j)
	data.dirty.clear()
