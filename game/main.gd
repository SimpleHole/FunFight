extends Node

const Weather = preload("res://game/world/weather.gd")
const Portrait = preload("res://game/ui/heroes/portrait.gd")
const Home = preload("res://game/ui/home.gd")
const Logo = preload("res://game/assets/branding/funfight_badge.png")
const Wordmark = preload("res://game/assets/branding/funfight_wordmark.svg")
const Standings = preload("res://game/ui/standings.gd")
var _backdrop: TextureRect
const Settings = preload("res://game/ui/settings.gd")
const Preferences = preload("res://game/data/preferences.gd")
const Arena = preload("res://game/world/arena.gd")
const UiStyle = preload("res://game/ui/skin.gd")
const Profiles = preload("res://game/data/profiles.gd")
const Controls = preload("res://game/data/controls.gd")
const Studio = preload("res://game/ui/moves/move_studio.gd")
const Library = preload("res://game/ui/moves/move_library.gd")
const Heroes = preload("res://game/ui/heroes/heroes.gd")
const HeroModels = preload("res://game/data/hero_models.gd")
const Online = preload("res://game/online/online.gd")
const Training = preload("res://game/ui/training.gd")
const Job = preload("res://game/motion/import_job.gd")
const Take = preload("res://game/motion/take.gd")
const Clips = preload("res://game/online/clips.gd")
const MoveSource = preload("res://game/ui/moves/move_source.gd")
const FriendsClient = preload("res://game/online/friends_client.gd")
const FriendsPage = preload("res://game/ui/friends.gd")

var profiles := Profiles.new()
var preferences := Preferences.new()
var _fps: Label
var _fps_elapsed := 0.0
var arena := Arena.new()
var job: Job
var _overlay := CanvasLayer.new()
var _screen: Control
var _page := ""
var _waiting_key := -1
var _first_key := 0
var _key_buttons: Array[Button] = []
var _key_status: Label
var _cache: Dictionary = {}
var _hero_thumbnails: Dictionary = {}
var _notice := ""
var _top_bar: PanelContainer
var _move_source := MoveSource.new()
var _move_bones := PackedStringArray()
var _friends := FriendsClient.new()
var _friends_tab: Button

func _ready() -> void:
	add_child(arena)
	_move_bones = Clips.bone_names(arena.actor.skeleton)
	add_child(_move_source)
	add_child(_friends)
	_friends.changed.connect(_update_friends_tab)
	add_child(_overlay)
	preferences.load_saved()
	_fps = UiStyle.title("", 13, UiStyle.MUTED)
	_fps.z_index = 5
	_overlay.add_child(_fps)
	_fps.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	_fps.offset_left = 15
	_fps.offset_top = -24
	_apply_preferences()
	_show_auth()

func _exit_tree() -> void:
	if job:
		job.cancel()

func _process(delta: float) -> void:
	if _fps.visible:
		_fps_elapsed += delta
		if _fps_elapsed >= .3:
			_fps_elapsed = 0.0
			_fps.text = "%d FPS" % Engine.get_frames_per_second()
	if job:
		job.poll(delta)
	if _page != "heroes":
		HeroModels.take_requested_scene()
	arena.present(delta)
	if _page == "auth":
		arena.actor.animate_standing(delta)

func _input(event: InputEvent) -> void:
	if _page != "settings" or _waiting_key < 0:
		return
	var key := Controls.code(event)
	if key == 0:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var hovered := get_viewport().gui_get_hovered_control()
		if hovered is BaseButton:
			if event.pressed and hovered == _key_buttons[_waiting_key]:
				_waiting_key = -1
				_key_status.text = "Изменение отменено."
				_update_bindings()
				get_viewport().set_input_as_handled()
			return
	get_viewport().set_input_as_handled()
	if event.is_echo():
		return
	if event.is_pressed():
		if not _first_key and not Controls.wheel(key):
			_first_key = key
			_key_buttons[_waiting_key].text = Controls.label(key) + "+…"
			_key_status.text = "Отпустите для одной кнопки или нажмите вторую."
			return
		if key == _first_key:
			return
		_save_binding([_first_key, key] if _first_key else key)
	elif key == _first_key:
		_save_binding(key)

