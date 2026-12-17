extends Node3D

signal impact_seen(strength: float)

const Preferences = preload("res://game/data/preferences.gd")

var shake := 0.0
var punch_zoom := 0.0
var _wave := Shader.new()
var _dust_mat := ShaderMaterial.new()
var _miss: AudioStreamWAV
var _hit: AudioStreamWAV
var _swing: AudioStreamWAV
var _step: AudioStreamWAV
var _guard: AudioStreamWAV

func _ready() -> void:
	_dust_mat.shader = Shader.new()
	_dust_mat.shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;
void fragment() {
	vec2 p = (UV - vec2(.5)) * 2.;
	float falloff = max(0., 1. - dot(p, p));
	ALBEDO = vec3(.72, .51, .33);
	ALPHA = falloff * falloff * .34;
}"""
	_wave.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, fog_disabled;
uniform sampler2D screen : hint_screen_texture, filter_linear, repeat_disable;
uniform float phase;
void fragment() {
	vec2 p = UV - vec2(0.5);
	float d = length(p);
	float edge = 1.0 - smoothstep(0.01, 0.095, abs(d - (0.07 + phase * 0.33)));
	float strength = edge * (1.0 - phase);
	ALBEDO = texture(screen, SCREEN_UV + p * 0.045 * strength).rgb;
	ALPHA = strength;
}"""
	_miss = _sound("miss", .19)
	_hit = _sound("hit", .21)
	_swing = _sound("swing", .24)
	_step = _sound("step", .13)
	_guard = _sound("guard", .23)

func step(at: Vector3) -> void:
	_play(_step, at, -12)

func windup(actor) -> void:
	_play(_swing, actor.global_position, -9)

func action(slot: int, actor, custom := false) -> void:
	if slot >= 2:
		return
	if not custom:
		var limb := "RightHand" if slot == 1 else "LeftHand"
		_flash(actor.joint(limb), false, actor, limb)
		return
	# A limb may accelerate a few frames after the active window starts.
	var ref := weakref(actor) as WeakRef
	var tracking := create_tween()
	tracking.tween_method(func(_fraction: float):
		var source = ref.get_ref()
		if source == null or not source.is_inside_tree():
			tracking.kill()
			return
		var limb: String = source.moving_limb()
		if not limb.is_empty():
			_flash(source.joint(limb), false, source, limb)
			tracking.kill()
	, 0.0, 1.0, .14)

func miss(actor) -> void:
	_play(_miss, actor.global_position, -8)
	_dust(actor.global_position, 3)

func impact(actor, guard: bool, ms := 65, event := "hit", low := false) -> void:
	var at: Vector3 = actor.joint("Hips" if low else "Chest")
	var force := clampf(ms / 100.0, .35, 1.6)
	impact_seen.emit(force * (.3 if guard else .85))
	actor.recoil = .13 if guard else .37 * force
	actor.cloth_impulse(force)
	shake = maxf(shake, .052 * force)
	punch_zoom = maxf(punch_zoom, .25 * force)
	var light := OmniLight3D.new()
	light.light_color = Color("#66fff6") if event == "parry" else (Color("#b7a6ff") if guard else Color("#ffac6c"))
	light.omni_range = 2.8
	light.light_energy = 3 * force
	add_child(light)
	light.global_position = at + Vector3(0,0,.5)
	var fade := light.create_tween()
	fade.tween_property(light, "light_energy", 0, .16)
	fade.tween_callback(light.queue_free)
	if ms >= 100:
		_ripple(at)
	_play(_guard if guard else _hit, at, -4)
	_flash(at, guard)
	_dust(actor.global_position, 7)

func _ripple(at: Vector3) -> void:
	var wave := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(1.8, 1.8)
	wave.mesh = quad
	var material := ShaderMaterial.new()
	material.shader = _wave
	wave.material_override = material
	wave.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(wave)
	wave.global_position = at + Vector3(0,0,.65)
	var tween := wave.create_tween()
	tween.tween_method(func(t: float): material.set_shader_parameter("phase", t), 0.0, 1.0, .26)
	tween.tween_callback(wave.queue_free)

