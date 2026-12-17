extends Control

const UiStyle = preload("res://game/ui/skin.gd")
const Profiles = preload("res://game/data/profiles.gd")
const HeroModels = preload("res://game/data/hero_models.gd")
const Take = preload("res://game/motion/take.gd")
const Preview = preload("res://game/ui/moves/move_preview.gd")
const Clips = preload("res://game/online/clips.gd")
const Exchange = preload("res://game/ui/moves/move_exchange.gd")
const Source = preload("res://game/ui/moves/move_source.gd")

const CARD_WIDTH := 266.0
const VICTORY := 4
const SLOT_NAMES := Profiles.SLOTS + ["Победа"]
const KINDS := ["", "attack", "block", "victory"]
const DRAG_THRESHOLD := 6.0

class MoveTile extends PanelContainer:
	var move: Dictionary
	var image: TextureRect

class Card extends MoveTile:
	var activity: Label
	var visibility: OptionButton
	var download: Button
	var like: Button
	var favorite: Button
	var progress: ProgressBar

class Slot extends MoveTile:
	var caption: Label
	var clear_button: Button

var profiles: Profiles
var resolve_take: Callable
var reveal_id := ""
var foreign := false
var source: Source
var _hero: String
var _model: PackedScene
var _still: Preview
var _rest_texture: Texture2D
var _poses := {}
var _poses_dirty := true
var _visible_cards: Array[Card] = []
var _modal: ColorRect
var _viewer: Preview
var _hover_previews: Array[Preview] = []
var _cards: Dictionary = {}
var _slots: Array[Slot] = []
var _slot_tweens: Array[Tween] = [null, null, null, null, null]
var _hovered: MoveTile
var _grid := GridContainer.new()
var _scroll := ScrollContainer.new()
var _search: LineEdit
const FEEDS := ["new", "week", "all", "following", "favorites"]
var _feed := OptionButton.new()
var _creator := ""
var _banner := PanelContainer.new()
var _author := UiStyle.heading("", 21, UiStyle.AMBER)
var _author_stats: HBoxContainer
var _follow: Button
var _filter: OptionButton
var _status: Label
var _empty: Label
var _candidate: Card
var _origin: Vector2
var _drag_pointer: Vector2
var _ghost: PanelContainer
var _drag_lift := 0.0
var _drop_slot := -1
var _settling := false
var _exchange := Exchange.new()
var _bones := PackedStringArray()
var _page := 1
var _previous := ""
var _next := ""
var _page_text: Label
var _previous_button: Button
var _next_button: Button
var _retry: Button
var _requested_page := {}
var _catalog_loading := false
var _search_delay: Timer
var _page_data: Dictionary = {}
var _fetch: Dictionary = {}
var _fetch_queue: Array[String] = []
var _save_requested: Dictionary = {}
var _publication_busy := false
var _published: Array = []

func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	add_child(_exchange)
	_exchange.key = profiles.exchange_key()
	_hero = str(profiles.profile.get("hero", HeroModels.DEFAULT_ID))
	var path := HeroModels.path_for(_hero)
	_model = load(path) as PackedScene if not path.is_empty() else null
	if DisplayServer.get_name() != "headless":
		_prepare_stance()
	for i in (1 if foreign else 2):
		var preview := _new_preview()
		preview.rested.connect(_reset_thumbnail.bind(preview))
		_hover_previews.append(preview)
	_bones = Clips.bone_names(_hover_previews[0].actor.skeleton)
	var layout := UiStyle.column(10)
	add_child(layout)
	layout.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	if not foreign:
		_make_slots(layout)
	var toolbar := UiStyle.row(9)
	layout.add_child(toolbar)
	_search = UiStyle.field("Поиск по названию или автору" if foreign else "Поиск по названию", 64 if foreign else 100)
	_search.size_flags_horizontal = SIZE_EXPAND_FILL
	_search.text_changed.connect(func(_text: String): _apply_filter())
	toolbar.add_child(_search)
	_filter = OptionButton.new()
	_filter.accessibility_name = "Тип приёма"
	for label in ["Все", "Удары", "Блоки"]:
		_filter.add_item(label)
	_filter.add_item("Победы")
	_filter.custom_minimum_size.x = 145
	_filter.item_selected.connect(func(_index: int): _apply_filter())
	toolbar.add_child(_filter)
	_banner.add_theme_stylebox_override("panel", UiStyle.plate(UiStyle.SLOT, 12, 8))
	var author_row := UiStyle.row(10)
	_banner.add_child(author_row)
	_author.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_author.size_flags_horizontal = SIZE_EXPAND_FILL
	author_row.add_child(_author)
	if foreign:
		for label in ["Новое", "Популярное за неделю", "Популярное за всё время", "От подписок", "Избранное"]:
			_feed.add_item(label)
		_feed.item_selected.connect(func(_index: int): _creator_page(""))
		toolbar.add_child(_feed)
		author_row.add_child(UiStyle.button("К каталогу", _creator_page.bind("")))
		_follow = UiStyle.button("Подписаться", _toggle_follow)
		author_row.add_child(_follow)
	else:
		_feed.free()
	_banner.hide()
	layout.add_child(_banner)
	_status = UiStyle.notice("", 14, UiStyle.PINK)
	_status.hide()
	layout.add_child(_status)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	layout.add_child(_scroll)
	var content := UiStyle.column(12)
	content.size_flags_horizontal = SIZE_EXPAND_FILL
	_scroll.add_child(content)
	_empty = UiStyle.title("Приёмы не найдены", 17, UiStyle.MUTED)
	_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	content.add_child(_empty)
	_grid.size_flags_horizontal = SIZE_EXPAND_FILL
	_grid.add_theme_constant_override("h_separation", 10)
	_grid.add_theme_constant_override("v_separation", 10)
	content.add_child(_grid)
	_scroll.resized.connect(_fit_columns)
	_scroll.get_v_scroll_bar().value_changed.connect(func(_value: float): _poses_dirty = true)
	if foreign:
		_make_pagination(layout)
		_load_page()
	else:
		for move: Dictionary in profiles.profile.get("victories", []) + profiles.moves():
			_make_card(move)
		_refresh_slots()
		_apply_filter()
		_refresh_publications()
		if _cards.has(reveal_id):
			_grid.move_child(_cards[reveal_id], 0)
			_reveal_card.call_deferred(_cards[reveal_id])
		get_window().focus_exited.connect(_abort_drag)
	_fit_columns()

