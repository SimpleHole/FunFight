extends Control

signal chosen

const UiStyle = preload("res://game/ui/skin.gd")
const Preview = preload("res://game/ui/heroes/hero_preview.gd")
const Outline = preload("res://game/ui/heroes/hero_outline.gdshader")
const Stage = preload("res://game/ui/heroes/hero_stage.gdshader")
const VIEW := Vector2(326, 202)

var hero_name: String
var select_whole_card := false
var stage_color: Color
var thumbnail: Texture2D
var silhouette: BitMap
var preview: Preview
var artwork := TextureRect.new()
var _outline := ShaderMaterial.new()
var _stage := ShaderMaterial.new()
var _selected := false
var _caption := Label.new()
var _down := false
var _dragged := false
var _origin := Vector2.ZERO
var _hover: Tween
var _stage_hover := 0.0
var _transition: Tween

func _ready() -> void:
	custom_minimum_size = VIEW + Vector2(0, 29)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var backdrop := ColorRect.new()
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage.shader = Stage
	_stage.set_shader_parameter("accent", stage_color)
	_stage.set_shader_parameter("hover", _stage_hover)
	backdrop.material = _stage
	UiStyle.place(backdrop, self, Vector2.ZERO, VIEW)
	artwork.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	artwork.mouse_filter = Control.MOUSE_FILTER_IGNORE
	artwork.texture = thumbnail
	artwork.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	artwork.pivot_offset = VIEW * .5
	_outline.shader = Outline
	artwork.material = _outline
	UiStyle.place(artwork, self, Vector2.ZERO, VIEW)
	var nameplate := _caption
	nameplate.text = hero_name.to_upper()
	nameplate.add_theme_font_override("font", UiStyle.display_font())
	nameplate.add_theme_font_size_override("font_size", 19)
	nameplate.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	nameplate.mouse_filter = MOUSE_FILTER_IGNORE
	nameplate.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	nameplate.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	UiStyle.place(nameplate, self, Vector2(7, VIEW.y - 12), Vector2(VIEW.x - 14, 42))
	mouse_entered.connect(func(): _highlight(1.022))
	mouse_exited.connect(func(): _highlight(1.0))

func show_preview(value: Preview) -> void:
	preview = value
	artwork.texture = preview.get_texture() if preview else thumbnail
	if preview:
		preview.activate()

func select(value: bool, immediate := false) -> void:
	_selected = value
	_caption.add_theme_stylebox_override("normal", UiStyle.plate(UiStyle.RED if value else UiStyle.SLOT, 6, 0))
	_stage.set_shader_parameter("selected", value)
	if _transition:
		_transition.kill()
	var opacity := 1.0 if value else 0.0
	if immediate:
		_outline.set_shader_parameter("selection", opacity)
	else:
		_transition = create_tween()
		_transition.set_trans(Tween.TRANS_SINE)
		_transition.tween_property(_outline, "shader_parameter/selection", opacity, .28)

func _highlight(value: float) -> void:
	if _hover:
		_hover.kill()
	_hover = create_tween().set_parallel().set_trans(Tween.TRANS_SINE)
	_hover.tween_property(artwork, "scale", Vector2.ONE * value, .2)
	_hover.tween_method(_set_stage_hover, _stage_hover, (value - 1.0) / .022, .2)
	var shade := 1.0 + (value - 1.0) * 2.4
	_hover.tween_property(artwork, "self_modulate", Color(shade, shade, shade), .2)

func _set_stage_hover(value: float) -> void:
	_stage_hover = value
	_stage.set_shader_parameter("hover", value)

func _hits_model(at: Vector2) -> bool:
	if silhouette == null:
		return false
	var local := artwork.get_transform().affine_inverse() * at
	if not Rect2(Vector2.ZERO, VIEW).has_point(local):
		return false
	var pixels := Vector2(silhouette.get_size())
	var drawn := pixels * minf(VIEW.x / pixels.x, VIEW.y / pixels.y)
	var point := local - (VIEW - drawn) * .5
	return Rect2(Vector2.ZERO, drawn).has_point(point) and silhouette.get_bitv(Vector2i(point / drawn * pixels))

func _can_select_at(at: Vector2) -> bool:
	return Rect2(Vector2.ZERO, size).has_point(at) if select_whole_card or at.y >= VIEW.y - 12 else _hits_model(at)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		mouse_default_cursor_shape = CURSOR_DRAG if _dragged and _down and preview else \
			(CURSOR_POINTING_HAND if _can_select_at(event.position) else CURSOR_ARROW)
		if not _down:
			return
		var was_dragging := _dragged
		_dragged = _dragged or event.position.distance_to(_origin) > 6
		if _dragged and preview:
			if not was_dragging:
				preview.drag(true)
			preview.turn(event.relative.x if was_dragging else event.position.x - _origin.x)
	elif event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				_origin = event.position
				_down = _can_select_at(event.position) or (_selected and Rect2(Vector2.ZERO, VIEW).has_point(event.position))
				_dragged = false
			else:
				if preview:
					preview.drag(false)
				if _down and not _dragged and not _selected and _can_select_at(event.position):
					chosen.emit()
				_down = false
		elif preview and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			preview.zoom(maxf(event.factor, 1.0) * (1.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0))
			accept_event()