func _save_binding(value: Variant) -> void:
	_first_key = 0
	var keys: Array = profiles.profile.keys
	var conflict := keys.find(value)
	if conflict >= 0 and conflict != _waiting_key:
		_key_status.text = "%s уже назначено для «%s». Попробуйте ещё раз." % [Controls.label(value), Controls.LABELS[conflict]]
		_update_bindings()
		return
	var next := profiles.profile.duplicate(true)
	next.keys = Controls.rebind(keys, _waiting_key, value)
	if profiles.save(next):
		Controls.apply(next.keys)
		_key_status.text = "Управление сохранено."
	else:
		_key_status.text = profiles.error
	_waiting_key = -1
	_update_bindings()

func _base(page: String, mode: String) -> void:
	if _screen:
		_overlay.remove_child(_screen)
		_screen.queue_free()
	_page = page
	_waiting_key = -1
	_key_buttons.clear()
	arena.effects.process_mode = Node.PROCESS_MODE_INHERIT
	arena.set_mode(mode, true)
	arena.actor.visible = page == "training"
	_screen = Control.new()
	_screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_screen.theme = UiStyle.theme()
	_overlay.add_child(_screen)
	_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_screen.modulate.a = .32
	var fade := _screen.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	fade.tween_property(_screen, "modulate:a", 1.0, .22)
	if page == "training":
		Weather.add_atmosphere(_screen, Weather.Scene.COURTYARD)
	else:
		_backdrop = UiStyle.backdrop(_screen, UiStyle.PODIUM if page == "menu" else UiStyle.COURTYARD)
	if page not in ["auth", "training"]:
		_build_navigation()

func _build_navigation() -> void:
	_top_bar = PanelContainer.new()
	_top_bar.z_index = 1
	var chrome := UiStyle.plate(UiStyle.NAV, 14, 5)
	_top_bar.add_theme_stylebox_override("panel", chrome)
	_screen.add_child(_top_bar)
	_top_bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_top_bar.offset_bottom = 69
	var items := UiStyle.row(4)
	_top_bar.add_child(items)
	var brand := UiStyle.row(8)
	brand.custom_minimum_size.x = 146
	brand.add_child(UiStyle.texture(Logo, Vector2(36, 36)))
	brand.add_child(_wordmark(Vector2(104, 37)))
	items.add_child(brand)
	items.add_child(_navigation_tab("Главное", "menu", _show_menu))
	items.add_child(_navigation_tab("Тренировка", "training", _start_training))
	items.add_child(_navigation_tab("Библиотека", "moves", func(): _show_studio(false)))
	items.add_child(_navigation_tab("Герои", "heroes", _show_heroes))
	items.add_child(_navigation_tab("Топ", "top", _show_top))
	items.add_child(_navigation_tab("Профиль", "profile", _show_profile))
	_friends_tab = _navigation_tab("Друзья", "friends", _show_friends)
	items.add_child(_friends_tab)
	_update_friends_tab()
	items.add_child(_navigation_tab("Настройки", "settings", _show_settings))
	var exit := UiStyle.navigation_tab("⏻", get_tree().quit, false, true)
	exit.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	exit.tooltip_text = "Выход из игры"
	exit.accessibility_name = "Выход из игры"
	exit.custom_minimum_size.x = 36
	exit.add_theme_font_size_override("font_size", 19)
	items.add_child(exit)

func _navigation_tab(title: String, page: String, action: Callable) -> Button:
	var active := _page == page
	var tab := UiStyle.navigation_tab(title, action, active)
	tab.custom_minimum_size.y = 52
	tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab.add_theme_font_size_override("font_size", 14)
	tab.add_theme_stylebox_override("normal", UiStyle.plate(UiStyle.RED, 7, 0) if active else StyleBoxEmpty.new())
	tab.add_theme_stylebox_override("hover", UiStyle.plate(UiStyle.RED if active else UiStyle.SLOT, 7, 0))
	tab.add_theme_stylebox_override("pressed", UiStyle.plate(UiStyle.RED, 7, 0))
	return tab

func _wordmark(dimensions: Vector2) -> TextureRect:
	var logo := UiStyle.texture(Wordmark, dimensions)
	logo.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	return logo

