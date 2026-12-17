extends Control

signal friends_requested
signal library_requested
signal heroes_requested
signal top_requested
signal play_requested(mode: int)
signal lobby_requested(mode: int)

const UiStyle = preload("res://game/ui/skin.gd")
const Preview = preload("res://game/ui/heroes/hero_preview.gd")
const HeroModels = preload("res://game/data/hero_models.gd")
const Online = preload("res://game/online/online.gd")

var notice := ""
var hero_id := HeroModels.DEFAULT_ID

const FriendsClient = preload("res://game/online/friends_client.gd")
var social: FriendsClient
var _rank := UiStyle.heading("—", 31, UiStyle.AMBER)
var _place := UiStyle.heading("РЕЙТИНГ", 16)
var _friends: Button
var _requested := false

func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	_add_hero()
	var rank_button := UiStyle.button("", func(): top_requested.emit())
	rank_button.tooltip_text = "Топ 100"
	for state in ["normal", "hover", "pressed"]:
		rank_button.add_theme_stylebox_override(state, UiStyle.card_frame())
	UiStyle.place(rank_button, self, Vector2(49, 159), Vector2(304, 140))
	UiStyle.place(UiStyle.texture(UiStyle.RANK, Vector2.ZERO), rank_button, Vector2(12, 27), Vector2(128, 84))
	_rank.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_place.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.place(_rank, rank_button, Vector2(134, 30), Vector2(157, 41))
	UiStyle.place(_place, rank_button, Vector2(130, 80), Vector2(166, 25))

	_action("Мои приёмы", 340, UiStyle.POWER, func(): library_requested.emit())
	_action("Выбрать героя", 428, UiStyle.CROWN, func(): heroes_requested.emit())
	_friends = _action("Друзья", 516, UiStyle.SHIELD, func(): friends_requested.emit())
	var online := UiStyle.glass_panel()
	UiStyle.place(online, self, Vector2(925, 226), Vector2(307, 364))
	var col := UiStyle.column(19)
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	online.add_child(col)
	var title := UiStyle.heading("ОНЛАЙН  1 × 1", 25, UiStyle.AMBER)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(title)
	var mode := OptionButton.new()
	for caption in ["Обычная дуэль", "Что выпало", "Арсенал", "Эволюция"]:
		mode.add_item(caption)
	mode.add_item("Рейтинг", Online.RATING_MODE)
	mode.select(2)
	mode.custom_minimum_size.y = 58
	mode.alignment = HORIZONTAL_ALIGNMENT_CENTER
	mode.add_theme_font_size_override("font_size", 19)
	col.add_child(mode)
	var lobby := UiStyle.button("Лобби", func():
		if mode.get_selected_id() == Online.RATING_MODE:
			top_requested.emit()
		else:
			lobby_requested.emit(mode.selected)
	)
	lobby.custom_minimum_size.y = 67
	lobby.add_theme_font_size_override("font_size", 23)
	col.add_child(lobby)
	var play := UiStyle.button("В БОЙ", func(): play_requested.emit(mode.selected), true)
	play.tooltip_text = "Поиск соперника в выбранном режиме"
	play.custom_minimum_size.y = 81
	play.add_theme_font_size_override("font_size", 34)
	col.add_child(play)
	mode.item_selected.connect(func(index: int):
		var ranked := index == Online.RATING_MODE
		lobby.text = "Топ игроков" if ranked else "Лобби"
		play.tooltip_text = "Рейтинговый матч · победа +25 · поражение −25" if ranked else "Поиск соперника в выбранном режиме"
	)

	var nameplate := PanelContainer.new()
	nameplate.add_theme_stylebox_override("panel", UiStyle.plate(UiStyle.SLOT, 15, 5))
	var row := UiStyle.row(8)
	nameplate.add_child(row)
	var hero_name := HeroModels.display_name(hero_id, HeroModels.path_for(hero_id)).to_upper()
	var name_width := UiStyle.display_font().get_string_size(hero_name, HORIZONTAL_ALIGNMENT_LEFT, -1, 24).x
	var plate_width := clampf(ceilf(name_width) + 108, 308, 540)
	var font_size := clampi(floori(24 * (plate_width - 108) / maxf(name_width, 1)), 1, 24)
	var hero := UiStyle.heading(hero_name, font_size)
	hero.size_flags_horizontal = SIZE_EXPAND_FILL
	hero.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hero.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hero.tooltip_text = hero.text
	row.add_child(UiStyle.texture(UiStyle.STAR, Vector2(23, 23)))
	row.add_child(hero)
	row.add_child(UiStyle.texture(UiStyle.STAR, Vector2(23, 23)))
	UiStyle.place(nameplate, self, Vector2(640 - plate_width * .5, 627), Vector2(plate_width, 61))
	UiStyle.place(UiStyle.notice(notice, 15), self, Vector2(48, 601), Vector2(410, 94))
	social.changed.connect(_sync)
	social.standings.connect(_standings)
	_sync()

func _action(caption: String, y: int, icon: Texture2D, callback: Callable) -> Button:
	var button := UiStyle.button(caption, callback)
	button.add_theme_font_size_override("font_size", 19)
	button.icon = icon
	button.add_theme_constant_override("icon_max_width", 48)
	button.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.add_theme_constant_override("h_separation", 13)
	UiStyle.place(button, self, Vector2(49, y), Vector2(304, 70))
	return button

func _sync() -> void:
	var count := social.friends.filter(func(entry): return entry.online).size()
	_friends.text = "Друзья  ·  %d" % count if social.connected else "Друзья"
	if not social.ratings_available:
		_requested = false
		_rank.text = "—"
		_place.text = "РЕЙТИНГ"
	elif not _requested:
		_requested = true
		social.request_standings()

func _standings(data: Dictionary) -> void:
	var me: Dictionary = data.own
	_rank.text = "—" if me.is_empty() else "%d" % me.points
	_place.text = "БЕЗ РЕЙТИНГА" if me.is_empty() else "МЕСТО  %d" % me.place

func _add_hero() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var preview := Preview.new()
	preview.showcase = true
	add_child(preview)
	var path := HeroModels.path_for(hero_id)
	var model := ResourceLoader.load(path, "PackedScene") as PackedScene if not path.is_empty() else null
	if not preview.open_model(hero_id, model) and not preview.open_model(HeroModels.DEFAULT_ID, null):
		preview.queue_free()
		return
	preview.activate()
	_add_contact_shadow()
	var fighter := UiStyle.texture(preview.get_texture(), Vector2.ZERO)
	add_child(fighter)
	fighter.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	fighter.anchor_left = .24
	fighter.anchor_right = .76
	fighter.anchor_top = .079
	fighter.anchor_bottom = .805

func _add_contact_shadow() -> void:
	var gradient := Gradient.new()
	gradient.colors = PackedColorArray([Color("#0a0707a8"), Color("#0a070700")])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(.5, .5)
	texture.fill_to = Vector2(1, .5)
	var shadow := UiStyle.texture(texture, Vector2.ZERO)
	shadow.stretch_mode = TextureRect.STRETCH_SCALE
	add_child(shadow)
	shadow.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	shadow.anchor_left = .38
	shadow.anchor_right = .62
	shadow.anchor_top = .755
	shadow.anchor_bottom = .823
