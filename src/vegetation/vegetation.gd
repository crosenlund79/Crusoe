class_name Vegetation
extends Node3D
## Places and owns the island's plants and small pickups.
##
## Rendering (performance pass): everything is drawn from MultiMesh tiles
## (24 m squares). Each model exists in up to four voxel LODs (full, and
## voxels 2x, 4x, 8x larger); every tile holds one MultiMeshInstance3D per
## kind / variant / LOD with an engine visibility range, so LOD switching and
## culling cost no script time and small tiles keep shadow cascades tight.
## Near trees draw full detail without casting shadows; a shadow-only copy of
## their LOD1 casts instead. Trees keep a cylinder collider each. Handles the tangible interactions: hitting
## trees (shake, falling leaves, chips, the odd coconut) and harvesting
## plants / picking things up (removed with a little burst).
##
## State that later systems (saving, multiplayer) need is plain data:
## `trees` and `items` arrays indexed by id with an `alive` / counters field.

signal tree_hit(kind: String, at: Vector3)
signal harvested(kind: String, at: Vector3)

const LAYER_TREES := 2
const TILE := 24.0
const BIN := 4.0

const VARIANTS := {
	"palm": 4, "tamanu": 2, "pandanus": 2, "shrub": 2, "hibiscus": 1, "tiare": 1,
	"fern": 1, "grass": 2, "stone": 2, "coconut": 1, "driftwood": 1,
}
## Per kind, per LOD: [range begin, range end, shadow] (shadow: 0 off, 1 on,
## 2 off but a shadow-only LOD1 proxy casts instead).
const LODS := {
	"palm": [[0, 26, 2], [26, 65, 1], [65, 150, 1], [150, 1200, 0]],
	"tamanu": [[0, 26, 2], [26, 65, 1], [65, 150, 1], [150, 1200, 0]],
	"pandanus": [[0, 24, 2], [24, 60, 1], [60, 150, 0]],
	"shrub": [[0, 24, 1], [24, 70, 1], [70, 170, 0]],
	"hibiscus": [[0, 24, 1], [24, 70, 1], [70, 170, 0]],
	"tiare": [[0, 24, 1], [24, 70, 1], [70, 170, 0]],
	"fern": [[0, 22, 0], [22, 55, 0]],
	"grass": [[0, 18, 0], [18, 45, 0]],
	"stone": [[0, 45, 0]], "coconut": [[0, 45, 0]], "driftwood": [[0, 50, 0]],
}
const TREE_KINDS := ["palm", "tamanu", "pandanus"]
const TILED_KINDS := ["shrub", "hibiscus", "tiare", "fern", "grass"]
## Shader parameters per kind: [bend, flutter, flap]
const SWAY := {
	"palm": [0.0055, 0.012, 0.011], "tamanu": [0.0035, 0.025, 0.0], "pandanus": [0.006, 0.02, 0.0],
	"shrub": [0.06, 0.02, 0.0], "hibiscus": [0.06, 0.02, 0.0], "tiare": [0.06, 0.02, 0.0],
	"fern": [0.08, 0.03, 0.0], "grass": [0.25, 0.015, 0.0],
}
## Visibility range (m) for tiled kinds.
const NAMES := {
	"palm": "Coconut palm", "tamanu": "Tamanu tree", "pandanus": "Pandanus", "shrub": "Shrub",
	"hibiscus": "Hibiscus", "tiare": "Tiare", "fern": "Fern", "grass": "Tall grass", "stone": "Stone",
	"coconut": "Coconut", "driftwood": "Driftwood",
}
## What harvesting / picking up yields.
const YIELD := {
	"shrub": {"leaves": 2}, "hibiscus": {"leaves": 2, "fiber": 1}, "tiare": {"leaves": 2},
	"fern": {"leaves": 1, "fiber": 1}, "grass": {"fiber": 2}, "stone": {"stone": 1},
	"coconut": {"coconut": 1}, "driftwood": {"wood": 1},
}