func _prepare_stance() -> void:
	_still = _new_preview()
	_still.still()
	_still.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	RenderingServer.frame_post_draw.connect(_wait_for_skin, CONNECT_ONE_SHOT)

func _wait_for_skin() -> void:
	if is_inside_tree():
		# The renderer applies the skeleton pose after the viewport's first draw.
		RenderingServer.frame_post_draw.connect(_publish_stance, CONNECT_ONE_SHOT | CONNECT_DEFERRED)

func _publish_stance() -> void:
	if not is_inside_tree():
		return
	_still.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var image := _still.get_texture().get_image()
	if image and not image.is_empty():
		_rest_texture = ImageTexture.create_from_image(image)
		for card: Card in _cards.values():
			if card.image.texture == null:
				card.image.texture = _rest_texture
		for slot in _slots:
			if not slot.move.is_empty() and slot.image.texture == null:
				slot.image.texture = _rest_texture
	_render_poses()

func _pose_key(move: Dictionary) -> String:
	return str(move.get("standard", move.get("id", "")))

func _texture(move: Dictionary) -> Texture2D:
	return _poses.get(_pose_key(move), _rest_texture)

func _take_for(move: Dictionary) -> Take:
	if foreign:
		return Clips.catalog_take(_page_data[move.id], _bones) if _page_data.has(move.id) else null
	return resolve_take.call(move)

func _render_poses() -> void:
	# One offscreen actor, only the visible rows. Let scrolling settle before decoding clips.
	while is_inside_tree():
		await get_tree().create_timer(.14).timeout
		if not is_inside_tree():
			return
		if not _poses_dirty or _modal:
			continue
		_poses_dirty = false
		var offset := _scroll.scroll_vertical
		var bounds := _scroll.get_global_rect()
		var tiles: Array[MoveTile] = []
		tiles.append_array(_slots)
		for card: Card in _cards.values():
			if card.visible and bounds.intersects(card.get_global_rect()):
				tiles.append(card)
		for old in _visible_cards:
			if is_instance_valid(old) and not tiles.has(old) and old.image.texture is ImageTexture:
				old.image.texture = _rest_texture
		_visible_cards.clear()
		for tile in tiles:
			if not is_instance_valid(tile) or offset != _scroll.scroll_vertical or _modal:
				break
			if tile is Card:
				_visible_cards.append(tile)
			var move: Dictionary = tile.move
			if move.is_empty():
				continue
			var key := _pose_key(move)
			if not _poses.has(key):
				var take := _take_for(move)
				if not move.has("standard") and take == null:
					continue
				_still.pose(move, take)
				await RenderingServer.frame_post_draw
				await RenderingServer.frame_post_draw
				if not is_inside_tree():
					return
				_still.render_target_update_mode = SubViewport.UPDATE_DISABLED
				var frame := _still.get_texture().get_image()
				if frame == null or frame.is_empty():
					continue
				if _poses.size() >= 48:
					_poses.erase(_poses.keys()[0])
				_poses[key] = ImageTexture.create_from_image(frame)
			if is_instance_valid(tile) and tile.move == move and not tile.image.texture is ViewportTexture:
				tile.image.texture = _poses[key]

func _new_preview(large := false) -> Preview:
	var preview := Preview.new()
	preview.interactive = large
	add_child(preview)
	if _model == null or not preview.open_model(_hero, _model):
		_hero = HeroModels.DEFAULT_ID
		_model = load(HeroModels.DEFAULT_PATH) as PackedScene
		preview.open_model(_hero, _model)
	return preview

