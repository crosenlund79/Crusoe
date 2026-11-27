class_name Companion
extends Node3D
## The other survivor: a posed VoxelHumanoid slumped against the wreckage,
## breathing slowly, now and then shifting their head - and lifting it a
## little when the player comes close. Atmosphere only: no AI, dialogue,
## needs or following (deliberately undecided for later missions).

var body: VoxelHumanoid
var player: Node3D
var _t := 0.0
var _look := 0.0
var _head_base := Vector3.ZERO
var _torso_base := Vector3.ZERO
var _shift_t := 6.0
var _shift := 0.0


func _ready() -> void:
	body = VoxelHumanoid.new()
	body.look["shirt"] = Color(0.62, 0.7, 0.74)
	body.look["shorts"] = Color(0.32, 0.36, 0.44)
	add_child(body)
	body.pose_slumped()
	_head_base = body.head.rotation
	_torso_base = body.torso.rotation


func _process(delta: float) -> void:
	_t += delta
	# slow, heavy breathing
	var br := sin(_t * TAU / 4.6)
	body.torso.rotation = _torso_base + Vector3(-0.025 * br, 0, 0)
	body.torso.scale = Vector3(1.0 + 0.012 * br, 1.0, 1.0 + 0.02 * br)
	# occasionally stir
	_shift_t -= delta
	if _shift_t <= 0.0:
		_shift_t = randf_range(7.0, 15.0)
		_shift = randf_range(-0.2, 0.2)
	var near := 0.0
	if player:
		var d := player.global_position.distance_to(global_position)
		near = 1.0 - smoothstep(2.0, 5.0, d)
	_look = lerpf(_look, near, 1.0 - exp(-delta * 0.8))
	var head_target := _head_base + Vector3(-0.35 * _look, _shift * (1.0 - _look), 0.12 * _look)
	body.head.rotation = body.head.rotation.lerp(head_target, 1.0 - exp(-delta * 1.5))