var data: TerrainData
var features: Dictionary
var meshes := {}       # kind -> Array (per variant) of Array[ArrayMesh] (per LOD)
var infos := {}        # kind -> Array[Dictionary]
var materials := {}    # kind -> ShaderMaterial
var trees := []        # {kind, pos, body, hits, wood, coconuts, tile, idx}
var items := []        # {kind, pos, xform, tile, idx, node, alive}
var _bins := {}        # Vector2i -> PackedInt32Array (item ids)
var _tree_bins := {}   # Vector2i -> PackedInt32Array (tree ids)
var _tiles := {}       # "kind:variant:tx:tz" -> {"kind", "variant", "xforms", "mmis": Array}
var _committed := false
var _ghosts := {}      # tree id -> MeshInstance3D standing in while it shakes
## Diagnostics.
var stats := {"tiles": 0, "multimeshes": 0, "instances": 0}
var _rng := RandomNumberGenerator.new()
var _shaking := {}     # tree id -> remaining time
var _coast: PackedFloat32Array


func build(d: TerrainData, f: Dictionary) -> void:
	data = d
	features = f
	_coast = d.get_meta("coast")
	_rng.seed = 4242
	_build_models()
	_place()
	_commit_tiles()


# ------------------------------------------------------------ models

func _build_models() -> void:
	var jobs := []
	for kind in VARIANTS:
		for v in VARIANTS[kind]:
			jobs.append({"kind": kind, "v": v})
	var t0 := Time.get_ticks_msec()
	var task := WorkerThreadPool.add_group_task(func(i: int) -> void: jobs[i]["r"] = PlantModels.build(jobs[i]["kind"], jobs[i]["v"]), jobs.size())
	WorkerThreadPool.wait_for_group_task_completion(task)
	var shader := preload("res://src/voxel/voxel_model.gdshader")
	for kind in VARIANTS:
		var m := ShaderMaterial.new()
		m.shader = shader
		var sw: Array = SWAY.get(kind, [0.0, 0.0, 0.0])
		m.set_shader_parameter("bend", sw[0])
		m.set_shader_parameter("flutter", sw[1])
		m.set_shader_parameter("flap", sw[2])
		m.set_shader_parameter("bevel", 0.12)
		materials[kind] = m
		meshes[kind] = []
		infos[kind] = []
	for j in jobs:
		var r: Dictionary = j["r"]
		var mat: ShaderMaterial = materials[j["kind"]]
		if j["kind"] == "palm":
			# fronds flap around their own crown
			mat = mat.duplicate()
			mat.set_shader_parameter("axis_top", r["info"]["crown"])
		var lods := []
		for a in r["lods"]:
			var mesh := ArrayMesh.new()
			if not a.is_empty():
				mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
				mesh.surface_set_material(0, mat)
			lods.append(mesh)
		meshes[j["kind"]].append(lods)
		infos[j["kind"]].append(r["info"])
	print("Vegetation: %d models in %d ms" % [jobs.size(), Time.get_ticks_msec() - t0])


# ------------------------------------------------------------ placement

func _coast_at(x: float, z: float) -> float:
	var q := (Vector2(x, z) - Vector2(TerrainData.ORIGIN.x, TerrainData.ORIGIN.z)) / TerrainData.VS
	var xi := clampi(int(q.x), 0, TerrainData.NX - 1)
	var zi := clampi(int(q.y), 0, TerrainData.NZ - 1)
	return _coast[xi * TerrainData.NZ + zi]


func _clear_zone(p: Vector3, r_extra := 0.0) -> bool:
	var s: Vector3 = features["start"]
	# the wreck site and the view from the start stay open
	if Vector2(p.x - s.x, p.z - (s.z + 6.0)).length() < 13.0 + r_extra:
		return false
	for k in ["cave", "camp"]:
		if features.has(k) and Vector2(p.x - features[k].x, p.z - features[k].z).length() < 6.0 + r_extra:
			return false
	return true


func _tree_near(p: Vector3, r: float) -> bool:
	var b := Vector2i(floori(p.x / BIN), floori(p.z / BIN))
	var n := int(ceil(r / BIN))
	for dx in range(-n, n + 1):
		for dz in range(-n, n + 1):
			for id in _tree_bins.get(b + Vector2i(dx, dz), PackedInt32Array()):
				var t: Dictionary = trees[id]
				if Vector2(t["pos"].x - p.x, t["pos"].z - p.z).length() < r:
					return true
	return false