func _show_auth() -> void:
	_base("auth", "menu")
	UiStyle.place(_wordmark(Vector2(375, 130)), _screen, Vector2(452, 134))
	UiStyle.banner(_screen, "ВХОД В ИГРУ")
	var panel := UiStyle.glass_panel()
	UiStyle.place(panel, _screen, Vector2(400, 263), Vector2(480, 0))
	var col := UiStyle.column(12)
	panel.add_child(col)
	var login := UiStyle.field("Логин", 32)
	var password := UiStyle.field("Пароль", 128)
	password.secret = true
	var field_focus := UiStyle.box(Color.TRANSPARENT, UiStyle.AMBER, 1, 12, 7, 12)
	for field in [login, password]:
		field.add_theme_stylebox_override("focus", field_focus)
		field.add_theme_color_override("caret_color", UiStyle.INK)
	col.add_child(login)
	col.add_child(password)
	var buttons := UiStyle.row()
	col.add_child(buttons)
	var feedback := UiStyle.notice("Профили и приёмы хранятся на этом компьютере.", 14)
	var authenticate := func(create: bool):
		var ok := profiles.authenticate(login.text, password.text, create)
		password.clear()
		if ok:
			_move_source.start(profiles)
			_show_menu()
		else:
			feedback.text = profiles.error
	var enter := UiStyle.button("Войти", func(): authenticate.call(false), true)
	enter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_child(enter)
	var register := UiStyle.button("Создать аккаунт", func(): authenticate.call(true))
	register.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_child(register)
	col.add_child(feedback)
	password.text_submitted.connect(func(_text: String): authenticate.call(false))
	login.text_submitted.connect(func(_text: String): password.grab_focus())
	UiStyle.place(UiStyle.button("Выход", get_tree().quit), _screen, Vector2(1130, 41), Vector2(106, 40))

func _show_menu() -> void:
	_friends.start(profiles)
	_base("menu", "home")
	var home := Home.new()
	home.hero_id = str(profiles.profile.get("hero", HeroModels.DEFAULT_ID))
	home.notice = _notice
	home.friends_requested.connect(_show_friends)
	home.social = _friends
	home.library_requested.connect(_show_studio.bind(false))
	home.heroes_requested.connect(_show_heroes)
	home.top_requested.connect(_show_top)
	home.play_requested.connect(func(mode: int): _show_online(true, "", "", mode))
	home.lobby_requested.connect(func(mode: int): _show_online(false, "", "", mode))
	_notice = ""
	_screen.add_child(home)
	home.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func _show_online(search: bool, invite_id := "", join_code := "", mode := 2, share := false) -> void:
	_base("online", "home")
	var online := Online.new()
	online.arena = arena
	online.profiles = profiles
	online.social = _friends
	online.resolve_take = _resolve_take
	online.search_on_open = search
	online.invite_on_open = invite_id
	online.initial_mode = mode
	online.share_on_open = share
	online.join_on_open = join_code
	online.menu_requested.connect(_show_menu, CONNECT_DEFERRED)
	online.bout_started.connect(_top_bar.hide)
	online.bout_started.connect(_backdrop.hide)
	_screen.add_child(online)
	online.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func _show_friends() -> void:
	if _page == "friends":
		return
	_base("friends", "home")
	var page := FriendsPage.new()
	page.hero_id = str(profiles.profile.get("hero", HeroModels.DEFAULT_ID))
	page.nickname = profiles.profile.nickname
	page.social = _friends
	page.invite_requested.connect(func(id: String, mode: int, share: bool): _show_online(false, id, "", mode, share), CONNECT_DEFERRED)
	page.join_requested.connect(func(code: String, mode: int, share: bool): _show_online(false, "", code, mode, share), CONNECT_DEFERRED)
	_screen.add_child(page)
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func _update_friends_tab() -> void:
	if not is_instance_valid(_friends_tab):
		return
	var unread := _friends.unread_count()
	_friends_tab.text = "ДРУЗЬЯ"
	if unread > 0:
		_friends_tab.text += " · %d" % unread
	if not _friends.invites.is_empty():
		_friends_tab.text += " •"

