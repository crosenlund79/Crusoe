class_name IslandGenerator
extends RefCounted
## Builds the island's TerrainData: a deterministic, hand-tuned heightfield
## (coastline, starting bay, fringing reef, beaches, hills, the volcanic peak,
## northern cliffs) voxelised into columns, then hand-placed features
## stamped into the volume (headlands, sea stacks, boulders, coral heads, a
## cave with exposed iron and coal seams).
##
## World axes: X east, Z south, Y up; sea level y = 0. The starting bay faces
## south (+Z). `features` reports named positions for the rest of the game.

const SEED := 1789

## Ellipse radii of the coastline (m) before noise and the bay.
const RX := 104.0
const RZ := 92.0
const BAY_ANGLE := PI * 0.5
const P1 := Vector2(-6.0, -30.0)    # main peak
const P2 := Vector2(50.0, 6.0)      # eastern hill
const P3 := Vector2(-56.0, -2.0)    # western shoulder

var data := TerrainData.new()
var features := {}

var _n_coast := FastNoiseLite.new()
var _n_hill := FastNoiseLite.new()
var _n_ridge := FastNoiseLite.new()
var _n_detail := FastNoiseLite.new()
var _n_mat := FastNoiseLite.new()
var _rng := RandomNumberGenerator.new()


var _wreck := Vector2.ZERO


func _init() -> void:
	for n in [_n_coast, _n_hill, _n_ridge, _n_detail, _n_mat]:
		n.frequency = 1.0
		n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_n_coast.seed = SEED
	_n_coast.fractal_octaves = 3
	_n_hill.seed = SEED + 1
	_n_hill.fractal_octaves = 4
	_n_ridge.seed = SEED + 2
	_n_ridge.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_n_ridge.fractal_octaves = 4
	_n_detail.seed = SEED + 3
	_n_detail.fractal_octaves = 2
	_n_mat.seed = SEED + 4
	_n_mat.fractal_octaves = 2
	_rng.seed = SEED
	# the wreck site sits 11 m up the bay beach (see features["start"]) + offset
	var rb := coast_radius(BAY_ANGLE) - 11.0
	_wreck = Vector2(cos(BAY_ANGLE) * rb, sin(BAY_ANGLE) * rb) + Vector2(3.6, 3.8)


# ------------------------------------------------------------ shape

func coast_radius(theta: float) -> float:
	var c := Vector2(cos(theta), sin(theta))
	var r := 1.0 / sqrt((c.x / RX) * (c.x / RX) + (c.y / RZ) * (c.y / RZ))
	r *= 1.0 + 0.14 * _n_coast.get_noise_2d(c.x * 1.4, c.y * 1.4)
	var db := angle_difference(theta, BAY_ANGLE)
	r -= 15.0 * exp(-pow(db / 0.3, 2.0))
	r += 7.0 * exp(-pow((db - 0.55) / 0.11, 2.0)) + 6.0 * exp(-pow((db + 0.58) / 0.1, 2.0))
	return r


func reef_width(theta: float, z: float) -> float:
	var north := clampf((-z - 10.0) / 50.0, 0.0, 1.0)
	var w := 34.0 + 14.0 * _n_coast.get_noise_2d(cos(theta) * 3.0 + 9.0, sin(theta) * 3.0)
	return lerpf(w, 5.0, north)


