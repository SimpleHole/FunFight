extends SubViewport

const Fighter = preload("res://game/world/fighter_visual.gd")
const PREVIEW_SIZE := Vector2i(360, 474)
const YAW := -.45

var showcase := false
var motion_size := Vector2i.ZERO
var actor := Fighter.new()
var _pivot := Node3D.new()
var _camera := Camera3D.new()
var _base_size := 2.4
var _zoom := 1.0
var _yaw := YAW
var _idle_delay := 1.7
var _orbit_speed := 0.0
var _live := false
var _dragging := false
var _idle_player: AnimationPlayer

func _ready() -> void:
	size = Vector2i(560, 620) if showcase else PREVIEW_SIZE
	if motion_size != Vector2i.ZERO:
		size = motion_size
	own_world_3d = true
	transparent_bg = true
	msaa_3d = Viewport.MSAA_2X if motion_size == Vector2i.ZERO else Viewport.MSAA_DISABLED
	if motion_size != Vector2i.ZERO:
		positional_shadow_atlas_size = 0
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	var world := WorldEnvironment.new()
	var environment := Environment.new()
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("#d9c4b6") if showcase else Color("#c8d6f3")
	environment.ambient_light_energy = .53 if showcase else .68
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	world.environment = environment
	add_child(world)
	_light(Vector3(-2.8, 3.6, 4.5), Color("#ffe8d5"), 1.42 if showcase else 1.8)
	_light(Vector3(3.4, .8, 2.7), Color("#afaab3") if showcase else Color("#a6bdff"), .68 if showcase else .92)
	_light(Vector3(.4, 2.4, -3.7), Color("#f29462") if showcase else Color("#e4e4ff"), 1.35)
	add_child(_pivot)
	actor.load_on_ready = false
	_pivot.add_child(actor)
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.current = true
	add_child(_camera)
	set_process(false)

func open_model(id: String, packed: PackedScene) -> bool:
	if not actor.set_fighter(id, packed):
		return false
	if motion_size == Vector2i.ZERO:
		actor.animate_standing(.35)
	else:
		actor.static_stance = true
		actor.animate(.5, 0, 0, -1, 0)
	var has_bounds := false
	var bounds := AABB()
	for part in actor.find_children("*", "MeshInstance3D", true, false):
		var mesh := part as MeshInstance3D
		if mesh.mesh == null or not mesh.is_visible_in_tree():
			continue
		var box: AABB = actor.global_transform.affine_inverse() * mesh.global_transform * mesh.get_aabb()
		bounds = bounds.merge(box) if has_bounds else box
		has_bounds = true
	if not has_bounds:
		return false
	var center := bounds.get_center()
	var target := Vector3(0, center.y + (.12 if showcase else .08), 0)
	actor.position.x = -center.x
	actor.position.z = -center.z
	# Imported bounds include the outstretched arms, which fold in the idle stance.
	var span := Vector2(bounds.size.x, bounds.size.z).length()
	_base_size = maxf(bounds.size.y * (1.08 if showcase else 1.14), span * float(size.y) / size.x * .78)
	_camera.size = _base_size
	_camera.position = target + Vector3(0, .21, 4.6)
	_camera.look_at(target)
	_pivot.rotation.y = YAW
	if motion_size != Vector2i.ZERO:
		return true
	for player in actor.find_children("*", "AnimationPlayer", true, false):
		for clip: String in player.get_animation_list():
			if "idle" in clip.to_lower():
				_idle_player = player
				var animation: Animation = player.get_animation(clip).duplicate()
				animation.loop_mode = Animation.LOOP_LINEAR
				var library := AnimationLibrary.new()
				library.add_animation(&"idle", animation)
				player.add_animation_library(&"_hero_preview", library)
				player.play(&"_hero_preview/idle")
				player.advance(0)
				return true
	return true

func activate() -> void:
	_live = true
	render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	set_process(true)

func turn(by: float) -> void:
	_idle_delay = 2.2
	_orbit_speed = 0
	_yaw += by * .013

func zoom(by: float) -> void:
	_idle_delay = 2.2
	_orbit_speed = 0
	_zoom = clampf(_zoom * pow(.88, by), .52, 1.24)

func drag(active: bool) -> void:
	_dragging = active
	_idle_delay = 2.2

func _process(delta: float) -> void:
	if not _live:
		return
	if not _dragging and not showcase and motion_size == Vector2i.ZERO:
		_idle_delay -= delta
		_orbit_speed = move_toward(_orbit_speed, .25 if _idle_delay < 0 else 0.0, delta * .45)
		_yaw += _orbit_speed * delta
	# Keep the interpolated angle unwrapped so crossing 360 degrees is continuous.
	var ease_weight := 1.0 - exp(-delta * 15.0)
	_pivot.rotation.y = lerpf(_pivot.rotation.y, _yaw, ease_weight)
	_camera.size = lerpf(_camera.size, _base_size * _zoom, ease_weight)
	if _idle_player == null and motion_size == Vector2i.ZERO:
		actor.animate_standing(delta)

func _light(at: Vector3, color: Color, energy: float) -> void:
	var light := DirectionalLight3D.new()
	light.light_color = color
	light.light_energy = energy
	light.light_specular = .6
	add_child(light)
	light.position = at
	light.look_at(Vector3.ZERO)
