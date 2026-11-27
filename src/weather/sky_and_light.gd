class_name SkyAndLight
extends Node3D
## Sun, sky, ambient light, fog, lightning and rain, all driven by the shared
## WeatherState (time of day, clouds, storm, rain).

signal lightning(delay: float)

var weather: WeatherState
var env: Environment
var sun: DirectionalLight3D
var sky_mat: ShaderMaterial
var rain: GPUParticles3D
var _bolt_t := 8.0
var _flash := 0.0


func setup(w: WeatherState) -> void:
	weather = w
	sky_mat = ShaderMaterial.new()
	sky_mat.shader = preload("res://src/weather/sky.gdshader")
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_white = 6.0
	env.tonemap_exposure = 1.0
	env.glow_enabled = true
	env.glow_intensity = 0.35
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.1
	env.ssao_enabled = true
	env.ssao_radius = 1.4
	env.ssao_intensity = 1.6
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.12
	env.adjustment_contrast = 1.04
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = 0.0006
	env.fog_aerial_perspective = 0.5
	env.fog_sky_affect = 0.15
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 150.0
	sun.shadow_blur = 1.2
	sun.light_angular_distance = 0.6
	add_child(sun)
	_make_rain()
	_apply(0.0)


## Direction towards the sun for an hour of the day (east at dawn, high and a
## little north at noon - the island lies in the southern tropics).
static func sun_direction(hour: float) -> Vector3:
	var a := (hour - 6.0) / 12.0 * PI
	var el := sin(a) * deg_to_rad(78.0)
	var az := -a
	var d := Vector3(cos(az) * cos(el), sin(el), sin(az) * cos(el) * 0.55 + 0.25 * cos(el))
	return d.normalized()


func _make_rain() -> void:
	rain = GPUParticles3D.new()
	rain.amount = 5000
	rain.lifetime = 1.1
	rain.preprocess = 1.0
	rain.visibility_aabb = AABB(Vector3(-30, -30, -30), Vector3(60, 60, 60))
	rain.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY
	rain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(22, 1, 22)
	pm.direction = Vector3(0, -1, 0)
	pm.spread = 4.0
	pm.initial_velocity_min = 20.0
	pm.initial_velocity_max = 25.0
	pm.gravity = Vector3(0, -9.8, 0)
	rain.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.018, 0.7)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(0.7, 0.76, 0.82, 0.2)
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	q.material = m
	rain.draw_pass_1 = q
	rain.amount_ratio = 0.0
	rain.emitting = false
	add_child(rain)


func _process(delta: float) -> void:
	_lightning(delta)
	_apply(delta)
	var cam := get_viewport().get_camera_3d()
	if cam:
		rain.global_position = cam.global_position + Vector3(0, 14, 0) - Vector3(weather.wind_dir.x, 0, weather.wind_dir.y) * 6.0 * weather.wind
	var pm := rain.process_material as ParticleProcessMaterial
	var wd := weather.wind_dir * weather.wind * 9.0
	pm.gravity = Vector3(wd.x, -9.8, wd.y)
	rain.amount_ratio = clampf(weather.rain, 0.0, 1.0)
	rain.emitting = weather.rain > 0.02


func _lightning(delta: float) -> void:
	_flash = maxf(0.0, _flash - delta * 5.0)
	if weather.storm < 0.7:
		return
	_bolt_t -= delta
	if _bolt_t <= 0.0:
		_bolt_t = randf_range(5.0, 16.0)
		_flash = randf_range(0.6, 1.0)
		lightning.emit(randf_range(0.6, 3.5))
		# a second flicker now and then
		if randf() < 0.5:
			get_tree().create_timer(0.12).timeout.connect(func() -> void: _flash = maxf(_flash, 0.8))


