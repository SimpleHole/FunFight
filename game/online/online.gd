extends Control

signal menu_requested
signal bout_started

const Catalog: Dictionary = preload("res://game/online/catalog.json").data
const Arena = preload("res://game/world/arena.gd")
const Profiles = preload("res://game/data/profiles.gd")
const Heroes = preload("res://game/data/hero_models.gd")
const UiStyle = preload("res://game/ui/skin.gd")
const Clips = preload("res://game/online/clips.gd")
const Connection = preload("res://game/online/connection.gd")
const Duel = preload("res://game/online/duel.gd")
const FriendsClient = preload("res://game/online/friends_client.gd")

const RATING_MODE := 4
const MATCH_MODES := ["classic", "random", "trial", "evolution", "classic"]

const ERRORS := {
	"evolution": "Для «Эволюции» обновите игру.",
	"invalid_code": "Лобби с таким кодом недоступно.",
	"waiting_timeout": "Время ожидания истекло.",
	"loadout": "Состав бойца несовместим с сервером. Проверьте версию игры.",
	"friend_required": "Пригласить на дуэль можно друга.",
	"friend_offline": "Друг сейчас не в сети.",
	"friends_unavailable": "Приглашения друзьям сейчас недоступны.",
	"ranked_unavailable": "Сервер не смог открыть ваш рейтинг. Попробуйте ещё раз.",
}

