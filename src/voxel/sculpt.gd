class_name Sculpt
extends RefCounted
## Tiny helper for building voxel models in metres on a VoxelGrid: balls,
## lines and boxes. (Per-voxel brightness jitter is applied by the shader so
## the greedy mesher can merge faces; the `jit` arguments are kept for the
## builders' readability and ignored.) The model's base origin (0, 0, 0) sits
## at `origin` metres from the grid's minimum corner. Thread-safe (no nodes).

var g: VoxelGrid
var vs: float
var lo: Vector3
var rng := RandomNumberGenerator.new()


## lo / hi: model-space bounds in metres the grid must cover.
func _init(min_m: Vector3, max_m: Vector3, voxel: float, seed_v: int) -> void:
	vs = voxel
	lo = min_m
	var n := Vector3i(((max_m - min_m) / voxel).ceil()) + Vector3i.ONE
	g = VoxelGrid.new(n, voxel, min_m)
	rng.seed = seed_v


func cell(p: Vector3) -> Vector3i:
	var q := (p - lo) / vs
	return Vector3i(floori(q.x), floori(q.y), floori(q.z))


func put(p: Vector3, m: int, c: Color) -> void:
	var q := cell(p)
	g.set_v(q.x, q.y, q.z, m, c)


func has(p: Vector3) -> bool:
	var q := cell(p)
	return g.get_m(q.x, q.y, q.z) != 0


## Filled ball. `jit` varies brightness per voxel; `holes` leaves random gaps
## in the outer shell (leafy, porous canopies).
func ball(center: Vector3, r: Vector3, m: int, c: Color, jit := 0.08, holes := 0.0, c2 := Color(-1, 0, 0)) -> void:
	var a := cell(center - r)
	var b := cell(center + r)
	for x in range(a.x, b.x + 1):
		for y in range(a.y, b.y + 1):
			for z in range(a.z, b.z + 1):
				var p := lo + (Vector3(x, y, z) + Vector3.ONE * 0.5) * vs
				var d := ((p - center) / r).length()
				if d > 1.0:
					continue
				if holes > 0.0 and d > 0.7 and rng.randf() < holes:
					continue
				var col := c
				if c2.r >= 0.0 and rng.randf() < 0.5:
					col = c2
				g.set_v(x, y, z, m, col)


## Line of voxels with radius r (0 = single voxel thick).
func line(a: Vector3, b: Vector3, r: float, m: int, c: Color, jit := 0.06) -> void:
	var len := a.distance_to(b)
	var steps := maxi(1, int(len / (vs * 0.5)))
	for i in steps + 1:
		var p := a.lerp(b, float(i) / steps)
		if r <= vs * 0.5:
			put(p, m, c)
		else:
			ball(p, Vector3.ONE * r, m, c, jit)


func box(a: Vector3, b: Vector3, m: int, c: Color, jit := 0.05) -> void:
	var ca := cell(a)
	var cb := cell(b)
	for x in range(mini(ca.x, cb.x), maxi(ca.x, cb.x) + 1):
		for y in range(mini(ca.y, cb.y), maxi(ca.y, cb.y) + 1):
			for z in range(mini(ca.z, cb.z), maxi(ca.z, cb.z) + 1):
				g.set_v(x, y, z, m, c)


func arrays(_jitter := 0.05) -> Array:
	return VoxelMesher.build_arrays(g, Vector3.ZERO)
