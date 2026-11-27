class_name Wreckage
extends Node3D
## Voxel set dressing that tells the story without words: the debris the
## castaways clung to (a splintered piece of painted hull, loose planks, a
## broken life ring, a torn sail, tangled rope, a jerry can, a split crate)
## and, further inland, the remains of somebody else's camp (a cold fire pit
## and a collapsed lean-to). Nothing here is big enough to sail away on.

const VS := 0.0625
const RIGID := 1
const SOFT := 3

var _mat: ShaderMaterial
## Where the companion leans (set by build()).
var companion_spot := Transform3D()
var bodies := []


func build(terrain_data: TerrainData, features: Dictionary) -> void:
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://src/voxel/voxel_model.gdshader")
	_mat.set_shader_parameter("bevel", 0.25)
	var s: Vector3 = features["start"]
	var g := func(x: float, z: float) -> Vector3: return Vector3(s.x + x, terrain_data.ground_y(s.x + x, s.z + z), s.z + z)
	# the hull piece the companion leans on
	var hull_at: Vector3 = g.call(4.2, 3.6)
	_place(_hull(), hull_at, -0.5, Vector3(0.0, 0.0, 0.16), true)
	var cpos: Vector3 = hull_at + Basis(Vector3.UP, -0.5) * Vector3(0.0, 0.0, 0.62)
	cpos.y = terrain_data.ground_y(cpos.x, cpos.z)
	companion_spot = Transform3D(Basis(Vector3.UP, -0.5 - 0.25), cpos)
	# planks strewn from the waterline up the beach
	var rng := RandomNumberGenerator.new()
	rng.seed = 31
	var planks := [Vector2(-1.5, 4.0), Vector2(1.2, 6.5), Vector2(-3.8, 7.2), Vector2(6.5, 6.0), Vector2(-0.4, 9.6), Vector2(3.0, 10.5), Vector2(-6.5, 3.2)]
	for i in planks.size():
		var p: Vector3 = g.call(planks[i].x, planks[i].y)
		_place(_plank(rng.randi(), rng.randf_range(1.3, 2.4), i % 3 == 0), p, rng.randf() * TAU, Vector3(rng.randf_range(-0.08, 0.08), 0, rng.randf_range(-0.08, 0.08)))
	_place(_life_ring(), g.call(-2.2, 2.4), 0.6, Vector3(0.12, 0, 0.05))
	_place(_sail(), g.call(1.8, 3.0), 0.9, Vector3.ZERO)
	_place(_rope(7), g.call(-0.8, 1.2), 0.2, Vector3.ZERO)
	_place(_rope(11), g.call(5.5, 2.0), 1.3, Vector3.ZERO)
	_place(_jerry_can(), g.call(-4.8, 5.5), 2.2, Vector3(0.0, 0.0, 1.35))
	_place(_crate(), g.call(7.6, 4.2), 0.4, Vector3(0.25, 0.0, 0.0))
	_place(_foam_block(), g.call(-3.0, 9.0), 1.0, Vector3(0.1, 0.0, 0.0))
	# the camp of whoever was here before
	if features.has("camp"):
		var c: Vector3 = features["camp"]
		var cg := Vector3(c.x, terrain_data.ground_y(c.x, c.z), c.z)
		_place(_fire_pit(), cg, 0.3, Vector3.ZERO)
		var off := Vector3(2.2, 0, -1.4)
		_place(_lean_to(), Vector3(c.x + off.x, terrain_data.ground_y(c.x + off.x, c.z + off.z), c.z + off.z), 2.4, Vector3.ZERO)
		var tin := Vector3(c.x - 0.9, 0, c.z + 0.7)
		_place(_tin_can(), Vector3(tin.x, terrain_data.ground_y(tin.x, tin.z), tin.z), 0.0, Vector3(PI * 0.5, 0, 0.3))


func _place(arrays: Array, at: Vector3, yaw: float, tilt: Vector3, collide := false) -> MeshInstance3D:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, _mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.transform = Transform3D(Basis(Vector3.UP, yaw) * Basis.from_euler(tilt), at)
	add_child(mi)
	if collide:
		var body := StaticBody3D.new()
		body.collision_layer = 2
		body.collision_mask = 0
		var cs := CollisionShape3D.new()
		cs.shape = mesh.create_convex_shape()
		body.add_child(cs)
		mi.add_child(body)
		bodies.append(body)
	return mi


# ------------------------------------------------------------ pieces