var arena: Arena
var profiles: Profiles
var social: FriendsClient
var resolve_take: Callable
var search_on_open := false
var invite_on_open := ""
var join_on_open := ""
var cache_directory := Clips.CACHE
var _net := Connection.new()
var _duel: Duel
var _phase := "idle"
var _menu_sent := false
var _intent: Dictionary = {}
var _players: Array = []
var _bones := PackedStringArray()
var _own_assets: Dictionary = {}
var _clips := [{}, {}]
var _missing: Dictionary = {}
var _models: Dictionary = {}
var _pending_models: Dictionary = {}
var initial_mode := 2
var share_on_open := false
var _mode := OptionButton.new()
var _victories := [{}, {}]
var _public_ids := []
var _share := CheckBox.new()
var _rematch: Button
var _side := 0
var _token := ""
var _ready_sent := false
var _resume_until := 0
var _retry_at := 0
var _leave_until := 0
var _wait_since := 0
var _wait_limit := 0
var _invite_target := ""
var _result_opponent := ""
var _friend_pending := false
var _clip_count := 0
const Portrait = preload("res://game/ui/heroes/portrait.gd")
var _lobby := Control.new()
var _opponent := UiStyle.heading("?", 98, UiStyle.AMBER)
var _rival_name := UiStyle.heading("Соперник", 21)
var _panel: PanelContainer
var _title: Label
var _status: Label
var _connection: Label
var _elapsed: Label
var _progress: ProgressBar
var _invite_row: HBoxContainer
var _invite: Label
var _buttons: VBoxContainer
var _code: LineEdit
var _join_button: Button
var _cancel: Button
var _friend_button: Button
var _friend_status: Label

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bones = Clips.bone_names(arena.actor.skeleton)
	add_child(_net)
	_net.received.connect(_message)
	_net.binary_received.connect(_receive_clip)
	_net.lost.connect(_lost)
	if social != null:
		social.changed.connect(_update_result_friend)
		social.feedback.connect(_friend_feedback)
	add_child(_lobby)
	_lobby.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_lobby.mouse_filter = MOUSE_FILTER_IGNORE
	UiStyle.banner(_lobby, "ЛОББИ")
	var hero := str(profiles.profile.get("hero", Heroes.DEFAULT_ID))
	var face := Portrait.new(Vector2(289, 327))
	UiStyle.place(face, _lobby, Vector2(49, 223))
	face.show_hero(hero)
	var rival := UiStyle.glass_panel()
	UiStyle.place(rival, _lobby, Vector2(942, 223), Vector2(289, 327))
	_opponent.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_opponent.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	rival.add_child(_opponent)
	var me := UiStyle.heading(Heroes.display_name(hero, Heroes.path_for(hero)), 21)
	for tag: Label in [me, _rival_name]:
		tag.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		tag.add_theme_stylebox_override("normal", UiStyle.plate(UiStyle.SLOT))
		UiStyle.place(tag, _lobby, Vector2(49 if tag == me else 942, 568), Vector2(289, 60))
	var center := CenterContainer.new()
	center.mouse_filter = MOUSE_FILTER_IGNORE
	_lobby.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.offset_top = 145
	_panel = UiStyle.glass_panel()
	_panel.custom_minimum_size.x = 520
	center.add_child(_panel)
	var content := UiStyle.column(12)
	_panel.add_child(content)
	_title = UiStyle.heading("ОНЛАЙН  1 × 1", 28, UiStyle.AMBER)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	content.add_child(_title)
	_connection = UiStyle.title("Подключение не установлено", 13, UiStyle.MUTED)
	content.add_child(_connection)
	_status = UiStyle.notice("", 16, UiStyle.AMBER)
	content.add_child(_status)
	_elapsed = UiStyle.title("", 14, UiStyle.MUTED)
	content.add_child(_elapsed)
	_progress = ProgressBar.new()
	_progress.custom_minimum_size.y = 20
	content.add_child(_progress)
	_invite_row = UiStyle.row(10)
	content.add_child(_invite_row)
	_invite = UiStyle.heading("", 24, UiStyle.AMBER)
	_invite.size_flags_horizontal = SIZE_EXPAND_FILL
	_invite_row.add_child(_invite)
	_invite_row.add_child(UiStyle.button("Скопировать", func(): DisplayServer.clipboard_set(_invite.text)))
	_buttons = UiStyle.column(10)
	content.add_child(_buttons)
	_mode.add_item("Обычная дуэль")
	_mode.add_item("Что выпало, тем и дерись · общий каталог")
	_mode.add_item("Арсенал · 6 атак, парирование и рывки")
	_mode.add_item("Эволюция · до трёх побед")
	_mode.add_item("Рейтинг · правила обычной дуэли", RATING_MODE)
	_mode.select(initial_mode)
	_buttons.add_child(_mode)
	_share.text = "Добавить мои слоты в раздачу этого матча"
	_share.button_pressed = share_on_open
	_buttons.add_child(_share)
	var search := UiStyle.button("Найти соперника", func(): _begin("queue"), true)
	_buttons.add_child(search)
	var private_lobby := UiStyle.column(10)
	_buttons.add_child(private_lobby)
	private_lobby.add_child(UiStyle.button("Создать приватное лобби", func(): _begin("create")))
	var join_row := UiStyle.row(8)
	private_lobby.add_child(join_row)
	_code = UiStyle.field("Код приглашения", 8)
	_code.size_flags_horizontal = SIZE_EXPAND_FILL
	join_row.add_child(_code)
	_join_button = UiStyle.button("Войти", _join)
	_join_button.disabled = true
	join_row.add_child(_join_button)
	_code.text_changed.connect(func(value: String): _join_button.disabled = value.strip_edges().length() != 8)
	_code.text_submitted.connect(func(_value: String):
		if not _join_button.disabled:
			_join()
	)
	var update_mode := func(index: int):
		var ranked := index == RATING_MODE
		_title.text = "РЕЙТИНГ  1 × 1" if ranked else "ОНЛАЙН  1 × 1"
		search.text = "Найти рейтинговый матч" if ranked else "Найти соперника"
		private_lobby.visible = not ranked
		_share.visible = index in [1, 3]
	_mode.item_selected.connect(update_mode)
	update_mode.call(_mode.selected)
	_cancel = UiStyle.button("Главное меню", _cancel_pressed)
	content.add_child(_cancel)
	_ui()
	if not invite_on_open.is_empty():
		_begin.call_deferred("create", "", invite_on_open)
	elif not join_on_open.is_empty():
		_begin.call_deferred("join", join_on_open)
	elif search_on_open:
		_begin.call_deferred("queue")

