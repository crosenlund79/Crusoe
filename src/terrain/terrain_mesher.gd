class_name TerrainMesher
extends RefCounted
## Greedy voxel mesher for one terrain chunk, working on a padded snapshot
## (TerrainData.snapshot) so it runs on worker threads without touching the
## live volume.
##
## Pass 1 finds every exposed face and its 0fps-style corner AO (the same AO
## as VoxelRacing's / SirensWentQuiet's VoxelMesher). Pass 2 merges
## coplanar faces of the same material whose four AO corners are equal
## (open ground, cliff faces, sea floor) into large quads; faces with an AO
## gradient stay single so the shading is unchanged. Per-voxel colour
## jitter, micro detail and the voxel bevel are computed in the terrain
## shader from world position, so merging does not lose the voxel look.
##
## Output: render arrays (faces deeper than ABYSS are left out - the deep
## ocean hides them anyway) and collision triangles (all faces).

const AO_CURVE := [0.38, 0.6, 0.82, 1.0]
const NORMALS := [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 1, 0), Vector3(0, -1, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)]
const NORMAL_I := [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 1, 0), Vector3i(0, -1, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
const TAN_U := [Vector3i(0, 1, 0), Vector3i(0, 0, 1), Vector3i(0, 0, 1), Vector3i(1, 0, 0), Vector3i(1, 0, 0), Vector3i(0, 1, 0)]
const TAN_V := [Vector3i(0, 0, 1), Vector3i(0, 1, 0), Vector3i(1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 1, 0), Vector3i(1, 0, 0)]
const FACE_SHADE := [0.88, 0.88, 1.0, 0.6, 0.84, 0.84]
const ABYSS := -9.0
## Merge rules in the face key: AO equal at all corners merges both ways;
## AO varying only across u merges along v, only across v merges along u.
const NO_U := 1 << 16
const NO_V := 1 << 17


static func _pdelta(v: Vector3i) -> int:
	return v.x * TerrainData.PDX + v.y * TerrainData.PDY + v.z * TerrainData.PDZ


static func _axis(v: Vector3i) -> int:
	return 0 if v.x != 0 else (1 if v.y != 0 else 2)


## Local y range [y0, y1) a chunk needs to look at, or [] if it has no faces.
static func chunk_range(d: TerrainData, k: Vector3i) -> Array:
	var y0 := 0
	var y1 := TerrainData.CHUNK
	if not d.full_chunks.has(k):
		var lo := 1 << 20
		var hi := -1
		var tops := d.tops
		var x0 := k.x * TerrainData.CHUNK
		var z0 := k.z * TerrainData.CHUNK
		for x in range(maxi(x0 - 1, 0), mini(x0 + TerrainData.CHUNK + 1, TerrainData.NX)):
			for z in range(maxi(z0 - 1, 0), mini(z0 + TerrainData.CHUNK + 1, TerrainData.NZ)):
				var t := tops[x * TerrainData.NZ + z]
				lo = mini(lo, t)
				if x >= x0 and x < x0 + TerrainData.CHUNK and z >= z0 and z < z0 + TerrainData.CHUNK:
					hi = maxi(hi, t)
		y0 = maxi(0, lo - k.y * TerrainData.CHUNK)
		y1 = mini(TerrainData.CHUNK, hi + 1 - k.y * TerrainData.CHUNK)
	if y1 <= y0:
		return []
	return [y0, y1]


## Mesh chunk k from its padded snapshot over local rows [y0, y1).
## Returns {"render": Array (mesh arrays or empty), "faces": PackedVector3Array,
## "quads": int, "raw_faces": int}.
static func build(snap: PackedByteArray, k: Vector3i, y0: int, y1: int) -> Dictionary:
	var C := TerrainData.CHUNK
	var vs := TerrainData.VS
	var lo := Vector3i(0, y0, 0)
	var dims := Vector3i(C, y1 - y0, C)
	var ao_curve := PackedFloat32Array(AO_CURVE)
	var pal := PackedColorArray(TerrainData.PALETTE)
	# per direction: snapshot deltas, mask strides for x/y/z, mask sizes
	var dn := PackedInt32Array()
	var du := PackedInt32Array()
	var dv := PackedInt32Array()
	var stx := PackedInt32Array()
	var sty := PackedInt32Array()
	var stz := PackedInt32Array()
	var lens := []   # [len_n, len_u, len_v]
	var masks := []
	var lists := []
	for f in 6:
		dn.append(_pdelta(NORMAL_I[f]))
		du.append(_pdelta(TAN_U[f]))
		dv.append(_pdelta(TAN_V[f]))
		var na := _axis(NORMAL_I[f])
		var ua := _axis(TAN_U[f])
		var va := _axis(TAN_V[f])
		var ln := dims[na]
		var lu := dims[ua]
		var lv := dims[va]
		lens.append(Vector3i(ln, lu, lv))
		var st := [0, 0, 0]
		st[na] = lu * lv
		st[ua] = lv
		st[va] = 1
		stx.append(st[0])
		sty.append(st[1])
		stz.append(st[2])
		var mk := PackedInt32Array()
		mk.resize(ln * lu * lv)
		masks.append(mk)
		lists.append(PackedInt32Array())
	# pass 1: exposed faces and their AO
	var raw := 0
	for x in C:
		for z in C:
			var cb := ((x + 1) * TerrainData.PAD + (z + 1)) * TerrainData.PAD + 1
			for y in range(y0, y1):
				var i := cb + y
				var m := snap[i]
				if m == 0:
					continue
				if snap[i + 1] != 0 and snap[i - 1] != 0 and snap[i + TerrainData.PDZ] != 0 and snap[i - TerrainData.PDZ] != 0 \
						and snap[i + TerrainData.PDX] != 0 and snap[i - TerrainData.PDX] != 0:
					continue
				for f in 6:
					var a := i + dn[f]
					if snap[a] != 0:
						continue
					var u := du[f]
					var v := dv[f]
					var s_um := 1 if snap[a - u] != 0 else 0
					var s_up := 1 if snap[a + u] != 0 else 0
					var s_vm := 1 if snap[a - v] != 0 else 0
					var s_vp := 1 if snap[a + v] != 0 else 0
					var ao0 := 0 if (s_um and s_vm) else 3 - (s_um + s_vm + (1 if snap[a - u - v] != 0 else 0))
					var ao1 := 0 if (s_up and s_vm) else 3 - (s_up + s_vm + (1 if snap[a + u - v] != 0 else 0))
					var ao2 := 0 if (s_up and s_vp) else 3 - (s_up + s_vp + (1 if snap[a + u + v] != 0 else 0))
					var ao3 := 0 if (s_um and s_vp) else 3 - (s_um + s_vp + (1 if snap[a - u + v] != 0 else 0))
					var key := m | (ao0 << 8) | (ao1 << 10) | (ao2 << 12) | (ao3 << 14)
					if ao0 != ao3 or ao1 != ao2:
						key |= NO_V   # varies along v: do not stretch along v
					if ao0 != ao1 or ao3 != ao2:
						key |= NO_U
					var mi := x * stx[f] + (y - y0) * sty[f] + z * stz[f]
					masks[f][mi] = key
					lists[f].append(mi)
					raw += 1
	# pass 2: greedy merge, emit quads
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var uvs := PackedVector2Array()
	var inds := PackedInt32Array()
	var faces := PackedVector3Array()
	var org := TerrainData.ORIGIN + Vector3(k * C) * vs
	var nverts := 0
	var quads := 0
	for f in 6:
		var mk: PackedInt32Array = masks[f]
		var ln: Vector3i = lens[f]
		var lu := ln.y
		var lv := ln.z
		var na := _axis(NORMAL_I[f])
		var ua := _axis(TAN_U[f])
		var va := _axis(TAN_V[f])
		var pos_dir: bool = NORMAL_I[f][na] > 0
		var uu := Vector3(TAN_U[f]) * vs
		var vv := Vector3(TAN_V[f]) * vs
		var nrm: Vector3 = NORMALS[f]
		for mi in lists[f]:
			var key := mk[mi]
			if key == 0:
				continue
			var v0: int = mi % lv
			var u0: int = (mi / lv) % lu
			var n0: int = mi / (lu * lv)
			var w := 1
			var h := 1
			if key & NO_V == 0:
				while v0 + h < lv and mk[mi + h] == key:
					h += 1
			if key & NO_U == 0:
				var grow := true
				while grow and u0 + w < lu:
					var row: int = mi + w * lv
					for j in h:
						if mk[row + j] != key:
							grow = false
							break
					if grow:
						w += 1
			for a in w:
				for b in h:
					mk[mi + a * lv + b] = 0
			# cell coordinates of the start cell
			var c := Vector3i.ZERO
			c[na] = n0 + lo[na]
			c[ua] = u0 + lo[ua]
			c[va] = v0 + lo[va]
			var p0 := org + Vector3(c) * vs
			if pos_dir:
				p0 += Vector3(NORMAL_I[f]) * vs
			var U := uu * w
			var V := vv * h
			var q := [p0, p0 + U, p0 + U + V, p0 + V]
			var a0 := (key >> 8) & 3
			var a1 := (key >> 10) & 3
			var a2 := (key >> 12) & 3
			var a3 := (key >> 14) & 3
			var flip := a0 + a2 < a1 + a3
			var tri := [0, 3, 1, 1, 3, 2] if flip else [0, 2, 1, 0, 3, 2]
			for t in tri:
				faces.append(q[t])
			quads += 1
			var top_y := maxf(maxf(q[0].y, q[1].y), maxf(q[2].y, q[3].y))
			if top_y < ABYSS:
				continue
			var m := key & 255
			var sh: float = FACE_SHADE[f]
			var c0 := pal[m]
			var col := Color(c0.r * sh, c0.g * sh, c0.b * sh)
			var aos := [a0, a1, a2, a3]
			for t in 4:
				verts.append(q[t])
				norms.append(nrm)
				uvs.append(Vector2(float(m), 0.0))
				cols.append(Color(col.r, col.g, col.b, ao_curve[aos[t]]))
			for t in tri:
				inds.append(nverts + t)
			nverts += 4
	var render := []
	if nverts > 0:
		render.resize(Mesh.ARRAY_MAX)
		render[Mesh.ARRAY_VERTEX] = verts
		render[Mesh.ARRAY_NORMAL] = norms
		render[Mesh.ARRAY_COLOR] = cols
		render[Mesh.ARRAY_TEX_UV] = uvs
		render[Mesh.ARRAY_INDEX] = inds
	return {"render": render, "faces": faces, "quads": quads, "raw_faces": raw}