static func _hull() -> Array:
	# a curved strip of painted carvel planking with two ribs, broken off
	var s := Sculpt.new(Vector3(-1.8, 0, -0.6), Vector3(1.8, 1.4, 0.6), VS, 5)
	var white := Color(0.88, 0.87, 0.82)
	var blue := Color(0.12, 0.3, 0.55)
	var red := Color(0.62, 0.2, 0.14)
	var wood := Color(0.55, 0.4, 0.26)
	for xi in range(-28, 29):
		var x := xi * VS
		# ragged broken ends
		var top := 1.25 - 0.35 * absf(sin(x * 2.3 + 1.0)) - (0.3 if absf(x) > 1.4 else 0.0)
		var y := 0.0
		while y < top:
			var z := -0.35 + 0.45 * pow(y / 1.25, 1.6)  # the bilge curve
			var c := white
			if y < 0.32:
				c = red
			elif y > 0.86 and y < 0.97:
				c = blue
			if int(y / 0.19) % 2 == 0:
				c = c.darkened(0.06)
			if s.rng.randf() < 0.03:
				c = wood  # paint worn through
			s.put(Vector3(x, y, z), RIGID, c)
			s.put(Vector3(x, y, z - VS), RIGID, wood.darkened(0.1))
			y += VS
	for rx in [-0.9, 0.4]:
		for yi in 20:
			var y := yi * VS
			var z := -0.35 + 0.45 * pow(y / 1.25, 1.6) - VS * 2.0
			s.box(Vector3(rx, y, z), Vector3(rx + 0.12, y, z - 0.06), RIGID, wood)
	return s.arrays(0.04)


static func _plank(seed_v: int, length: float, broken: bool) -> Array:
	var s := Sculpt.new(Vector3(-length * 0.5 - 0.1, 0, -0.2), Vector3(length * 0.5 + 0.1, 0.12, 0.2), VS, seed_v)
	var c := Color(0.62, 0.48, 0.32).lerp(Color(0.75, 0.68, 0.58), s.rng.randf())
	var w := 0.19
	var x := -length * 0.5
	while x < length * 0.5:
		var t := (x + length * 0.5) / length
		var ww := w
		if broken and t > 0.8:
			ww = w * (1.0 - (t - 0.8) * 4.0) + s.rng.randf_range(-0.04, 0.04)
		s.box(Vector3(x, 0.0, -ww * 0.5), Vector3(x, 0.06, ww * 0.5), RIGID, c, 0.05)
		x += VS
	s.put(Vector3(-length * 0.3, 0.07, 0.0), RIGID, Color(0.3, 0.28, 0.26))  # a nail
	return s.arrays(0.05)


static func _life_ring() -> Array:
	var s := Sculpt.new(Vector3(-0.5, 0, -0.5), Vector3(0.5, 0.25, 0.5), VS, 8)
	var orange := Color(0.95, 0.42, 0.1)
	var steps := 64
	for i in steps:
		var a := float(i) / steps * TAU
		if a > TAU * 0.78 and a < TAU * 0.9:
			continue  # torn open
		var band := int(float(i) / steps * 8.0) % 2 == 0
		var c := orange if band else Color(0.92, 0.9, 0.86)
		s.ball(Vector3(cos(a) * 0.32, 0.1, sin(a) * 0.32), Vector3(0.09, 0.08, 0.09), RIGID, c, 0.08)
	return s.arrays(0.03)


static func _sail() -> Array:
	var s := Sculpt.new(Vector3(-1.4, 0, -1.0), Vector3(1.4, 0.6, 1.0), VS, 12)
	var cloth := Color(0.9, 0.88, 0.8)
	for xi in range(-20, 21):
		for zi in range(-14, 15):
			var x := xi * VS
			var z := zi * VS
			var edge := 1.0 - maxf(absf(x) / 1.3, absf(z) / 0.9)
			if edge < 0.0 or (edge < 0.12 and s.rng.randf() < 0.5):
				continue  # torn, frayed edges
			if Vector2(x - 0.4, z + 0.2).length() < 0.25:
				continue  # a hole
			var y := 0.05 + 0.18 * maxf(0.0, sin(x * 2.2 + 0.6) * cos(z * 1.7)) + 0.12 * maxf(0.0, -x - 0.6)
			var c := cloth
			if absf(z - 0.45) < 0.08:
				c = Color(0.15, 0.32, 0.6)
			s.put(Vector3(x, y, z), SOFT, c.darkened(s.rng.randf() * 0.08))
	return s.arrays(0.03)


static func _rope(seed_v: int) -> Array:
	var s := Sculpt.new(Vector3(-0.8, 0, -0.8), Vector3(0.8, 0.3, 0.8), VS, seed_v)
	var c := Color(0.85, 0.72, 0.3) if seed_v % 2 == 1 else Color(0.2, 0.38, 0.7)
	var p := Vector3(0, 0.05, 0)
	for i in 160:
		var a := i * 0.21 + sin(i * 0.05) * 2.0
		var r := 0.25 + 0.25 * sin(i * 0.037 + seed_v)
		var q := Vector3(cos(a) * r, 0.04 + 0.05 * absf(sin(i * 0.11)), sin(a) * r * 0.8)
		s.line(p, q, 0.0, SOFT, c)
		p = q
	return s.arrays(0.05)


static func _jerry_can() -> Array:
	var s := Sculpt.new(Vector3(-0.3, 0, -0.2), Vector3(0.3, 0.5, 0.2), VS, 3)
	var b := Color(0.15, 0.35, 0.62)
	s.box(Vector3(-0.22, 0.0, -0.11), Vector3(0.22, 0.42, 0.11), RIGID, b, 0.04)
	s.box(Vector3(-0.08, 0.43, -0.03), Vector3(0.08, 0.48, 0.03), RIGID, b.darkened(0.2))
	s.box(Vector3(0.12, 0.43, -0.03), Vector3(0.18, 0.5, 0.03), RIGID, Color(0.85, 0.75, 0.2))
	return s.arrays(0.03)