## Smooth terrain height (m) at world (x, z), and the signed coast distance.
func height(x: float, z: float) -> Vector2:
	var p := Vector2(x, z)
	var th := atan2(z, x)
	var s := p.length() - coast_radius(th)
	var north := clampf((-z - 22.0) / 55.0, 0.0, 1.0)
	var h := 0.0
	if s < 0.0:
		var t := -s
		h = 0.3 + 1.5 * smoothstep(0.0, 22.0, t)
		var hills := smoothstep(14.0, 42.0, t) * (2.0 + 5.5 * (_n_hill.get_noise_2d(x / 70.0, z / 70.0) * 0.5 + 0.5))
		var ridge := _n_ridge.get_noise_2d(x / 30.0, z / 30.0) * 0.5 + 0.5
		var d1 := p.distance_to(P1)
		var f1 := maxf(0.0, 1.0 - d1 / 84.0)
		var ang := atan2(p.y - P1.y, p.x - P1.x)
		var radial := _n_ridge.get_noise_2d(cos(ang) * 2.2 + d1 / 40.0, sin(ang) * 2.2) * 0.5 + 0.5
		var m1 := (38.0 * pow(f1, 2.1) + 16.0 * pow(f1, 0.9)) * (0.72 + 0.42 * radial * smoothstep(0.0, 0.5, f1) + 0.12 * ridge)
		var m2 := 21.0 * pow(maxf(0.0, 1.0 - p.distance_to(P2) / 46.0), 1.3) * (0.85 + 0.25 * ridge)
		var m3 := 15.0 * pow(maxf(0.0, 1.0 - p.distance_to(P3) / 38.0), 1.2)
		var m := maxf(m1, maxf(m2, m3))
		var inland := smoothstep(0.0, lerpf(42.0, 9.0, north), t)
		var plateau := 11.0 * north * smoothstep(0.0, 6.0, t) * (0.8 + 0.4 * ridge)
		h += hills * (1.0 - north * 0.5) + maxf(m * inland, plateau + m * 0.6)
		h += 0.5 * _n_detail.get_noise_2d(x / 9.0, z / 9.0) * smoothstep(8.0, 20.0, t)
		if h > 46.0:
			h = 46.0 + (h - 46.0) * 0.35
		# a flat patch of beach for the wreck site and the companion
		var wd := p.distance_to(_wreck)
		if wd < 7.0:
			h = lerpf(1.1, h, smoothstep(3.0, 7.0, wd))
	else:
		var rw := reef_width(th, z)
		if s < rw:
			var f := s / rw
			h = lerpf(0.25, -1.75, smoothstep(0.0, 0.42, f)) + 1.15 * exp(-pow((f - 0.9) / 0.07, 2.0))
			h += 0.28 * _n_detail.get_noise_2d(x / 6.0, z / 6.0) * smoothstep(0.05, 0.3, f)
		else:
			h = lerpf(-1.55, -10.5, smoothstep(rw, rw + 16.0, s))
	return Vector2(h, s)


# ------------------------------------------------------------ build

func generate() -> TerrainData:
	var t0 := Time.get_ticks_msec()
	_heights()
	var t1 := Time.get_ticks_msec()
	_fill()
	var t2 := Time.get_ticks_msec()
	_features()
	print("Island: heights %d ms, fill %d ms, features %d ms" % [t1 - t0, t2 - t1, Time.get_ticks_msec() - t2])
	return data


func _heights() -> void:
	var nx := TerrainData.NX
	var nz := TerrainData.NZ
	var slabs := []
	var rows := 16
	for i in range(0, nx, rows):
		slabs.append({"x0": i, "x1": mini(i + rows, nx)})
	var task := WorkerThreadPool.add_group_task(func(j: int) -> void: _height_slab(slabs[j]), slabs.size())
	WorkerThreadPool.wait_for_group_task_completion(task)
	data.heights = PackedFloat32Array()
	var coast := PackedFloat32Array()
	for sl in slabs:
		data.heights.append_array(sl["h"])
		coast.append_array(sl["s"])
	data.set_meta("coast", coast)


func _height_slab(sl: Dictionary) -> void:
	var nz := TerrainData.NZ
	var hs := PackedFloat32Array()
	var ss := PackedFloat32Array()
	hs.resize((sl["x1"] - sl["x0"]) * nz)
	ss.resize(hs.size())
	var i := 0
	for x in range(sl["x0"], sl["x1"]):
		var wx := TerrainData.ORIGIN.x + (x + 0.5) * TerrainData.VS
		for z in nz:
			var wz := TerrainData.ORIGIN.z + (z + 0.5) * TerrainData.VS
			var r := height(wx, wz)
			hs[i] = r.x
			ss[i] = r.y
			i += 1
	sl["h"] = hs
	sl["s"] = ss