func _exit_tree() -> void:
	if is_instance_valid(_net):
		_net.stop()
	if is_instance_valid(arena):
		arena.end_duel()

func _join() -> void:
	_begin("join", _code.text.strip_edges().to_upper())

func _begin(kind: String, code := "", invite_id := "") -> void:
	if _phase != "idle":
		return
	if not invite_id.is_empty() and (social == null or not social.connected):
		_status.text = ERRORS.friends_unavailable
		return
	_invite_target = invite_id
	_phase = "connecting"
	_status.text = "Подготовка выбранного героя и приёмов…"
	_ui()
	_prepare_intent.call_deferred(kind, code)

func _prepare_intent(kind: String, code: String) -> void:
	if not is_inside_tree() or _phase != "connecting":
		return
	var hero: String = str(profiles.profile.get("hero", Heroes.DEFAULT_ID))
	if not Catalog.hero_versions.has(hero) or _bones.size() != Clips.BONES:
		_back_to_lobby("Этот герой недоступен в сетевой версии.")
		return
	_own_assets.clear()
	_clips = [{}, {}]
	var moves := []
	for slot in 4:
		var move := profiles.equipped(slot)
		if _mode.selected in [1, 3] and not _share.button_pressed and (kind != "join" or not join_on_open.is_empty()):
			moves.append("s%d" % slot)
			continue
		if move.is_empty():
			moves.append("")
		elif move.has("standard"):
			moves.append("s%d" % int(move.standard))
		else:
			var take = resolve_take.call(move)
			var data := FileAccess.get_file_as_bytes(profiles.motion_path(move)) if move.has("checksum") else Clips.encode(take, move, _bones)
			if move.has("checksum") and Clips.digest(data) != move.checksum:
				data.clear()
			if data.is_empty():
				_back_to_lobby("Приём в слоте «%s» не удалось подготовить." % Profiles.SLOTS[slot])
				return
			var id := Clips.digest(data)
			_own_assets[id] = data
			moves.append(id)
	_intent = {"advanced": true, "evolution": true, "share": _share.visible and _share.button_pressed, "mode": MATCH_MODES[_mode.selected], "t": kind, "v": int(Catalog.protocol), "hero": hero,
		"hero_version": Catalog.hero_versions[hero], "moves": moves, "code": code}
	if kind == "queue" and _mode.selected == RATING_MODE:
		_intent.ranked = true
	if social != null:
		social.attach_to(_intent)
	if not _invite_target.is_empty():
		_intent.invite_id = _invite_target
	_status.text = "Подключение к игровому серверу…"
	_net.open()

