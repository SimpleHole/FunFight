extends RefCounted

enum Scene {COURTYARD, HALL}

const ATMOSPHERE := preload("res://game/ui/atmosphere.gdshader")

class RainLayer extends ColorRect:
	const INTERVAL := 900.0
	const DURATION := 300.0
	const FADE_IN := 45.0
	const FADE_OUT := 60.0

	var _strength := -1.0

	func _process(_delta: float) -> void:
		var seconds := Time.get_ticks_msec() / 1000.0
		var strength := intensity_at(seconds)
		if not is_equal_approx(strength, _strength):
			_strength = strength
			(material as ShaderMaterial).set_shader_parameter("rain_strength", strength)

	static func intensity_at(elapsed: float) -> float:
		if elapsed < INTERVAL:
			return 0.0
		var phase := fposmod(elapsed, INTERVAL)
		var rise := smoothstep(0.0, FADE_IN, phase)
		var fall := 1.0 - smoothstep(DURATION - FADE_OUT, DURATION, phase)
		return rise * fall

static func add_atmosphere(parent: Control, scene: Scene) -> void:
	var layer := RainLayer.new()
	layer.name = "Atmosphere"
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var weather := ShaderMaterial.new()
	weather.shader = ATMOSPHERE
	weather.set_shader_parameter("sheltered", scene == Scene.HALL)
	layer.material = weather
	parent.add_child(layer)
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