## Surface material of a column from height, slope and coast distance.
func _surface_mat(x: int, z: int, h: float, slope: float, s: float) -> int:
	var wx := TerrainData.ORIGIN.x + (x + 0.5) * TerrainData.VS
	var wz := TerrainData.ORIGIN.z + (z + 0.5) * TerrainData.VS
	var n := _n_mat.get_noise_2d(wx / 7.0, wz / 7.0)
	if h < -0.15:
		return TerrainData.ROCK if slope > 0.9 + 0.3 * n else TerrainData.SAND
	if slope > 1.35 + 0.35 * n:
		return TerrainData.BASALT if (slope > 1.9 or (h > 8.0 and wz < -40.0)) else TerrainData.ROCK
	if slope > 0.95 + 0.3 * n or (h > 38.0 and slope > 0.45):
		return TerrainData.ROCK
	if h < 2.3 + 0.9 * n and s > -32.0:
		return TerrainData.SAND
	if h > 40.0 and n > 0.2:
		return TerrainData.GRAVEL
	return TerrainData.GRASS


func _fill() -> void:
	# one task per chunk column (32 x 32 columns, full height): its five
	# chunks are one contiguous block of the chunk-major volume
	var jobs := []
	for cx in TerrainData.CX:
		for cz in TerrainData.CZ:
			jobs.append({"cx": cx, "cz": cz})
	var task := WorkerThreadPool.add_group_task(func(j: int) -> void: _fill_block(jobs[j]), jobs.size())
	WorkerThreadPool.wait_for_group_task_completion(task)
	data.mat = PackedByteArray()
	data.tops = PackedInt32Array()
	data.tops.resize(TerrainData.NX * TerrainData.NZ)
	data.surface = PackedByteArray()
	data.surface.resize(TerrainData.NX * TerrainData.NZ)
	for jb in jobs:
		data.mat.append_array(jb["m"])
		var t: PackedInt32Array = jb["t"]
		var sm: PackedByteArray = jb["sm"]
		var i := 0
		for lx in TerrainData.CHUNK:
			var row: int = (jb["cx"] * TerrainData.CHUNK + lx) * TerrainData.NZ + jb["cz"] * TerrainData.CHUNK
			for lz in TerrainData.CHUNK:
				data.tops[row + lz] = t[i]
				data.surface[row + lz] = sm[i]
				i += 1


func _fill_block(jb: Dictionary) -> void:
	var nz := TerrainData.NZ
	var ny := TerrainData.NY
	var nx := TerrainData.NX
	var vs := TerrainData.VS
	var hs := data.heights
	var coast: PackedFloat32Array = data.get_meta("coast")
	var m := PackedByteArray()
	m.resize(TerrainData.CY * TerrainData.CS3)
	var tops := PackedInt32Array()
	tops.resize(TerrainData.CHUNK * TerrainData.CHUNK)
	var sm := PackedByteArray()
	sm.resize(tops.size())
	var ci := 0
	for lx in TerrainData.CHUNK:
		var x: int = jb["cx"] * TerrainData.CHUNK + lx
		var xa := maxi(x - 1, 0)
		var xb := mini(x + 1, nx - 1)
		for lz in TerrainData.CHUNK:
			var z: int = jb["cz"] * TerrainData.CHUNK + lz
			var h := hs[x * nz + z]
			var za := maxi(z - 1, 0)
			var zb := mini(z + 1, nz - 1)
			var gx := (hs[xb * nz + z] - hs[xa * nz + z]) / ((xb - xa) * vs)
			var gz := (hs[x * nz + zb] - hs[x * nz + za]) / ((zb - za) * vs)
			var slope := sqrt(gx * gx + gz * gz)
			var surf := _surface_mat(x, z, h, slope, coast[x * nz + z])
			var n := clampi(roundi((h - TerrainData.ORIGIN.y) / vs), 3, ny - 2)
			var top := n - 1
			var col_off := ((lx << 5) + lz) << 5
			var sub := TerrainData.ROCK if surf != TerrainData.BASALT else TerrainData.BASALT
			for y in n:
				var depth := top - y
				var c := sub
				if surf == TerrainData.SAND:
					if depth < 4:
						c = TerrainData.SAND
				elif surf == TerrainData.GRASS:
					if depth == 0:
						c = TerrainData.GRASS
					elif depth < 4:
						c = TerrainData.DIRT
				elif surf == TerrainData.GRAVEL:
					if depth < 2:
						c = TerrainData.GRAVEL
				m[((y >> 5) << 15) + col_off + (y & 31)] = c
			tops[ci] = top
			sm[ci] = surf
			ci += 1
	jb["m"] = m
	jb["t"] = tops
	jb["sm"] = sm


