extends Node3D

const Rules = preload("res://game/combat/rules.gd")
const DECK := Vector2(float(Rules.DATA.deck_width), 3.08)
const BODY_RADIUS := float(Rules.DATA.body_radius)
const WALK_SPEED := float(Rules.DATA.walk_speed)
const WALK_BRAKING := float(Rules.DATA.walk_braking)
const WALK_ACCELERATION := float(Rules.DATA.walk_acceleration)
const WALL_THICKNESS := .25
const FLOOR_TOP := 0.0
const PLAY_LIMIT := DECK * .5 - Vector2.ONE * (BODY_RADIUS + .02)
const STONE := preload("res://game/world/courtyard_stone.gdshader")
const STONE_SURFACE := preload("res://game/assets/arena/temple_stone.jpg")
const SKY := preload("res://game/world/temple_sky.gdshader")
const Stage := preload("res://game/world/temple_stage.gd")
const Fighter = preload("res://game/world/fighter_visual.gd")
const Effects = preload("res://game/world/effects.gd")

const Knockout = preload("res://game/world/knockout.gd")
var falls: Dictionary[Fighter, Knockout] = {}
var _lanterns: Array[Node3D] = []
var _debris: Array[RigidBody3D] = []
var actor := Fighter.new()
var rival: Fighter
var camera := Camera3D.new()
var _courtyard := preload("res://game/world/castle.gd").new()
var effects := Effects.new()
var _body := CharacterBody3D.new()
var _rim_light: OmniLight3D
var _environment: Environment
var stage := Stage.new()
var _shadow_lights: Array[OmniLight3D] = []
var _time := 0.0
var _mode := ""
var spotlight: Node3D
var _camera_target := Vector3.ZERO

func _ready() -> void:
	_build_room()
	add_child(_body)
	_body.position.y = .015
	var collider := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = BODY_RADIUS
	capsule.height = 1.77
	collider.shape = capsule
	collider.position.y = .89
	_body.add_child(collider)
	_body.add_child(actor)
	add_child(camera)
	effects.impact_seen.connect(_courtyard.react)
	add_child(_courtyard)
	add_child(effects)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.current = true
	set_mode("menu", true)

func set_mode(mode: String, immediate := false) -> void:
	clear_falls()
	_mode = mode
	stage.set_view(mode)
	stage.visible = mode != "training"
	var next_position := Vector3(1.35, .015, .45)
	var facing := -.32
	if mode == "training":
		next_position = Vector3(-1.55, .015, 0)
		facing = 1.41
	elif mode == "preview":
		next_position = Vector3.ZERO
		facing = -.18
	_body.position = next_position
	_body.velocity = Vector3.ZERO
	actor.rotation.y = facing
	actor.reset_springs()
	if immediate:
		_camera_target = Vector3(_body.position.x, 1.05, 0)
		camera.size = 4.05
		present(1.0)

func prepare_duel(local_id: String, local_model: PackedScene, rival_id: String, rival_model: PackedScene) -> bool:
	end_duel()
	if not actor.set_fighter(local_id, local_model):
		return false
	rival = Fighter.new()
	rival.load_on_ready = false
	rival.visible = false
	add_child(rival)
	return rival.set_fighter(rival_id, rival_model)

func start_duel(side: int) -> void:
	clear_falls()
	spotlight = null
	actor.visible = true
	rival.visible = true
	actor.reset_springs()
	rival.reset_springs()
	set_duel_pose(false, -1.55 if side == 0 else 1.55, 1 if side == 0 else -1)
	set_duel_pose(true, 1.55 if side == 0 else -1.55, -1 if side == 0 else 1)
	_mode = "duel"
	stage.set_view("training")
	stage.hide()
	present(1.0)

func set_duel_pose(other: bool, x: float, facing: int) -> void:
	var fighter := rival if other else actor
	var root := rival as Node3D if other else _body as Node3D
	root.position = Vector3(x, .015, 0)
	fighter.rotation.y = facing * PI * .5