func _message(msg: Dictionary) -> void:
	match str(msg.get("t", "")):
		"connected":
			if int(msg.get("v", -1)) != int(Catalog.protocol):
				_net.stop()
				if _duel != null:
					_result(-1, "load_disconnect")
				else:
					_back_to_lobby("Обновите игру до версии сервера.")
				return
			if _phase == "connecting":
				if _intent.get("ranked", false) and not msg.get("ranked", false):
					_back_to_lobby("На этом сервере нет отдельного режима «Рейтинг».")
					return
				if not msg.get("advanced", false) and _intent.mode == "trial" and _intent.t != "join":
					if search_on_open:
						_intent.mode = "classic"
					else:
						_back_to_lobby("Сервер ещё не поддерживает «Арсенал». Выберите обычную дуэль.")
						return
				if _intent.mode == "evolution" and not msg.get("evolution", false):
					_back_to_lobby("Сервер ещё не поддерживает «Эволюцию».")
					return
				_net.send(_intent)
			elif _phase == "fight" and _resume_until > 0:
				_net.send({"t": "resume", "token": _token})
		"waiting":
			_phase = "waiting"
			_wait_since = Time.get_ticks_msec()
			_wait_limit = int(msg.timeout)
			_invite.text = str(msg.code)
			_status.text = "Поиск соперника…" if _invite.text.is_empty() else "Отправьте код приглашения сопернику."
			if _mode.selected == RATING_MODE and _invite.text.is_empty():
				_status.text = "Поиск рейтингового матча…"
			if not _invite_target.is_empty():
				_status.text = "Приглашение отправлено. Ожидаем друга…"
			_ui()
		"paired":
			_prepare_match(msg)
		"restart":
			if _phase == "result" and _duel != null:
				_token = str(msg.token)
				remove_child(_duel)
				_duel.queue_free()
				_start_duel()
		"requested":
			if is_instance_valid(_rematch) and not _rematch.disabled:
				_rematch.text = "Принять реванш"
		"declined":
			_declined()
		"options":
			if _phase == "fight":
				_duel.show_options(msg)
		"deal":
			if _phase == "fight":
				for library: Dictionary in _clips:
					for key in library.keys():
						if key not in _players[0].moves and key not in _players[1].moves:
							library.erase(key)
				_public_ids = msg.ids
				_duel.slots = msg.slots
		"upload":
			var id := str(msg.id)
			if _phase == "loading" and _own_assets.has(id):
				var packet := id.hex_decode()
				packet.append_array(_own_assets[id])
				_net.send_binary(packet)
		"ready":
			if _phase == "loading":
				_status.text = "Вы готовы. Ожидаем соперника…"
		"start":
			if _phase == "loading" and _ready_sent:
				_start_duel()
		"state":
			if _duel != null and _phase == "fight":
				_duel.receive(msg)
		"paused":
			if _duel != null and _phase == "fight":
				_resume_until = 0
				_duel.paused = true
				arena.pause_falls(true)
				_duel.network_note = "Соперник восстанавливает соединение…"
		"resumed":
			if _duel != null and _phase == "fight":
				_resume_until = 0
				_duel.paused = false
				arena.pause_falls(false)
		"result":
			if _leave_until > 0:
				_return_to_menu()
			elif _phase in ["loading", "fight"]:
				_result(int(msg.winner), str(msg.reason), str(msg.get("opponent", "")), str(msg.get("dance_author", "")), msg.get("rating", {}))
		"left":
			_return_to_menu()
		"error":
			var code := str(msg.get("code", ""))
			if _phase == "fight":
				_result(-1, "resume_expired")
			else:
				_back_to_lobby(str(ERRORS.get(code, "Сервер не смог выполнить запрос.")))

func _prepare_match(msg: Dictionary) -> void:
	_phase = "loading"
	_side = int(msg.side)
	_token = str(msg.token)
	_players = msg.players
	var other := str(_players[1 - _side].hero)
	_rival_name.text = Heroes.display_name(other, Heroes.path_for(other))
	_intent.mode = msg.get("mode", "classic")
	_intent.advanced = msg.get("advanced", false)
	_victories = [{}, {}]
	var victory: Dictionary = profiles.profile.get("victory", {})
	if not victory.is_empty() and FileAccess.file_exists(profiles.motion_path(victory)):
		var packet := PackedByteArray()
		if victory.has("checksum"):
			var body := FileAccess.get_file_as_bytes(profiles.motion_path(victory))
			if Clips.valid_catalog(body, "victory") and Clips.digest(body) == victory.checksum:
				packet = Clips.wrap_victory(body)
		else:
			packet = Clips.victory_packet(resolve_take.call(victory), victory, _bones)
		if not packet.is_empty():
			_net.send_binary(packet)
	_ready_sent = false
	_invite.text = ""
	_elapsed.text = ""
	_status.text = "Подготовка героев и приёмов соперника…"
	var own := _clips[_side] as Dictionary
	for id: String in _own_assets:
		own[id] = Clips.decode(_own_assets[id], _bones)
	var opponent := _clips[1 - _side] as Dictionary
	_missing.clear()
	_clip_count = 0
	for id: String in _players[1 - _side].moves:
		if not Clips.is_digest(id) or _missing.has(id) or opponent.has(id):
			continue
		_clip_count += 1
		var take = own.get(id)
		if take == null:
			take = Clips.cached(id, _bones, cache_directory)
		if take != null:
			opponent[id] = take
		else:
			_missing[id] = true
	_models.clear()
	_pending_models.clear()
	for player: Dictionary in _players:
		var hero: String = player.hero
		if _pending_models.has(hero):
			continue
		var path := Heroes.path_for(hero)
		if Catalog.hero_versions.get(hero) != player.hero_version or path.is_empty():
			_back_to_lobby("Модель соперника несовместима с этой версией игры.")
			return
		var error := ResourceLoader.load_threaded_request(path, "PackedScene")
		if error != OK and error != ERR_BUSY:
			_back_to_lobby("Модель героя не удалось загрузить.")
			return
		_pending_models[hero] = path
	_ui()
	_net.send({"t": "want", "ids": _missing.keys()})
	_update_loading()

