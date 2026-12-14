extends Control

const UiStyle = preload("res://game/ui/skin.gd")
const Models = preload("res://game/data/hero_models.gd")
const Profiles = preload("res://game/data/profiles.gd")
const Preview = preload("res://game/ui/heroes/hero_preview.gd")
const Tile = preload("res://game/ui/heroes/hero_tile.gd")
const CACHE_LIMIT := 24
const STAGE_COLORS := [Color("#c2533a"), Color("#a9a6a1"), Color("#cc944f")]

var profiles: Profiles
var thumbnails: Dictionary
var _paths: Dictionary
var _tiles: Dictionary = {}
var _remaining: Array[String] = []
var _selected: String
var _live: Preview
var _live_id := ""
var _working: Preview
var _group := HFlowContainer.new()
var _feedback: Label
var _headless := false

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_headless = DisplayServer.get_name() == "headless"
	_paths = Models.discover()
	_selected = str(profiles.profile.get("hero", Models.DEFAULT_ID))
	if not _paths.has(_selected):
		_selected = Models.DEFAULT_ID
	var glass := PanelContainer.new()
	glass.add_theme_stylebox_override("panel", UiStyle.box(Color("#100e1170"), UiStyle.LINE, 1, 18, 15, 8))
	add_child(glass)
	glass.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	glass.offset_left = 38
	glass.offset_right = -38
	glass.offset_top = 133
	glass.offset_bottom = -23
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE
	glass.add_child(scroll)
	_group.alignment = FlowContainer.ALIGNMENT_CENTER
	_group.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_group.add_theme_constant_override("h_separation", 36)
	_group.add_theme_constant_override("v_separation", 24)
	scroll.add_child(_group)
	_feedback = UiStyle.title("", 15, UiStyle.AMBER)
	add_child(_feedback)
	_feedback.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_feedback.offset_left = 57
	_feedback.offset_bottom = -25
	for id: String in _paths:
		var cached: Dictionary = thumbnails.get(_paths[id], {})
		if not cached.is_empty() and cached.modified == FileAccess.get_modified_time(_paths[id]):
			_add_tile(id, cached)
		else:
			_remaining.append(id)
	if _paths.is_empty():
		_feedback.text = "Совместимые модели не найдены."

func _process(_delta: float) -> void:
	if _working != null:
		return
	var path := Models.requested_path()
	if not path.is_empty():
		if Models.loading_scene():
			return
		var packed := Models.take_requested_scene()
		var id: String = _paths.find_key(path) if path in _paths.values() else ""
		if not id.is_empty():
			_build_preview(id, packed)
		return
	if _selected != _live_id and _paths.has(_selected):
		if not Models.request_scene(_paths[_selected]):
			_reject(_selected)
	elif not _remaining.is_empty():
		if not Models.request_scene(_paths[_remaining[0]]):
			_reject(_remaining[0])

func _build_preview(id: String, packed: PackedScene) -> void:
	if packed == null:
		_reject(id)
		return
	var preview := Preview.new()
	preview.play_gallery_animation = true
	add_child(preview)
	if not preview.open_model(id, packed):
		preview.queue_free()
		_reject(id)
		return
	if _tiles.has(id):
		if id == _selected:
			_show_live(id, preview)
		else:
			preview.queue_free()
		return
	if _headless:
		_add_tile(id, {})
		_remaining.erase(id)
		if id == _selected:
			_show_live(id, preview)
		else:
			preview.queue_free()
		return
	_working = preview
	preview.render_target_update_mode = SubViewport.UPDATE_ONCE
	RenderingServer.frame_post_draw.connect(_cache_preview.bind(id), CONNECT_ONE_SHOT)

func _cache_preview(id: String) -> void:
	if not is_inside_tree():
		return
	var preview := _working
	_working = null
	var image := preview.get_texture().get_image()
	if image == null or image.is_empty():
		preview.queue_free()
		_reject(id)
		return
	var silhouette := BitMap.new()
	silhouette.create_from_image_alpha(image, .22)
	var cached := {
		"texture": ImageTexture.create_from_image(image),
		"silhouette": silhouette,
		"modified": FileAccess.get_modified_time(_paths[id]),
	}
	if thumbnails.size() >= CACHE_LIMIT:
		thumbnails.erase(thumbnails.keys()[0])
	thumbnails[_paths[id]] = cached
	_add_tile(id, cached)
	_remaining.erase(id)
	if id == _selected:
		_show_live(id, preview)
	else:
		preview.queue_free()

func _add_tile(id: String, cached: Dictionary) -> void:
	var tile := Tile.new()
	tile.hero_name = Models.display_name(id, _paths[id])
	tile.select_whole_card = not Models.gallery_animation(id).is_empty()
	tile.stage_color = STAGE_COLORS[_paths.keys().find(id) % STAGE_COLORS.size()]
	tile.thumbnail = cached.get("texture")
	tile.silhouette = cached.get("silhouette")
	tile.chosen.connect(_choose.bind(id))
	_tiles[id] = tile
	_group.add_child(tile)
	var position := 0
	for before: String in _paths:
		if before == id:
			break
		if _tiles.has(before):
			position += 1
	_group.move_child(tile, position)
	tile.select(id == _selected, true)

func _show_live(id: String, preview: Preview) -> void:
	_drop_live()
	_live = preview
	_live_id = id
	_tiles[id].show_preview(preview)

func _drop_live() -> void:
	if _live != null:
		_tiles[_live_id].show_preview(null)
		remove_child(_live)
		_live.queue_free()
		_live = null
		_live_id = ""

func _choose(id: String) -> void:
	if id == _selected or not _tiles.has(id):
		return
	var next := profiles.profile.duplicate(true)
	next.hero = id
	if not profiles.save(next):
		_feedback.text = profiles.error
		return
	_feedback.text = ""
	if _tiles.has(_selected):
		_tiles[_selected].select(false)
	_selected = id
	_tiles[id].select(true)
	_drop_live()

func _reject(id: String) -> void:
	_remaining.erase(id)
	_paths.erase(id)
	if _tiles.has(id):
		_tiles[id].queue_free()
		_tiles.erase(id)
	if id == _selected:
		_selected = Models.DEFAULT_ID if _paths.has(Models.DEFAULT_ID) else ""
		if _tiles.has(_selected):
			_tiles[_selected].select(true)
	if _paths.is_empty():
		_feedback.text = "Совместимые модели не найдены."
