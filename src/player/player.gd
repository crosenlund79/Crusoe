class_name Player
extends CharacterBody3D
## First-person castaway: walk / sprint / jump, mouse look, climbing single
## voxel steps (0.5 m) without jumping, wading and simple surface swimming
## with the waves, and a short staged wake-up on the beach.
##
## Input is read here directly; for later co-op the movement could take an
## input struct per peer instead (host-authoritative).

signal intro_finished

const WALK := 4.2
const SPRINT := 7.0
const SWIM := 2.6
const JUMP := 5.2
const GRAVITY := 16.0
const STEP := 0.56
const EYE := 1.62
const RADIUS := 0.3
const HEIGHT := 1.75
const LIMIT := 235.0   ## the current turns back anyone swimming this far out

var mouse_sensitivity := 0.0022
var ocean: Ocean
var noclip := false
var in_intro := false
var swimming := false
var head: Node3D
var camera: Camera3D
var _pitch := 0.0
var _cam_lag := 0.0
var _intro_t := 0.0
var _intro_from := {}
var _companion_at := Vector3.ZERO
var _sea_dir := Vector3(0, 0, 1)
var _fade: ColorRect
var _bob := 0.0


func _ready() -> void:
	collision_layer = 4
	collision_mask = 1 | 2
	floor_snap_length = 0.6
	floor_max_angle = deg_to_rad(50.0)
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = RADIUS
	cap.height = HEIGHT
	cs.shape = cap
	cs.position = Vector3(0, HEIGHT * 0.5, 0)
	add_child(cs)
	head = Node3D.new()
	head.position = Vector3(0, EYE, 0)
	add_child(head)
	camera = Camera3D.new()
	camera.fov = 75.0
	camera.near = 0.05
	camera.far = 16000.0
	head.add_child(camera)
	camera.current = true


## Face a direction (yaw only).
func face(dir: Vector3) -> void:
	rotation.y = atan2(-dir.x, -dir.z)


## Staged wake-up: lying on the sand, sit up, look at the companion, stand.
func start_intro(sea_dir: Vector3, companion_at: Vector3, fade: ColorRect) -> void:
	in_intro = true
	_intro_t = 0.0
	_sea_dir = sea_dir.normalized()
	_companion_at = companion_at
	_fade = fade
	face(_sea_dir.rotated(Vector3.UP, 0.25))


func skip_intro() -> void:
	if not in_intro:
		return
	_intro_t = 99.0


func _intro(delta: float) -> void:
	_intro_t += delta
	var t := _intro_t
	var sea_yaw := atan2(-_sea_dir.x, -_sea_dir.z)
	var to_c := _companion_at - global_position
	var comp_yaw := atan2(-to_c.x, -to_c.z)
	var height := 0.32
	var pitch := deg_to_rad(70.0)
	var yaw := sea_yaw + 0.25
	var k: float
	if t < 2.6:
		k = smoothstep(1.2, 2.6, t)
		pitch = lerpf(deg_to_rad(70.0), deg_to_rad(-8.0), k)
		height = lerpf(0.32, 0.95, k)
	elif t < 5.2:
		k = smoothstep(2.8, 4.6, t)
		height = 0.95
		pitch = lerpf(deg_to_rad(-8.0), deg_to_rad(-12.0), k)
		yaw = lerp_angle(sea_yaw + 0.25, comp_yaw, k)
	else:
		k = smoothstep(5.4, 7.2, t)
		height = lerpf(0.95, EYE, k)
		pitch = lerpf(deg_to_rad(-12.0), deg_to_rad(-3.0), k)
		yaw = lerp_angle(comp_yaw, sea_yaw - 0.15, k * 0.7)
	rotation.y = yaw
	_pitch = pitch
	head.rotation.x = _pitch
	head.position.y = height + sin(t * 1.3) * 0.01
	if _fade:
		_fade.color.a = 1.0 - smoothstep(0.2, 2.2, t)
	if t >= 7.4:
		in_intro = false
		head.position.y = EYE
		if _fade:
			_fade.color.a = 0.0
		intro_finished.emit()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and not in_intro:
		rotation.y -= event.relative.x * mouse_sensitivity
		_pitch = clampf(_pitch - event.relative.y * mouse_sensitivity, deg_to_rad(-88.0), deg_to_rad(88.0))
		head.rotation.x = _pitch


func _move_input() -> Vector3:
	var v := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
		v.y -= 1.0
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
		v.y += 1.0
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
		v.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
		v.x += 1.0
	v = v.limit_length(1.0)
	return (global_basis * Vector3(v.x, 0, v.y))