# ------------------------------------------------------------ features

func _world_cell(p: Vector3) -> Vector3i:
	return TerrainData.world_to_cell(p)


func _put(x: int, y: int, z: int, m: int) -> void:
	if not TerrainData.inside(x, y, z):
		return
	data.mat[TerrainData.idx(x, y, z)] = m
	var c := x * TerrainData.NZ + z
	if m != TerrainData.AIR and y > data.tops[c]:
		data.tops[c] = y
		data.surface[c] = m


## A noisy ellipsoid of material `m` (world centre / radii in metres).
func blob(center: Vector3, radii: Vector3, m: int, rough := 0.25, alt := -1, alt_share := 0.0) -> void:
	var lo := _world_cell(center - radii * (1.0 + rough))
	var hi := _world_cell(center + radii * (1.0 + rough))
	var seed_off := _rng.randf() * 100.0
	for x in range(lo.x, hi.x + 1):
		for z in range(lo.z, hi.z + 1):
			for y in range(lo.y, hi.y + 1):
				var p := TerrainData.cell_min(x, y, z) + Vector3.ONE * TerrainData.VS * 0.5
				var q := (p - center) / radii
				var d := q.length()
				var n := _n_detail.get_noise_3d(p.x * 0.45 + seed_off, p.y * 0.45, p.z * 0.45)
				if d < 1.0 + rough * n:
					var mm := m
					if alt >= 0 and _n_mat.get_noise_3d(p.x * 0.9, p.y * 0.9 + seed_off, p.z * 0.9) > 1.0 - alt_share * 2.0:
						mm = alt
					_put(x, y, z, mm)


## Carve a sphere of air, keeping a flat floor below floor_y (world).
func carve(center: Vector3, r: float, floor_y: float) -> void:
	var lo := _world_cell(center - Vector3.ONE * (r + 1.0))
	var hi := _world_cell(center + Vector3.ONE * (r + 1.0))
	for x in range(lo.x, hi.x + 1):
		for z in range(lo.z, hi.z + 1):
			for y in range(lo.y, hi.y + 1):
				var p := TerrainData.cell_min(x, y, z) + Vector3.ONE * TerrainData.VS * 0.5
				if p.y < floor_y:
					continue
				var q := p - center
				q.y *= 1.35
				var n := _n_detail.get_noise_3d(p.x * 0.6, p.y * 0.6, p.z * 0.6)
				if q.length() < r * (1.0 + 0.18 * n) and TerrainData.inside(x, y, z):
					data.mat[TerrainData.idx(x, y, z)] = TerrainData.AIR
					data.full_chunks[Vector3i(x / TerrainData.CHUNK, y / TerrainData.CHUNK, z / TerrainData.CHUNK)] = true


## Point on the coast at angle theta, `inland` metres from the waterline.
func coast_point(theta: float, inland: float) -> Vector3:
	var r := coast_radius(theta) - inland
	var x := cos(theta) * r
	var z := sin(theta) * r
	return Vector3(x, height(x, z).x, z)


