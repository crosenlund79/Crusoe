class_name TerrainData
extends RefCounted
## The island as an editable voxel volume (pure data, no nodes).
##
## Storage is chunk-major: one byte (material id, 0 = air) per cell in a
## single PackedByteArray, 32^3 cells per chunk, chunks ordered
## (cx * CZ + cz) * CY + cy and cells inside a chunk (lx * 32 + lz) * 32 + ly.
## So a chunk is one contiguous 32 KB block (cheap to snapshot, diff, save or
## send over the network) and a chunk column is contiguous too.
##
## Meshing never reads the live array from worker threads during play:
## snapshot() copies a chunk plus a one-cell border into a padded 34^3 array
## on the main thread, and the worker meshes that copy. Edits (set_m) mark
## the touched chunks dirty; Terrain re-meshes them asynchronously.
## Cell (x, y, z) covers world [ORIGIN + (x, y, z) * VS, ... + VS); sea level
## (world y = 0) is the bottom of cell row SEA_Y.

const VS := 0.5
const NX := 704
const NZ := 704
const NY := 160
const SEA_Y := 24
const CHUNK := 32
const CS3 := CHUNK * CHUNK * CHUNK
const ORIGIN := Vector3(-NX * VS * 0.5, -SEA_Y * VS, -NZ * VS * 0.5)
const CX := NX / CHUNK
const CZ := NZ / CHUNK
const CY := NY / CHUNK
const PAD := CHUNK + 2
## Strides inside a padded snapshot (x major, then z, then y).
const PDY := 1
const PDZ := PAD
const PDX := PAD * PAD

## Material ids.
const AIR := 0
const SAND := 1
const GRASS := 2
const DIRT := 3
const ROCK := 4
const BASALT := 5
const CORAL_PINK := 6
const CORAL_ORANGE := 7
const CORAL_PURPLE := 8
const IRON := 9
const COAL := 10
const GRAVEL := 11
const MAT_COUNT := 12

## sRGB base colour per material.
const PALETTE := [
	Color(0, 0, 0),
	Color(0.9, 0.81, 0.64),    # sand
	Color(0.38, 0.63, 0.21),   # grass
	Color(0.47, 0.31, 0.2),    # volcanic soil
	Color(0.5, 0.47, 0.43),    # rock
	Color(0.27, 0.26, 0.26),   # basalt
	Color(0.93, 0.5, 0.58),    # coral pink
	Color(0.97, 0.6, 0.3),     # coral orange
	Color(0.58, 0.42, 0.74),   # coral purple
	Color(0.6, 0.36, 0.23),    # iron ore (rusty)
	Color(0.13, 0.13, 0.14),   # coal seam
	Color(0.62, 0.59, 0.54),   # gravel
]

var mat := PackedByteArray()
## Highest solid cell per column (x * NZ + z); may be stale-high after digging.
var tops := PackedInt32Array()
## Surface height (world m) and surface material per column, for placement.
var heights := PackedFloat32Array()
var surface := PackedByteArray()
## Chunks that must be meshed over their full height (carved caves, edits).
var full_chunks := {}
## Chunks changed since the last rebuild (Vector3i).
var dirty := {}
## Number of cell edits since generation (for diagnostics / persistence).
var edits := 0


static func idx(x: int, y: int, z: int) -> int:
	return ((((x >> 5) * CZ + (z >> 5)) * CY + (y >> 5)) << 15) + ((((x & 31) << 5) + (z & 31)) << 5) + (y & 31)


static func chunk_index(k: Vector3i) -> int:
	return (k.x * CZ + k.z) * CY + k.y


static func inside(x: int, y: int, z: int) -> bool:
	return x >= 1 and z >= 1 and y >= 1 and x < NX - 1 and z < NZ - 1 and y < NY - 1


func get_m(x: int, y: int, z: int) -> int:
	if x < 0 or y < 0 or z < 0 or x >= NX or y >= NY or z >= NZ:
		return AIR
	return mat[idx(x, y, z)]


