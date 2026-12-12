extends Control

signal binding_requested(index: int)
signal reset_bindings
signal save_requested(values: Dictionary)
signal sign_out_requested

const UiStyle = preload("res://game/ui/skin.gd")
const Controls = preload("res://game/data/controls.gd")
const Preferences = preload("res://game/data/preferences.gd")
const SECTIONS := ["Графика", "Звук", "Управление", "Интерфейс", "Учётная запись"]

var values: Dictionary
var nickname := ""
var key_buttons: Array[Button] = []
var key_status: Label
var _status: Label
var _tabs: Array[Button] = []
var _panels: Array[PanelContainer] = []
var _scroll := ScrollContainer.new()
var _groups := UiStyle.column(6)
var _options: Dictionary = {}
var _toggles: Dictionary = {}
var _sliders: Dictionary = {}
var _percentages: Dictionary = {}

func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	var sidebar := UiStyle.column(6)
	UiStyle.place(sidebar, self, Vector2(55, 98), Vector2(231, 0))
	var title := UiStyle.display_title("НАСТРОЙКИ", 27)
	title.custom_minimum_size.y = 61
	sidebar.add_child(title)
	for caption in SECTIONS:
		var index := _tabs.size()
		var tab := UiStyle.button(caption, func(): _select_section(index))
		tab.custom_minimum_size.y = 43
		tab.alignment = HORIZONTAL_ALIGNMENT_LEFT
		_tabs.append(tab)
		sidebar.add_child(tab)

	add_child(_scroll)
	_scroll.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_scroll.offset_left = 316
	_scroll.offset_top = 83
	_scroll.offset_right = -105
	_scroll.offset_bottom = -76
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.follow_focus = true
	_groups.size_flags_horizontal = SIZE_EXPAND_FILL
	_scroll.add_child(_groups)
	_build_graphics()
	_build_audio()
	_build_controls()
	_toggle(_section(3), "Показывать FPS", "fps")
	var account := _section(4)
	var profile := UiStyle.title(nickname, 14, UiStyle.MUTED)
	profile.size_flags_horizontal = SIZE_EXPAND_FILL
	profile.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	profile.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var account_row := UiStyle.row()
	account_row.add_child(profile)
	var sign_out := UiStyle.button("Выйти из аккаунта", func(): sign_out_requested.emit())
	sign_out.custom_minimum_size.y = 31
	account_row.add_child(sign_out)
	account.add_child(account_row)

	var footer := UiStyle.row(14)
	add_child(footer)
	footer.set_anchors_and_offsets_preset(PRESET_BOTTOM_WIDE)
	footer.offset_left = 316
	footer.offset_right = -105
	footer.offset_top = -69
	footer.offset_bottom = -27
	footer.add_child(UiStyle.button("↶  По умолчанию", _restore_defaults))
	_status = UiStyle.title("", 14, UiStyle.MUTED)
	_status.size_flags_horizontal = SIZE_EXPAND_FILL
	_status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	footer.add_child(_status)
	var save := UiStyle.button("СОХРАНИТЬ", func(): save_requested.emit(values), true)
	save.custom_minimum_size.x = 211
	footer.add_child(save)
	_refresh()
	_select_section(0, false)

func _build_graphics() -> void:
	var row := UiStyle.row(26)
	_section(0).add_child(row)
	var left := UiStyle.column(3)
	var right := UiStyle.column(3)
	for column in [left, right]:
		column.size_flags_horizontal = SIZE_EXPAND_FILL
		row.add_child(column)
	_option(left, "Режим отображения", "fullscreen", ["В окне", "Полный экран"], [false, true])
	var widths := [960, 1280, 1600, 1920, 2560, 3840]
	widths.append(values.width)
	widths.sort()
	var sizes: Array[String] = []
	var available: Array = []
	for width: int in widths:
		var actual := Preferences.display_size(get_window().current_screen, width)
		if (actual.x == width or width in [Preferences.DEFAULTS.width, values.width]) and not available.has(width):
			var text := "%d × %d" % [actual.x, actual.y]
			if text not in sizes:
				available.append(width)
				sizes.append(text)
	_option(left, "Размер окна", "width", sizes, available)
	_option(left, "Сглаживание MSAA", "quality", ["Выключено", "2×", "4×"], [0, 1, 2])
	_toggle(right, "Вертикальная синхронизация", "vsync")
	_toggle(right, "Сглаживание TAA", "taa")
	_toggle(right, "Тени", "shadows")
	_toggle(right, "Свечение", "glow")

func _build_audio() -> void:
	var section := _section(1)
	for item in [["Общая громкость", "master"], ["Эффекты", "effects"]]:
		var key: String = item[1]
		var row := UiStyle.row(12)
		var caption := UiStyle.title(item[0], 14)
		caption.custom_minimum_size.x = 184
		caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(caption)
		var slider := HSlider.new()
		slider.custom_minimum_size.y = 20
		slider.max_value = 100
		slider.size_flags_horizontal = SIZE_EXPAND_FILL
		slider.accessibility_name = item[0]
		row.add_child(slider)
		var percentage := UiStyle.title("", 14)
		percentage.custom_minimum_size.x = 48
		percentage.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(percentage)
		slider.value_changed.connect(func(value: float):
			values[key] = roundi(value)
			percentage.text = "%d%%" % values[key]
			_status.text = ""
		)
		_sliders[key] = slider
		_percentages[key] = percentage
		section.add_child(row)

