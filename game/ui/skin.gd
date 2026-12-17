extends RefCounted

const INK := Color.WHITE
const MUTED := Color("#dce8f8")
const AMBER := Color("#ffe196")
const BLUE := Color("#94e4ff")
const LIME := Color("#75ffbe")
const PINK := Color("#ff9082")
const LINE := Color("#7091b4")
const BACK := Color("#0d192e")
const NESTED := Color("#203856")
const SILVER = preload("res://game/assets/moonstone/silver.svg")
const RED = preload("res://game/assets/moonstone/red.svg")
const NAV = preload("res://game/assets/moonstone/nav.svg")
const SLOT = preload("res://game/assets/moonstone/slot.svg")
const STEEL = preload("res://game/assets/moonstone/steel.svg")
const GOLD = preload("res://game/assets/moonstone/gold.svg")
const BRONZE = preload("res://game/assets/moonstone/bronze.svg")
const STAR = preload("res://game/assets/moonstone/star.svg")
const RANK = preload("res://game/assets/moonstone/rank.svg")
const POWER = preload("res://game/assets/moonstone/power.svg")
const SHIELD = preload("res://game/assets/moonstone/shield.svg")
const PLAY = preload("res://game/assets/moonstone/play.svg")
const CROWN = preload("res://game/assets/moonstone/crown.svg")
const RIBBON = preload("res://game/assets/moonstone/ribbon.svg")
const PODIUM = preload("res://game/assets/moonstone/podium.png")
const COURTYARD = preload("res://game/assets/moonstone/courtyard.png")

static var _theme: Theme
static var _display_font: SystemFont


static func theme() -> Theme:
	if _theme != null:
		return _theme
	var result := Theme.new()
	result.default_font_size = 16
	var body := SystemFont.new()
	body.font_names = PackedStringArray(["SF Pro Text", "Helvetica Neue", "Aptos", "Arial"])
	body.font_weight = 700
	result.default_font = body
	result.set_type_variation("PrimaryButton", "Button")
	var bold := display_font()
	for style: String in ["Button", "OptionButton", "CheckButton", "PrimaryButton"]:
		var art := RED if style == "PrimaryButton" else SILVER
		if style in ["OptionButton", "CheckButton"]:
			art = SLOT
		result.set_font("font", style, bold)
		result.set_color("font_outline_color", style, BACK)
		result.set_constant("outline_size", style, 5)
		result.set_constant("h_separation", style, 8)
		for state in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
			var skin := plate(SLOT if state == "disabled" else art, 11, 5)
			if state == "pressed" or state == "hover_pressed":
				skin.modulate_color = Color(.76, .8, .88)
			elif state == "hover":
				skin.modulate_color = Color(1.13, 1.13, 1.13)
			result.set_stylebox(state, style, skin)
			var key: String = "font_color" if state == "normal" else "font_" + state + "_color"
			result.set_color(key, style, Color("#89a2bc") if state == "disabled" else INK)
		result.set_stylebox("focus", style, box(Color.TRANSPARENT, AMBER, 2, 0, 0, 10))
	result.set_constant("outline_size", "Label", 3)
	result.set_color("font_outline_color", "Label", BACK)
	for checked in [false, true]:
		var toggle: Texture2D = _toggle_art(checked)
		var name := "checked" if checked else "unchecked"
		result.set_icon(name, "CheckButton", toggle)
		result.set_icon(name + "_mirrored", "CheckButton", toggle)
	var diamond := _slider_art()
	for state in ["grabber", "grabber_highlight", "grabber_disabled"]:
		result.set_icon(state, "HSlider", diamond)
	result.set_stylebox("slider", "HSlider", box(Color("#13253d"), Color.TRANSPARENT, 0, 0, 3, 3))
	result.set_stylebox("grabber_area", "HSlider", box(Color("#ef3830"), Color.TRANSPARENT, 0, 0, 3, 3))
	result.set_stylebox("grabber_area_highlight", "HSlider", box(Color("#ff8760"), Color.TRANSPARENT, 0, 0, 3, 3))
	result.set_color("font_color", "Label", INK)
	result.set_color("font_color", "LineEdit", INK)
	result.set_color("font_placeholder_color", "LineEdit", MUTED)
	result.set_stylebox("normal", "LineEdit", box(Color("#14253d"), LINE, 1, 12, 7, 12))
	result.set_stylebox("read_only", "LineEdit", box(Color("#243b53"), LINE, 1, 12, 7, 12))
	result.set_color("selection_color", "LineEdit", Color("#9b261c"))
	result.set_color("caret_color", "LineEdit", LIME)
	result.set_stylebox("focus", "LineEdit", box(Color.TRANSPARENT, BLUE, 1, 12, 7, 13))
	result.set_stylebox("panel", "PanelContainer", box(NESTED, LINE, 1, 14, 10, 16))
	result.set_stylebox("panel", "ItemList", box(Color("#12263e"), LINE, 1, 9, 7, 12))
	result.set_color("font_color", "ItemList", MUTED)
	result.set_color("font_selected_color", "ItemList", INK)
	result.set_color("guide_color", "ItemList", Color("#aeaba620"))
	result.set_constant("v_separation", "ItemList", 8)
	result.set_stylebox("scroll", "VScrollBar", box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 3, 3, 6))
	for state in ["grabber", "grabber_highlight", "grabber_pressed"]:
		result.set_stylebox(state, "VScrollBar", box(Color("#b4cbe9"), Color.TRANSPARENT, 0, 3, 3, 6))
	for state in ["selected", "selected_focus", "hovered", "hovered_selected", "hovered_selected_focus"]:
		result.set_stylebox(state, "ItemList", box(Color("#395372"), LINE, 1, 8, 4, 7))
	result.set_stylebox("panel", "PopupMenu", plate(STEEL, 10, 8))
	result.set_stylebox("hover", "PopupMenu", plate(RED, 6, 3))
	result.set_font("font", "PopupMenu", bold)
	result.set_font_size("font_size", "PopupMenu", 17)
	result.set_color("font_color", "PopupMenu", INK)
	result.set_color("font_hover_color", "PopupMenu", AMBER)
	result.set_color("font_outline_color", "PopupMenu", BACK)
	result.set_constant("outline_size", "PopupMenu", 4)
	result.set_constant("v_separation", "PopupMenu", 12)
	var selected := STAR.get_image()
	selected.resize(18, 18, Image.INTERPOLATE_LANCZOS)
	var selected_icon := ImageTexture.create_from_image(selected)
	var empty_icon := ImageTexture.create_from_image(Image.create_empty(18, 18, false, Image.FORMAT_RGBA8))
	for key in ["radio_checked", "radio_checked_disabled"]:
		result.set_icon(key, "PopupMenu", selected_icon)
	for key in ["radio_unchecked", "radio_unchecked_disabled"]:
		result.set_icon(key, "PopupMenu", empty_icon)
	result.set_stylebox("embedded_border", "Window", box(BACK, LINE, 1, 12, 11, 15))
	result.set_color("title_color", "Window", INK)
	result.set_stylebox("panel", "AcceptDialog", box(BACK, LINE, 1, 17, 14, 16))
	result.set_stylebox("background", "ProgressBar", box(Color("#102337"), LINE, 1, 0, 0, 6))
	result.set_stylebox("fill", "ProgressBar", box(BLUE, Color("#eba38c80"), 1, 0, 0, 6))
	_theme = result
	return result