func _features() -> void:
	# Starting beach in the bay, facing the sea (south).
	var start := coast_point(BAY_ANGLE, 11.0)
	features["start"] = start
	features["start_look"] = coast_point(BAY_ANGLE + 0.05, -40.0)

	# Headlands framing the bay.
	for side in [-1.0, 1.0]:
		var hp := coast_point(BAY_ANGLE + side * 0.58, -1.0)
		blob(hp + Vector3(0, 0.5, 0), Vector3(8.0, 5.5, 6.5), TerrainData.ROCK, 0.35, TerrainData.BASALT, 0.35)
		blob(hp + Vector3(side * 5.0, 2.5, -4.0), Vector3(5.0, 6.0, 5.0), TerrainData.BASALT, 0.3)
		for k in 5:
			var rp := hp + Vector3(_rng.randf_range(-9, 9), 0, _rng.randf_range(2, 12))
			rp.y = height(rp.x, rp.z).x
			blob(rp, Vector3.ONE * _rng.randf_range(0.8, 1.8), TerrainData.BASALT, 0.3)

	# Sea stacks off the north-east.
	for k in 3:
		var th := -0.75 + k * 0.22
		var bp := coast_point(th, -(reef_width(th, sin(th) * 100.0) + 18.0 + k * 6.0))
		var hgt := 17.0 - k * 4.5
		var r0 := 3.8 - k * 0.6
		var y := -10.0
		while y < hgt:
			var f := (y + 10.0) / (hgt + 10.0)
			var rr := r0 * (1.15 - 0.45 * f)
			blob(Vector3(bp.x, y, bp.z) + Vector3(sin(y * 0.3) * 0.6, 0, cos(y * 0.25) * 0.6), Vector3(rr, 1.6, rr), TerrainData.BASALT, 0.3, TerrainData.ROCK, 0.25)
			y += 1.5
		blob(Vector3(bp.x, hgt, bp.z), Vector3(r0 * 0.7, 1.0, r0 * 0.7), TerrainData.GRASS, 0.2)
		features["stack_%d" % k] = Vector3(bp.x, hgt, bp.z)

	# Boulders: along the shore and in the forest.
	for k in 26:
		var th := _rng.randf() * TAU
		if absf(angle_difference(th, BAY_ANGLE)) < 0.32:
			continue
		var bp := coast_point(th, _rng.randf_range(-3.0, 7.0))
		blob(bp, Vector3(1.0, 0.75, 1.0) * _rng.randf_range(0.9, 2.2), TerrainData.BASALT if _rng.randf() < 0.6 else TerrainData.ROCK, 0.3)
	for k in 40:
		var bp := Vector3(_rng.randf_range(-90, 90), 0, _rng.randf_range(-80, 80))
		var hs := height(bp.x, bp.z)
		if hs.y > -18.0 or hs.x > 30.0:
			continue
		bp.y = hs.x - 0.3
		blob(bp, Vector3(1.0, 0.8, 1.1) * _rng.randf_range(0.8, 2.0), TerrainData.ROCK, 0.3)

	# Coral heads in the lagoon.
	var corals := [TerrainData.CORAL_PINK, TerrainData.CORAL_ORANGE, TerrainData.CORAL_PURPLE]
	var placed := 0
	var tries := 0
	while placed < 170 and tries < 3000:
		tries += 1
		var th := _rng.randf() * TAU
		var z0 := sin(th) * 90.0
		var rw := reef_width(th, z0)
		if rw < 12.0:
			continue
		var cp := coast_point(th, -rw * _rng.randf_range(0.18, 0.85))
		if cp.y > -0.9:
			continue
		var c: int = corals[_rng.randi() % 3]
		var r := _rng.randf_range(0.5, 1.3)
		blob(cp + Vector3(0, r * 0.3, 0), Vector3(r, r * 0.8, r), c, 0.45, corals[(_rng.randi() + 1) % 3], 0.25)
		placed += 1

	_cave()
	_summit()


