class_name VoxelHumanoid
extends Node3D
## A voxel person built from code: 10 body parts on a simple joint hierarchy
## (pelvis > torso > head / arms > forearms; pelvis > thighs > shins), each
## one voxel mesh pivoting at its joint. Faces +Z, stands on y = 0.
## Deliberately generic: the companion poses it today; an NPC controller or a
## remote co-op player could drive the same joints later.

const VS := 0.04
const RIGID := 1
const SOFT := 3

## Look: colours of skin, hair, shirt, shorts.
var look := {
	"skin": Color(0.74, 0.53, 0.39), "hair": Color(0.14, 0.1, 0.08),
	"shirt": Color(0.56, 0.68, 0.78), "shorts": Color(0.55, 0.5, 0.38),
}

var pelvis: Node3D
var torso: Node3D
var head: Node3D
var arm_l: Node3D
var arm_r: Node3D
var fore_l: Node3D
var fore_r: Node3D
var thigh_l: Node3D
var thigh_r: Node3D
var shin_l: Node3D
var shin_r: Node3D

static var _material: ShaderMaterial


static func material() -> ShaderMaterial:
	if _material == null:
		_material = ShaderMaterial.new()
		_material.shader = preload("res://src/voxel/voxel_model.gdshader")
		_material.set_shader_parameter("bevel", 0.18)
	return _material


func _ready() -> void:
	pelvis = _joint(self, Vector3(0, 0.92, 0), "")
	torso = _joint(pelvis, Vector3.ZERO, "torso")
	head = _joint(torso, Vector3(0, 0.58, 0.0), "head")
	arm_l = _joint(torso, Vector3(0.2, 0.52, 0), "upper_arm")
	arm_r = _joint(torso, Vector3(-0.2, 0.52, 0), "upper_arm")
	fore_l = _joint(arm_l, Vector3(0, -0.29, 0), "forearm")
	fore_r = _joint(arm_r, Vector3(0, -0.29, 0), "forearm")
	thigh_l = _joint(pelvis, Vector3(0.1, 0.02, 0), "thigh")
	thigh_r = _joint(pelvis, Vector3(-0.1, 0.02, 0), "thigh")
	shin_l = _joint(thigh_l, Vector3(0, -0.43, 0), "shin")
	shin_r = _joint(thigh_r, Vector3(0, -0.43, 0), "shin")


func _joint(parent: Node3D, at: Vector3, part: String) -> Node3D:
	var j := Node3D.new()
	j.position = at
	parent.add_child(j)
	if part != "":
		var mi := MeshInstance3D.new()
		mi.mesh = part_mesh(part, look)
		j.add_child(mi)
	return j


static func part_mesh(part: String, lk: Dictionary) -> ArrayMesh:
	var a := part_arrays(part, lk)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	mesh.surface_set_material(0, material())
	return mesh


