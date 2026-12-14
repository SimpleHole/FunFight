extends VBoxContainer

const UiStyle = preload("res://game/ui/skin.gd")
const Combat = preload("res://game/combat/combat_state.gd")
const WIDTH := 368
const INSET := 32
const GUARD := Color("#78ddd4")
const POWER := Color("#ffce83")

var health: ProgressBar
var guard: ProgressBar
var energy: ProgressBar
var status: Label
var fighter_name: Label
var markers := UiStyle.row(4)
var _number: Label
var _ttl := 0.0

func setup(parent: Control, caption: String, reverse: bool, friendly: bool, advanced := true) -> void:
	var at := Vector2(1280 - INSET - WIDTH if reverse else INSET, 18)
	UiStyle.place(self, parent, at, Vector2(WIDTH, 0))
	mouse_filter = MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 4)
	var panel := PanelContainer.new()
	panel.mouse_filter = MOUSE_FILTER_IGNORE
	panel.add_theme_stylebox_override("panel", UiStyle.box(Color("#100f16c4"), UiStyle.LINE, 1, 12, 7, 6))
	add_child(panel)
	var column := UiStyle.column(5)
	panel.add_child(column)
	var header := UiStyle.row(10)
	column.add_child(header)
	fighter_name = UiStyle.display_title(caption, 17)
	fighter_name.size_flags_horizontal = SIZE_EXPAND_FILL
	fighter_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var tint := UiStyle.AMBER if friendly else UiStyle.PINK
	_number = UiStyle.title("", 13, tint)
	_number.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(fighter_name)
	header.add_child(markers)
	header.add_child(_number)
	if reverse:
		header.move_child(_number, 0)
		header.move_child(markers, 1)
		fighter_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	health = _bar(tint, 7, reverse)
	health.max_value = Combat.MAX_HEALTH
	column.add_child(health)
	set_health(Combat.MAX_HEALTH)
	if advanced:
		var resources := UiStyle.row(16)
		column.add_child(resources)
		guard = _resource(resources, "Защита", GUARD, reverse)
		energy = _resource(resources, "Энергия", POWER, reverse)
		if reverse:
			resources.move_child(resources.get_child(1), 0)
	status = UiStyle.heading("", 15, UiStyle.AMBER)
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if reverse else HORIZONTAL_ALIGNMENT_LEFT
	status.add_theme_constant_override("outline_size", 3)
	status.add_theme_color_override("font_outline_color", Color("#100f16"))
	add_child(status)

func _resource(parent: HBoxContainer, caption: String, tint: Color, reverse: bool) -> ProgressBar:
	var row := UiStyle.row(7)
	row.size_flags_horizontal = SIZE_EXPAND_FILL
	parent.add_child(row)
	var label := UiStyle.title(caption, 12, tint)
	row.add_child(label)
	var bar := _bar(tint, 4, reverse)
	row.add_child(bar)
	if reverse:
		row.move_child(label, 1)
	return bar

func _bar(tint: Color, height: int, reverse: bool) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.mouse_filter = MOUSE_FILTER_IGNORE
	bar.value = 100
	bar.size_flags_horizontal = SIZE_EXPAND_FILL
	bar.size_flags_vertical = SIZE_SHRINK_CENTER
	bar.custom_minimum_size.y = height
	bar.fill_mode = ProgressBar.FILL_END_TO_BEGIN if reverse else ProgressBar.FILL_BEGIN_TO_END
	bar.add_theme_stylebox_override("background", UiStyle.box(Color("#ffffff30"), Color.TRANSPARENT, 0, 0, 0, 2))
	bar.add_theme_stylebox_override("fill", UiStyle.box(tint, Color.TRANSPARENT, 0, 0, 0, 2))
	return bar

func set_health(hp: int) -> void:
	health.value = hp
	_number.text = "%d HP" % hp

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
