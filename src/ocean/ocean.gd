class_name Ocean
extends Node3D
## The sea around the island: one camera-centred grid mesh (0.55 m spacing
## at the centre, growing to the horizon 12 km out) with the ocean shader.
## Reads the shared WeatherState through global shader uniforms. Also the
## CPU-side water height (OceanWaves) for swimming and floating objects.

const N := 200
const S0 := 0.55
const EDGE := 12000.0

var weather: WeatherState
var terrain_data: TerrainData
var material: ShaderMaterial
var _mi: MeshInstance3D

static var _mesh: ArrayMesh


func setup(w: WeatherState, data: TerrainData) -> void:
	weather = w
	terrain_data = data
	material = ShaderMaterial.new()
	material.shader = preload("res://src/ocean/ocean.gdshader")
	material.set_shader_parameter("seabed_map", _seabed_texture(data))
	material.set_shader_parameter("map_origin", Vector2(TerrainData.ORIGIN.x, TerrainData.ORIGIN.z))
	material.set_shader_parameter("map_size", Vector2(TerrainData.NX, TerrainData.NZ) * TerrainData.VS)
	material.set_shader_parameter("foam_tex", _noise_tex(false, 0.035, FastNoiseLite.TYPE_CELLULAR))
	material.set_shader_parameter("ripple_tex", _noise_tex(true, 0.02, FastNoiseLite.TYPE_SIMPLEX))
	material.set_shader_parameter("swell", OceanWaves.SWELL)
	_mi = MeshInstance3D.new()
	_mi.mesh = grid_mesh()
	_mi.material_override = material
	_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mi.extra_cull_margin = 50.0
	_mi.custom_aabb = AABB(Vector3(-EDGE, -10, -EDGE), Vector3(EDGE * 2, 20, EDGE * 2))
	add_child(_mi)


static func grid_mesh() -> ArrayMesh:
	if _mesh != null:
		return _mesh
	var c := (EDGE - S0 * N) / pow(float(N), 4.0)
	var pos := PackedFloat32Array()
	for u in range(-N, N + 1):
		var a := absf(u)
		pos.append(signf(u) * (S0 * a + c * a * a * a * a))
	var w := 2 * N + 1
	var verts := PackedVector3Array()
	verts.resize(w * w)
	for i in w:
		for j in w:
			verts[i * w + j] = Vector3(pos[i], 0.0, pos[j])
	var inds := PackedInt32Array()
	inds.resize((w - 1) * (w - 1) * 6)
	var k := 0
	for i in w - 1:
		for j in w - 1:
			var a := i * w + j
			var b := a + w
			inds[k] = a
			inds[k + 1] = b
			inds[k + 2] = a + 1
			inds[k + 3] = b
			inds[k + 4] = b + 1
			inds[k + 5] = a + 1
			k += 6
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = inds
	_mesh = ArrayMesh.new()
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return _mesh


static func _seabed_texture(data: TerrainData) -> ImageTexture:
	var w := TerrainData.NX / 2
	var h := TerrainData.NZ / 2
	var img := Image.create(w, h, false, Image.FORMAT_RF)
	for x in w:
		for z in h:
			# the ground as voxelised: highest solid cell of the column
			var t := data.tops[(x * 2) * TerrainData.NZ + z * 2]
			var y := TerrainData.ORIGIN.y + (t + 1) * TerrainData.VS
			img.set_pixel(x, z, Color(minf(y, 4.0), 0, 0))
	return ImageTexture.create_from_image(img)


static func _noise_tex(normal: bool, freq: float, kind: int) -> NoiseTexture2D:
	var n := FastNoiseLite.new()
	n.noise_type = kind
	n.frequency = freq
	n.fractal_octaves = 3
	if kind == FastNoiseLite.TYPE_CELLULAR:
		n.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
	var t := NoiseTexture2D.new()
	t.width = 512
	t.height = 512
	t.seamless = true
	t.as_normal_map = normal
	t.bump_strength = 6.0
	t.generate_mipmaps = true
	t.noise = n
	return t


func _process(_delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam:
		var p := cam.global_position
		global_position = Vector3(snappedf(p.x, S0 * 4.0), 0.0, snappedf(p.z, S0 * 4.0))


## Water surface height at a world position (metres, sea level 0).
func water_height(x: float, z: float) -> float:
	var depth := 20.0
	if terrain_data:
		depth = maxf(0.0, -terrain_data.height_at(x, z))
	return OceanWaves.height(x, z, weather.ocean_time if weather else 0.0, weather.wave_height if weather else 0.3, depth)