func _ground(x: float, z: float) -> Vector3:
	return Vector3(x, data.ground_y(x, z), z)


func _place() -> void:
	var n_forest := FastNoiseLite.new()
	n_forest.seed = 77
	n_forest.frequency = 0.022
	var start: Vector3 = features["start"]
	# a few hand-placed palms framing the opening view
	for off in [Vector3(-9, 0, -3), Vector3(-12, 0, 4), Vector3(8.5, 0, -6), Vector3(13, 0, 1), Vector3(-4, 0, -12)]:
		var p := _ground(start.x + off.x, start.z + off.z)
		_add_tree("palm", p, -atan2(off.z + 8.0, off.x) + _rng.randf_range(-0.3, 0.3), _rng.randi_range(0, VARIANTS["palm"] - 1))
	var tries := 0
	var counts := {"palm": 0, "tamanu": 0, "pandanus": 0}
	while tries < 40000 and (counts["palm"] < 260 or counts["tamanu"] < 130 or counts["pandanus"] < 50):
		tries += 1
		var x := _rng.randf_range(-125, 125)
		var z := _rng.randf_range(-115, 115)
		var s := _coast_at(x, z)
		if s > -3.0:
			continue
		var h := data.height_at(x, z)
		var m := data.surface_at(x, z)
		if h < 0.5 or not (m == TerrainData.GRASS or m == TerrainData.SAND):
			continue
		var p := _ground(x, z)
		if not _clear_zone(p):
			continue
		var forest := n_forest.get_noise_2d(x, z) * 0.5 + 0.5
		var kind := ""
		if s > -30.0 and counts["palm"] < 260 and _rng.randf() < 0.85:
			kind = "palm"
		elif s > -28.0 and s < -6.0 and counts["pandanus"] < 50 and _rng.randf() < 0.3:
			kind = "pandanus"
		elif s < -14.0 and h < 30.0 and m == TerrainData.GRASS and forest > 0.42 and counts["tamanu"] < 130:
			kind = "tamanu"
		elif s < -30.0 and h < 22.0 and counts["palm"] < 260 and _rng.randf() < 0.25:
			kind = "palm"
		if kind == "":
			continue
		var spacing: float = {"palm": 4.2, "tamanu": 6.5, "pandanus": 4.5}[kind]
		if _tree_near(p, spacing):
			continue
		var yaw := _rng.randf() * TAU
		if kind == "palm":
			# palms lean out towards the light over the sea
			yaw = -atan2(z, x) + _rng.randf_range(-0.6, 0.6)
		_add_tree(kind, p, yaw, _rng.randi_range(0, VARIANTS[kind] - 1))
		counts[kind] += 1
	# undergrowth
	var want := {"shrub": 1500, "hibiscus": 260, "tiare": 220, "fern": 1100, "grass": 2600}
	tries = 0
	var have := {"shrub": 0, "hibiscus": 0, "tiare": 0, "fern": 0, "grass": 0}
	while tries < 90000:
		tries += 1
		var done := true
		for k in want:
			if have[k] < want[k]:
				done = false
		if done:
			break
		var x := _rng.randf_range(-125, 125)
		var z := _rng.randf_range(-115, 115)
		var s := _coast_at(x, z)
		if s > -4.0:
			continue
		var h := data.height_at(x, z)
		var m := data.surface_at(x, z)
		if h < 0.8 or h > 44.0:
			continue
		var forest := n_forest.get_noise_2d(x, z) * 0.5 + 0.5
		var kind := ""
		var r := _rng.randf()
		if m == TerrainData.GRASS:
			if r < 0.38 * (0.5 + forest):
				kind = ["shrub", "shrub", "shrub", "hibiscus", "tiare"][_rng.randi() % 5]
			elif r < 0.6:
				kind = "fern" if forest > 0.35 else "grass"
			else:
				kind = "grass"
		elif m == TerrainData.SAND and s < -9.0 and _rng.randf() < 0.35:
			kind = "grass" if _rng.randf() < 0.75 else "shrub"
		if kind == "" or have[kind] >= want[kind]:
			continue
		var p := _ground(x, z)
		if not _clear_zone(p, -4.0):
			continue
		if kind != "grass" and _tree_near(p, 1.1):
			continue
		have[kind] += 1
		var sc := _rng.randf_range(0.8, 1.25)
		_add_item(kind, p, _rng.randf() * TAU, _rng.randi_range(0, VARIANTS[kind] - 1), sc)
	# grass around the start: the opening view needs some green at the edges
	for i in 14:
		var a := _rng.randf() * TAU
		var p := _ground(start.x + cos(a) * _rng.randf_range(9, 16), start.z - absf(sin(a)) * _rng.randf_range(4, 12))
		if data.height_at(p.x, p.z) > 0.8:
			_add_item("grass", p, _rng.randf() * TAU, _rng.randi_range(0, VARIANTS["grass"] - 1), 1.0)
	_place_pickups()
	print("Vegetation: %d trees, %d items" % [trees.size(), items.size()])