## Edit one cell. Keeps tops / dirty / full_chunks in step.
func set_m(x: int, y: int, z: int, m: int) -> void:
	if not inside(x, y, z):
		return
	mat[idx(x, y, z)] = m
	edits += 1
	var c := x * NZ + z
	if m != AIR and y > tops[c]:
		tops[c] = y
	var k := Vector3i(x >> 5, y >> 5, z >> 5)
	full_chunks[k] = true
	dirty[k] = true
	# faces and AO reach one cell into neighbouring chunks
	var lx := x & 31
	var ly := y & 31
	var lz := z & 31
	for dx in ([-1, 0] if lx == 0 else ([0, 1] if lx == 31 else [0])):
		for dy in ([-1, 0] if ly == 0 else ([0, 1] if ly == 31 else [0])):
			for dz in ([-1, 0] if lz == 0 else ([0, 1] if lz == 31 else [0])):
				var kn := k + Vector3i(dx, dy, dz)
				if kn.x >= 0 and kn.y >= 0 and kn.z >= 0 and kn.x < CX and kn.y < CY and kn.z < CZ:
					full_chunks[kn] = true
					dirty[kn] = true


## The chunk plus a one-cell border as a padded PAD^3 array (x, z, y order).
## Cells outside the volume read as air. Main-thread or read-only use.
func snapshot(k: Vector3i) -> PackedByteArray:
	var out := PackedByteArray()
	var empty := PackedByteArray()
	empty.resize(PAD)
	var x0 := k.x * CHUNK - 1
	var y0 := k.y * CHUNK - 1
	var z0 := k.z * CHUNK - 1
	var has_below := y0 >= 0
	var has_above := y0 + PAD - 1 < NY
	for px in PAD:
		var x := x0 + px
		for pz in PAD:
			var z := z0 + pz
			if x < 0 or x >= NX or z < 0 or z >= NZ:
				out.append_array(empty)
				continue
			# built column by column, in snapshot order; the middle 32 cells
			# of a column are contiguous in the chunk
			out.append(mat[idx(x, y0, z)] if has_below else 0)
			var a := idx(x, k.y * CHUNK, z)
			out.append_array(mat.slice(a, a + CHUNK))
			out.append(mat[idx(x, y0 + PAD - 1, z)] if has_above else 0)
	return out


static func cell_min(x: int, y: int, z: int) -> Vector3:
	return ORIGIN + Vector3(x, y, z) * VS


static func world_to_cell(p: Vector3) -> Vector3i:
	var q := (p - ORIGIN) / VS
	return Vector3i(floori(q.x), floori(q.y), floori(q.z))


## World y of the highest solid top face in the column under (wx, wz).
func ground_y(wx: float, wz: float) -> float:
	var c := world_to_cell(Vector3(wx, 0.0, wz))
	if c.x < 0 or c.z < 0 or c.x >= NX or c.z >= NZ:
		return ORIGIN.y
	var t := tops[c.x * NZ + c.z]
	while t > 0 and mat[idx(c.x, t, c.z)] == AIR:
		t -= 1
	return ORIGIN.y + (t + 1) * VS


## Smooth generated surface height (before voxelisation) at (wx, wz).
func height_at(wx: float, wz: float) -> float:
	var q := (Vector2(wx, wz) - Vector2(ORIGIN.x, ORIGIN.z)) / VS
	var x := clampi(int(q.x), 0, NX - 1)
	var z := clampi(int(q.y), 0, NZ - 1)
	return heights[x * NZ + z]


func surface_at(wx: float, wz: float) -> int:
	var q := (Vector2(wx, wz) - Vector2(ORIGIN.x, ORIGIN.z)) / VS
	var x := clampi(int(q.x), 0, NX - 1)
	var z := clampi(int(q.y), 0, NZ - 1)
	return surface[x * NZ + z]