func _receive_clip(packet: PackedByteArray) -> void:
	if _phase == "loading" and packet.size() == Clips.DANCE_BYTES + 33 and packet[0] < 2:
		var body := packet.slice(33)
		var ms := body.decode_u16(0)
		if ms > 0 and ms <= 5000 and Clips.digest(body) == packet.slice(1, 33).hex_encode():
			var dance := Clips.decode(body.slice(2), _bones, Clips.DANCE_FRAMES)
			if dance != null:
				_victories[packet[0]] = {"take": dance, "seconds": ms * .001}
		return
	if packet.size() != Clips.BYTES + 32 or _phase not in ["fight", "loading"]:
		return
	var id := packet.slice(0, 32).hex_encode()
	if _phase == "fight":
		if id in _public_ids:
			_public_ids.erase(id)
			var clip := packet.slice(32)
			if Clips.digest(clip) == id:
				var motion := Clips.decode(clip, _bones)
				if motion != null:
					for library: Dictionary in _clips:
						library[id] = motion
		return
	if not _missing.has(id):
		return
	var data := packet.slice(32)
	var take = Clips.decode(data, _bones) if Clips.digest(data) == id else null
	if take == null:
		_back_to_lobby("Приём соперника не прошёл проверку.")
		return
	_clips[1 - _side][id] = take
	_missing.erase(id)
	Clips.store(id, data, cache_directory)
	_update_loading()

func _update_loading() -> void:
	if _ready_sent:
		return
	for hero: String in _pending_models.keys():
		var path: String = _pending_models[hero]
		var status := ResourceLoader.load_threaded_get_status(path)
		if status in [ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE]:
			_back_to_lobby("Модель героя не удалось загрузить.")
			return
		if status == ResourceLoader.THREAD_LOAD_LOADED:
			_models[hero] = ResourceLoader.load_threaded_get(path) as PackedScene
			_pending_models.erase(hero)
	var own_id: String = _players[_side].hero
	var other_id: String = _players[1 - _side].hero
	_progress.max_value = _clip_count + 1
	_progress.value = _clip_count - _missing.size() + int(_models.has(other_id))
	if not _missing.is_empty() or not _pending_models.is_empty():
		return
	if not arena.prepare_duel(own_id, _models[own_id], other_id, _models[other_id]):
		_back_to_lobby("Модель героя не удалось загрузить.")
		return
	_models.clear()
	_ready_sent = true
	_status.text = "Готово. Ожидаем подтверждения сервера…"
	_net.send({"t": "ready"})