func _show_heroes() -> void:
	if _page == "heroes":
		return
	_base("heroes", "gallery")
	UiStyle.banner(_screen, "ГЕРОИ")
	var gallery := Heroes.new()
	gallery.profiles = profiles
	gallery.thumbnails = _hero_thumbnails
	_screen.add_child(gallery)
	gallery.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func _show_profile() -> void:
	_base("profile", "passage")
	UiStyle.banner(_screen, "ПРОФИЛЬ")
	var cards := UiStyle.row(15)
	_screen.add_child(cards)
	cards.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	cards.offset_left = 94
	cards.offset_right = -100
	cards.offset_top = 176
	cards.offset_bottom = -65

	var identity := UiStyle.column(11)
	identity.custom_minimum_size.x = 365
	cards.add_child(identity)
	var avatar := profiles.avatar()
	if avatar:
		var photo := UiStyle.texture(avatar, Vector2(0, 262))
		photo.size_flags_vertical = Control.SIZE_EXPAND_FILL
		identity.add_child(photo)
	else:
		var portrait := Portrait.new(Vector2(0, 262))
		portrait.size_flags_vertical = Control.SIZE_EXPAND_FILL
		identity.add_child(portrait)
		portrait.show_hero(str(profiles.profile.get("hero", HeroModels.DEFAULT_ID)))
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UiStyle.card_frame())
	var col := UiStyle.column(13)
	panel.add_child(col)
	var form := UiStyle.row(10)
	col.add_child(form)
	var nickname := UiStyle.field("Никнейм", 32)
	nickname.text = profiles.profile.nickname
	nickname.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	form.add_child(nickname)
	var feedback := UiStyle.notice("", 14)
	feedback.custom_minimum_size.y = 19
	var save_name := func():
		var value := nickname.text.strip_edges()
		if value.is_empty():
			feedback.text = "Введите никнейм."
			return
		var next := profiles.profile.duplicate(true)
		next.nickname = value
		if profiles.save(next):
			_friends.update_name(value)
			feedback.text = "Никнейм сохранён."
		else:
			feedback.text = profiles.error
	nickname.text_submitted.connect(func(_text: String): save_name.call())
	form.add_child(UiStyle.button("Сохранить никнейм", save_name, true))
	var picker := FileDialog.new()
	picker.theme = UiStyle.theme()
	picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	picker.access = FileDialog.ACCESS_FILESYSTEM
	picker.filters = ["*.png, *.jpg, *.jpeg, *.webp ; Изображения"]
	picker.file_selected.connect(func(path: String):
		if profiles.set_avatar(path):
			_show_profile()
		else:
			feedback.text = profiles.error
	)
	_screen.add_child(picker)
	var change := UiStyle.button("Сменить аватар", func(): picker.popup_centered_ratio(.7))
	change.custom_minimum_size.y = 56
	identity.add_child(change)
	identity.add_child(feedback)
	var stats := UiStyle.row(12)
	stats.add_child(_profile_stat("Приёмы", profiles.profile.moves.size(), UiStyle.INK))
	stats.add_child(_profile_stat("Тренировки", int(profiles.profile.trainings), UiStyle.INK))
	col.add_child(stats)
	var victory: Dictionary = profiles.profile.get("victory", {})
	var title := str(victory.get("name", "Стандартная"))
	if not victory.is_empty() and not FileAccess.file_exists(profiles.motion_path(victory)):
		title = "Стандартная"
	var slot := UiStyle.button("Победа · " + title, func():
		_show_studio(true)
		var studio := _screen.get_child(-1) as Studio
		studio._show_victory()
	)
	slot.clip_text = true
	slot.tooltip_text = "Посмотреть или заменить победную анимацию"
	var details := UiStyle.column(10)
	details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cards.add_child(details)
	details.add_child(panel)
	var standings := Standings.new(_friends, profiles.exchange_key())
	standings.size_flags_vertical = Control.SIZE_EXPAND_FILL
	details.add_child(standings)
	slot.theme_type_variation = "PrimaryButton"
	slot.custom_minimum_size.y = 53
	details.add_child(slot)

func _show_top() -> void:
	_base("top", "passage")
	UiStyle.banner(_screen, "ТОП 100")
	var board := Standings.new(_friends)
	_screen.add_child(board)
	board.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	board.offset_left = 94
	board.offset_right = -94
	board.offset_top = 148
	board.offset_bottom = -48

func _profile_stat(caption: String, count: int, color: Color) -> Control:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", UiStyle.plate(UiStyle.SLOT, 12, 7))
	var content := UiStyle.row(10)
	content.alignment = BoxContainer.ALIGNMENT_CENTER
	content.add_child(UiStyle.heading(str(count), 21, color))
	var label := UiStyle.title(caption, 15, UiStyle.MUTED)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	content.add_child(label)
	panel.add_child(content)
	return panel

func _sign_out() -> void:
	if job != null:
		job.cancel()
	_cache.clear()
	job = null
	_move_source.stop()
	_friends.stop()
	profiles.sign_out()
	arena.actor.set_fighter(HeroModels.DEFAULT_ID)
	_show_auth()

