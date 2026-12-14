extends Control

signal invite_requested(player_id: String, mode: int, share: bool)
signal join_requested(code: String, mode: int, share: bool)

const UiStyle = preload("res://game/ui/skin.gd")
const Friends = preload("res://game/online/friends_client.gd")

var social: Friends
var _bell: Button
var _id: Button
var _add: Button
var _input: LineEdit
var _list: VBoxContainer
var _feedback: Label
var _requests := false
var _selected := ""
var _mode := 2

func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	var center := CenterContainer.new()
	center.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(center)
	center.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	center.offset_top = 56
	var panel := UiStyle.glass_panel()
	panel.custom_minimum_size.x = 582
	center.add_child(panel)
	var content := UiStyle.column(12)
	panel.add_child(content)
	var header := UiStyle.row(12)
	content.add_child(header)
	var title := UiStyle.heading("Друзья", 34)
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	header.add_child(title)
	_bell = UiStyle.button("🔔", _toggle_requests)
	_bell.tooltip_text = "Заявки в друзья и приглашения"
	_bell.accessibility_name = _bell.tooltip_text
	header.add_child(_bell)

	_id = UiStyle.button("", _copy_id)
	_id.size_flags_horizontal = SIZE_SHRINK_BEGIN
	content.add_child(_id)
	var add_row := UiStyle.row(8)
	content.add_child(add_row)
	_input = UiStyle.field("ID друга", 16)
	_input.size_flags_horizontal = SIZE_EXPAND_FILL
	_input.text_changed.connect(func(_text: String): _update_add())
	_input.text_submitted.connect(func(_text: String): _request())
	add_row.add_child(_input)
	_add = UiStyle.button("Добавить по ID", _request, true)
	add_row.add_child(_add)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.y = 260
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	content.add_child(scroll)
	_list = UiStyle.column(8)
	_list.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(_list)
	_feedback = UiStyle.notice("", 14, UiStyle.AMBER)
	_feedback.custom_minimum_size.y = 24
	content.add_child(_feedback)
	social.changed.connect(_refresh)
	social.feedback.connect(_on_feedback)
	_refresh()

func _toggle_requests() -> void:
	_requests = not _requests
	_refresh()

func _copy_id() -> void:
	DisplayServer.clipboard_set(social.player_id)
	_feedback.text = "ID скопирован."

func _update_add() -> void:
	_add.disabled = not social.connected or _input.text.strip_edges().length() != 16

func _request() -> void:
	if not _add.disabled:
		social.request_friend(_input.text)

func _on_feedback(action: String, _target: String, code: String) -> void:
	_feedback.text = Friends.MESSAGES.get(code, "Не удалось выполнить запрос.")
	if action == "request" and code == "sent":
		_input.clear()
		_update_add()

func _refresh() -> void:
	var unread := social.unread_count()
	_bell.text = "К списку" if _requests else ("🔔  %d" % unread if unread > 0 else "🔔")
	if not _requests and not social.invites.is_empty():
		_bell.text += "  •"
	_id.text = "Мой ID  %s  ·  Скопировать" % social.player_id if social.player_id else "Мой ID появится после подключения"
	_id.disabled = social.player_id.is_empty()
	_update_add()
	for item in _list.get_children():
		_list.remove_child(item)
		item.queue_free()
	if not social.connected:
		var status := "Связь с друзьями недоступна. Повторяем подключение…" if social.reconnecting \
			else "Подключение к списку друзей…"
		_list.add_child(UiStyle.title(status, 15, UiStyle.MUTED))
	if _requests:
		_show_requests()
		social.mark_seen()
	else:
		_show_friends()

func _show_friends() -> void:
	if social.friends.is_empty() and social.connected:
		_list.add_child(UiStyle.title("У вас пока нет друзей", 16, UiStyle.MUTED))
	for friend: Dictionary in social.friends:
		var id: String = friend.id
		var status := "В сети" if friend.online else "Не в сети"
		var entry := UiStyle.button("%s  ·  %s" % [friend.name, status], _select_friend.bind(id))
		entry.alignment = HORIZONTAL_ALIGNMENT_LEFT
		_list.add_child(entry)
		if id == _selected:
			var mode := OptionButton.new()
			mode.add_item("Обычная дуэль")
			mode.add_item("Что выпало, тем и дерись")
			mode.add_item("Арсенал · 6 атак, парирование и рывки")
			mode.add_item("Эволюция · до трёх побед")
			mode.select(_mode)
			_list.add_child(mode)
			var share := _share_option()
			share.visible = _mode in [1, 3]
			mode.item_selected.connect(func(index: int):
				_mode = index
				share.visible = index in [1, 3]
			)
			var invite := UiStyle.button("Пригласить на дуэль", func(): invite_requested.emit(id, mode.selected, share.button_pressed), true)
			invite.disabled = not social.connected or not friend.online
			_list.add_child(invite)

func _share_option() -> CheckBox:
	var share := CheckBox.new()
	share.text = "Добавить мои слоты в раздачу этого матча"
	_list.add_child(share)
	return share

func _select_friend(id: String) -> void:
	_selected = "" if _selected == id else id
	_refresh()

func _show_requests() -> void:
	if social.incoming.is_empty() and social.invites.is_empty() and social.connected:
		_list.add_child(UiStyle.title("Новых заявок и приглашений нет", 16, UiStyle.MUTED))
	for invite: Dictionary in social.invites:
		var code: String = invite.code
		var mode := maxi(0, ["classic", "random", "trial", "evolution"].find(invite.get("mode", "classic")))
		var row := _entry("%s · %s" % [invite.name, ["Дуэль", "Раздача", "Арсенал", "Эволюция"][mode]])
		var share := _share_option()
		share.visible = mode in [1, 3]
		row.add_child(UiStyle.button("Принять дуэль", func(): join_requested.emit(code, mode, share.button_pressed), true))
	for request: Dictionary in social.incoming:
		var id: String = request.id
		var row := _entry(request.name)
		var accept := UiStyle.button("Принять", social.answer.bind(id, true), true)
		var decline := UiStyle.button("Отклонить", social.answer.bind(id, false))
		accept.disabled = not social.connected
		decline.disabled = not social.connected
		row.add_child(accept)
		row.add_child(decline)

func _entry(text: String) -> HBoxContainer:
	var row := UiStyle.row(8)
	var name := UiStyle.title(text, 16)
	name.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(name)
	_list.add_child(row)
	return row