func _place_pickups() -> void:
	var start: Vector3 = features["start"]
	# a few right by the start, so the first minute has something to do
	for off in [Vector3(2.5, 0, -1.5), Vector3(-3.0, 0, 1.0), Vector3(4.5, 0, 2.5)]:
		_add_item("stone", _ground(start.x + off.x, start.z + off.z), _rng.randf() * TAU, _rng.randi_range(0, VARIANTS["stone"] - 1), 1.0)
	_add_item("driftwood", _ground(start.x - 5.0, start.z + 3.5), 0.7, 0, 1.0)
	var placed := {"stone": 0, "driftwood": 0, "coconut": 0}
	var tries := 0
	while tries < 20000 and (placed["stone"] < 90 or placed["driftwood"] < 40):
		tries += 1
		var x := _rng.randf_range(-125, 125)
		var z := _rng.randf_range(-115, 115)
		var s := _coast_at(x, z)
		var h := data.height_at(x, z)
		var m := data.surface_at(x, z)
		if h < 0.45:
			continue
		var p := _ground(x, z)
		if s > -12.0 and s < -1.0 and m == TerrainData.SAND and placed["driftwood"] < 40 and _rng.randf() < 0.4:
			_add_item("driftwood", p, _rng.randf() * TAU, _rng.randi_range(0, VARIANTS["driftwood"] - 1), 1.0)
			placed["driftwood"] += 1
		elif placed["stone"] < 90 and (m == TerrainData.ROCK or m == TerrainData.GRAVEL or (m == TerrainData.SAND and _rng.randf() < 0.3) or (m == TerrainData.GRASS and _rng.randf() < 0.08)):
			_add_item("stone", p, _rng.randf() * TAU, _rng.randi_range(0, VARIANTS["stone"] - 1), _rng.randf_range(0.9, 1.3))
			placed["stone"] += 1
	# fallen coconuts under palms
	for t in trees:
		if t["kind"] == "palm" and _rng.randf() < 0.3:
			var a := _rng.randf() * TAU
			var p: Vector3 = t["pos"] + Vector3(cos(a), 0, sin(a)) * _rng.randf_range(1.0, 2.8)
			if data.height_at(p.x, p.z) > 0.45:
				_add_item("coconut", _ground(p.x, p.z), _rng.randf() * TAU, 0, 1.0)


func _add_tree(kind: String, p: Vector3, yaw: float, variant: int) -> void:
	var id := trees.size()
	var body := StaticBody3D.new()
	body.collision_layer = LAYER_TREES
	body.collision_mask = 0
	body.position = p + Vector3(0, -0.08, 0)
	body.rotation.y = yaw
	body.set_meta("tree", id)
	var cs := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = {"palm": 0.3, "tamanu": 0.45, "pandanus": 0.55}[kind]
	cyl.height = 3.0
	cs.shape = cyl
	cs.position = Vector3(0, 1.5, 0)
	body.add_child(cs)
	add_child(body)
	var info: Dictionary = infos[kind][variant]
	var xf := Transform3D(Basis(Vector3.UP, yaw), p + Vector3(0, -0.08, 0))
	var slot := _tile_add(kind, variant, xf)
	trees.append({"kind": kind, "pos": p, "body": body, "hits": 0, "wood": 4, "xform": xf,
		"coconuts": 3 if kind == "palm" else 0, "variant": variant, "info": info, "yaw": yaw,
		"tile": slot[0], "idx": slot[1]})
	var b := Vector2i(floori(p.x / BIN), floori(p.z / BIN))
	var arr: PackedInt32Array = _tree_bins.get(b, PackedInt32Array())
	arr.append(id)
	_tree_bins[b] = arr