func _build_controls() -> void:
	var section := _section(2)
	var groups := UiStyle.row(16)
	section.add_child(groups)
	var movement := _control_group(groups, "Перемещение", 1, range(0, 2))
	movement.custom_minimum_size.x = 196
	var divider := VSeparator.new()
	divider.add_theme_stylebox_override("separator", UiStyle.box(UiStyle.LINE))
	groups.add_child(divider)
	_control_group(groups, "Приёмы", 2, range(2, 6))
	var footer := UiStyle.row(10)
	section.add_child(footer)
	var reset := UiStyle.button("↶  Сбросить клавиши", func(): reset_bindings.emit())
	reset.custom_minimum_size.y = 26
	reset.add_theme_font_size_override("font_size", 13)
	footer.add_child(reset)
	key_status = UiStyle.title("Выберите клавишу для изменения.", 13, UiStyle.MUTED)
	key_status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	key_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	key_status.size_flags_horizontal = SIZE_EXPAND_FILL
	footer.add_child(key_status)
	var pause := _binding_row(Controls.LABELS.size() - 1)
	pause.size_flags_horizontal = SIZE_SHRINK_END
	footer.add_child(pause)

func _control_group(parent: HBoxContainer, title: String, columns: int, indices: Array) -> VBoxContainer:
	var group := UiStyle.column(4)
	group.size_flags_horizontal = SIZE_EXPAND_FILL
	group.size_flags_stretch_ratio = float(columns)
	parent.add_child(group)
	group.add_child(UiStyle.heading(title, 13, UiStyle.AMBER))
	var grid := GridContainer.new()
	grid.columns = columns
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", 4)
	group.add_child(grid)
	for index: int in indices:
		grid.add_child(_binding_row(index))
	return group

func _binding_row(index: int) -> HBoxContainer:
	var row := UiStyle.row(8)
	row.size_flags_horizontal = SIZE_EXPAND_FILL
	var caption := UiStyle.title(Controls.LABELS[index], 13)
	caption.size_flags_horizontal = SIZE_EXPAND_FILL
	caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(caption)
	var key := UiStyle.button("", func(): binding_requested.emit(index))
	key.custom_minimum_size = Vector2(48, 24)
	key.add_theme_font_size_override("font_size", 12)
	key.accessibility_name = Controls.LABELS[index]
	row.add_child(key)
	key_buttons.append(key)
	return row

func _section(index: int) -> VBoxContainer:
	var panel := PanelContainer.new()
	_panels.append(panel)
	_groups.add_child(panel)
	var content := UiStyle.column(2)
	panel.add_child(content)
	var heading := UiStyle.heading("◇  " + SECTIONS[index].to_upper(), 14)
	heading.custom_minimum_size.y = 20
	content.add_child(heading)
	var divider := HSeparator.new()
	divider.add_theme_stylebox_override("separator", UiStyle.box(UiStyle.LINE))
	content.add_child(divider)
	return content

func _select_section(index: int, scroll_to := true) -> void:
	for i in _panels.size():
		var active := i == index
		_tabs[i].theme_type_variation = &"PrimaryButton" if active else &""
		var frame := UiStyle.box(Color("#171416f2") if active else Color("#111214ed"),
			Color("#a84a3d") if active else UiStyle.LINE, 1, 15, 5, 7)
		_panels[i].add_theme_stylebox_override("panel", frame)
	if scroll_to:
		_scroll.ensure_control_visible(_panels[index])

func _setting_row(column: VBoxContainer, caption: String, control: Control) -> void:
	var row := UiStyle.row(8)
	var label := UiStyle.title(caption, 13)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	control.accessibility_name = caption
	row.add_child(label)
	row.add_child(control)
	column.add_child(row)

func _option(column: VBoxContainer, caption: String, key: String, labels: Array, choices: Array) -> void:
	var select := OptionButton.new()
	select.custom_minimum_size = Vector2(120, 23)
	select.add_theme_font_size_override("font_size", 12)
	for text: String in labels:
		select.add_item(text)
	select.item_selected.connect(func(index: int):
		values[key] = choices[index]
		_status.text = ""
		_refresh()
	)
	_options[key] = [select, choices]
	_setting_row(column, caption, select)

func _toggle(column: VBoxContainer, caption: String, key: String) -> void:
	var toggle := CheckButton.new()
	toggle.toggled.connect(func(enabled: bool):
		values[key] = enabled
		_status.text = ""
	)
	toggle.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	toggle.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
	toggle.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
	_toggles[key] = toggle
	_setting_row(column, caption, toggle)

func save_result(saved: bool) -> void:
	_status.text = "Настройки сохранены." if saved else "Не удалось сохранить настройки."

func _restore_defaults() -> void:
	values = Preferences.DEFAULTS.duplicate()
	_refresh()
	_status.text = "Стандартные настройки выбраны."

func _refresh() -> void:
	for key: String in _options:
		var select := _options[key][0] as OptionButton
		var index: int = _options[key][1].find(values[key])
		if key == "width" and index == -1:
			var current := Preferences.display_size(get_window().current_screen, values.width)
			index = select.get_item_count() - 1
			for i in select.get_item_count():
				if select.get_item_text(i) == "%d × %d" % [current.x, current.y]:
					index = i
					break
		select.select(maxi(index, 0))
	_options.width[0].disabled = values.fullscreen
	for key: String in _toggles:
		_toggles[key].set_pressed_no_signal(values[key])
	for key: String in _sliders:
		_sliders[key].set_value_no_signal(values[key])
		_percentages[key].text = "%d%%" % values[key]