func _make_slots(layout: VBoxContainer) -> void:
	var heading := UiStyle.row(10)
	layout.add_child(heading)
	heading.add_child(UiStyle.heading("Боевые слоты", 20))
	var hint := UiStyle.title("Нажмите для просмотра или перетащите движение в слот", 14, UiStyle.MUTED)
	hint.size_flags_horizontal = SIZE_EXPAND_FILL
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	heading.add_child(hint)
	var panel := UiStyle.row(10)
	layout.add_child(panel)
	for i in SLOT_NAMES.size():
		var frame := Slot.new()
		frame.size_flags_horizontal = SIZE_EXPAND_FILL
		frame.custom_minimum_size.y = 102
		frame.add_theme_stylebox_override("panel", UiStyle.box(UiStyle.NESTED, UiStyle.LINE, 1, 8, 6, 8))
		if i == VICTORY:
			frame.add_theme_stylebox_override("panel", UiStyle.box(Color("#62442a"), UiStyle.AMBER, 1, 8, 6, 8))
		panel.add_child(frame)
		_slots.append(frame)
		var details := UiStyle.row(7)
		frame.add_child(details)
		var image := UiStyle.texture(null, Vector2(62, 76))
		details.add_child(image)
		var copy := UiStyle.column(4)
		copy.alignment = BoxContainer.ALIGNMENT_CENTER
		copy.size_flags_horizontal = SIZE_EXPAND_FILL
		details.add_child(copy)
		copy.add_child(UiStyle.title(SLOT_NAMES[i], 14, UiStyle.AMBER if i == VICTORY else UiStyle.BLUE))
		var name := UiStyle.title("", 15)
		name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		copy.add_child(name)
		var clear := UiStyle.button("×", func(): _clear_slot(i))
		clear.tooltip_text = "Освободить слот"
		clear.accessibility_name = clear.tooltip_text + " " + SLOT_NAMES[i]
		clear.size_flags_vertical = SIZE_SHRINK_BEGIN
		details.add_child(clear)
		frame.image = image
		frame.caption = name
		if i == VICTORY:
			name.text = "Стандартная"
		frame.clear_button = clear
		clear.hide()

func _make_card(move: Dictionary) -> void:
	_poses_dirty = true
	var card := Card.new()
	card.size_flags_horizontal = SIZE_EXPAND_FILL
	card.custom_minimum_size.x = CARD_WIDTH
	card.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	card.add_theme_stylebox_override("panel", UiStyle.plate(UiStyle.STEEL, 14, 12))
	_grid.add_child(card)
	_cards[move.id] = card
	card.move = move
	var col := UiStyle.column(6)
	col.mouse_filter = MOUSE_FILTER_IGNORE
	card.add_child(col)
	var image := UiStyle.texture(_rest_texture, Vector2(0, 144))
	col.add_child(image)
	var stage := ColorRect.new()
	stage.show_behind_parent = true
	stage.mouse_filter = MOUSE_FILTER_IGNORE
	var material := ShaderMaterial.new()
	material.shader = preload("res://game/ui/heroes/hero_stage.gdshader")
	material.set_shader_parameter("accent", {"attack": Color("#247ed0"), "block": Color("#149b91"), "victory": Color("#bb5ac6")}[move.kind])
	stage.material = material
	image.add_child(stage)
	stage.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	card.image = image
	var name := UiStyle.heading(move.name, 17)
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name.mouse_filter = MOUSE_FILTER_PASS
	name.tooltip_text = move.name
	col.add_child(name)
	var labels := UiStyle.row(4)
	labels.mouse_filter = MOUSE_FILTER_IGNORE
	col.add_child(labels)
	var type := UiStyle.title({"attack": "Удар", "block": "Блок", "victory": "Победа"}[move.kind], 14,
		UiStyle.AMBER if move.kind == "victory" else UiStyle.MUTED)
	type.size_flags_horizontal = SIZE_EXPAND_FILL
	labels.add_child(type)
	var activity := UiStyle.title("", 13)
	labels.add_child(activity)
	card.activity = activity
	if foreign:
		var author := UiStyle.button("Автор · " + str(move.author), _creator_page.bind(move.creator))
		author.clip_text = true
		author.tooltip_text = "Открыть страницу · " + str(move.author)
		col.add_child(author)
		var actions := UiStyle.row(4)
		col.add_child(actions)
		var like := UiStyle.button("", _toggle.bind(card, "like"))
		var favorite := UiStyle.button("", _toggle.bind(card, "favorite"))
		card.like = like
		card.favorite = favorite
		actions.add_child(like)
		actions.add_child(favorite)
		_refresh_actions(card)
		card.download = UiStyle.button("Скачать", _download.bind(card))
		col.add_child(card.download)
		card.progress = ProgressBar.new()
		card.progress.max_value = move.size
		card.progress.show_percentage = true
		card.progress.hide()
		col.add_child(card.progress)
		_download_state(card)
	else:
		if not move.has("standard"):
			var credit := UiStyle.title("Автор · " + str(move.get("author", profiles.profile.nickname)), 13, UiStyle.MUTED)
			credit.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			credit.tooltip_text = credit.text
			col.add_child(credit)
		if not move.has("standard") and not move.has("checksum"):
			card.visibility = OptionButton.new()
			card.visibility.accessibility_name = "Статус публикации " + move.name
			card.visibility.add_item("Закрыт")
			card.visibility.add_item("Опубликован")
			card.visibility.item_selected.connect(_change_publication.bind(card))
			col.add_child(card.visibility)
	card.gui_input.connect(_card_input.bind(card))