func _add_item(kind: String, p: Vector3, yaw: float, variant: int, sc: float) -> void:
	var id := items.size()
	var xf := Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * sc), p)
	var it := {"kind": kind, "pos": p, "xform": xf, "alive": true, "variant": variant, "node": null, "tile": "", "idx": -1}
	if not _committed:
		var slot := _tile_add(kind, variant, xf)
		it["tile"] = slot[0]
		it["idx"] = slot[1]
	else:
		# added during play (a dropped coconut): its own node
		var mi := MeshInstance3D.new()
		mi.mesh = meshes[kind][variant][0]
		mi.transform = xf
		add_child(mi)
		it["node"] = mi
	items.append(it)
	var b := Vector2i(floori(p.x / BIN), floori(p.z / BIN))
	var arr: PackedInt32Array = _bins.get(b, PackedInt32Array())
	arr.append(id)
	_bins[b] = arr


func _tile_add(kind: String, variant: int, xf: Transform3D) -> Array:
	var tk := "%s:%d:%d:%d" % [kind, variant, floori(xf.origin.x / TILE), floori(xf.origin.z / TILE)]
	if not _tiles.has(tk):
		_tiles[tk] = {"kind": kind, "variant": variant, "xforms": [], "mmis": []}
	var t: Dictionary = _tiles[tk]
	t["xforms"].append(xf)
	return [tk, t["xforms"].size() - 1]


func _commit_tiles() -> void:
	var mmis := 0
	var inst := 0
	for tk in _tiles:
		var t: Dictionary = _tiles[tk]
		var lods: Array = meshes[t["kind"]][t["variant"]]
		var conf: Array = LODS[t["kind"]]
		var buf := PackedFloat32Array()
		for xf: Transform3D in t["xforms"]:
			buf.append_array([xf.basis.x.x, xf.basis.y.x, xf.basis.z.x, xf.origin.x,
				xf.basis.x.y, xf.basis.y.y, xf.basis.z.y, xf.origin.y,
				xf.basis.x.z, xf.basis.y.z, xf.basis.z.z, xf.origin.z])
		inst += t["xforms"].size()
		for li in conf.size():
			var c: Array = conf[li]
			var mesh: ArrayMesh = lods[mini(li, lods.size() - 1)]
			if mesh.get_surface_count() == 0:
				continue
			t["mmis"].append(_mmi(mesh, buf, t["xforms"].size(), c[0], c[1], GeometryInstance3D.SHADOW_CASTING_SETTING_ON if c[2] == 1 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF))
			mmis += 1
			if c[2] == 2:
				# near trees: their full detail does not cast; LOD1 casts instead
				t["mmis"].append(_mmi(lods[1], buf, t["xforms"].size(), c[0], c[1], GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY))
				mmis += 1
	_committed = true
	stats["tiles"] = _tiles.size()
	stats["multimeshes"] = mmis
	stats["instances"] = inst


## Scale every LOD distance (quality presets: farther detail costs more).
func set_lod_scale(f: float) -> void:
	for tk in _tiles:
		for mmi: MultiMeshInstance3D in _tiles[tk]["mmis"]:
			var r: Vector2 = mmi.get_meta("range")
			mmi.visibility_range_begin = r.x * f
			mmi.visibility_range_end = r.y * f