static func part_arrays(part: String, lk: Dictionary) -> Array:
	var skin: Color = lk["skin"]
	var shirt: Color = lk["shirt"]
	var shorts: Color = lk["shorts"]
	var hair: Color = lk["hair"]
	var s: Sculpt
	match part:
		"torso":
			s = Sculpt.new(Vector3(-0.24, -0.06, -0.14), Vector3(0.24, 0.62, 0.14), VS, 1)
			# shorts / hips
			s.ball(Vector3(0, 0.05, 0), Vector3(0.19, 0.12, 0.13), SOFT, shorts, 0.06)
			# shirt: torn hem, wet patches, one button line
			for yi in range(2, 15):
				var y := yi * VS
				var w := 0.18 + 0.04 * smoothstep(0.1, 0.45, y)
				var d := 0.12 + 0.015 * sin(y * 6.0)
				s.ball(Vector3(0, y, 0), Vector3(w, VS * 0.6, d), SOFT, shirt, 0.07)
			# open collar: skin at the neck
			s.ball(Vector3(0, 0.55, 0.05), Vector3(0.06, 0.05, 0.05), RIGID, skin, 0.04)
			s.ball(Vector3(0, 0.6, 0), Vector3(0.06, 0.04, 0.05), RIGID, skin, 0.04)
			# tears in the shirt
			s.box(Vector3(0.05, 0.18, 0.1), Vector3(0.12, 0.24, 0.12), RIGID, skin)
			s.box(Vector3(-0.15, 0.32, 0.08), Vector3(-0.11, 0.36, 0.12), RIGID, skin)
		"head":
			s = Sculpt.new(Vector3(-0.14, -0.02, -0.16), Vector3(0.14, 0.34, 0.16), VS, 2)
			s.ball(Vector3(0, 0.04, 0), Vector3(0.05, 0.06, 0.05), RIGID, skin, 0.03)
			s.ball(Vector3(0, 0.19, 0.0), Vector3(0.105, 0.13, 0.115), RIGID, skin, 0.04)
			# hair: messy, salt-crusted
			s.ball(Vector3(0, 0.25, -0.02), Vector3(0.11, 0.1, 0.11), RIGID, hair, 0.1)
			s.box(Vector3(-0.11, 0.2, -0.1), Vector3(0.11, 0.3, -0.02), RIGID, hair, 0.1)
			# face (+Z): closed eyes, brows, nose, stubble
			s.box(Vector3(0.025, 0.2, 0.1), Vector3(0.06, 0.2, 0.11), RIGID, skin.darkened(0.45))
			s.box(Vector3(-0.06, 0.2, 0.1), Vector3(-0.025, 0.2, 0.11), RIGID, skin.darkened(0.45))
			s.box(Vector3(-0.06, 0.24, 0.1), Vector3(0.06, 0.24, 0.11), RIGID, hair)
			s.box(Vector3(-0.01, 0.15, 0.11), Vector3(0.01, 0.19, 0.13), RIGID, skin.darkened(0.08))
			s.box(Vector3(-0.07, 0.08, 0.06), Vector3(0.07, 0.12, 0.11), RIGID, skin.darkened(0.25))
			s.box(Vector3(-0.025, 0.11, 0.11), Vector3(0.025, 0.11, 0.115), RIGID, Color(0.45, 0.25, 0.22))
		"upper_arm":
			s = Sculpt.new(Vector3(-0.08, -0.32, -0.08), Vector3(0.08, 0.04, 0.08), VS, 3)
			s.line(Vector3(0, 0.0, 0), Vector3(0, -0.15, 0), 0.075, SOFT, shirt, 0.07)  # short sleeve
			s.line(Vector3(0, -0.15, 0), Vector3(0, -0.29, 0), 0.06, RIGID, skin, 0.04)
		"forearm":
			s = Sculpt.new(Vector3(-0.07, -0.4, -0.07), Vector3(0.07, 0.03, 0.07), VS, 4)
			s.line(Vector3(0, 0.0, 0), Vector3(0, -0.25, 0), 0.055, RIGID, skin, 0.04)
			s.ball(Vector3(0, -0.31, 0.01), Vector3(0.055, 0.065, 0.04), RIGID, skin, 0.04)
		"thigh":
			s = Sculpt.new(Vector3(-0.09, -0.46, -0.09), Vector3(0.09, 0.05, 0.09), VS, 5)
			s.line(Vector3(0, 0.0, 0), Vector3(0, -0.26, 0), 0.095, SOFT, shorts, 0.06)
			s.line(Vector3(0, -0.26, 0), Vector3(0, -0.43, 0), 0.075, RIGID, skin, 0.04)
		"shin":
			s = Sculpt.new(Vector3(-0.08, -0.48, -0.08), Vector3(0.08, 0.03, 0.22), VS, 6)
			s.line(Vector3(0, 0.0, 0), Vector3(0, -0.4, 0), 0.068, RIGID, skin, 0.04)
			s.ball(Vector3(0, -0.44, 0.07), Vector3(0.05, 0.04, 0.12), RIGID, skin.darkened(0.05), 0.04)
		_:
			s = Sculpt.new(Vector3(-0.1, -0.1, -0.1), Vector3(0.1, 0.1, 0.1), VS, 7)
	return s.arrays(0.04)


## Slumped against something, exhausted: one leg out, one knee up, head down.
func pose_slumped() -> void:
	pelvis.position = Vector3(0, 0.14, 0)
	pelvis.rotation = Vector3(-0.38, 0, 0.05)
	torso.rotation = Vector3(0.12, 0.05, 0.12)
	head.rotation = Vector3(0.5, 0.15, -0.28)
	thigh_l.rotation = Vector3(-1.12, 0.0, 0.18)
	shin_l.rotation = Vector3(0.12, 0, 0)
	thigh_r.rotation = Vector3(-1.8, 0.0, -0.12)
	shin_r.rotation = Vector3(1.65, 0, 0)
	arm_r.rotation = Vector3(-0.55, 0.0, -0.08)
	fore_r.rotation = Vector3(-1.0, 0, 0.25)
	arm_l.rotation = Vector3(0.35, 0.0, 0.14)
	fore_l.rotation = Vector3(-0.25, 0, 0)