func end_duel() -> void:
	clear_falls()
	spotlight = null
	actor.visible = true
	if is_instance_valid(rival):
		remove_child(rival)
		rival.queue_free()
		rival = null

func move_fighter(axis: float, delta: float) -> float:
	var velocity := _body.velocity
	velocity.x = move_toward(velocity.x, axis * WALK_SPEED, delta * (WALK_BRAKING if velocity.x * axis <= 0 else WALK_ACCELERATION))
	velocity.y = 0.0 if _body.is_on_floor() else velocity.y - 18 * delta
	var destination := _inside_deck(_body.position + velocity * delta)
	velocity.x = (destination.x - _body.position.x) / delta
	velocity.z = (destination.z - _body.position.z) / delta
	_body.velocity = velocity
	_body.move_and_slide()
	var clamped := _inside_deck(_body.position)
	if clamped.x != _body.position.x:
		_body.velocity.x = 0
	if clamped.z != _body.position.z:
		_body.velocity.z = 0
	if clamped.y != _body.position.y:
		_body.velocity.y = 0
	_body.position = clamped
	return _body.get_real_velocity().x / WALK_SPEED

func _inside_deck(at: Vector3) -> Vector3:
	return Vector3(clampf(at.x, -PLAY_LIMIT.x, PLAY_LIMIT.x), maxf(at.y, FLOOR_TOP),
		clampf(at.z, -PLAY_LIMIT.y, PLAY_LIMIT.y))

func _build_bounds() -> void:
	var wall_height := 3.4
	var inset := WALL_THICKNESS * .5
	for side in [-1.0, 1.0]:
		_static_box(self, Vector3(side * (DECK.x * .5 + inset), wall_height * .5, 0),
			Vector3(WALL_THICKNESS, wall_height, DECK.y + WALL_THICKNESS * 2))
		_static_box(self, Vector3(0, wall_height * .5, side * (DECK.y * .5 + inset)),
			Vector3(DECK.x, wall_height, WALL_THICKNESS))

func present(delta: float) -> void:
	_time += delta
	_rim_light.light_energy = 1.12 + .15 * sin(_time * .85)
	var target := Vector3(_body.position.x * .65, 1.06, 0)
	var offset := Vector3(.30, .43, 9)
	var size := 3.94
	match _mode:
		"duel":
			target.x = (_body.position.x + rival.position.x) * .5
			var gap := absf(_body.position.x - rival.position.x)
			var aspect := get_viewport().get_visible_rect().size.aspect()
			size = maxf(3.45, (gap + 2.35) / maxf(1.0, aspect))
			if spotlight != null:
				size = 2.65
				target = Vector3(spotlight.global_position.x + 1.04, 1.07, 0)
		"training":
			if rival != null:
				target.x = (_body.position.x + rival.position.x) * .5
				size = maxf(3.45, (absf(_body.position.x - rival.position.x) + 2.35) / maxf(1, get_viewport().get_visible_rect().size.aspect()))
		"menu":
			target = Vector3(_body.position.x - 1.21, 1.02, .2)
			offset = Vector3(.46, .32, 9)
			size = 2.51
		"home":
			target = Vector3(0, 1.36, -.32)
			offset = Vector3(.10, .18, 9.8)
			size = 3.36
		"passage":
			target = Vector3(-1.20, 1.27, -1.42)
			offset = Vector3(-2.32, .51, 9.7)
			size = 4.60
		"gallery":
			target = Vector3(0, 1.62, -2.65)
			offset = Vector3(0, .22, 8.9)
			size = 3.9
		"preview":
			target = Vector3(-.74, 1.07, 0)
			offset = Vector3(.20, .23, 8)
			size = 2.67
	if _mode in ["duel", "training"] and spotlight == null:
		size -= effects.punch_zoom
		camera.h_offset = sin(_time * 151) * effects.shake
		camera.v_offset = cos(_time * 123) * effects.shake * .7
	else:
		camera.h_offset = 0
		camera.v_offset = 0
	effects.shake = move_toward(effects.shake, 0, delta * .38)
	effects.punch_zoom = move_toward(effects.punch_zoom, 0, delta * 1.1)
	if not falls.is_empty():
		var x1 := actor.joint("Hips").x
		var x2 := rival.joint("Hips").x if rival else x1
		target = Vector3((x1 + x2) * .5, .88, 0)
		size = maxf(3.5, (absf(x1 - x2) + 2.9) / get_viewport().get_visible_rect().size.aspect())
	var alpha := 1.0 - exp(-delta * 7)
	_camera_target = _camera_target.lerp(target, alpha)
	camera.size = lerpf(camera.size, size, alpha)
	var battle := _mode in ["duel", "training"]
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE if battle else Camera3D.PROJECTION_ORTHOGONAL
	if battle:
		camera.fov = 43
		var distance := camera.size * .5 / tan(deg_to_rad(camera.fov * .5))
		offset = Vector3(0, distance * .086, distance)
	camera.position = _camera_target + offset
	camera.look_at(_camera_target)
	if _courtyard.visible != battle:
		_courtyard.visible = battle
		_environment.fog_sky_affect = .06 if battle else 1.0
		_environment.fog_light_color = Color("#576aa2") if battle else Color("#232629")
		_environment.fog_density = .018 if battle else .011
	if _courtyard.visible:
		var elapsed := delta if effects.process_mode != Node.PROCESS_MODE_DISABLED else 0.0
		_courtyard.advance(elapsed)

