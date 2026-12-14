extends VBoxContainer

const UiStyle = preload("res://game/ui/skin.gd")
var guard: ProgressBar
var energy: ProgressBar
var status: Label
var _ttl := 0.0

func setup(parent: Control, at: Vector2, reverse := false) -> void:
	UiStyle.place(self, parent, at, Vector2(448, 64))
	mouse_filter = MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 3)
	guard = _bar("ЗАЩИТА", Color("#62ddcf"), reverse)
	energy = _bar("ЭНЕРГИЯ", Color("#f6bd60"), reverse)
	status = UiStyle.heading("", 17, UiStyle.AMBER)
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if reverse else HORIZONTAL_ALIGNMENT_LEFT
	add_child(status)

func _bar(caption: String, tint: Color, reverse: bool) -> ProgressBar:
	var row := UiStyle.row(8)
	add_child(row)
	var label := UiStyle.title(caption, 11, tint)
	label.custom_minimum_size.x = 70
	row.add_child(label)
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.value = 100
	bar.size_flags_horizontal = SIZE_EXPAND_FILL
	bar.size_flags_vertical = SIZE_SHRINK_CENTER
	bar.custom_minimum_size.y = 8
	bar.fill_mode = ProgressBar.FILL_END_TO_BEGIN if reverse else ProgressBar.FILL_BEGIN_TO_END
	bar.add_theme_stylebox_override("background", UiStyle.box(Color("#15141ded"), UiStyle.LINE, 0, 0, 0, 3))
	bar.add_theme_stylebox_override("fill", UiStyle.box(tint, Color.TRANSPARENT, 0, 0, 0, 3))
	row.add_child(bar)
	if reverse:
		row.move_child(label, 1)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	return bar

func update_values(durability: float, power: float, stunned: bool) -> void:
	guard.value = durability
	energy.value = power
	energy.modulate.a = 1.0 if power >= 50 else .55
	if stunned and _ttl <= .1:
		announce("ОГЛУШЕНИЕ", .12)

func announce(message: String, seconds := .65) -> void:
	_ttl = seconds
	status.text = message

func _process(delta: float) -> void:
	_ttl = maxf(0, _ttl - delta)
	status.modulate.a = minf(1, _ttl * 9)