func _start_duel() -> void:
	_phase = "fight"
	_own_assets.clear()
	_lobby.hide()
	for child in _lobby.get_children():
		if child is Portrait:
			child.queue_free()
	bout_started.emit()
	arena.start_duel(_side)
	_duel = Duel.new()
	_duel.arena = arena
	_duel.side = _side
	_duel.clips = _clips
	_duel.mode = _intent.mode
	_duel.advanced = _intent.advanced
	_duel.keys = profiles.profile.keys
	_duel.hero = _players[_side].hero
	if _intent.mode in ["random", "evolution"]:
		for library: Dictionary in _clips:
			_clips[0].merge(library)
			_clips[1].merge(library)
	for player: Dictionary in _players:
		var hero: String = player.hero
		_duel.names.append(Heroes.display_name(hero, Heroes.path_for(hero)))
		_duel.slots.append(player.moves)
	_duel.names[_side] += " · Вы"
	_duel.pick.connect(func(message: Dictionary): _net.send(message))
	_duel.action.connect(func(axis: int, slot: int, round_number: int):
		_net.send({"t": "input", "axis": axis, "slot": slot, "round": round_number})
	)
	add_child(_duel)
	_duel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func _return_to_menu() -> void:
	if not _menu_sent:
		_menu_sent = true
		menu_requested.emit()

func _cancel_pressed() -> void:
	if _phase in ["idle", "connecting", "result"]:
		_return_to_menu()
		return
	if _leave_until > 0:
		return
	_leave_until = Time.get_ticks_msec() + 500
	_net.send({"t": "leave"})

func _declined() -> void:
	if is_instance_valid(_rematch):
		_rematch.disabled = true
		_rematch.text = "Соперник вышел"

func _lost() -> void:
	if _phase == "result":
		_declined()
		return
	if _leave_until > 0:
		_return_to_menu()
	elif _phase == "fight":
		var now := Time.get_ticks_msec()
		if _resume_until == 0:
			_resume_until = now + 12000
		_retry_at = now + 650
		_duel.paused = true
		arena.pause_falls(true)
	elif _phase in ["connecting", "waiting", "loading"]:
		_back_to_lobby("Связь с игровым сервером потеряна. Попробуйте снова.")

func _result(winner: int, reason: String, opponent := "", dance_author := "", rating := {}) -> void:
	_phase = "result"
	if reason != "fight":
		_net.stop()
	_token = ""
	_result_opponent = opponent
	var description := ""
	match reason:
		"left":
			description = "Соперник вышел из матча."
		"disconnected":
			description = "Соперник потерял соединение."
		"load_disconnect":
			description = "Соперник вышел до начала боя."
		"load_timeout":
			description = "Истекло время подготовки боя."
		"resume_expired":
			description = "Соединение с матчем не восстановилось."
	var title := "Матч завершён"
	if winner >= 0:
		title = "Победа" if winner == _side else "Поражение"
	if reason == "fight" and _duel != null:
		description = _duel.result_details()
		if winner in [0, 1] and _victories[winner].has("take") and not dance_author.is_empty():
			description += "\nАвтор победного танца · " + dance_author
	if not rating.is_empty():
		description += "\nРейтинг  %d  (%+d)" % [rating.points, rating.delta]
	if _duel != null:
		var actions := UiStyle.column(6)
		var buttons := UiStyle.row(8)
		actions.add_child(buttons)
		if reason == "fight":
			_rematch = UiStyle.button("Реванш без рейтинга" if _intent.get("ranked", false) else "Реванш", func():
				_rematch.disabled = true
				_rematch.text = "Ждём ответа…"
				_net.send({"t": "rematch"})
			, true)
			buttons.add_child(_rematch)
		_friend_button = UiStyle.button("Запрос дружбы", _request_opponent)
		_friend_button.size_flags_horizontal = SIZE_EXPAND_FILL
		buttons.add_child(_friend_button)
		buttons.add_child(UiStyle.button("Выйти", _return_to_menu))
		_friend_status = UiStyle.notice("", 13, UiStyle.AMBER)
		_friend_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		actions.add_child(_friend_status)
		_update_result_friend()
		arena.pause_falls(false)
		_duel.show_result(title, description, actions)
		if winner >= 0:
			_duel.celebrate(winner, _victories[winner])
	else:
		_title.text = title
		_status.text = description
		_ui()

