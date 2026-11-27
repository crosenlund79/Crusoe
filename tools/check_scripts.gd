extends SceneTree
## Dev check: load every script under res://src and res://tools, report parse errors.

func _initialize() -> void:
	var bad := 0
	for f in _scan("res://src") + _scan("res://tools"):
		var s: Variant = load(f)
		if not (s is GDScript) or not (s as GDScript).can_instantiate():
			print("FAIL ", f)
			bad += 1
	print("checked, failures: ", bad)
	quit(1 if bad > 0 else 0)


func _scan(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		out.append_array(_scan(dir.path_join(d)))
	return out