func apply_graphics(shadows: bool, glow: bool) -> void:
	_environment.glow_enabled = glow
	for light in _shadow_lights:
		light.shadow_enabled = shadows

func _build_room() -> void:
	var environment := WorldEnvironment.new()
	var env := Environment.new()
	_environment = env
	var sky := Sky.new()
	var sky_material := ShaderMaterial.new()
	sky_material.shader = SKY
	sky.sky_material = sky_material
	sky.radiance_size = Sky.RADIANCE_SIZE_32
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#a5a3a4")
	env.ambient_light_energy = .65
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = true
	env.glow_intensity = .37
	env.glow_bloom = .075
	env.fog_enabled = true
	env.fog_light_color = Color("#232629")
	env.fog_density = .011
	env.ssao_enabled = true
	env.ssao_radius = 1.05
	environment.environment = env
	add_child(environment)

	var stone := ShaderMaterial.new()
	stone.shader = STONE
	stone.set_shader_parameter("stone_surface", STONE_SURFACE)
	var outskirts := stone.duplicate() as ShaderMaterial
	outskirts.set_shader_parameter("stone", Color("#413934"))
	_box(Vector3(0, -.37, 0), Vector3(29, .20, 17), outskirts)
	_box(Vector3(0, FLOOR_TOP - .14, 0), Vector3(DECK.x, .28, DECK.y), stone, true)
	_build_bounds()
	add_child(stage)
	# The apron lies below the deck. Invisible gameplay walls never trap a falling body.
	_static_box(self, Vector3(0, -.37, 0), Vector3(29, .2, 17), Knockout.FLOOR)
	for side in [-1, 1]:
		var lamp := stage._stone_lantern(self, Vector3(side * (DECK.x * .5 + .45), -.27, -.14))
		_lanterns.append(lamp)
		var sensor := Area3D.new()
		sensor.collision_layer = 0
		sensor.collision_mask = Knockout.LIMB
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(.43, .95, .45)
		shape.shape = box
		shape.position.y = .475
		sensor.add_child(shape)
		lamp.add_child(sensor)
		sensor.body_entered.connect(_break_lantern.bind(lamp))
	var moonlight := DirectionalLight3D.new()
	moonlight.rotation_degrees = Vector3(-36, 146, 0)
	moonlight.light_color = Color("#b9c6e5")
	moonlight.light_energy = .66
	add_child(moonlight)
	# Light the fighters' edges without lifting the lanterns or the floor.
	var edge := DirectionalLight3D.new()
	edge.light_cull_mask = 2
	edge.rotation_degrees = Vector3(-18, 167, 0)
	edge.light_color = Color("#add9ff")
	edge.light_energy = 1.18
	add_child(edge)

	_lamp(Vector3(1.15, 3.6, 3.9), Color("#ffe3c2"), 2.40, 8, true)
	_lamp(Vector3(-4.3, 3.15, 2.6), Color("#b8cbe6"), 1.15, 8, true)
	_lamp(Vector3(2.0, 3.08, -2.0), Color("#afbbd7"), 1.35, 7, false)
	_lamp(Vector3(-3.8, 1.78, -.9), Color("#f99851"), 1.55, 6, false)
	_lamp(Vector3(5.4, 2.3, .9), Color("#ffcb90"), 1.75, 8, false)
	_rim_light = _lamp(Vector3(3.38, 1.79, -2.9), Color("#f9a566"), 1.12, 6, false)