func _request_opponent() -> void:
	_friend_pending = true
	_friend_status.text = "Отправляем запрос…"
	_update_result_friend()
	social.request_friend(_result_opponent)

func _friend_feedback(action: String, target: String, code: String) -> void:
	if not is_instance_valid(_friend_button) or action != "request" or target != _result_opponent:
		return
	_friend_pending = false
	_friend_status.text = FriendsClient.MESSAGES.get(code, "Не удалось отправить запрос.")
	_update_result_friend()

func _update_result_friend() -> void:
	if not is_instance_valid(_friend_button):
		return
	if social == null or not social.connected:
		if _friend_pending:
			_friend_status.text = FriendsClient.MESSAGES.offline
		_friend_pending = false
		_friend_button.disabled = true
		_friend_button.tooltip_text = FriendsClient.MESSAGES.offline
		return
	_friend_button.tooltip_text = ""
	if _result_opponent.is_empty():
		_friend_button.disabled = true
		_friend_button.tooltip_text = "ID соперника недоступен."
		return
	var relation := ""
	for friend: Dictionary in social.friends:
		if friend.id == _result_opponent:
			relation = "already_friends"
	for request: Dictionary in social.incoming:
		if request.id == _result_opponent:
			relation = "incoming"
	if social.outgoing.has(_result_opponent):
		relation = "pending"
	_friend_button.disabled = _friend_pending or not relation.is_empty()
	if not relation.is_empty() and _friend_status.text.is_empty():
		_friend_status.text = FriendsClient.MESSAGES[relation]

func _back_to_lobby(message: String) -> void:
	_net.stop()
	_phase = "idle"
	_status.text = message
	_invite.text = ""
	_own_assets.clear()
	_missing.clear()
	_models.clear()
	_pending_models.clear()
	_clips = [{}, {}]
	_players.clear()
	_rival_name.text = "Соперник"
	_token = ""
	arena.end_duel()
	_ui()

func _ui() -> void:
	_buttons.visible = _phase == "idle"
	_progress.visible = _phase == "loading"
	_invite_row.visible = _phase == "waiting" and not _invite.text.is_empty() and _invite_target.is_empty()
	_elapsed.visible = _phase == "waiting"
	if _phase == "result":
		_cancel.text = "Выйти"
	elif _phase == "idle":
		_cancel.text = "Главное меню"
	elif _phase == "waiting" and _invite.text.is_empty():
		_cancel.text = "Отменить поиск"
	else:
		_cancel.text = "Отмена"

func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	var network := "Подключение не установлено"
	if _net.ping_ms >= 0:
		network = "Подключено · %d мс" % _net.ping_ms
		if _net.ping_ms >= 180:
			network += " · высокая задержка"
	elif _phase == "connecting":
		network = "Подключение…"
	_connection.text = network if _phase != "result" else ""
	if _duel != null:
		_duel.set_connection(_connection.text)
	if _phase == "waiting":
		var elapsed := mini(_wait_limit, int((now - _wait_since) / 1000.0))
		_elapsed.text = "Ожидание %d:%02d" % [elapsed / 60, elapsed % 60]
	elif _phase == "loading":
		_update_loading()
	elif _phase == "fight" and _resume_until > 0:
		_duel.network_note = "Переподключение… %d с" % maxi(0, ceili((_resume_until - now) / 1000.0))
		if now >= _resume_until:
			_result(-1, "resume_expired")
		elif _retry_at > 0 and now >= _retry_at:
			_retry_at = 0
			_net.open()
	if _leave_until > 0 and now >= _leave_until:
		_return_to_menu()
