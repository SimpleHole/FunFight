extends PanelContainer
## Menu portrait from the selected model, without editing its materials or animation.
const UI = preload("res://game/ui/skin.gd")
const Preview = preload("res://game/ui/heroes/hero_preview.gd")
const Stage = preload("res://game/ui/heroes/hero_stage.gdshader")

var _preview: Preview
var _art := UI.texture(null, Vector2.ZERO)

func _init(dimensions: Vector2, tint := Color("#158fdc")) -> void:
	custom_minimum_size = dimensions
	mouse_filter = MOUSE_FILTER_IGNORE
	add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	var stage := ColorRect.new()
	stage.mouse_filter = MOUSE_FILTER_IGNORE
	var shader := ShaderMaterial.new()
	shader.shader = Stage
	shader.set_shader_parameter("accent", tint)
	shader.set_shader_parameter("selected", true)
	stage.material = shader
	add_child(stage)
	add_child(_art)

func show_hero(id: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	if _preview == null:
		_preview = Preview.new()
		_preview.showcase = true
		add_child(_preview)
	if _preview.open_model(id, null):
		_preview.activate()
		_art.texture = _preview.get_texture()