func _apply(_delta: float) -> void:
	# Only push values that changed noticeably: environment / sky updates are
	# not free (sky parameters re-trigger radiance map updates).
	var d := sun_direction(weather.time_of_day)
	var night := d.y < -0.02
	var light_dir := d if not night else (Vector3(-d.x, -d.y, -d.z) * 0.6 + Vector3(0, 0.4, 0)).normalized()
	var day := smoothstep(-0.08, 0.3, d.y)
	var gold := 1.0 - smoothstep(0.05, 0.45, d.y)
	var s := weather.storm
	if _changed("sun_dir", light_dir, 0.0005):
		sun.transform = Transform3D(Basis.looking_at(-light_dir, Vector3.FORWARD if absf(light_dir.y) > 0.98 else Vector3.UP), Vector3.ZERO)
		RenderingServer.global_shader_parameter_set("sun_dir", d)
	var lc := Color(1.0, 0.97, 0.9).lerp(Color(1.0, 0.68, 0.42), gold * day).lerp(Color(0.6, 0.7, 0.95), 1.0 if night else 0.0)
	if _changed("sun_col", lc, 0.004):
		sun.light_color = lc
	var le := (1.25 * day * (1.0 - 0.8 * s) if not night else 0.08) + _flash * 1.6
	if _changed("sun_e", le, 0.004):
		sun.light_energy = le
	if _changed("shadow_op", 1.0 - 0.6 * s, 0.01):
		sun.shadow_opacity = 1.0 - 0.6 * s
	var amb := lerpf(0.25, 1.0, day) * (1.0 - 0.35 * s) + _flash * 0.8
	if _changed("amb", amb, 0.004):
		env.ambient_light_energy = amb
	var bg := lerpf(0.35, 1.0, day) * (1.0 - 0.3 * s)
	if _changed("bg", bg, 0.004):
		env.background_energy_multiplier = bg
	if _changed("clouds", weather.clouds, 0.004):
		sky_mat.set_shader_parameter("cloud_cover", weather.clouds)
	if _changed("flash", _flash, 0.01):
		sky_mat.set_shader_parameter("flash", _flash)
	var fog_day := Color(0.68, 0.82, 0.92).lerp(Color(0.95, 0.72, 0.55), gold * day * 0.6)
	var fog_c := fog_day.lerp(Color(0.05, 0.07, 0.12), 1.0 - day).lerp(Color(0.35, 0.39, 0.41) * (0.3 + 0.7 * day), s)
	if _changed("fog_c", fog_c, 0.004):
		env.fog_light_color = fog_c
	var fd := 0.0005 + 0.0045 * s + 0.007 * weather.rain
	if _changed("fog_d", fd, 0.00002):
		env.fog_density = fd
	if _changed("fog_sky", 0.12 + 0.6 * s, 0.005):
		env.fog_sky_affect = 0.12 + 0.6 * s


var _last := {}


func _changed(key: String, v: Variant, eps: float) -> bool:
	var old: Variant = _last.get(key)
	var diff := INF
	if old != null:
		if v is float:
			diff = absf(v - old)
		elif v is Vector3:
			diff = (v - old).length()
		elif v is Color:
			diff = absf(v.r - old.r) + absf(v.g - old.g) + absf(v.b - old.b)
	if diff < eps:
		return false
	_last[key] = v
	return true


## Quality presets (F4). Only settings that are safe to change while the
## game runs: shadows (on, cascades, distance), SSAO and glow. Anti-aliasing
## and the shadow atlas size are chosen at startup (Game: --aa=...), because
## changing them while the ocean exists broke its depth-texture read in
## testing (the water turned opaque); MSAA 2x broke it as well.
const QUALITY := ["Low", "Medium", "High", "Ultra"]


func apply_quality(level: int) -> void:
	match level:
		0:
			sun.shadow_enabled = false
			env.ssao_enabled = false
			env.glow_enabled = false
		1:
			sun.shadow_enabled = true
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
			sun.directional_shadow_max_distance = 90.0
			env.ssao_enabled = false
			env.glow_enabled = true
		2:
			sun.shadow_enabled = true
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
			sun.directional_shadow_max_distance = 150.0
			env.ssao_enabled = true
			env.glow_enabled = true
		3:
			sun.shadow_enabled = true
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
			sun.directional_shadow_max_distance = 220.0
			env.ssao_enabled = true
			env.glow_enabled = true
