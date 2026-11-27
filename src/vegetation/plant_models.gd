class_name PlantModels
extends RefCounted
## Voxel vegetation built from code (no art files): coconut palms, tamanu
## trees, pandanus, shrubs (plain, hibiscus, tiare), ferns, grass tufts and
## the small pickups (stones, fallen coconuts, driftwood). Every builder
## returns mesh arrays (thread-safe) for a model standing on y = 0.
## Material ids in the voxels: 1 rigid (trunks, stones), 2 leaf (flutters,
## back-lit), 3 flower.

const VS := 0.125
const RIGID := 1
const LEAF := 2
const FLOWER := 3

const TRUNK := Color(0.53, 0.45, 0.36)
const TRUNK_DARK := Color(0.4, 0.33, 0.26)


## Returns {"arrays": Array, "info": Dictionary} for kind + variant.
static func build(kind: String, variant: int) -> Dictionary:
	var seed_v := hash(kind) + variant * 7919
	match kind:
		"palm":
			return _palm(seed_v, variant)
		"tamanu":
			return _tamanu(seed_v, variant)
		"pandanus":
			return _pandanus(seed_v)
		"shrub":
			return _shrub(seed_v, "")
		"hibiscus":
			return _shrub(seed_v, "hibiscus")
		"tiare":
			return _shrub(seed_v, "tiare")
		"fern":
			return _fern(seed_v)
		"grass":
			return _grass(seed_v, variant)
		"stone":
			return _stone(seed_v)
		"coconut":
			return _coconut(seed_v)
		"driftwood":
			return _driftwood(seed_v)
	return {}


## LOD0 at full resolution plus coarser LODs (voxels 2x and 4x larger).
static func _done(s: Sculpt, info: Dictionary) -> Dictionary:
	var lods := [s.arrays()]
	var g := s.g
	for i in 3:
		g = VoxelMesher.downsample(g, 2)
		lods.append(VoxelMesher.build_arrays(g))
	return {"arrays": lods[0], "lods": lods, "info": info, "voxel": s.vs}


# ------------------------------------------------------------ palm