static func _crate() -> Array:
	var s := Sculpt.new(Vector3(-0.4, 0, -0.35), Vector3(0.4, 0.55, 0.35), VS, 4)
	var w := Color(0.6, 0.47, 0.3)
	for side in [-0.3, 0.3]:
		s.box(Vector3(-0.35, 0.0, side - 0.02), Vector3(0.35, 0.45, side + 0.02), RIGID, w, 0.08)
	s.box(Vector3(-0.35, 0.0, -0.3), Vector3(0.35, 0.04, 0.3), RIGID, w.darkened(0.1))
	s.box(Vector3(-0.35, 0.0, -0.3), Vector3(-0.31, 0.3, 0.3), RIGID, w)  # one end split off
	return s.arrays(0.06)


static func _foam_block() -> Array:
	var s := Sculpt.new(Vector3(-0.5, 0, -0.3), Vector3(0.5, 0.3, 0.3), VS, 6)
	s.ball(Vector3(0, 0.12, 0), Vector3(0.45, 0.14, 0.24), RIGID, Color(0.92, 0.91, 0.86), 0.05, 0.4)
	return s.arrays(0.03)


static func _fire_pit() -> Array:
	var s := Sculpt.new(Vector3(-0.8, 0, -0.8), Vector3(0.8, 0.4, 0.8), VS, 9)
	for i in 11:
		var a := i * TAU / 11
		var c := Color(0.42, 0.4, 0.37) if i % 2 == 0 else Color(0.3, 0.29, 0.28)
		s.ball(Vector3(cos(a) * 0.55, 0.09, sin(a) * 0.55), Vector3(0.13, 0.1, 0.12), RIGID, c.darkened(0.15), 0.1)
	s.ball(Vector3(0, 0.02, 0), Vector3(0.45, 0.05, 0.45), RIGID, Color(0.22, 0.21, 0.2), 0.15)
	for k in 4:
		var a := k * 1.3
		s.line(Vector3(cos(a) * 0.3, 0.06, sin(a) * 0.3), Vector3(-cos(a) * 0.15, 0.1, -sin(a) * 0.15), 0.0, RIGID, Color(0.1, 0.09, 0.08))
	return s.arrays(0.05)


static func _lean_to() -> Array:
	# a ridge pole that has slipped off its forked uprights, fronds gone brown
	var s := Sculpt.new(Vector3(-1.8, 0, -1.4), Vector3(1.8, 1.6, 1.4), VS, 10)
	var stick := Color(0.5, 0.42, 0.32)
	s.line(Vector3(-1.4, 0.0, -0.9), Vector3(-1.4, 1.3, -0.9), 0.04, RIGID, stick)
	s.line(Vector3(-1.4, 1.3, -0.9), Vector3(-1.5, 1.45, -0.9), 0.0, RIGID, stick)
	s.line(Vector3(-1.4, 1.3, -0.9), Vector3(-1.3, 1.45, -0.9), 0.0, RIGID, stick)
	s.line(Vector3(1.4, 0.0, -0.9), Vector3(1.1, 0.95, -0.85), 0.04, RIGID, stick)  # leaning, broken
	s.line(Vector3(-1.4, 1.32, -0.9), Vector3(1.5, 0.08, -0.5), 0.04, RIGID, stick.darkened(0.1))  # fallen ridge
	for i in 6:
		var x := -1.3 + i * 0.5
		s.line(Vector3(x, 0.05, 0.9), Vector3(x + 0.2, 0.5 - i * 0.06, -0.6), 0.0, RIGID, stick.darkened(0.05))
	var frond := Color(0.55, 0.45, 0.25)
	for i in 5:
		var x := -1.2 + i * 0.55
		for k in 14:
			var t := k / 14.0
			var p := Vector3(x + t * 0.3, 0.04 + 0.05 * sin(t * 6.0), 0.8 - t * 1.6)
			s.put(p, SOFT, frond.darkened(s.rng.randf() * 0.15))
			s.put(p + Vector3(0.12, 0, 0), SOFT, frond.darkened(s.rng.randf() * 0.2))
			s.put(p - Vector3(0.12, 0, 0), SOFT, frond.darkened(s.rng.randf() * 0.2))
	return s.arrays(0.05)


static func _tin_can() -> Array:
	var s := Sculpt.new(Vector3(-0.15, 0, -0.15), Vector3(0.15, 0.25, 0.15), 0.03125, 11)
	for yi in 6:
		for a in 16:
			var an := a * TAU / 16
			var c := Color(0.55, 0.32, 0.18).lerp(Color(0.5, 0.48, 0.45), s.rng.randf() * 0.5)
			s.put(Vector3(cos(an) * 0.07, yi * 0.03125, sin(an) * 0.07), RIGID, c)
	return s.arrays(0.08)