func _box(at: Vector3, size: Vector3, material: Material, collision := false) -> void:
	var part := MeshInstance3D.new()
	var model := BoxMesh.new()
	model.size = size
	part.mesh = model
	part.material_override = material
	part.position = at
	add_child(part)
	if collision:
		_static_box(part, Vector3.ZERO, size, 1 | Knockout.FLOOR)

func _static_box(parent: Node3D, at: Vector3, dimensions: Vector3, layer := 1) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = layer
	body.collision_mask = 0
	var collider := CollisionShape3D.new()
	var box := BoxShape3D.new()
	body.position = at
	box.size = dimensions
	collider.shape = box
	body.add_child(collider)
	parent.add_child(body)

func _lamp(at: Vector3, color: Color, energy: float, radius: float, shadows: bool) -> OmniLight3D:
	var light := OmniLight3D.new()
	light.position = at
	light.light_color = color
	light.light_energy = energy
	light.omni_range = radius
	light.shadow_enabled = shadows
	if shadows:
		_shadow_lights.append(light)
	add_child(light)
	return light


func knock_out(target: Fighter, direction: float, command: int) -> void:
	if falls.has(target):
		return
	var fall := Knockout.new()
	falls[target] = fall
	add_child(fall)
	fall.launch(target, direction, command)
	_courtyard.celebrate()

func clear_falls() -> void:
	_courtyard.reset_round()
	for fall: Knockout in falls.values():
		fall.restore()
	falls.clear()
	for piece in _debris:
		piece.queue_free()
	_debris.clear()
	for lamp in _lanterns:
		lamp.show()

func pause_falls(value: bool) -> void:
	for fall: Knockout in falls.values():
		fall.set_paused(value)
	for piece in _debris:
		piece.freeze = value

func _break_lantern(body: Node3D, lamp: Node3D) -> void:
	if not lamp.visible or falls.is_empty() or not body is RigidBody3D:
		return
	lamp.hide()
	_scatter.call_deferred(lamp, body.linear_velocity)

func _scatter(lamp: Node3D, velocity: Vector3) -> void:
	if lamp.visible or falls.is_empty():
		return
	for part in lamp.get_children():
		if not part is MeshInstance3D or part.name == "LampCore":
			continue
		var piece := RigidBody3D.new()
		piece.collision_layer = 0
		piece.collision_mask = Knockout.FLOOR
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = part.get_aabb().size
		shape.shape = box
		piece.add_child(shape)
		var visual := MeshInstance3D.new()
		visual.mesh = part.mesh
		visual.material_override = part.material_override
		piece.add_child(visual)
		add_child(piece)
		piece.global_transform = part.global_transform
		var spread: Vector3 = part.global_position - lamp.global_position
		piece.linear_velocity = velocity * .32 + spread * 2.3 + Vector3.UP * .46
		piece.angular_velocity = Vector3(3, spread.x * 11, -velocity.x)
		_debris.append(piece)
