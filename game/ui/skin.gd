extends RefCounted

const INK := Color("#f3efeb")
const MUTED := Color("#b6b3b1")
const AMBER := Color("#f7c572")
const BLUE := Color("#e3ad83")
const LIME := Color("#a0d778")
const PINK := Color("#ed7959")
const LINE := Color("#c1b7ae38")
const BACK := Color("#161719")
const NESTED := Color("#1d1e20df")
const GLASS := preload("res://game/ui/glass.gdshader")
const CORNER := 8

static var _theme: Theme
static var _display_font: SystemFont
static var _serif_font: SystemFont

static func theme() -> Theme:
	if _theme != null:
		return _theme
	var result := Theme.new()
	result.default_font_size = 16
	var body := SystemFont.new()
	body.font_names = PackedStringArray(["SF Pro Text", "Helvetica Neue", "Aptos", "Arial"])
	result.default_font = body
	result.set_type_variation("PrimaryButton", "Button")
	for style: String in ["Button", "OptionButton", "CheckButton", "PrimaryButton"]:
		var primary := style == "PrimaryButton"
		result.set_color("font_color", style, Color("#fff5ec") if primary else INK)
		result.set_color("font_hover_color", style, Color("#fff5ec") if primary else Color.WHITE)
		result.set_color("font_pressed_color", style, Color("#fff5ec") if primary else Color.WHITE)
		result.set_color("font_disabled_color", style, Color("#8c8987"))
		result.set_stylebox("normal", style, box(Color("#7e2018") if primary else Color("#202123dc"),
			Color("#ee614bba") if primary else LINE, 1, 12, 6, 5))
		result.set_stylebox("hover", style, box(Color("#a1281c") if primary else Color("#303033"),
			Color("#ada49d88"), 1, 12, 6, 5))
		result.set_stylebox("pressed", style, box(Color("#6a150f") if primary else Color("#3d2927"),
			BLUE, 1, 12, 6, 5))
		result.set_stylebox("disabled", style, box(Color("#58565a34"), LINE, 1, 12, 6, 5))
		result.set_stylebox("focus", style, box(Color.TRANSPARENT, BLUE, 2, 14, 7, 13))
	for state in ["normal", "hover", "pressed"]:
		var light := {"normal": 1.0, "hover": 1.22, "pressed": .78}
		result.set_stylebox(state, "PrimaryButton", _lacquer(light[state]))
	for checked in [false, true]:
		var toggle: Texture2D = _toggle_art(checked)
		var name := "checked" if checked else "unchecked"
		result.set_icon(name, "CheckButton", toggle)
		result.set_icon(name + "_mirrored", "CheckButton", toggle)
	var diamond := _slider_art()
	for state in ["grabber", "grabber_highlight", "grabber_disabled"]:
		result.set_icon(state, "HSlider", diamond)
	result.set_stylebox("slider", "HSlider", box(Color("#303034"), Color.TRANSPARENT, 0, 0, 3, 3))
	result.set_stylebox("grabber_area", "HSlider", box(Color("#aa4236"), Color.TRANSPARENT, 0, 0, 3, 3))
	result.set_stylebox("grabber_area_highlight", "HSlider", box(Color("#d05446"), Color.TRANSPARENT, 0, 0, 3, 3))
	result.set_color("font_color", "Label", INK)
	result.set_color("font_color", "LineEdit", INK)
	result.set_color("font_placeholder_color", "LineEdit", MUTED)
	result.set_stylebox("normal", "LineEdit", box(Color("#111214ed"), LINE, 1, 12, 7, 12))
	result.set_stylebox("read_only", "LineEdit", box(Color("#17181bea"), LINE, 1, 12, 7, 12))
	result.set_color("selection_color", "LineEdit", Color("#772c24"))
	result.set_color("caret_color", "LineEdit", LIME)
	result.set_stylebox("focus", "LineEdit", box(Color.TRANSPARENT, BLUE, 1, 12, 7, 13))
	result.set_stylebox("panel", "PanelContainer", box(NESTED, LINE, 1, 14, 10, 16))
	result.set_stylebox("panel", "ItemList", box(Color("#101113df"), LINE, 1, 9, 7, 12))
	result.set_color("font_color", "ItemList", MUTED)
	result.set_color("font_selected_color", "ItemList", INK)
	result.set_color("guide_color", "ItemList", Color("#aeaba620"))
	result.set_constant("v_separation", "ItemList", 8)
	result.set_stylebox("scroll", "VScrollBar", box(Color.TRANSPARENT, Color.TRANSPARENT, 0, 3, 3, 6))
	for state in ["grabber", "grabber_highlight", "grabber_pressed"]:
		result.set_stylebox(state, "VScrollBar", box(Color("#9c918888"), Color.TRANSPARENT, 0, 3, 3, 6))
	for state in ["selected", "selected_focus", "hovered", "hovered_selected", "hovered_selected_focus"]:
		result.set_stylebox(state, "ItemList", box(Color("#72332a7d"), LINE, 1, 8, 4, 7))
	result.set_stylebox("panel", "PopupMenu", box(BACK, LINE, 1, 8, 6, 13))
	result.set_stylebox("hover", "PopupMenu", box(Color("#4a2724"), LINE, 1, 8, 6, 8))
	result.set_color("font_color", "PopupMenu", INK)
	result.set_stylebox("embedded_border", "Window", box(BACK, LINE, 1, 12, 11, 15))
	result.set_color("title_color", "Window", INK)
	result.set_stylebox("panel", "AcceptDialog", box(BACK, LINE, 1, 17, 14, 16))
	result.set_stylebox("background", "ProgressBar", box(Color("#111214bd"), LINE, 1, 0, 0, 6))
	result.set_stylebox("fill", "ProgressBar", box(BLUE, Color("#eba38c80"), 1, 0, 0, 6))
	_theme = result
	return result

