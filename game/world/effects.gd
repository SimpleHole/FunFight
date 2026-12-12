extends Node3D

const Preferences = preload("res://game/data/preferences.gd")

var _swing: AudioStreamWAV
var _step: AudioStreamWAV
var _guard: AudioStreamWAV

func _ready() -> void:
	_swing = _sound("swing", .24)
	_step = _sound("step", .13)
	_guard = _sound("guard", .23)

func step(at: Vector3) -> void:
	_play(_step, at, -12)

func action(slot: int, at: Vector3) -> void:
	var guard := slot >= 2
	_play(_guard if guard else _swing, at, -6)
	var flash := Node3D.new()
	add_child(flash)
	flash.global_position = at
	flash.rotation.z = -.34 if slot == 0 else .51
	var color := Color("#bda7ff") if guard else Color("#ff8fc2")
	var arc := ImmediateMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.vertex_color_use_as_albedo = true
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	var length := TAU if guard else 2.16
	arc.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP, material)
	for i in range(29):
		var t := float(i) / 28
		var angle := (t - .5) * length
		var thickness := .030 * pow(sin(t * PI), .7) + .002
		var intensity := (.66 if guard else .9) * sin(t * PI)
		var point := Vector3(cos(angle) * .43, sin(angle) * .57, .18)
		arc.surface_set_color(Color(color, intensity))
		arc.surface_add_vertex(point * (1.0 - thickness))
		arc.surface_set_color(Color(color, 0.0))
		arc.surface_add_vertex(point * (1.0 + 5.2 * thickness))
	arc.surface_end()
	arc.surface_begin(Mesh.PRIMITIVE_TRIANGLES, material)
	var sparks := Color("#d8ff97") if guard else Color("#ffd6a0")
	for i in 5:
		var angle := lerpf(-length * .43, length * .43, float(i) / 4.0)
		var radius := 1.0 + .17 * float(i % 2)
		var point := Vector3(cos(angle) * .44 * radius, sin(angle) * .57 * radius, .2)
		_spark(arc, point, .019 + .007 * float(i % 3), sparks)
	arc.surface_end()
	var trail := MeshInstance3D.new()
	trail.mesh = arc
	flash.add_child(trail)
	var tween := flash.create_tween().set_parallel()
	tween.tween_property(flash, "scale", Vector3.ONE * (1.8 if guard else 1.34), .26).from(Vector3.ONE * .55)
	tween.tween_property(trail, "transparency", 1.0, .25).from(.02)
	tween.tween_property(flash, "position:x", flash.position.x + (.065 if guard else .40), .24)
	tween.chain().tween_callback(flash.queue_free)

func _spark(mesh: ImmediateMesh, at: Vector3, size: float, color: Color) -> void:
	var tips := [Vector3.UP, Vector3.RIGHT, Vector3.DOWN, Vector3.LEFT]
	for i in tips.size():
		var tip: Vector3 = tips[i]
		var next: Vector3 = tips[(i + 1) % tips.size()]
		mesh.surface_set_color(Color(color, .85))
		mesh.surface_add_vertex(at + (tip + next) * size * .20)
		mesh.surface_set_color(Color(color, .02))
		mesh.surface_add_vertex(at + tip * size * 1.8)
		mesh.surface_set_color(Color(color, .02))
		mesh.surface_add_vertex(at + next * size * 1.8)

func _play(stream: AudioStreamWAV, at: Vector3, volume: float) -> void:
	var player := AudioStreamPlayer3D.new()
	player.stream = stream
	player.bus = Preferences.EFFECTS_BUS
	player.volume_db = volume
	player.max_distance = 22
	player.unit_size = 6
	add_child(player)
	player.global_position = at
	player.finished.connect(player.queue_free)
	player.play()

func _sound(kind: String, seconds: float) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = 24000
	var samples := PackedByteArray()
	samples.resize(roundi(wav.mix_rate * seconds) * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 503
	var filtered := 0.0
	for i in samples.size() / 2:
		var t := float(i) / wav.mix_rate
		var phase := t / seconds
		var noise := rng.randf_range(-1, 1)
		filtered = lerpf(filtered, noise, .13 if kind == "swing" else .046)
		var sample := 0.0
		match kind:
			"swing":
				sample = (filtered * 1.2 + sin(TAU * (164 * t - 170 * t * t)) * .23) * pow(sin(phase * PI), 2)
			"guard":
				sample = (.27 * filtered + .30 * sin(TAU * 585 * t) + .12 * sin(TAU * 969 * t)) * exp(-phase * 6)
			"step":
				sample = (.82 * filtered + .43 * sin(TAU * 79 * t)) * minf(1, phase * 35) * exp(-phase * 5.8)
		samples.encode_s16(i * 2, roundi(clampf(sample, -1, 1) * 27000))
	wav.data = samples
	return wav