func skid(actor, direction: float) -> void:
	_dust(actor.global_position, 6)
	for foot in ["LeftFoot", "RightFoot"]:
		var mark := MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.size = Vector2(.66, .075)
		mark.mesh = plane
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color = Color(.14, .09, .075, .56)
		mark.material_override = mat
		add_child(mark)
		var p: Vector3 = actor.joint(foot)
		mark.global_position = Vector3(p.x + direction * .28, .023, p.z)
		var fade := mark.create_tween()
		fade.tween_property(mark, "transparency", 1.0, .8)
		fade.tween_callback(mark.queue_free)

func _trail(actor, limb: String) -> void:
	var ribbon := MeshInstance3D.new()
	var mesh := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.vertex_color_use_as_albedo = true
	ribbon.mesh = mesh
	ribbon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ribbon)
	var points: Array[Vector3] = []
	var ref := weakref(actor) as WeakRef
	var tween := ribbon.create_tween()
	tween.tween_method(func(t: float):
		var source = ref.get_ref()
		if source == null or not source.is_inside_tree():
			ribbon.hide()
			return
		var p := ribbon.to_local(source.joint(limb))
		if points.is_empty() or points[-1].distance_to(p) > .012:
			points.append(p)
		if points.size() > 10:
			points.pop_front()
		if points.size() < 2:
			return
		mesh.clear_surfaces()
		mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP, mat)
		for i in points.size():
			var weight := float(i) / (points.size() - 1)
			var tangent := points[mini(i+1, points.size()-1)] - points[maxi(0, i-1)]
			var width := tangent.cross(Vector3.BACK).normalized() * .065 * weight
			mesh.surface_set_color(Color(1,.74,.42,.55 * weight * (1-t)))
			mesh.surface_add_vertex(points[i] + width)
			mesh.surface_set_color(Color(1,.32,.16,.06 * weight * (1-t)))
			mesh.surface_add_vertex(points[i] - width)
		mesh.surface_end()
	, 0.0, 1.0, .27)
	tween.tween_callback(ribbon.queue_free)

func _dust(at: Vector3, count: int) -> void:
	for i in count:
		var puff := MeshInstance3D.new()
		var quad := QuadMesh.new()
		quad.size = Vector2(.28, .17)
		puff.mesh = quad
		puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		puff.material_override = _dust_mat
		add_child(puff)
		puff.global_position = Vector3(at.x, .055, at.z + .12)
		var tween := puff.create_tween().set_parallel()
		tween.tween_property(puff, "position", puff.position + Vector3(randf_range(-.55,.55), randf_range(.04,.22), 0), .32)
		tween.tween_property(puff, "scale", Vector3.ONE * 2.3, .32)
		tween.tween_property(puff, "transparency", 1.0, .32)
		tween.chain().tween_callback(puff.queue_free)

func _flash(at: Vector3, guard: bool, actor = null, limb := "") -> void:
	if actor != null:
		_trail(actor, limb)
	var flash := Node3D.new()
	add_child(flash)
	flash.global_position = at
	flash.rotation.z = -.34 if actor != null else .51
	var color := Color("#bda7ff") if guard else Color("#ff8fc2" if actor != null else "#ffab48")
	var arc := ImmediateMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.vertex_color_use_as_albedo = true
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	var length := TAU if actor == null else 2.16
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
	if actor != null:
		var ref := weakref(actor) as WeakRef
		tween.tween_method(func(_t: float):
			var source = ref.get_ref()
			if source != null and source.is_inside_tree():
				flash.global_position = source.joint(limb)
			else:
				flash.hide()
		, 0.0, 1.0, .19)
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
			"hit":
				sample = (.46 * noise * exp(-phase * 21) + .77 * sin(TAU * (144*t - 290*t*t))) * exp(-phase * 5)
			"miss":
				sample = (.64 * filtered + .13 * sin(TAU * (380*t - 730*t*t))) * sin(PI * phase)
			"guard":
				sample = (.27 * filtered + .30 * sin(TAU * 585 * t) + .12 * sin(TAU * 969 * t)) * exp(-phase * 6)
			"step":
				sample = (.82 * filtered + .43 * sin(TAU * 79 * t)) * minf(1, phase * 35) * exp(-phase * 5.8)
		samples.encode_s16(i * 2, roundi(clampf(sample, -1, 1) * 27000))
	wav.data = samples
	return wav