# Nine-slice the bevels, leaving the central gradient free to stretch.
static func plate(art: Texture2D, x := 12, y := 8) -> StyleBoxTexture:
	var style := StyleBoxTexture.new()
	style.texture = art
	style.set_texture_margin_all(18 if art == STEEL else 11)
	style.set_expand_margin_all(0)
	style.content_margin_left = x
	style.content_margin_right = x
	style.content_margin_top = y
	style.content_margin_bottom = y + 2
	return style

static func backdrop(parent: Control, art: Texture2D = COURTYARD) -> TextureRect:
	var bg := texture(art, Vector2.ZERO)
	bg.stretch_mode = TextureRect.STRETCH_SCALE
	parent.add_child(bg)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if art == COURTYARD:
		bg.modulate = Color(.56, .63, .76)
	return bg

static func banner(parent: Control, caption: String) -> void:
	var ribbon := texture(RIBBON, Vector2.ZERO)
	place(ribbon, parent, Vector2(427, 79), Vector2(426, 64))
	var text := display_title(caption, 26)
	text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	ribbon.add_child(text)
	text.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

static func _toggle_art(checked: bool) -> Texture2D:
	var image := Image.create_empty(34, 18, false, Image.FORMAT_RGBA8)
	var fill := Color("#14c78a") if checked else Color("#344867")
	var rim := Color("#8effc1") if checked else Color("#0b1c34")
	var knob := Vector2(25.5 if checked else 8.5, 8.5)
	for y in image.get_height():
		for x in image.get_width():
			var point := Vector2(x, y)
			var edge := point.distance_to(Vector2(clampf(x, 8.5, 24.5), 8.5))
			var dot_edge := point.distance_to(knob)
			var color := fill.lerp(rim, clampf(edge - 7, 0, 1))
			color.a *= clampf(9 - edge, 0, 1)
			if dot_edge < 7:
				color = color.lerp(Color("#f4faff").darkened(dot_edge * .014), clampf(7 - dot_edge, 0, 1))
			image.set_pixel(x, y, color)
	return ImageTexture.create_from_image(image)

static func _slider_art() -> Texture2D:
	var image := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	for y in 16:
		for x in 16:
			var edge := absf(x - 7.5) + absf(y - 7.5)
			var color := Color("#bfb8b2").lerp(Color("#eee5db"), clampf(edge - 5.0, 0, 1))
			color.a *= clampf(8.5 - edge, 0, 1)
			image.set_pixel(x, y, color)
	return ImageTexture.create_from_image(image)