# Nine-patch keeps the fine bevel intact at every button size.
static func _lacquer(light: float) -> StyleBoxTexture:
	const WIDTH := 144
	const HEIGHT := 48
	var image := Image.create_empty(WIDTH, HEIGHT, false, Image.FORMAT_RGBA8)
	for y in HEIGHT:
		for x in WIDTH:
			var uv := Vector2(float(x) / (WIDTH - 1), float(y) / (HEIGHT - 1))
			var shine := exp(-Vector2((uv.x - .42) * 1.7, uv.y * 1.9).length_squared() * 2.6)
			var grain := sin(x * 5.372 + y * 2.418) * .012
			var color := Color("#360e0d").lerp(Color("#a73526"), shine * .85 + .13 + grain)
			if x == 0 or y == 0 or x == WIDTH - 1 or y == HEIGHT - 1:
				color = Color("#a33529").lerp(Color("#f18a68"), shine * .6)
			if (x < 3 or x >= WIDTH - 3) and (y < 3 or y >= HEIGHT - 3):
				var edge := Vector2i(mini(x, WIDTH - 1 - x), mini(y, HEIGHT - 1 - y))
				color.a *= clampf(3.6 - (Vector2(3, 3) - Vector2(edge)).length(), 0, 1)
			image.set_pixel(x, y, color * Color(light, light, light))
	var style := StyleBoxTexture.new()
	style.texture = ImageTexture.create_from_image(image)
	style.set_texture_margin_all(4)
	style.content_margin_left = 13
	style.content_margin_right = 13
	style.content_margin_top = 5
	style.content_margin_bottom = 5
	return style

static func _toggle_art(checked: bool) -> Texture2D:
	var image := Image.create_empty(34, 18, false, Image.FORMAT_RGBA8)
	var fill := Color("#872f26") if checked else Color("#343337")
	var rim := Color("#ca5848") if checked else Color("#666367")
	var knob := Vector2(25.5 if checked else 8.5, 8.5)
	for y in image.get_height():
		for x in image.get_width():
			var point := Vector2(x, y)
			var edge := point.distance_to(Vector2(clampf(x, 8.5, 24.5), 8.5))
			var dot_edge := point.distance_to(knob)
			var color := fill.lerp(rim, clampf(edge - 7, 0, 1))
			color.a *= clampf(9 - edge, 0, 1)
			if dot_edge < 7:
				color = color.lerp(Color("#e5e0db").darkened(dot_edge * .014), clampf(7 - dot_edge, 0, 1))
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

static func card_frame() -> StyleBoxFlat:
	var frame := box(Color("#121214f1"), Color("#b9a99b68"), 1, 21, 18, 6)
	frame.shadow_color = Color("#030304a0")
	frame.shadow_size = 10
	frame.shadow_offset = Vector2(0, 4)
	return frame

static func display_title(value: String, size: int, color := INK) -> Label:
	if _serif_font == null:
		_serif_font = SystemFont.new()
		_serif_font.font_names = PackedStringArray(["Georgia", "Liberation Serif", "Times New Roman", "DejaVu Serif"])
		_serif_font.font_weight = 700
	var label := title(value, size, color)
	label.add_theme_font_override("font", _serif_font)
	return label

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
	var style := box(Color("#131416ed"), LINE, 1, 18, 15, CORNER)
	style.border_color = Color("#b5aba942")
	style.shadow_color = Color("#030304aa")
	style.shadow_size = 12
	style.shadow_offset = Vector2(0, 5)
	panel.add_theme_stylebox_override("panel", style)
	var layer := Node2D.new()
	layer.show_behind_parent = true
	panel.add_child(layer)
	var blur := ColorRect.new()
	blur.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var material := ShaderMaterial.new()
	material.shader = GLASS
	material.set_shader_parameter("radius", float(CORNER))
	blur.material = material
	layer.add_child(blur)
	panel.resized.connect(func():
		blur.size = panel.size
		material.set_shader_parameter("panel_size", panel.size)
	)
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
	if _display_font == null:
		_display_font = SystemFont.new()
		_display_font.font_names = PackedStringArray(["Arial", "Helvetica Neue", "Aptos Display", "Liberation Sans"])
		_display_font.font_weight = 800
	label.add_theme_font_override("font", _display_font)
	return label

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
	result.add_theme_color_override("font_color", INK if active else MUTED)
	result.add_theme_color_override("font_hover_color", INK)
	result.add_theme_stylebox_override("normal", box(
		Color("#8e251be8") if active else Color.TRANSPARENT, Color("#e3513f88") if active else Color.TRANSPARENT,
		1, 14, 4, 10))
	result.add_theme_stylebox_override("hover", box(Color("#302525df"), LINE, 1, 14, 4, 10))
	result.add_theme_stylebox_override("pressed", box(Color("#6f231c"), BLUE, 1, 14, 4, 10))
	result.add_theme_stylebox_override("focus", box(Color.TRANSPARENT, LIME, 1, 14, 4, 10))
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