func _fit_columns() -> void:
	_poses_dirty = true
	_grid.columns = maxi(1, floori((_scroll.size.x - 8) / (CARD_WIDTH + 10)))

func _apply_filter() -> void:
	_poses_dirty = true
	if foreign:
		_search_delay.start()
		return
	var query := _search.text.strip_edges().to_lower()
	var kind: String = KINDS[_filter.selected]
	var shown := 0
	for card: Card in _cards.values():
		var move := card.move
		card.visible = (kind.is_empty() or kind == move.kind) and (query.is_empty() or query in move.name.to_lower())
		if card.visible:
			shown += 1
	_empty.visible = shown == 0
	_scroll.scroll_vertical = 0

func _reveal_card(card: Card) -> void:
	card.modulate.a = 0.0
	_scroll.ensure_control_visible(card)
	create_tween().tween_property(card, "modulate:a", 1.0, .4).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

func _refresh_slots() -> void:
	_poses_dirty = true
	var active: Dictionary = {}
	for i in _slots.size():
		var move: Dictionary = profiles.profile.get("victory", {}) if i == VICTORY else profiles.equipped(i)
		var id := str(move.get("id", ""))
		if not id.is_empty():
			active[id] = true
		var slot := _slots[i]
		if id == str(slot.move.get("id", "")):
			continue
		for preview in _hover_previews:
			if preview.target == slot.image:
				_reset_thumbnail(preview)
		if _hovered == slot:
			_hovered = null
		slot.move = move
		slot.caption.text = str(move.get("name", "Стандартная" if i == VICTORY else ""))
		slot.caption.tooltip_text = slot.caption.text
		slot.tooltip_text = slot.caption.text
		slot.clear_button.visible = not id.is_empty()
		slot.image.texture = null if id.is_empty() else _texture(move)
		if not id.is_empty():
			slot.image.modulate.a = 0.0
			create_tween().tween_property(slot.image, "modulate:a", 1.0, .22)
	for id: String in _cards:
		var label: Label = _cards[id].activity
		var equipped := active.has(id)
		label.text = "Активен" if equipped else "Неактивен"
		label.add_theme_color_override("font_color", UiStyle.LIME if equipped else UiStyle.MUTED)

func _process(delta: float) -> void:
	for id: String in _save_requested:
		if _fetch.has(id) and _cards.has(id):
			_cards[id].progress.value = _fetch[id].downloaded_bytes()
	if _ghost and not _settling:
		_ghost.position = _ghost.position.lerp(_drag_pointer - _origin + Vector2(0, _drag_lift), 1.0 - exp(-delta * 34.0))
		var hovered := _compatible_slot(get_global_transform() * _drag_pointer)
		if hovered != _drop_slot:
			_drop_slot = hovered
			_highlight_slots()
	var tile: MoveTile
	if _ghost == null and not _modal:
		var control := get_viewport().gui_get_hovered_control()
		while control and control != self:
			if control is MoveTile and control.is_visible_in_tree():
				tile = control
				break
			control = control.get_parent_control()
	_set_hover(tile)

func _set_hover(tile: MoveTile) -> void:
	if tile and tile.move.is_empty():
		tile = null
	if tile == _hovered:
		return
	var old := _hovered
	_hovered = tile
	for preview in _hover_previews:
		if preview.target and old and preview.target == old.image:
			preview.release()
	if not tile:
		return
	var image := tile.image
	var player: Preview
	for preview in _hover_previews:
		if preview.target == image:
			player = preview
			break
		if preview.target == null or player == null or preview._return_left < player._return_left:
			player = preview
	var move := tile.move
	if player.target != image:
		_reset_thumbnail(player)
	var take := _take_for(move)
	if not move.has("standard") and take == null:
		return
	player.play(move, take)
	if player.target != image:
		image.set_meta("motion", move)
		player.present_in(image, _texture(move))

func _creator_page(id: String) -> void:
	_creator = id
	_banner.hide()
	_search.clear()
	if not id.is_empty():
		_feed.select(0)
		_filter.select(0)
	_load_page()

func _show_stats(info: Dictionary) -> void:
	_banner.visible = not info.is_empty()
	if info.is_empty():
		return
	_author.text = str(info.name)
	_author.tooltip_text = _author.text
	var author_row := _author.get_parent()
	if _author_stats:
		author_row.remove_child(_author_stats)
		_author_stats.queue_free()
	_author_stats = UiStyle.library_metrics(info)
	author_row.add_child(_author_stats)
	author_row.move_child(_author_stats, 1)
	if foreign:
		_follow.set_meta("following", info.following)
		_follow.text = "Отписаться" if info.following else "Подписаться"
		_follow.disabled = false