func _mmi(mesh: Mesh, buf: PackedFloat32Array, n: int, begin: float, end: float, shadow: int) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = n
	mm.buffer = buf
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.visibility_range_begin = begin
	mmi.visibility_range_end = end
	mmi.visibility_range_begin_margin = 2.0 if begin > 0.0 else 0.0
	mmi.visibility_range_end_margin = 2.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	mmi.cast_shadow = shadow
	mmi.set_meta("range", Vector2(begin, end))
	add_child(mmi)
	return mmi


## Show / hide one instance in every LOD of its tile.
func _set_instance(tile: String, idx: int, xf: Transform3D, visible_now: bool) -> void:
	var hidden := Transform3D(Basis().scaled(Vector3.ONE * 0.0001), xf.origin)
	for mmi: MultiMeshInstance3D in _tiles[tile]["mmis"]:
		mmi.multimesh.set_instance_transform(idx, xf if visible_now else hidden)


# ------------------------------------------------------------ interaction

## Nearest living item close to the ray (origin + dir * t, t <= max_d).
func find_item(origin: Vector3, dir: Vector3, max_d: float) -> int:
	var best := -1
	var best_score := 1e9
	var steps := int(max_d / 1.0) + 1
	var seen := {}
	for i in steps + 1:
		var p := origin + dir * minf(i * 1.0, max_d)
		var b := Vector2i(floori(p.x / BIN), floori(p.z / BIN))
		for dx in range(-1, 2):
			for dz in range(-1, 2):
				var key := b + Vector2i(dx, dz)
				if seen.has(key):
					continue
				seen[key] = true
				for id in _bins.get(key, PackedInt32Array()):
					var it: Dictionary = items[id]
					if not it["alive"]:
						continue
					var c: Vector3 = it["pos"] + Vector3(0, _item_height(it["kind"]) * 0.5, 0)
					var t := (c - origin).dot(dir)
					if t < 0.0 or t > max_d + 0.6:
						continue
					var off := (origin + dir * t).distance_to(c)
					var rad := _item_radius(it["kind"])
					if off < rad:
						var score := t + off * 2.0
						if score < best_score:
							best_score = score
							best = id
	return best


static func _item_height(kind: String) -> float:
	return {"shrub": 1.1, "hibiscus": 1.1, "tiare": 1.1, "fern": 0.6, "grass": 0.5}.get(kind, 0.2)


static func _item_radius(kind: String) -> float:
	return {"shrub": 1.0, "hibiscus": 1.0, "tiare": 1.0, "fern": 0.8, "grass": 0.6}.get(kind, 0.45)


func item_name(id: int) -> String:
	return NAMES.get(items[id]["kind"], "")


func is_plant(id: int) -> bool:
	return items[id]["kind"] in TILED_KINDS


## Remove an item; returns what it yields.
func harvest(id: int) -> Dictionary:
	var it: Dictionary = items[id]
	if not it["alive"]:
		return {}
	it["alive"] = false
	var kind: String = it["kind"]
	var xf: Transform3D = it["xform"]
	var mesh: Mesh = meshes[kind][it["variant"]][0]
	if it["node"] != null:
		it["node"].queue_free()
	else:
		_set_instance(it["tile"], it["idx"], xf, false)
	# the plant shrinks away and leaves a puff of leaves
	var ghost := MeshInstance3D.new()
	ghost.mesh = mesh
	ghost.transform = xf
	add_child(ghost)
	var tw := ghost.create_tween()
	tw.set_parallel(true)
	tw.tween_method(func(v: float) -> void: ghost.set_instance_shader_parameter("fade", v), 1.0, 0.0, 0.35)
	tw.tween_property(ghost, "scale", xf.basis.get_scale() * Vector3(0.6, 0.2, 0.6), 0.35)
	tw.chain().tween_callback(ghost.queue_free)
	if kind in TILED_KINDS:
		_burst(xf.origin + Vector3(0, 0.5, 0), Color(0.25, 0.55, 0.15), 14, 0.6)
	harvested.emit(kind, xf.origin)
	return YIELD.get(kind, {})