func _physics_process(delta: float) -> void:
	if in_intro:
		_intro(delta)
		if _move_input().length() > 0.1 and _intro_t > 1.5:
			skip_intro()
		return
	var wish := _move_input()
	var sprint := Input.is_physical_key_pressed(KEY_SHIFT)
	var jump := Input.is_physical_key_pressed(KEY_SPACE)
	if noclip:
		var mv := _move_vec()
		var fly := -camera.global_basis.z * -mv.y + camera.global_basis.x * mv.x
		fly.y += (1.0 if jump else 0.0) - (1.0 if Input.is_physical_key_pressed(KEY_CTRL) else 0.0)
		global_position += fly * (30.0 if sprint else 12.0) * delta
		velocity = Vector3.ZERO
		return
	var water := ocean.water_height(global_position.x, global_position.z) if ocean else -100.0
	var depth := water - global_position.y
	swimming = depth > 1.25
	var speed := (SPRINT if sprint else WALK)
	if swimming:
		speed = SWIM * (1.35 if sprint else 1.0)
	elif depth > 0.45:
		speed *= lerpf(1.0, 0.55, clampf((depth - 0.45) / 0.8, 0.0, 1.0))  # wading
	var target := wish * speed
	var accel := 14.0 if (is_on_floor() or swimming) else 3.0
	velocity.x = lerpf(velocity.x, target.x, 1.0 - exp(-accel * delta))
	velocity.z = lerpf(velocity.z, target.z, 1.0 - exp(-accel * delta))
	if swimming:
		# float with the head just above the surface, riding the waves
		var goal := water - 1.38 + (0.6 if jump else 0.0)
		velocity.y = lerpf(velocity.y, (goal - global_position.y) * 3.0, 1.0 - exp(-4.0 * delta))
	else:
		velocity.y -= GRAVITY * delta * (0.6 if depth > 0.2 else 1.0)
		if jump and is_on_floor():
			velocity.y = JUMP
	# the open sea does not let you go
	var flat := Vector2(global_position.x, global_position.z)
	if flat.length() > LIMIT:
		var back := -flat.normalized() * (flat.length() - LIMIT) * 0.8
		velocity.x += back.x * delta * 10.0
		velocity.z += back.y * delta * 10.0
	var was_floor := is_on_floor()
	var before := global_transform
	var want := Vector3(velocity.x, 0, velocity.z) * delta
	var y0 := global_position.y
	move_and_slide()
	var moved := Vector3(global_position.x - before.origin.x, 0, global_position.z - before.origin.z)
	if (was_floor or depth > 0.2) and want.length() > 0.001 and moved.length() < want.length() * 0.6:
		_try_step(before, want)
	# smooth the camera over steps up and down
	var dy := global_position.y - y0
	if is_on_floor() and absf(dy) > 0.05 and absf(dy) < 0.7:
		_cam_lag -= dy
	_cam_lag = clampf(_cam_lag, -0.7, 0.7)
	_cam_lag = lerpf(_cam_lag, 0.0, 1.0 - exp(-12.0 * delta))
	var hv := Vector2(velocity.x, velocity.z).length()
	if is_on_floor() and hv > 0.5:
		_bob += delta * hv * 1.9
	head.position.y = EYE + _cam_lag + sin(_bob) * 0.025 * clampf(hv / WALK, 0.0, 1.5)


func _move_vec() -> Vector2:
	var v := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_W):
		v.y -= 1.0
	if Input.is_physical_key_pressed(KEY_S):
		v.y += 1.0
	if Input.is_physical_key_pressed(KEY_A):
		v.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D):
		v.x += 1.0
	return v.limit_length(1.0)


## Climb a ledge up to STEP high: up, forward, down onto the new floor.
func _try_step(from: Transform3D, want: Vector3) -> void:
	var fwd := want.normalized() * maxf(want.length(), 0.18)
	var t := from
	var col := KinematicCollision3D.new()
	if test_move(t, Vector3(0, STEP, 0), col):
		return
	t.origin.y += STEP
	if test_move(t, fwd, col):
		return
	t.origin += fwd
	if not test_move(t, Vector3(0, -STEP - 0.1, 0), col):
		return
	if col.get_normal().y < 0.7:
		return
	t.origin += col.get_travel()
	if t.origin.y - from.origin.y < 0.05:
		return
	global_transform = t
	velocity.y = 0.0
	_cam_lag -= t.origin.y - from.origin.y
