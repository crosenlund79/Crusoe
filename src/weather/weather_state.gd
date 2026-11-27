class_name WeatherState
extends Node
## The shared environmental state: one small set of numbers every system
## reads (ocean, vegetation, sky, lighting, rain, audio). Presets set
## targets; current values ease towards them, so paradise turns into a storm
## over several seconds. Values are also published as global shader uniforms
## (wind_strength, wind_dir, wave_height, storm, ocean_time) so shaders react
## without any wiring.
##
## Multiplayer note: this is plain state (a handful of floats) owned by one
## node; a future host would simulate it and replicate the targets.

signal preset_changed(name: String)

enum Preset { CALM, WINDY, STORM }

const PRESETS := {
	Preset.CALM: {"wind": 0.14, "clouds": 0.22, "rain": 0.0, "storm": 0.0},
	Preset.WINDY: {"wind": 0.55, "clouds": 0.5, "rain": 0.0, "storm": 0.18},
	Preset.STORM: {"wind": 1.0, "clouds": 1.0, "rain": 1.0, "storm": 1.0},
}
const PRESET_NAMES := ["Calm", "Windy", "Storm"]

## Current values (0..1 unless noted).
var wind := 0.14
var clouds := 0.22
var rain := 0.0
var storm := 0.0
## Significant wave height in metres (derived from wind unless overridden).
var wave_height := 0.35
## Unit vector the wind blows towards (x, z).
var wind_dir := Vector2(-0.35, -0.94)
## Hour of the day (0..24).
var time_of_day := 9.6
## Lightning flash 0..1 (set by the sky/lighting, read by the sun).
var flash := 0.0
## Time used by the ocean shader and the CPU wave model alike.
var ocean_time := 0.0

var preset: int = Preset.CALM
var transition_rate := 0.12          ## share of the gap closed per second
## Developer overrides (negative = follow the preset).
var wind_override := -1.0
var wave_scale := 1.0

var _target: Dictionary = PRESETS[Preset.CALM]
var _gust := 0.0
var _gust_t := 0.0


func _ready() -> void:
	_publish()


func set_preset(p: int, instant := false) -> void:
	preset = p
	_target = PRESETS[p]
	if instant:
		wind = _target_wind()
		clouds = _target["clouds"]
		rain = _target["rain"]
		storm = _target["storm"]
		wave_height = _wave_for(wind)
	preset_changed.emit(PRESET_NAMES[p])


func _target_wind() -> float:
	return wind_override if wind_override >= 0.0 else float(_target["wind"])


static func _wave_for(w: float) -> float:
	return 0.3 + pow(w, 1.6) * 2.6


func _process(delta: float) -> void:
	var k := 1.0 - exp(-transition_rate * 3.0 * delta)
	wind = lerpf(wind, _target_wind(), k)
	clouds = lerpf(clouds, _target["clouds"], k)
	storm = lerpf(storm, _target["storm"], k)
	# rain follows the clouds: it starts once the sky has darkened
	var rain_goal: float = _target["rain"] * smoothstep(0.6, 0.95, clouds)
	rain = lerpf(rain, rain_goal, k * 1.5)
	# waves build up and calm down more slowly than the wind
	wave_height = lerpf(wave_height, _wave_for(wind) * wave_scale, k * 0.6)
	# gusts: slow random swells in the wind felt by vegetation
	_gust_t -= delta
	if _gust_t <= 0.0:
		_gust_t = randf_range(2.0, 6.0)
		_gust = randf_range(-0.08, 0.18) * (0.4 + wind)
	var dir_drift := sin(ocean_time * 0.013) * 0.25
	wind_dir = Vector2(-0.35, -0.94).rotated(dir_drift)
	ocean_time += delta
	if ocean_time > 3600.0:
		ocean_time -= 3600.0
	_publish()


## Wind as felt by plants (with gusts).
func gusty_wind() -> float:
	return clampf(wind + _gust * wind, 0.0, 1.3)


func _publish() -> void:
	RenderingServer.global_shader_parameter_set("wind_strength", gusty_wind())
	RenderingServer.global_shader_parameter_set("wind_dir", wind_dir)
	RenderingServer.global_shader_parameter_set("wave_height", wave_height)
	RenderingServer.global_shader_parameter_set("storm", storm)
	RenderingServer.global_shader_parameter_set("ocean_time", ocean_time)