func _cave() -> void:
	# Walk from the peak towards the south-west until the slope is ~13 m high.
	var dir := Vector2(-0.72, 0.69).normalized()
	var p := P1
	var h := height(p.x, p.y).x
	for i in 200:
		p += dir
		h = height(p.x, p.y).x
		if h < 13.0:
			break
	var entrance := Vector3(p.x, h, p.y)
	features["cave"] = entrance
	# just outside, sheltered by the slope: where someone once made camp
	var cp := entrance + Vector3(dir.x, 0, dir.y) * 6.0 + Vector3(dir.y, 0, -dir.x) * 4.0
	cp.y = height(cp.x, cp.z).x
	features["camp"] = cp
	var floor_y := h - 0.1
	var inward := Vector3(-dir.x, 0.0, -dir.y)
	var steps := 16
	for i in steps:
		var f := float(i) / float(steps - 1)
		var c := entrance + inward * (f * 15.0 - 3.0) + Vector3(0, 1.9 + f * 0.6, 0)
		carve(c, lerpf(2.2, 3.0, f), floor_y + f * 0.4)
	var chamber := entrance + inward * 17.0 + Vector3(0, 2.6, 0)
	carve(chamber, 4.8, floor_y + 0.5)
	carve(chamber + Vector3(inward.z, 0.4, -inward.x) * 3.0, 3.4, floor_y + 0.5)
	features["cave_chamber"] = Vector3(chamber.x, floor_y + 0.5, chamber.z)
	# Exposed ore seams in the chamber walls.
	var lo := _world_cell(chamber - Vector3.ONE * 8.0)
	var hi := _world_cell(chamber + Vector3.ONE * 8.0)
	for x in range(lo.x, hi.x + 1):
		for z in range(lo.z, hi.z + 1):
			for y in range(lo.y, hi.y + 1):
				if data.get_m(x, y, z) != TerrainData.ROCK and data.get_m(x, y, z) != TerrainData.DIRT:
					continue
				var w := TerrainData.cell_min(x, y, z)
				var n := _n_mat.get_noise_3d(w.x * 0.5, w.y * 1.4, w.z * 0.5)
				if n > 0.42:
					_put(x, y, z, TerrainData.COAL)
				elif n < -0.5:
					_put(x, y, z, TerrainData.IRON)
	# A coal seam visible on the outside slope near the entrance as well.
	for k in 4:
		var sp := entrance + Vector3(dir.x, 0, dir.y) * 1.0 + Vector3(-inward.z, 0, inward.x) * (4.5 + k * 1.2) + Vector3(0, 1.0 + k * 0.3, 0)
		blob(sp, Vector3(1.1, 0.5, 1.1), TerrainData.COAL, 0.3, TerrainData.ROCK, 0.3)


func _summit() -> void:
	# Highest column near the peak: the viewpoint.
	var best := Vector3(P1.x, -100.0, P1.y)
	for i in 400:
		var q := P1 + Vector2(_rng.randf_range(-30, 30), _rng.randf_range(-30, 30))
		var h := height(q.x, q.y).x
		if h > best.y:
			best = Vector3(q.x, h, q.y)
	features["summit"] = best
	# A small cairn of stones on the summit: somebody stood here before.
	var b := best + Vector3(1.5, 0, 1.0)
	b.y = height(b.x, b.z).x
	blob(b + Vector3(0, 0.25, 0), Vector3(0.75, 0.5, 0.75), TerrainData.GRAVEL, 0.15)
	blob(b + Vector3(0, 0.8, 0), Vector3(0.5, 0.4, 0.5), TerrainData.ROCK, 0.1)
	blob(b + Vector3(0, 1.2, 0), Vector3(0.3, 0.3, 0.3), TerrainData.BASALT, 0.05)
