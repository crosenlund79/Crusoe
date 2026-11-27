class_name VoxelMesher
extends RefCounted
## Greedy voxel mesher with baked per-vertex ambient occlusion for small
## models (vegetation, wreckage, characters). Started from VoxelRacing's
## VoxelMesher (itself adapted from SirensWentQuiet): exposed faces with
## 0fps-style corner AO, the quad split along the diagonal that keeps AO
## smooth. Crusoe (performance pass): coplanar neighbouring faces with the
## same colour, material and AO are merged into one quad (along the axes
## where the AO does not vary), and the per-voxel look moved to the shader:
##   UV  = (model material id, face layer index)
##   UV2 = face coordinates in voxel units (floor -> voxel cell, fract ->
##         position inside the voxel: bevel), so merged quads keep their
##         per-voxel brightness jitter and block edges.
## Thread-safe (no nodes). Directions: 0 +X, 1 -X, 2 +Y, 3 -Y, 4 +Z, 5 -Z.

const AO_CURVE := [0.42, 0.62, 0.82, 1.0]
const NORMALS := [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 1, 0), Vector3(0, -1, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)]
const TAN_U := [Vector3i(0, 1, 0), Vector3i(0, 0, 1), Vector3i(0, 0, 1), Vector3i(1, 0, 0), Vector3i(1, 0, 0), Vector3i(0, 1, 0)]
const TAN_V := [Vector3i(0, 0, 1), Vector3i(0, 1, 0), Vector3i(1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 1, 0), Vector3i(1, 0, 0)]
const NORMAL_I := [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 1, 0), Vector3i(0, -1, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
## Faces pointing sideways / down are a little darker (painted-model shading
## that survives flat ambient light at night).
const FACE_SHADE := [0.9, 0.9, 1.0, 0.62, 0.86, 0.86]
const NO_U := 1 << 40
const NO_V := 1 << 41


static func _delta(g: VoxelGrid, v: Vector3i) -> int:
	return v.x + v.z * g.sx + v.y * g.sx * g.sz


static func _coord(v: Vector3i, x: int, y: int, z: int) -> int:
	return v.x * x + v.y * y + v.z * z


## Mesh arrays for the whole grid; `pivot` is subtracted from every vertex.
## (`_jitter` is kept for call compatibility: jitter now lives in the shader.)
static func build_arrays(g: VoxelGrid, pivot: Vector3 = Vector3.ZERO, _jitter: float = 0.0) -> Array:
	var mat := g.mat
	var col := g.col
	var sx := g.sx
	var sxz := g.sx * g.sz
	var vs := g.vs
	var ao_curve := PackedFloat32Array(AO_CURVE)
	var dn := PackedInt32Array()
	var du := PackedInt32Array()
	var dv := PackedInt32Array()
	for d in 6:
		dn.append(_delta(g, NORMAL_I[d]))
		du.append(_delta(g, TAN_U[d]))
		dv.append(_delta(g, TAN_V[d]))
	# pass 1: exposed faces -> (cell index, key) per direction
	var cells := []
	var keys := []
	for d in 6:
		cells.append(PackedInt32Array())
		keys.append(PackedInt64Array())
	for y in range(1, g.sy - 1):
		for z in range(1, g.sz - 1):
			var row := (y * g.sz + z) * sx
			for x in range(1, sx - 1):
				var i := row + x
				var m := mat[i]
				if m == 0:
					continue
				for d in 6:
					var a := i + dn[d]
					if mat[a] != 0:
						continue
					var u := du[d]
					var v := dv[d]
					var s_um := 1 if mat[a - u] != 0 else 0
					var s_up := 1 if mat[a + u] != 0 else 0
					var s_vm := 1 if mat[a - v] != 0 else 0
					var s_vp := 1 if mat[a + v] != 0 else 0
					var ao0 := 0 if (s_um and s_vm) else 3 - (s_um + s_vm + (1 if mat[a - u - v] != 0 else 0))
					var ao1 := 0 if (s_up and s_vm) else 3 - (s_up + s_vm + (1 if mat[a + u - v] != 0 else 0))
					var ao2 := 0 if (s_up and s_vp) else 3 - (s_up + s_vp + (1 if mat[a + u + v] != 0 else 0))
					var ao3 := 0 if (s_um and s_vp) else 3 - (s_um + s_vp + (1 if mat[a - u + v] != 0 else 0))
					var key: int = (col[i] << 12) | (m << 8) | (ao0 << 6) | (ao1 << 4) | (ao2 << 2) | ao3
					if ao0 != ao3 or ao1 != ao2:
						key |= NO_V
					if ao0 != ao1 or ao3 != ao2:
						key |= NO_U
					cells[d].append(i)
					keys[d].append(key)
	# pass 2: greedy merge per direction on a grid-sized mask (the empty
	# border stops every run, so no bounds checks)
	var mask := PackedInt64Array()
	mask.resize(mat.size())
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var inds := PackedInt32Array()
	var org := g.origin - pivot
	var nverts := 0
	for d in 6:
		var cl: PackedInt32Array = cells[d]
		var kl: PackedInt64Array = keys[d]
		for j in cl.size():
			mask[cl[j]] = kl[j]
		var u := du[d]
		var v := dv[d]
		var nrm: Vector3 = NORMALS[d]
		var uu := Vector3(TAN_U[d]) * vs
		var vv := Vector3(TAN_V[d]) * vs
		var pos_dir: bool = d % 2 == 0
		var shade: float = FACE_SHADE[d]
		for i in cl:
			var key := mask[i]
			if key == 0:
				continue
			var h := 1
			var w := 1
			if key & NO_V == 0:
				while mask[i + h * v] == key:
					h += 1
			if key & NO_U == 0:
				var grow := true
				while grow:
					var r := i + w * u
					for b in h:
						if mask[r + b * v] != key:
							grow = false
							break
					if grow:
						w += 1
			for a in w:
				for b in h:
					mask[i + a * u + b * v] = 0
			var x := i % sx
			var z := (i / sx) % g.sz
			var y := i / sxz
			var p0 := org + Vector3(x, y, z) * vs
			if pos_dir:
				p0 += nrm * vs
			var U := uu * w
			var V := vv * h
			var q := [p0, p0 + U, p0 + U + V, p0 + V]
			var c0 := Color.hex((((key >> 12) & 0xffffff) << 8) | 0xff)
			var c := Color(c0.r * shade, c0.g * shade, c0.b * shade)
			var m := (key >> 8) & 15
			var aos := [(key >> 6) & 3, (key >> 4) & 3, (key >> 2) & 3, key & 3]
			var cu := float(_coord(TAN_U[d], x, y, z))
			var cv := float(_coord(TAN_V[d], x, y, z))
			var layer := float(_coord(NORMAL_I[d].abs(), x, y, z))
			var fuv := [Vector2(cu, cv), Vector2(cu + w, cv), Vector2(cu + w, cv + h), Vector2(cu, cv + h)]
			for t in 4:
				verts.append(q[t])
				norms.append(nrm)
				uvs.append(Vector2(float(m), layer + d * 0.1))
				uv2s.append(fuv[t])
				cols.append(Color(c.r, c.g, c.b, ao_curve[aos[t]]))
			if aos[0] + aos[2] >= aos[1] + aos[3]:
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


static func build_mesh(g: VoxelGrid, material: Material, pivot: Vector3 = Vector3.ZERO, jitter: float = 0.0) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var a := build_arrays(g, pivot, jitter)
	if not a.is_empty():
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
		mesh.surface_set_material(0, material)
	return mesh


## A coarser copy of a grid (voxels f times larger) for distant LODs. Rigid
## cells (trunks, stones) survive if any fine cell is solid; leaf / flower
## cells need at least `leaf_min` fine leaf cells, so thin fronds thin out
## instead of swelling into blobs. Colour / material: first fine cell found.
## One pass over the fine cells; chain factor-2 calls for 4x and 8x.
static func downsample(g: VoxelGrid, f: int, leaf_min := 2) -> VoxelGrid:
	var s := g.size()
	var n := Vector3i((s.x + f - 1) / f, (s.y + f - 1) / f, (s.z + f - 1) / f)
	var out := VoxelGrid.new(n, g.vs * f, g.origin + Vector3.ONE * g.vs)
	var mat := g.mat
	var col := g.col
	var omat := out.mat
	var ocol := out.col
	var count := PackedByteArray()
	count.resize(omat.size())
	var osx := out.sx
	var osz := out.sz
	for y in s.y:
		var oy := (y / f + 1) * osz
		for z in s.z:
			var row := ((y + 1) * g.sz + z + 1) * g.sx + 1
			var orow := (oy + z / f + 1) * osx + 1
			for x in s.x:
				var m := mat[row + x]
				if m == 0:
					continue
				var oi := orow + x / f
				if m == 1:
					# rigid wins over leaves in a mixed cell
					if omat[oi] != 1:
						omat[oi] = 1
						ocol[oi] = col[row + x]
					count[oi] = 255
				else:
					if omat[oi] == 0:
						omat[oi] = m
						ocol[oi] = col[row + x]
					if count[oi] < 255:
						count[oi] += 1
	for i in omat.size():
		if omat[i] != 0 and count[i] < leaf_min:
			omat[i] = 0
	out.mat = omat
	out.col = ocol
	return out


## Deterministic 0..1 hash of three integers.
static func hash3(x: int, y: int, z: int) -> float:
	var h := (x * 374761393 + y * 668265263 + z * 2147483647) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	return float(h & 0xffff) / 65535.0