func _toggle_follow() -> void:
	_follow.disabled = true
	var id := _creator
	_react("follow", id, not _follow.get_meta("following", false), func(ok: bool):
		if _creator == id:
			_follow.disabled = false
			if ok:
				_load_page())

func _refresh_actions(card: Card) -> void:
	var move := card.move
	card.like.text = ("Нравится " if move.liked else "Лайк ") + str(int(move.likes))
	card.like.tooltip_text = "Убрать лайк" if move.liked else "Поставить лайк"
	card.favorite.text = "В избранном" if move.favorite else "В избранное"
	card.favorite.size_flags_horizontal = SIZE_EXPAND_FILL
	card.favorite.tooltip_text = "Убрать из избранного" if move.favorite else "Добавить в избранное"

func _toggle(card: Card, action: String) -> void:
	var field := "liked" if action == "like" else "favorite"
	var button := card.like if action == "like" else card.favorite
	var enabled := not bool(card.move[field])
	button.disabled = true
	_react(action, card.move.id, enabled, _toggle_done.bind(card.get_instance_id(), action, field, enabled))

func _toggle_done(ok: bool, instance: int, action: String, field: String, enabled: bool) -> void:
	var card := instance_from_id(instance) as Card
	if not card or not card.is_inside_tree():
		return
	var button := card.like if action == "like" else card.favorite
	button.disabled = false
	if not ok:
		return
	card.move[field] = enabled
	if action == "like":
		card.move.likes += 1 if enabled else -1
	_refresh_actions(card)
	if not _creator.is_empty() or (_feed.selected == 4 and action == "favorite") or (_feed.selected in [1, 2] and action == "like"):
		_load_page()

func _react(action: String, id: String, enabled: bool, done: Callable, receipt := "") -> void:
	var connection := Exchange.new()
	# Finish confirmation even if the user immediately switches to their collection.
	var host: Node = source if source != null else self
	host.add_child(connection)
	connection.key = _exchange.key
	connection.completed.connect(_reaction_done.bind(enabled, done))
	connection.submit({"action": action, "id": id, "enabled": enabled, "receipt": receipt})

func _reaction_done(result: Dictionary, enabled: bool, done: Callable) -> void:
	if result.has("error"):
		_report(Exchange.message(result), true)
	done.call(result.get("enabled") == enabled)

func _make_pagination(layout: VBoxContainer) -> void:
	var footer := UiStyle.row(8)
	footer.alignment = BoxContainer.ALIGNMENT_CENTER
	layout.add_child(footer)
	_previous_button = UiStyle.button("Предыдущие 10",
		func(): _load_page(_previous, "previous", maxi(1, _page - 1)))
	_next_button = UiStyle.button("Загрузить ещё 10",
		func(): _load_page(_next, "next", _page + 1))
	_page_text = UiStyle.title("Страница 1", 15)
	_retry = UiStyle.button("Повторить запрос", func():
		_load_page(_requested_page.cursor, _requested_page.direction, _requested_page.number))
	for control in [_previous_button, _page_text, _next_button, _retry]:
		footer.add_child(control)
	_search_delay = Timer.new()
	_search_delay.one_shot = true
	_search_delay.wait_time = .35
	_search_delay.timeout.connect(func(): _load_page())
	add_child(_search_delay)
	_search.text_submitted.connect(func(_text: String): _load_page())

func _load_page(cursor := "", direction := "next", number := 1) -> void:
	_search_delay.stop()
	_catalog_loading = true
	_clear_page()
	_requested_page = {"cursor": cursor, "direction": direction, "number": number}
	_empty.hide()
	_retry.hide()
	_previous_button.disabled = true
	_next_button.disabled = true
	_report("Загрузка каталога…")
	_exchange.request({"action": "page", "cursor": cursor, "direction": direction,
		"community": true, "feed": FEEDS[_feed.selected], "creator": _creator,
		"kind": KINDS[_filter.selected], "q": _search.text.strip_edges()},
		_page_received.bind(number))

func _page_received(result: Dictionary, number: int) -> void:
	_catalog_loading = false
	if result.has("error"):
		_report(Exchange.message(result), true)
		_retry.text = "Повторить запрос"
		_retry.show()
		return
	_retry.text = "Обновить"
	_retry.show()
	_page = 1 if result.get("reset", false) else number
	_previous = str(result.get("previous", ""))
	_next = str(result.get("next", ""))
	_page_text.text = "Страница %d" % _page
	_previous_button.disabled = _previous.is_empty()
	_next_button.disabled = _next.is_empty()
	_show_stats(result.get("creator", {}))
	var rows: Array = result.get("moves", [])
	for entry in rows.slice(0, 10):
		if not entry is Dictionary or not entry.get("id") is String or not Clips.is_digest(entry.id + entry.id) \
				or not entry.get("checksum") is String or not Clips.is_digest(entry.checksum) \
				or not entry.get("name") is String or not entry.get("author") is String \
				or entry.get("kind") not in ["attack", "block", "victory"] or entry.get("size") != Clips.catalog_size(entry.kind) \
				or not entry.has("creator"):
			continue
		entry.installed = profiles.has_shared(entry.id, entry.checksum)
		if entry.installed:
			var own := profiles.get_move("shared_" + entry.id)
			_page_data[entry.id] = FileAccess.get_file_as_bytes(profiles.motion_path(own))
		elif entry.get("online", false):
			_fetch_queue.append(entry.id)
		_make_card(entry)
	_empty.visible = _cards.is_empty()
	_scroll.scroll_vertical = 0
	_pump_fetch()