## A tree was hit at a point; returns resources (may be empty).
func hit_tree(id: int, at: Vector3) -> Dictionary:
	var t: Dictionary = trees[id]
	t["hits"] += 1
	_shaking[id] = 0.5
	if not _ghosts.has(id):
		# a real node stands in for the instance while it shakes
		var g := MeshInstance3D.new()
		g.mesh = meshes[t["kind"]][t["variant"]][0]
		g.transform = t["xform"]
		add_child(g)
		_ghosts[id] = g
		_set_instance(t["tile"], t["idx"], t["xform"], false)
	var out := {}
	_burst(at, Color(0.55, 0.42, 0.28), 8, 0.25)
	var top: Vector3 = t["body"].global_position + Vector3(0, 6.0, 0)
	if t["kind"] == "palm":
		var crown: Vector3 = t["info"]["crown"]
		top = t["body"].global_transform * crown
	_falling_leaves(top, 6 if t["kind"] != "pandanus" else 3)
	if t["hits"] % 3 == 0 and t["wood"] > 0:
		t["wood"] -= 1
		out["wood"] = 1
	if t["hits"] % 4 == 0:
		out["leaves"] = 1
	if t["kind"] == "palm" and t["coconuts"] > 0 and randf() < 0.3:
		t["coconuts"] -= 1
		_drop_coconut(top)
	tree_hit.emit(t["kind"], at)
	return out


func tree_name(id: int) -> String:
	return NAMES[trees[id]["kind"]]


func _process(delta: float) -> void:
	for id in _shaking.keys():
		var r: float = _shaking[id] - delta
		var mi: MeshInstance3D = _ghosts[id]
		if r <= 0.0:
			_shaking.erase(id)
			_ghosts.erase(id)
			mi.queue_free()
			var t: Dictionary = trees[id]
			_set_instance(t["tile"], t["idx"], t["xform"], true)
		else:
			_shaking[id] = r
			mi.set_instance_shader_parameter("shake", r * 2.0)


func _drop_coconut(top: Vector3) -> void:
	var a := randf() * TAU
	var land := _ground(top.x + cos(a) * 1.5, top.z + sin(a) * 1.5)
	if land.y < 0.3:
		return
	var id := items.size()
	_add_item("coconut", land, randf() * TAU, 0, 1.0)
	var mi: MeshInstance3D = items[id]["node"]
	mi.position = top - Vector3(0, 0.5, 0)
	var tw := mi.create_tween()
	tw.tween_property(mi, "position", land, sqrt(2.0 * maxf(top.y - land.y, 0.5) / 9.8)).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
	tw.tween_property(mi, "position", land + Vector3(0, 0.25, 0), 0.12).set_ease(Tween.EASE_OUT)
	tw.tween_property(mi, "position", land, 0.12).set_ease(Tween.EASE_IN)


func _burst(at: Vector3, col: Color, n: int, size: float) -> void:
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.amount = n
	p.lifetime = 0.9
	p.explosiveness = 0.95
	p.direction = Vector3(0, 1, 0)
	p.spread = 70.0
	p.initial_velocity_min = 1.5
	p.initial_velocity_max = 3.5 * size + 1.0
	p.gravity = Vector3(0, -9.8, 0)
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.2
	var box := BoxMesh.new()
	box.size = Vector3.ONE * 0.07
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 0.8
	box.material = m
	p.mesh = box
	p.color = col
	add_child(p)
	p.global_position = at
	p.emitting = true
	get_tree().create_timer(1.5).timeout.connect(p.queue_free)


func _falling_leaves(top: Vector3, n: int) -> void:
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.amount = n
	p.lifetime = 3.5
	p.explosiveness = 0.7
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 1.6
	p.direction = Vector3(0, -1, 0)
	p.spread = 40.0
	p.initial_velocity_min = 0.2
	p.initial_velocity_max = 0.8
	p.gravity = Vector3(0.4, -1.2, 0.2)
	p.angular_velocity_min = -180.0
	p.angular_velocity_max = 180.0
	var box := BoxMesh.new()
	box.size = Vector3(0.2, 0.03, 0.1)
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.3, 0.55, 0.16)
	box.material = m
	p.mesh = box
	add_child(p)
	p.global_position = top
	p.emitting = true
	get_tree().create_timer(4.5).timeout.connect(p.queue_free)