static func card_frame() -> StyleBoxTexture:
	return plate(STEEL, 21, 17)

static func display_font() -> SystemFont:
	if _display_font == null:
		_display_font = SystemFont.new()
		_display_font.font_names = PackedStringArray(["Arial Black", "Arial", "DejaVu Sans", "Liberation Sans"])
		_display_font.font_weight = 900
	return _display_font

static func display_title(value: String, size: int, color := INK) -> Label:
	return heading(value, size, color)

static func box(color: Color, border := Color.TRANSPARENT, width := 0, x := 0, y := 0, radius := 12) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.border_color = border
	style.set_border_width_all(width)
	style.set_corner_radius_all(radius)
	style.content_margin_left = x
	style.content_margin_right = x
	style.content_margin_top = y
	style.content_margin_bottom = y
	return style

static func glass_panel() -> PanelContainer:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", card_frame())
	return panel

static func title(value: String, size: int, color := INK) -> Label:
	var label := Label.new()
	label.text = value
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label

static func heading(value: String, size: int, color := INK) -> Label:
	var label := title(value, size, color)
	label.add_theme_font_override("font", display_font())
	label.add_theme_constant_override("outline_size", clampi(size / 4, 3, 8))
	label.add_theme_constant_override("shadow_offset_y", 2)
	label.add_theme_color_override("font_shadow_color", BACK)
	return label

static func metric(caption: String, value: String) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", plate(SLOT, 8, 5))
	var content := column(1)
	panel.add_child(content)
	for label in [heading(value, 20, AMBER), heading(caption, 12)]:
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		content.add_child(label)
	return panel

static func library_metrics(info: Dictionary) -> HBoxContainer:
	var content := row(8)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var captions := {"followers": "Подписчики", "publications": "Публикации", "downloads": "Скачивания", "likes": "Лайки"}
	for key in captions:
		content.add_child(metric(captions[key], str(int(info.get(key, 0)))))
	return content

static func notice(value: String, size := 15, color := MUTED) -> Label:
	var result := title(value, size, color)
	result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return result

static func button(value: String, action: Callable, prominent := false) -> Button:
	var result := Button.new()
	result.text = value
	result.custom_minimum_size.y = 39
	result.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	result.pressed.connect(action)
	if prominent:
		result.theme_type_variation = "PrimaryButton"
	var transition := func(target: Color):
		var tween: Tween = result.get_meta("appearance", null) if result.has_meta("appearance") else null
		if tween:
			tween.kill()
		tween = result.create_tween()
		tween.tween_property(result, "self_modulate", target, .13)
		result.set_meta("appearance", tween)
	result.mouse_entered.connect(func(): transition.call(Color(1.12, 1.10, 1.09)))
	result.mouse_exited.connect(func(): transition.call(Color.WHITE))
	result.button_down.connect(func(): transition.call(Color(.87, .89, .97)))
	result.button_up.connect(func(): transition.call(Color.WHITE))
	return result

static func navigation_tab(value: String, action: Callable, active := false, compact := false) -> Button:
	var result := button(value.to_upper(), action)
	result.custom_minimum_size.y = 37 if compact else 43
	result.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	result.add_theme_font_size_override("font_size", 13 if compact else 14)
	result.add_theme_stylebox_override("normal", plate(RED if active else SLOT, 12, 4))
	result.add_theme_stylebox_override("hover", plate(RED if active else SILVER, 12, 4))
	result.add_theme_stylebox_override("pressed", plate(RED, 12, 4))
	return result

static func field(placeholder: String, limit := 48) -> LineEdit:
	var result := LineEdit.new()
	result.placeholder_text = placeholder
	result.max_length = limit
	result.custom_minimum_size.y = 42
	return result

static func column(separation := 10) -> VBoxContainer:
	var result := VBoxContainer.new()
	result.mouse_filter = Control.MOUSE_FILTER_IGNORE
	result.add_theme_constant_override("separation", separation)
	return result

static func row(separation := 10) -> HBoxContainer:
	var result := HBoxContainer.new()
	result.mouse_filter = Control.MOUSE_FILTER_IGNORE
	result.add_theme_constant_override("separation", separation)
	return result

static func place(control: Control, parent: Node, at: Vector2, dimensions := Vector2.ZERO) -> void:
	parent.add_child(control)
	control.position = at
	control.size = dimensions

static func shade(parent: Control, from: Vector2, to: Vector2, colors: PackedColorArray, stops: PackedFloat32Array) -> void:
	var gradient := Gradient.new()
	gradient.colors = colors
	gradient.offsets = stops
	var texture := GradientTexture2D.new()
	texture.width = 256
	texture.height = 144
	texture.gradient = gradient
	texture.fill_from = from
	texture.fill_to = to
	var frame := TextureRect.new()
	frame.texture = texture
	frame.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(frame)
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

static func texture(image: Texture2D, dimensions: Vector2) -> TextureRect:
	var result := TextureRect.new()
	result.texture = image
	result.custom_minimum_size = dimensions
	result.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	result.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	result.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return result
