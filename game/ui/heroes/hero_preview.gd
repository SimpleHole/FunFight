extends SubViewport

const Fighter = preload("res://game/world/fighter_visual.gd")
const Models = preload("res://game/data/hero_models.gd")
const PREVIEW_SIZE := Vector2i(360, 474)
const YAW := -.45
const PREVIEW_CLIP := &"_hero_preview/loop"

var showcase := false
var play_gallery_animation := false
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
var _preview_player: AnimationPlayer

func _ready() -> void:
	size = Vector2i(800, 880) if showcase else PREVIEW_SIZE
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
	_light(Vector3(2.3, 1.8, -3.7), Color("#b7d9ff"), 2.65 if showcase else 2.0)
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
	_preview_player = null
	var gallery_clip := Models.gallery_animation(id) if play_gallery_animation else ""
	var has_gallery_clip := not gallery_clip.is_empty() and _prepare_animation(gallery_clip)
	if has_gallery_clip:
		actor.skeleton.reset_bone_poses()
		_play_preview_animation()
		_preview_player.seek(.36 + Models.SOMA_HERO_NAMES.keys().find(id) * .18, true)
		_preview_player.pause()
		actor.position.y = 0
	elif motion_size == Vector2i.ZERO:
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
	var framing_scale := Models.procedural_pose_scale(id)
	var target := Vector3(0, center.y + (.12 if showcase else .08) * framing_scale, 0)
	if id == Models.VETERAN_ID:
		# The webbed feet extend forward and the combat pose sits lower.
		target.y = center.y + bounds.size.y * (.005 if motion_size == Vector2i.ZERO else -.055)
	actor.position.x = -center.x
	actor.position.z = -center.z
	# Imported bounds include the outstretched arms, which fold in the idle stance.
	var span := Vector2(bounds.size.x, bounds.size.z).length()
	_base_size = maxf(bounds.size.y * (1.08 if showcase and id != Models.VETERAN_ID else 1.14), span * float(size.y) / size.x * .78)
	_camera.size = _base_size
	_camera.position = target + Vector3(0, .21, 4.6)
	_camera.look_at(target)
	if motion_size == Vector2i.ZERO:
		_yaw = {"aster": .38, Models.DEMON_ID: -.62, Models.FROG_ID: .24, Models.RED_FIGHTER_ID: -.25}.get(id, YAW)
	_pivot.rotation.y = _yaw
	if motion_size == Vector2i.ZERO and not has_gallery_clip and not showcase and _prepare_animation(""):
		_play_preview_animation()
	return true

func _prepare_animation(requested_clip: String) -> bool:
	for player in actor.find_children("*", "AnimationPlayer", true, false):
		for clip: String in player.get_animation_list():
			var matches := "idle" in clip.to_lower() if requested_clip.is_empty() else clip.get_file() == requested_clip
			if not matches:
				continue
			_preview_player = player
			var animation: Animation = player.get_animation(clip).duplicate()
			animation.loop_mode = Animation.LOOP_LINEAR
			var library := AnimationLibrary.new()
			library.add_animation(&"loop", animation)
			player.add_animation_library(&"_hero_preview", library)
			return true
	return false

func _play_preview_animation() -> void:
	_preview_player.play(PREVIEW_CLIP)
	_preview_player.advance(0)

func activate() -> void:
	if _preview_player != null and not _preview_player.is_playing():
		_play_preview_animation()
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
	if _preview_player == null and motion_size == Vector2i.ZERO:
		actor.animate_standing(delta)

func _light(at: Vector3, color: Color, energy: float) -> void:
	var light := DirectionalLight3D.new()
	light.light_color = color
	light.light_energy = energy
	light.light_specular = .6
	add_child(light)
	light.position = at
	light.look_at(Vector3.ZERO)
