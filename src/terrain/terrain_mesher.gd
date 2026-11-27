class_name TerrainMesher
extends RefCounted
## Face-culled voxel mesher with baked per-vertex ambient occlusion for one
## chunk of TerrainData. Adapted from VoxelRacing's / SirensWentQuiet's
## VoxelMesher (every exposed face is one quad, COLOR.a carries 0fps-style
## vertex AO, the quad is split along the diagonal that keeps AO smooth) to
## the island's column-major volume and its per-chunk height ranges.
##
## Vertex data: COLOR = material colour (sRGB, with per-voxel jitter) + AO,
## UV = (material id, per-voxel random), UV2 = face corner (shader bevel).
## Thread-safe: reads the data only (call from WorkerThreadPool).

const AO_CURVE := [0.38, 0.6, 0.82, 1.0]
const NORMALS := [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 1, 0), Vector3(0, -1, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)]
const NORMAL_I := [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 1, 0), Vector3i(0, -1, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
const TAN_U := [Vector3i(0, 1, 0), Vector3i(0, 0, 1), Vector3i(0, 0, 1), Vector3i(1, 0, 0), Vector3i(1, 0, 0), Vector3i(0, 1, 0)]
const TAN_V := [Vector3i(0, 0, 1), Vector3i(0, 1, 0), Vector3i(1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 1, 0), Vector3i(1, 0, 0)]
const CORNER_UV := [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]
const FACE_SHADE := [0.88, 0.88, 1.0, 0.6, 0.84, 0.84]


static func _delta(v: Vector3i) -> int:
	return v.x * TerrainData.DX + v.y * TerrainData.DY + v.z * TerrainData.DZ


static func _hash3(x: int, y: int, z: int) -> float:
	var h := (x * 374761393 + y * 668265263 + z * 2147483647) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	return float(h & 0xffff) / 65535.0


## Range of cells [lo, hi) a chunk needs to look at, or an empty range.
static func chunk_range(d: TerrainData, k: Vector3i) -> Array:
	var x0 := maxi(k.x * TerrainData.CHUNK, 1)
	var x1 := mini(k.x * TerrainData.CHUNK + TerrainData.CHUNK, TerrainData.NX - 1)
	var z0 := maxi(k.z * TerrainData.CHUNK, 1)
	var z1 := mini(k.z * TerrainData.CHUNK + TerrainData.CHUNK, TerrainData.NZ - 1)
	var y0 := maxi(k.y * TerrainData.CHUNK, 1)
	var y1 := mini(k.y * TerrainData.CHUNK + TerrainData.CHUNK, TerrainData.NY - 1)
	if not d.full_chunks.has(k):
		var lo := 1 << 20
		var hi := -1
		var tops := d.tops
		for x in range(x0 - 1, x1 + 1):
			for z in range(z0 - 1, z1 + 1):
				var t := tops[x * TerrainData.NZ + z]
				lo = mini(lo, t)
				if x >= x0 and x < x1 and z >= z0 and z < z1:
					hi = maxi(hi, t)
		y0 = maxi(y0, lo)
		y1 = mini(y1, hi + 1)
	if y1 <= y0:
		return []
	return [Vector3i(x0, y0, z0), Vector3i(x1, y1, z1)]


## Mesh arrays for chunk k (world-space vertices), or [] if it has no faces.
static func build(d: TerrainData, k: Vector3i) -> Array:
	var rng := chunk_range(d, k)
	if rng.is_empty():
		return []
	var lo: Vector3i = rng[0]
	var hi: Vector3i = rng[1]
	var mat := d.mat
	var vs := TerrainData.VS
	var ao_curve := PackedFloat32Array(AO_CURVE)
	var pal := PackedColorArray(TerrainData.PALETTE)
	var dn := PackedInt32Array()
	var du := PackedInt32Array()
	var dv := PackedInt32Array()
	var corners := []
	for f in 6:
		dn.append(_delta(NORMAL_I[f]))
		du.append(_delta(TAN_U[f]))
		dv.append(_delta(TAN_V[f]))
		var n := Vector3(NORMAL_I[f])
		var u := Vector3(TAN_U[f])
		var v := Vector3(TAN_V[f])
		var c := Vector3(0.5, 0.5, 0.5) + n * 0.5
		corners.append(PackedVector3Array([(c - (u + v) * 0.5) * vs, (c + (u - v) * 0.5) * vs, (c + (u + v) * 0.5) * vs, (c + (v - u) * 0.5) * vs]))
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var inds := PackedInt32Array()
	var nverts := 0
	var org := TerrainData.ORIGIN
	for x in range(lo.x, hi.x):
		for z in range(lo.z, hi.z):
			var colbase := (x * TerrainData.NZ + z) * TerrainData.NY
			for y in range(lo.y, hi.y):
				var i := colbase + y
				var m := mat[i]
				if m == 0:
					continue
				# fully enclosed cells are the common case: one cheap test
				if mat[i + 1] != 0 and mat[i - 1] != 0 and mat[i + TerrainData.DZ] != 0 and mat[i - TerrainData.DZ] != 0 \
						and mat[i + TerrainData.DX] != 0 and mat[i - TerrainData.DX] != 0:
					continue
				var base := org + Vector3(x, y, z) * vs
				var rnd := _hash3(x, y, z)
				var c0 := pal[m]
				var j := 1.0 + (rnd - 0.5) * (0.06 if m == TerrainData.SAND else 0.16)
				var fuv := Vector2(float(m), rnd)
				for f in 6:
					var a := i + dn[f]
					if mat[a] != 0:
						continue
					var sh: float = FACE_SHADE[f] * j
					var c := Color(c0.r * sh, c0.g * sh, c0.b * sh)
					var u := du[f]
					var v := dv[f]
					var s_um := 1 if mat[a - u] != 0 else 0
					var s_up := 1 if mat[a + u] != 0 else 0
					var s_vm := 1 if mat[a - v] != 0 else 0
					var s_vp := 1 if mat[a + v] != 0 else 0
					var c_mm := 1 if mat[a - u - v] != 0 else 0
					var c_pm := 1 if mat[a + u - v] != 0 else 0
					var c_pp := 1 if mat[a + u + v] != 0 else 0
					var c_mp := 1 if mat[a - u + v] != 0 else 0
					var ao0 := 0 if (s_um and s_vm) else 3 - (s_um + s_vm + c_mm)
					var ao1 := 0 if (s_up and s_vm) else 3 - (s_up + s_vm + c_pm)
					var ao2 := 0 if (s_up and s_vp) else 3 - (s_up + s_vp + c_pp)
					var ao3 := 0 if (s_um and s_vp) else 3 - (s_um + s_vp + c_mp)
					var cs: PackedVector3Array = corners[f]
					var nrm: Vector3 = NORMALS[f]
					for q in 4:
						verts.append(base + cs[q])
						norms.append(nrm)
						uvs.append(fuv)
						uv2s.append(CORNER_UV[q])
					cols.append(Color(c.r, c.g, c.b, ao_curve[ao0]))
					cols.append(Color(c.r, c.g, c.b, ao_curve[ao1]))
					cols.append(Color(c.r, c.g, c.b, ao_curve[ao2]))
					cols.append(Color(c.r, c.g, c.b, ao_curve[ao3]))
					if ao0 + ao2 >= ao1 + ao3:
						inds.append_array([nverts, nverts + 2, nverts + 1, nverts, nverts + 3, nverts + 2])
					else:
						inds.append_array([nverts, nverts + 3, nverts + 1, nverts + 1, nverts + 3, nverts + 2])
					nverts += 4
	if nverts == 0:
		return []
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_INDEX] = inds
	return arrays