func _show_settings() -> void:
	if _page == "settings":
		return
	_base("settings", "passage")
	var settings := Settings.new()
	settings.values = preferences.values.duplicate()
	settings.nickname = profiles.profile.nickname
	settings.binding_requested.connect(func(index: int):
		_first_key = 0
		_waiting_key = index
		get_viewport().gui_release_focus()
		_key_status.text = "Нажмите одну или две кнопки. Повторный клик по полю отменяет ввод."
		_update_bindings()
	)
	settings.reset_bindings.connect(_reset_bindings)
	settings.save_requested.connect(func(values: Dictionary):
		var saved := preferences.save(values) == OK
		if saved:
			_apply_preferences()
		settings.save_result(saved)
	)
	settings.sign_out_requested.connect(_sign_out)
	_screen.add_child(settings)
	settings.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_key_buttons.assign(settings.key_buttons)
	_key_status = settings.key_status
	_update_bindings()

func _reset_bindings() -> void:
	var next := profiles.profile.duplicate(true)
	next.keys = Controls.DEFAULTS.duplicate()
	_waiting_key = -1
	if profiles.save(next):
		Controls.apply(next.keys)
		_key_status.text = "Стандартные клавиши восстановлены."
	else:
		_key_status.text = profiles.error
	_update_bindings()

func _apply_preferences() -> void:
	preferences.apply(get_window(), arena)
	_fps.visible = preferences.values.fps
	if _fps.visible:
		_fps.text = "%d FPS" % Engine.get_frames_per_second()

func _update_bindings() -> void:
	for i in _key_buttons.size():
		var waiting := _waiting_key == i
		_key_buttons[i].text = "Нажмите…" if waiting else Controls.label(profiles.profile.keys[i])
		_key_buttons[i].tooltip_text = _key_buttons[i].text
		_key_buttons[i].theme_type_variation = &"PrimaryButton" if waiting else &""

func _show_studio(creating: bool, foreign := false, reveal_id := "") -> void:
	_base("moves", "preview")
	UiStyle.banner(_screen, "СТУДИЯ ПРИЁМОВ" if creating else "БИБЛИОТЕКА")
	var tabs := UiStyle.row(3)
	UiStyle.place(tabs, _screen, Vector2(38, 93))
	tabs.add_child(UiStyle.navigation_tab("Свои", func(): _show_studio(false), not foreign, true))
	tabs.add_child(UiStyle.navigation_tab("Чужие", func(): _show_studio(false, true), foreign, true))
	if not foreign:
		var subtabs := UiStyle.row(3)
		UiStyle.place(subtabs, _screen, Vector2(950, 93))
		subtabs.add_child(UiStyle.navigation_tab("Коллекция", func(): _show_studio(false), not creating, true))
		subtabs.add_child(UiStyle.navigation_tab("Создать", func(): _show_studio(true), creating, true))
	var content: Control
	if creating and not foreign:
		if job == null:
			job = Job.new()
		var studio := Studio.new()
		studio.profiles = profiles
		studio.job = job
		studio.library_changed.connect(func(id: String):
			_cache.erase(id)
			_show_studio(false, false, id)
		)
		content = studio
	else:
		var library := Library.new()
		library.profiles = profiles
		library.resolve_take = _resolve_take
		library.reveal_id = reveal_id
		library.foreign = foreign
		library.source = _move_source
		content = library
	_screen.add_child(content)
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	content.offset_left = 38
	content.offset_right = -38
	content.offset_top = 155
	content.offset_bottom = -24

func _start_training() -> void:
	if _page == "training":
		return
	var updated := profiles.profile.duplicate(true)
	updated.trainings = int(updated.trainings) + 1
	if not profiles.save(updated):
		_notice = profiles.error
		_show_menu()
		return
	if not arena.actor.set_fighter(str(profiles.profile.get("hero", HeroModels.DEFAULT_ID))):
		arena.actor.set_fighter(HeroModels.DEFAULT_ID)
	_base("training", "training")
	var training := Training.new()
	training.arena = arena
	training.profiles = profiles
	training.resolve_take = _resolve_take
	training.menu_requested.connect(_show_menu)
	_screen.add_child(training)
	training.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func _resolve_take(move: Dictionary) -> Take:
	if move.has("standard") or not move.has("id"):
		return null
	var id: String = move.id
	var result: Take = _cache.get(id)
	if _cache.has(id):
		_cache.erase(id)
	else:
		var path := profiles.motion_path(move)
		if move.has("checksum"):
			result = Clips.load_verified(path, move.checksum, _move_bones, move.kind)
			if result == null:
				return null
		else:
			result = Take.load_file(path)
		if _cache.size() >= 32:
			_cache.erase(_cache.keys()[0])
	_cache[id] = result
	return result
