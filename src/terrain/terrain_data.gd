class_name TerrainData
extends RefCounted
## The island as an editable voxel volume (pure data, no nodes).
##
## One dense byte per cell (material id, 0 = air), column-major:
##   index = (x * NZ + z) * NY + y
## so a vertical column is contiguous (fast generation) and neighbour offsets
## are constants (DY = 1, DZ = NY, DX = NZ * NY) for the mesher.
## Cell (x, y, z) covers world [ORIGIN + (x, y, z) * VS, ... + VS).
## Sea level (world y = 0) is the bottom of cell row SEA_Y.
##
## Designed for later excavation / building: set_m() marks the touched chunk
## (and neighbours on a border) dirty; the Terrain node re-meshes and
## re-collides dirty chunks. The outermost cells of the volume are never
## meshed, so the mesher reads neighbours without bounds checks.

const VS := 0.5
const NX := 704
const NZ := 704
const NY := 132
const SEA_Y := 24
const CHUNK := 32
const DY := 1
const DZ := NY
const DX := NZ * NY
const ORIGIN := Vector3(-NX * VS * 0.5, -SEA_Y * VS, -NZ * VS * 0.5)
const CX := (NX + CHUNK - 1) / CHUNK
const CZ := (NZ + CHUNK - 1) / CHUNK
const CY := (NY + CHUNK - 1) / CHUNK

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


static func idx(x: int, y: int, z: int) -> int:
	return (x * NZ + z) * NY + y


static func inside(x: int, y: int, z: int) -> bool:
	return x >= 1 and z >= 1 and y >= 1 and x < NX - 1 and z < NZ - 1 and y < NY - 1


func get_m(x: int, y: int, z: int) -> int:
	if x < 0 or y < 0 or z < 0 or x >= NX or y >= NY or z >= NZ:
		return AIR
	return mat[(x * NZ + z) * NY + y]


## Edit one cell. Keeps tops / dirty / full_chunks in step.
func set_m(x: int, y: int, z: int, m: int) -> void:
	if not inside(x, y, z):
		return
	mat[(x * NZ + z) * NY + y] = m
	var c := x * NZ + z
	if m != AIR and y > tops[c]:
		tops[c] = y
	var k := Vector3i(x / CHUNK, y / CHUNK, z / CHUNK)
	full_chunks[k] = true
	dirty[k] = true
	# AO and faces reach one cell into neighbouring chunks
	for d in [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 1, 0), Vector3i(0, -1, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]:
		var n: Vector3i = Vector3i(x, y, z) + d
		var kn := Vector3i(n.x / CHUNK, n.y / CHUNK, n.z / CHUNK)
		if kn != k:
			full_chunks[kn] = true
			dirty[kn] = true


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
	var base := (c.x * NZ + c.z) * NY
	while t > 0 and mat[base + t] == AIR:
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