func _clear_page() -> void:
	_hovered = null
	for preview in _hover_previews:
		_reset_thumbnail(preview)
	for connection: Exchange in _fetch.values():
		connection.cancel()
		connection.queue_free()
	_fetch.clear()
	_fetch_queue.clear()
	_page_data.clear()
	_save_requested.clear()
	for card: Card in _cards.values():
		_grid.remove_child(card)
		card.queue_free()
	_cards.clear()

func _pump_fetch() -> void:
	if not is_inside_tree() or _catalog_loading:
		return
	while _fetch.size() < 2 and not _fetch_queue.is_empty():
		var id: String = _fetch_queue.pop_front()
		var card: Card = _cards[id]
		var connection := Exchange.new()
		add_child(connection)
		connection.key = _exchange.key
		_fetch[id] = connection
		connection.request({"action": "asset", "community": true, "id": id, "checksum": card.move.checksum},
			_fetch_done.bind(id, connection))
	if not _fetch.is_empty():
		_report("Загрузка предпросмотров…")
	elif _status.text == "Загрузка предпросмотров…" or _status.text == "Загрузка каталога…":
		_status.hide()

func _fetch_done(result: Dictionary, id: String, connection: Exchange) -> void:
	if _fetch.get(id) != connection:
		return
	_fetch.erase(id)
	connection.queue_free()
	var card: Card = _cards[id]
	var data: PackedByteArray = result.get("data", PackedByteArray())
	if result.get("done") == true and Clips.valid_catalog(data, card.move.kind) and Clips.digest(data) == card.move.checksum:
		_page_data[id] = data
		card.move.receipt = result.get("receipt", "")
		_poses_dirty = true
		card.move.online = true
		card.download.tooltip_text = ""
		if _hovered == card:
			_hovered = null
			_set_hover(card)
	else:
		card.move.online = false
		card.download.tooltip_text = Exchange.message(result if result.has("error") else {"error": "asset"})
		if _save_requested.has(id):
			_report(card.download.tooltip_text, true)
	if _save_requested.erase(id) and _page_data.has(id):
		_save_download(card)
	card.progress.hide()
	_download_state(card)
	_pump_fetch.call_deferred()

func _download_state(card: Card) -> void:
	card.download.disabled = card.move.installed or _save_requested.has(card.move.id)
	if card.move.installed:
		card.download.text = "В коллекции"
		card.download.tooltip_text = "Скачали %d" % card.move.downloads
		card.activity.text = "За неделю · %d" % card.move.week if _feed.selected == 1 else ""
	elif _save_requested.has(card.move.id):
		card.download.text = "Скачивание…"
	elif not card.move.get("online", false):
		card.activity.text = "Недоступен"
		card.activity.add_theme_color_override("font_color", UiStyle.PINK)
		card.download.text = "Повторить"
		if card.download.tooltip_text.is_empty():
			card.download.tooltip_text = Exchange.ERRORS.offline
	else:
		card.activity.text = "За неделю · %d" % card.move.week if _feed.selected == 1 else ""
		card.download.text = "Скачать  ·  %d" % card.move.downloads

func _download(card: Card) -> void:
	var id: String = card.move.id
	if _page_data.has(id):
		_save_download(card)
		_download_state(card)
		return
	_save_requested[id] = true
	card.progress.value = 0
	card.progress.show()
	_download_state(card)
	if not _fetch.has(id):
		_fetch_queue.erase(id)
		_fetch_queue.push_front(id)
		_pump_fetch()

func _save_download(card: Card) -> void:
	if card.move.installed:
		return
	if profiles.save_shared(card.move, _page_data[card.move.id]):
		card.move.installed = true
		_react("download", card.move.id, true, _saved_count.bind(card.get_instance_id()), card.move.receipt)
		_report("Приём добавлен в коллекцию.")
	else:
		_show_error()

func _saved_count(ok: bool, instance: int) -> void:
	var card := instance_from_id(instance) as Card
	if not ok or not card or not card.is_inside_tree():
		return
	card.move.downloads += 1
	_download_state(card)
	if not _creator.is_empty() or _feed.selected in [1, 2]:
		_load_page()

func _refresh_publications() -> void:
	if not _cards.values().any(func(card: Card): return card.visibility != null):
		return
	_publication_busy = true
	_update_publications()
	_exchange.request({"action": "own", "community": true}, func(result: Dictionary):
		_publication_busy = false
		if result.has("error"):
			_report(Exchange.message(result), true)
		else:
			_published = result.get("ids", [])
			_show_stats(result.get("creator", {}))
			for card: Card in _cards.values():
				if card.visibility:
					var stats: Array = result.get("stats", {}).get(_remote_id(card), [])
					card.activity.text = "Лайки %d · Скачали %d" % stats if stats.size() == 2 else ""
		_update_publications())

