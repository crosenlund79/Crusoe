class_name GameOverlay
extends CanvasLayer
## Checkpoint A screen layer: loading text, the black fade of the wake-up,
## an underwater tint, a controls hint, short toasts and the pause notice.

var fade: ColorRect
var _loading: Control
var _load_label: Label
var _bar: ProgressBar
var _water: ColorRect
var _hint: Label
var _toast: Label
var _paused: Label


func _ready() -> void:
	layer = 10
	_water = ColorRect.new()
	_water.set_anchors_preset(Control.PRESET_FULL_RECT)
	_water.color = Color(0.0, 0.32, 0.38, 0.0)
	_water.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_water)
	fade = ColorRect.new()
	fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	fade.color = Color(0, 0, 0, 1)
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(fade)
	_hint = _label(18, Control.PRESET_CENTER_BOTTOM, Vector2(0, -60))
	_hint.text = "WASD move  ·  Mouse look  ·  Shift sprint  ·  Space jump / swim up\n1 Calm  ·  2 Windy  ·  3 Storm  ·  N fly  ·  R back to beach  ·  F11 fullscreen  ·  Esc pause / quit\nF3 performance overlay  ·  F4 quality  ·  F5 dig / F6 fill  ·  F7 isolate systems  ·  F8 benchmark"
	_hint.modulate.a = 0.0
	_toast = _label(24, Control.PRESET_CENTER_TOP, Vector2(0, 60))
	_toast.modulate.a = 0.0
	_paused = _label(28, Control.PRESET_CENTER, Vector2.ZERO)
	_paused.text = "Paused\n\nClick to return to the island\nEsc again to quit"
	_paused.visible = false
	_loading = ColorRect.new()
	(_loading as ColorRect).color = Color(0.04, 0.1, 0.13)
	_loading.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_loading)
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.custom_minimum_size = Vector2(520, 0)
	box.position = Vector2(-260, -40)
	box.add_theme_constant_override("separation", 14)
	_loading.add_child(box)
	var title := Label.new()
	title.text = "A SHORE UNKNOWN"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 34)
	title.add_theme_color_override("font_color", Color(0.85, 0.93, 0.92))
	box.add_child(title)
	_load_label = Label.new()
	_load_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_load_label.add_theme_color_override("font_color", Color(0.6, 0.75, 0.76))
	box.add_child(_load_label)
	_bar = ProgressBar.new()
	_bar.max_value = 1.0
	_bar.show_percentage = false
	_bar.custom_minimum_size = Vector2(0, 6)
	box.add_child(_bar)


func _label(size: int, preset: int, offset: Vector2) -> Label:
	var l := Label.new()
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", Color(0.95, 0.97, 0.95))
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.75))
	l.add_theme_constant_override("outline_size", 6)
	l.set_anchors_preset(preset)
	l.grow_horizontal = Control.GROW_DIRECTION_BOTH
	l.grow_vertical = Control.GROW_DIRECTION_BOTH if preset == Control.PRESET_CENTER else (Control.GROW_DIRECTION_BEGIN if preset == Control.PRESET_CENTER_BOTTOM else Control.GROW_DIRECTION_END)
	l.position += offset
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(l)
	return l


func set_progress(f: float, text: String) -> void:
	_bar.value = f
	_load_label.text = text


func hide_loading() -> void:
	_loading.visible = false


func show_hint() -> void:
	var tw := _hint.create_tween()
	tw.tween_property(_hint, "modulate:a", 1.0, 0.8)
	tw.tween_interval(9.0)
	tw.tween_property(_hint, "modulate:a", 0.0, 2.0)


func toast(text: String) -> void:
	_toast.text = text
	var tw := _toast.create_tween()
	_toast.modulate.a = 1.0
	tw.tween_interval(1.6)
	tw.tween_property(_toast, "modulate:a", 0.0, 0.8)


func show_paused(on: bool) -> void:
	_paused.visible = on


func set_underwater(on: bool, storm: float) -> void:
	var a := 0.0
	if on:
		a = 0.5 + 0.3 * storm
	_water.color.a = lerpf(_water.color.a, a, 0.35)
