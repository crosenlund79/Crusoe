class_name Game
extends Node3D
## Mission 001 root: builds the island and wires the modules together with
## explicit references (no autoloads). Checkpoint A: the game starts here
## directly (no main menu); keys 1 / 2 / 3 switch the weather, Esc pauses
## (Esc again quits), F11 toggles fullscreen, N toggles fly mode.
## Performance diagnostics: F3..F8 (see PerfDiagnostics).

signal ready_to_play

var weather: WeatherState
var sky: SkyAndLight
var terrain: Terrain
var ocean: Ocean
var vegetation: Vegetation
var wreckage: Wreckage
var companion: Companion
var player: Player
var overlay: GameOverlay
var diagnostics: PerfDiagnostics
var loaded := false
## Tools (screenshots, smoke tests) set this to skip the staged wake-up.
var skip_intro := false
## Anti-aliasing, chosen once at startup (--aa=off|fxaa|msaa4|msaa8).
## (MSAA 2x is not offered: in testing it broke the ocean's depth read.)
var aa_mode := "msaa4"


func _ready() -> void:
	var aa_changed := _apply_launch_options()
	overlay = GameOverlay.new()
	add_child(overlay)
	weather = WeatherState.new()
	weather.name = "Weather"
	add_child(weather)
	sky = SkyAndLight.new()
	sky.name = "SkyAndLight"
	add_child(sky)
	sky.setup(weather)
	terrain = Terrain.new()
	terrain.name = "Terrain"
	add_child(terrain)
	terrain.progress.connect(overlay.set_progress)
	if aa_changed:
		await get_tree().process_frame
		await get_tree().process_frame
	await terrain.build()
	overlay.set_progress(0.92, "Palms and shrubs...")
	await get_tree().process_frame
	ocean = Ocean.new()
	ocean.name = "Ocean"
	add_child(ocean)
	ocean.setup(weather, terrain.data)
	vegetation = Vegetation.new()
	vegetation.name = "Vegetation"
	add_child(vegetation)
	vegetation.build(terrain.data, terrain.features)
	wreckage = Wreckage.new()
	wreckage.name = "Wreckage"
	add_child(wreckage)
	wreckage.build(terrain.data, terrain.features)
	companion = Companion.new()
	companion.name = "Companion"
	add_child(companion)
	companion.global_transform = wreckage.companion_spot
	_spawn_player()
	overlay.hide_loading()
	loaded = true
	diagnostics = PerfDiagnostics.new()
	diagnostics.name = "PerfDiagnostics"
	add_child(diagnostics)
	diagnostics.setup(self)
	if not skip_intro:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		player.start_intro(Vector3(0.05, 0, 1), companion.global_position + Vector3(0, 0.6, 0), overlay.fade)
		player.intro_finished.connect(overlay.show_hint)
	else:
		overlay.fade.color.a = 0.0
	ready_to_play.emit()


## Settings that must not change while the world exists (see SkyAndLight).
## Only touches the viewport when the value differs from the project
## default; returns true if it did (then one frame must render before the
## ocean is created, or its depth-texture read breaks).
func _apply_launch_options() -> bool:
	for a in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		if a.begins_with("--aa="):
			aa_mode = a.trim_prefix("--aa=")
	var vp := get_viewport()
	var ssaa := Viewport.SCREEN_SPACE_AA_FXAA if aa_mode == "fxaa" else Viewport.SCREEN_SPACE_AA_DISABLED
	var msaa: int = {"msaa4": Viewport.MSAA_4X, "msaa8": Viewport.MSAA_8X}.get(aa_mode, Viewport.MSAA_DISABLED)
	var changed := false
	if vp.screen_space_aa != ssaa:
		vp.screen_space_aa = ssaa
		changed = true
	if vp.msaa_3d != msaa:
		vp.msaa_3d = msaa
		changed = true
	return changed


func _spawn_player() -> void:
	player = Player.new()
	player.name = "Player"
	add_child(player)
	player.ocean = ocean
	companion.player = player
	reset_player()


## Back to the starting beach.
func reset_player() -> void:
	var s: Vector3 = terrain.features["start"]
	player.global_position = Vector3(s.x, terrain.data.ground_y(s.x, s.z) + 0.05, s.z)
	player.velocity = Vector3.ZERO
	player.face(Vector3(0.05, 0, 1))


func _process(_delta: float) -> void:
	if not loaded:
		return
	var cam := player.camera
	var under := cam.global_position.y < ocean.water_height(cam.global_position.x, cam.global_position.z) - 0.05
	overlay.set_underwater(under, weather.storm)


func _unhandled_input(event: InputEvent) -> void:
	if not loaded:
		return
	if event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		overlay.show_paused(false)
		return
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	match event.physical_keycode:
		KEY_ESCAPE:
			if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
				overlay.show_paused(true)
			else:
				get_tree().quit()
		KEY_1:
			weather.set_preset(WeatherState.Preset.CALM)
			overlay.toast("Weather: Calm")
		KEY_2:
			weather.set_preset(WeatherState.Preset.WINDY)
			overlay.toast("Weather: Windy")
		KEY_3:
			weather.set_preset(WeatherState.Preset.STORM)
			overlay.toast("Weather: Storm")
		KEY_F11:
			var fs := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if fs else DisplayServer.WINDOW_MODE_FULLSCREEN)
		KEY_N:
			player.noclip = not player.noclip
			overlay.toast("Fly mode: %s" % ("on (Space up, Ctrl down)" if player.noclip else "off"))
		KEY_R:
			reset_player()
			overlay.toast("Back on the beach")
		KEY_H, KEY_F1:
			overlay.show_hint()