func _remote_id(card: Card) -> String:
	return str(card.move.id).trim_prefix("victory_")

func _update_publications() -> void:
	for card: Card in _cards.values():
		if card.visibility:
			card.visibility.select(1 if _published.has(_remote_id(card)) else 0)
			card.visibility.disabled = _publication_busy

func _change_publication(index: int, card: Card) -> void:
	if _publication_busy:
		return
	_publication_busy = true
	_update_publications()
	if index == 0:
		_report("Закрытие публикации…")
		_exchange.request({"action": "close", "id": _remote_id(card)}, _publication_done.bind(card, false))
		return
	var move := card.move
	var take: Take = resolve_take.call(move)
	var data := Clips.victory_packet(take, move, _bones).slice(35) if move.kind == "victory" else Clips.encode(take, move, _bones)
	var checksum := Clips.digest(data) if not data.is_empty() else ""
	if source == null or data.is_empty():
		_publication_done({"error": "asset"}, card, true)
		return
	source.start(profiles)
	if not source.stage(_remote_id(card), checksum, data):
		_publication_done({"error": "profile"}, card, true)
		return
	_report("Подключение источника анимации…")
	source.connected.connect(_source_ready.bind(card, checksum), CONNECT_ONE_SHOT)
	source.connect_now()

func _source_ready(result: Dictionary, card: Card, checksum: String) -> void:
	if not is_inside_tree():
		return
	if result.has("error"):
		_publication_done(result, card, true)
		return
	_report("Проверка анимации…")
	_exchange.request({"action": "publish", "id": _remote_id(card), "name": card.move.name,
		"kind": card.move.kind, "author": profiles.profile.nickname, "checksum": checksum, "size": Clips.catalog_size(card.move.kind)},
		_publication_done.bind(card, true))

func _publication_done(result: Dictionary, card: Card, publishing: bool) -> void:
	_publication_busy = false
	if result.has("error"):
		_report(Exchange.message(result), true)
	elif result.get("published") == publishing:
		if publishing and not _published.has(_remote_id(card)):
			_published.append(_remote_id(card))
		elif not publishing:
			_published.erase(_remote_id(card))
			if source != null:
				source.drop(_remote_id(card))
		_refresh_publications()
		_report("Приём опубликован." if publishing else "Публикация закрыта.")
	_update_publications()

func _report(message: String, failed := false) -> void:
	_status.text = message
	_status.add_theme_color_override("font_color", UiStyle.PINK if failed else UiStyle.MUTED)
	_status.show()

func _exit_tree() -> void:
	if foreign:
		for preview in _hover_previews:
			preview.clear()
		for connection: Exchange in _fetch.values():
			connection.cancel()
		_fetch.clear()
		_page_data.clear()
		_fetch_queue.clear()
		_save_requested.clear()

func _reset_thumbnail(preview: Preview) -> void:
	if preview.target:
		preview.target.texture = _texture(preview.target.get_meta("motion", {}))
	preview.clear()

func _card_input(event: InputEvent, card: Card) -> void:
	if _ghost == null and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		_candidate = card
		_origin = event.position
		card.accept_event()

func _input(event: InputEvent) -> void:
	if _modal:
		if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
			_close_viewer()
			get_viewport().set_input_as_handled()
		return
	if _candidate == null or _settling:
		return
	if event is InputEventKey and event.pressed and event.physical_keycode == KEY_ESCAPE:
		_abort_drag()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouse:
		_drag_pointer = get_global_transform_with_canvas().affine_inverse() * event.position
		if event is InputEventMouseMotion and _ghost == null:
			var card_pointer: Vector2 = _candidate.get_global_transform_with_canvas().affine_inverse() * event.position
			if card_pointer.distance_to(_origin) >= DRAG_THRESHOLD:
				if foreign:
					_candidate = null
				else:
					_begin_drag()
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			if _ghost:
				_finish_drag(_compatible_slot(get_global_transform() * _drag_pointer))
			else:
				var card := _candidate
				_candidate = null
				if card.get_global_rect().has_point(event.position):
					_open_viewer(card)

func _begin_drag() -> void:
	_ghost = PanelContainer.new()
	_ghost.z_index = 2
	_ghost.mouse_filter = MOUSE_FILTER_IGNORE
	_ghost.add_theme_stylebox_override("panel", UiStyle.card_frame())
	add_child(_ghost)
	_ghost.position = _candidate.global_position - global_position
	_ghost.size = _candidate.size
	_ghost.pivot_offset = _ghost.size * .5
	var details := _candidate.get_child(0).duplicate(0) as Control
	_ghost.add_child(details)
	for control: Control in details.find_children("*", "Control", true, false):
		control.mouse_filter = MOUSE_FILTER_IGNORE
		control.focus_mode = FOCUS_NONE
	var image := details.get_child(0) as TextureRect
	image.texture = _texture(_candidate.move)
	_candidate.modulate.a = .40
	_drag_lift = 0.0
	_ghost.create_tween().tween_property(self, "_drag_lift", -13.0, .15).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_drop_slot = -1
	_highlight_slots()