static func _palm(seed_v: int, variant: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var h := rng.randf_range(7.0, 10.5)
	var lean := rng.randf_range(0.8, 2.6) if variant % 3 != 2 else rng.randf_range(2.8, 3.8)
	var lf := rng.randf_range(3.4, 4.2)
	var s := Sculpt.new(Vector3(-lf - 1.5, 0, -lf - 1.5), Vector3(lean + lf + 1.5, h + 2.0, lf + 1.5), VS, seed_v)
	# trunk: a gentle curve, rings, a flared base
	var steps := int(h / (VS * 0.5))
	var top := Vector3.ZERO
	for i in steps + 1:
		var t := float(i) / steps
		var p := Vector3(lean * pow(t, 1.7), h * t, sin(t * 5.0 + variant) * 0.12 * t)
		var r := lerpf(0.25, 0.16, t) + 0.14 * (1.0 - smoothstep(0.0, 0.06, t))
		var ring := int(p.y / VS) % 3 == 0
		s.ball(p, Vector3.ONE * r, RIGID, TRUNK_DARK if ring else TRUNK, 0.07)
		top = p
	var crown := top + Vector3(0, 0.12, 0)
	s.ball(crown, Vector3(0.3, 0.26, 0.3), RIGID, Color(0.45, 0.42, 0.24), 0.08)
	# coconuts under the crown
	var nuts := rng.randi_range(3, 7)
	for i in nuts:
		var a := rng.randf() * TAU
		var np := crown + Vector3(cos(a) * 0.3, -0.32 - rng.randf() * 0.15, sin(a) * 0.3)
		var green := rng.randf() < 0.6
		s.ball(np, Vector3.ONE * 0.16, RIGID, Color(0.42, 0.52, 0.14) if green else Color(0.5, 0.34, 0.16), 0.06)
	# fronds
	var n := rng.randi_range(11, 14)
	for i in n:
		var a := float(i) / n * TAU + rng.randf_range(-0.2, 0.2)
		var old := rng.randf() < 0.22
		var e0 := rng.randf_range(-0.05, 0.55) if not old else rng.randf_range(-0.9, -0.4)
		var droop := rng.randf_range(0.13, 0.22) if not old else 0.08
		var l := lf * rng.randf_range(0.85, 1.05) * (0.8 if old else 1.0)
		var d := Vector3(cos(a), 0, sin(a))
		var side := d.cross(Vector3.UP).normalized()
		var base_col := Color(0.24, 0.5, 0.11).lerp(Color(0.36, 0.6, 0.15), rng.randf())
		if old:
			base_col = Color(0.62, 0.5, 0.22).lerp(Color(0.5, 0.38, 0.18), rng.randf())
		var k := 0
		var fs := int(l / (VS * 0.6))
		for j in fs + 1:
			var t := float(j) / fs
			var dist := t * l
			var p := crown + d * dist * cos(e0) + Vector3(0, dist * sin(e0) - droop * dist * dist, 0)
			s.put(p, LEAF, Color(0.62, 0.6, 0.28) if not old else base_col.darkened(0.15))
			k += 1
			if t < 0.06 or k % 3 == 2:
				continue
			var lw := 1.0 * pow(sin(PI * minf(t * 1.1, 1.0)), 0.6) * rng.randf_range(0.85, 1.1)
			var tip_col := base_col.lerp(Color(0.55, 0.62, 0.2), 0.35)
			for sd in [-1.0, 1.0]:
				var end: Vector3 = p + side * sd * lw + Vector3(0, -0.45 * lw, 0) + d * 0.2 * lw
				var m := int(lw / (VS * 0.7)) + 1
				for q in m + 1:
					var u := float(q) / m
					s.put(p.lerp(end, u), LEAF, base_col.lerp(tip_col, u).darkened(s.rng.randf() * 0.08))
	return _done(s, {"crown": crown, "height": h, "lean": lean})


# ------------------------------------------------------------ tamanu

static func _tamanu(seed_v: int, variant: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var h := rng.randf_range(6.5, 8.5)
	var s := Sculpt.new(Vector3(-5.5, 0, -5.5), Vector3(5.5, h + 3.5, 5.5), VS, seed_v)
	var bark := Color(0.38, 0.32, 0.27)
	var fork := Vector3(rng.randf_range(-0.3, 0.3), h * 0.42, rng.randf_range(-0.3, 0.3))
	s.line(Vector3.ZERO, fork, 0.32, RIGID, bark, 0.1)
	# buttress roots
	for i in 4:
		var a := i * TAU / 4 + rng.randf() * 0.5
		s.line(Vector3(cos(a) * 1.0, 0.0, sin(a) * 1.0), Vector3(0, 0.9, 0), 0.16, RIGID, bark.darkened(0.1))
	var leaf_a := Color(0.13, 0.38, 0.1)
	var leaf_b := Color(0.25, 0.52, 0.14)
	var nb := rng.randi_range(3, 5)
	for i in nb:
		var a := float(i) / nb * TAU + rng.randf_range(-0.3, 0.3)
		var out := rng.randf_range(1.6, 2.8)
		var tip := Vector3(cos(a) * out, h * rng.randf_range(0.72, 0.9), sin(a) * out)
		s.line(fork, tip, 0.17, RIGID, bark, 0.1)
		s.ball(tip + Vector3(0, 0.6, 0), Vector3(rng.randf_range(1.6, 2.3), rng.randf_range(1.0, 1.4), rng.randf_range(1.6, 2.3)), LEAF, leaf_a, 0.12, 0.0, leaf_b)
	s.ball(Vector3(fork.x, h + 0.4, fork.z), Vector3(2.4, 1.3, 2.4), LEAF, leaf_b, 0.12, 0.0, leaf_a)
	return _done(s, {"height": h})


# ------------------------------------------------------------ pandanus

static func _pandanus(seed_v: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var s := Sculpt.new(Vector3(-3.5, 0, -3.5), Vector3(3.5, 6.5, 3.5), VS, seed_v)
	var bark := Color(0.5, 0.44, 0.36)
	var base := Vector3(0, 1.0, 0)
	# stilt roots
	for i in 6:
		var a := i * TAU / 6 + rng.randf() * 0.4
		s.line(Vector3(cos(a) * 0.75, 0, sin(a) * 0.75), base + Vector3(0, 0.3, 0), 0.06, RIGID, bark.darkened(0.15))
	var lean := Vector3(rng.randf_range(-0.6, 0.6), 0, rng.randf_range(-0.6, 0.6))
	var fork := base + Vector3(0, 2.0, 0) + lean
	s.line(base, fork, 0.14, RIGID, bark)
	for i in rng.randi_range(2, 3):
		var a := rng.randf() * TAU
		var tip := fork + Vector3(cos(a) * 1.0, rng.randf_range(0.8, 1.5), sin(a) * 1.0)
		s.line(fork, tip, 0.1, RIGID, bark)
		# spiky rosette of long leaves
		for k in 16:
			var la := k * TAU / 16 + rng.randf() * 0.3
			var up := rng.randf_range(-0.3, 0.9)
			var ll := rng.randf_range(1.1, 1.7)
			var d := Vector3(cos(la), 0, sin(la))
			var col := Color(0.3, 0.5, 0.18).lerp(Color(0.45, 0.58, 0.22), rng.randf())
			var pts := int(ll / (VS * 0.6))
			for j in pts + 1:
				var t := float(j) / pts
				var p := tip + d * ll * t + Vector3(0, up * ll * t - 0.6 * t * t * ll, 0)
				s.put(p, LEAF, col)
				if t < 0.6:
					s.put(p + Vector3(0, -VS, 0), LEAF, col.darkened(0.1))
	return _done(s, {})


# ------------------------------------------------------------ shrubs

static func _shrub(seed_v: int, flowers: String) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var s := Sculpt.new(Vector3(-1.2, 0, -1.2), Vector3(1.2, 1.7, 1.2), VS, seed_v)
	var la := Color(0.16, 0.42, 0.1) if flowers != "tiare" else Color(0.14, 0.36, 0.12)
	var lb := Color(0.3, 0.56, 0.15)
	var balls := []
	for i in rng.randi_range(3, 5):
		var a := rng.randf() * TAU
		var r := rng.randf_range(0.0, 0.45)
		var c := Vector3(cos(a) * r, rng.randf_range(0.45, 0.85), sin(a) * r)
		var rad := Vector3(rng.randf_range(0.45, 0.7), rng.randf_range(0.38, 0.55), rng.randf_range(0.45, 0.7))
		s.ball(c, rad, LEAF, la, 0.12, 0.35, lb)
		balls.append([c, rad])
	s.line(Vector3.ZERO, Vector3(0, 0.5, 0), 0.0, RIGID, TRUNK_DARK)
	if flowers != "":
		var count := 16 if flowers == "hibiscus" else 30
		for i in count:
			var b: Array = balls[rng.randi() % balls.size()]
			var dir := Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.2, 1), rng.randf_range(-1, 1)).normalized()
			var p: Vector3 = b[0] + dir * b[1] * 1.02
			if flowers == "hibiscus":
				var red := Color(0.86, 0.12, 0.16) if rng.randf() < 0.75 else Color(0.95, 0.45, 0.2)
				s.ball(p, Vector3.ONE * 0.11, FLOWER, red, 0.1)
				s.put(p + dir * 0.1, FLOWER, Color(0.98, 0.85, 0.3))
			else:
				s.put(p, FLOWER, Color(0.97, 0.96, 0.9))
				s.put(p + Vector3(VS, 0, 0), FLOWER, Color(0.97, 0.96, 0.9))
				s.put(p + dir * 0.08, FLOWER, Color(0.98, 0.9, 0.5))
	return _done(s, {})


static func _fern(seed_v: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var s := Sculpt.new(Vector3(-1.2, 0, -1.2), Vector3(1.2, 1.1, 1.2), VS, seed_v)
	for i in 9:
		var a := i * TAU / 9 + rng.randf() * 0.4
		var d := Vector3(cos(a), 0, sin(a))
		var side := d.cross(Vector3.UP)
		var l := rng.randf_range(0.8, 1.1)
		var col := Color(0.2, 0.5, 0.12).lerp(Color(0.34, 0.62, 0.16), rng.randf())
		var n := int(l / (VS * 0.6))
		for j in n + 1:
			var t := float(j) / n
			var p := d * l * t + Vector3(0, 0.1 + 0.9 * l * t - 0.95 * l * t * t, 0)
			s.put(p, LEAF, col)
			if j % 2 == 0 and t > 0.15:
				var w := 0.22 * sin(PI * t)
				s.put(p + side * w, LEAF, col.lightened(0.05))
				s.put(p - side * w, LEAF, col.lightened(0.05))
				s.put(p + side * w * 0.5, LEAF, col)
				s.put(p - side * w * 0.5, LEAF, col)
	return _done(s, {})


static func _grass(seed_v: int, variant: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var s := Sculpt.new(Vector3(-0.6, 0, -0.6), Vector3(0.6, 0.9, 0.6), VS, seed_v)
	var dry := variant % 2 == 1
	for i in rng.randi_range(12, 18):
		var a := rng.randf() * TAU
		var l := rng.randf_range(0.35, 0.8)
		var lean := rng.randf_range(0.1, 0.4)
		var col := Color(0.32, 0.58, 0.16).lerp(Color(0.55, 0.62, 0.25), rng.randf() * (1.0 if dry else 0.3))
		var b := Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.0, 0.15)
		var n := int(l / (VS * 0.5))
		for j in n + 1:
			var t := float(j) / n
			s.put(b + Vector3(cos(a), 0, sin(a)) * lean * t * t + Vector3(0, l * t, 0), LEAF, col.lightened(t * 0.15))
	return _done(s, {})


# ------------------------------------------------------------ pickups

static func _stone(seed_v: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var s := Sculpt.new(Vector3(-0.3, 0, -0.3), Vector3(0.3, 0.3, 0.3), 0.0625, seed_v)
	var c := Color(0.5, 0.48, 0.45) if rng.randf() < 0.5 else Color(0.32, 0.31, 0.31)
	s.ball(Vector3(0, 0.1, 0), Vector3(rng.randf_range(0.14, 0.2), 0.1, rng.randf_range(0.12, 0.18)), RIGID, c, 0.1)
	return _done(s, {})


static func _coconut(seed_v: int) -> Dictionary:
	var s := Sculpt.new(Vector3(-0.3, 0, -0.3), Vector3(0.3, 0.35, 0.3), 0.0625, seed_v)
	s.ball(Vector3(0, 0.15, 0), Vector3(0.17, 0.15, 0.15), RIGID, Color(0.48, 0.32, 0.17), 0.1)
	s.put(Vector3(0.16, 0.18, 0), RIGID, Color(0.3, 0.2, 0.1))
	return _done(s, {})


static func _driftwood(seed_v: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var s := Sculpt.new(Vector3(-0.9, 0, -0.3), Vector3(0.9, 0.3, 0.3), 0.0625, seed_v)
	var c := Color(0.72, 0.66, 0.58)
	s.line(Vector3(-0.75, 0.07, 0.0), Vector3(0.75, 0.07, rng.randf_range(-0.1, 0.1)), 0.06, RIGID, c, 0.1)
	s.line(Vector3(0.2, 0.07, 0.0), Vector3(0.45, 0.07, 0.22), 0.0, RIGID, c.darkened(0.1))
	return _done(s, {})