func _kind(i: int) -> String:
	return "victory" if i == VICTORY else Profiles.slot_kind(i)

func _assign(id: String, slot: int) -> bool:
	return profiles.assign_victory(id) if slot == VICTORY else profiles.assign(id, slot)

func _compatible_slot(at: Vector2) -> int:
	var move := _candidate.move
	for i in _slots.size():
		if move.kind == _kind(i) and _slots[i].get_global_rect().has_point(at):
			return i
	return -1

func _highlight_slots() -> void:
	var move := _candidate.move if _candidate and not _settling else {}
	for i in _slots.size():
		var compatible: bool = move.get("kind") == _kind(i)
		var selected := compatible and i == _drop_slot
		var edge := UiStyle.AMBER if selected else (UiStyle.BLUE if compatible else (UiStyle.AMBER if i == VICTORY else UiStyle.LINE))
		var opacity := .48 if not move.is_empty() and not compatible else 1.0
		if _slot_tweens[i]:
			_slot_tweens[i].kill()
		var style := _slots[i].get_theme_stylebox("panel") as StyleBoxFlat
		var tween := _slots[i].create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tween.tween_property(style, "border_color", edge, .15)
		tween.tween_property(style, "bg_color", Color("#a32f2b") if selected else (Color("#62442a") if i == VICTORY else UiStyle.NESTED), .15)
		tween.tween_property(_slots[i], "modulate:a", opacity, .15)
		_slot_tweens[i] = tween

func _abort_drag() -> void:
	if _ghost and not _settling:
		_finish_drag(-1)
	elif not _settling:
		_candidate = null

func _finish_drag(slot: int) -> void:
	if slot >= 0:
		var move := _candidate.move
		if not _assign(move.id, slot):
			_show_error()
			slot = -1
		else:
			_status.hide()
	_settling = true
	_highlight_slots()
	var destination: Control = _candidate if slot < 0 else _slots[slot]
	var tween := _ghost.create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	var end := destination.global_position - global_position + (destination.size - _ghost.size) * .5
	tween.tween_property(_ghost, "position", end, .23)
	tween.tween_property(_ghost, "modulate:a", .0, .10).set_delay(.13)
	if slot >= 0:
		var fit := minf(destination.size.x / _ghost.size.x, destination.size.y / _ghost.size.y)
		tween.tween_property(_ghost, "scale", Vector2.ONE * fit, .23)
	tween.tween_property(_candidate, "modulate:a", 1.0, .10).set_delay(.13)
	tween.finished.connect(func():
		_ghost.queue_free()
		_ghost = null
		_candidate = null
		_settling = false
		_refresh_slots()
	)

func _clear_slot(slot: int) -> void:
	if _assign("", slot):
		_status.hide()
		_refresh_slots()
	else:
		_show_error()

func _show_error() -> void:
	_report(profiles.error, true)

func _open_viewer(card: Card) -> void:
	var move := card.move
	var take := _take_for(move)
	if not move.has("standard") and take == null:
		_report("Анимация пока недоступна.", true)
		return
	_set_hover(null)
	_modal = ColorRect.new()
	_modal.color = Color("#080910dc")
	_modal.z_index = 4
	get_parent().add_child(_modal)
	_modal.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var center := CenterContainer.new()
	_modal.add_child(center)
	center.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var panel := UiStyle.glass_panel()
	center.add_child(panel)
	var body := UiStyle.column(10)
	panel.add_child(body)
	var header := UiStyle.row(10)
	body.add_child(header)
	var title := UiStyle.heading(move.name, 22)
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	title.mouse_filter = MOUSE_FILTER_PASS
	title.tooltip_text = move.name
	header.add_child(title)
	var close := UiStyle.button("Закрыть  ·  Esc", _close_viewer)
	header.add_child(close)
	close.grab_focus()
	_viewer = _new_preview(true)
	body.add_child(UiStyle.texture(_viewer.get_texture(), Vector2(560, 480)))
	_viewer.play(move, take)
	if not foreign:
		var buttons := UiStyle.row(8)
		body.add_child(buttons)
		for i in SLOT_NAMES.size():
			if _kind(i) == move.kind:
				var button := UiStyle.button("Назначить  ·  " + SLOT_NAMES[i], _equip.bind(move.id, i), true)
				button.size_flags_horizontal = SIZE_EXPAND_FILL
				buttons.add_child(button)

func _equip(id: String, slot: int) -> void:
	_close_viewer()
	if _assign(id, slot):
		_status.hide()
		_refresh_slots()
	else:
		_show_error()

func _close_viewer() -> void:
	_poses_dirty = true
	_viewer.clear()
	_viewer.queue_free()
	_viewer = null
	_modal.queue_free()
	_modal = null
