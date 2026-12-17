extends PanelContainer

const UI = preload("res://game/ui/skin.gd")
const Social = preload("res://game/online/friends_client.gd")
const Exchange = preload("res://game/ui/moves/move_exchange.gd")
const GOLD := Color("#ffcf77")

var social: Social
var library_key: Variant
var summary := UI.heading("", 20, GOLD)
var record := UI.notice("", 16)
var record_metrics: HBoxContainer
var community: Label
var metrics: HBoxContainer
var library_stats: VBoxContainer
var exchange: Exchange
var podium: HBoxContainer
var rows: VBoxContainer
var table: VBoxContainer
var placeholder: VBoxContainer
var status: Label
var stats: VBoxContainer
var requested := false
var response_timeout := Timer.new()

func _init(client: Social, key: Variant = null) -> void:
	social = client
	library_key = key

func _ready() -> void:
	size_flags_horizontal = SIZE_EXPAND_FILL
	if library_key != null:
		add_theme_stylebox_override("panel", UI.card_frame())
		var content := UI.column(7)
		add_child(content)
		_add_header(content, "РЕЙТИНГ", 21)
		content.add_child(summary)
		content.add_child(record)
		record_metrics = UI.row(7)
		content.add_child(record_metrics)
		library_stats = UI.column(5)
		content.add_child(library_stats)
		library_stats.add_child(UI.display_title("БИБЛИОТЕКА", 19))
		community = UI.title("Загрузка…", 17)
		library_stats.add_child(community)
		exchange = Exchange.new()
		exchange.key = library_key
		add_child(exchange)
	else:
		_build_board()
	response_timeout.one_shot = true
	response_timeout.timeout.connect(func(): _set_status("Сервер не ответил на запрос рейтинга"))
	add_child(response_timeout)
	social.changed.connect(_sync)
	social.standings.connect(_show_data)
	_refresh()

func _add_header(content: VBoxContainer, caption: String, font_size: int) -> void:
	var heading := UI.row()
	content.add_child(heading)
	var title := UI.display_title(caption, font_size)
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	heading.add_child(title)
	heading.add_child(UI.button("Обновить", _refresh))

func _build_board() -> void:
	add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	var layout := UI.row(20)
	add_child(layout)
	var personal := UI.glass_panel()
	personal.custom_minimum_size.x = 310
	layout.add_child(personal)
	var details := UI.column(10)
	personal.add_child(details)
	details.add_child(UI.heading("Мой рейтинг", 24))
	var center := UI.column(6)
	center.size_flags_vertical = SIZE_EXPAND_FILL
	center.alignment = BoxContainer.ALIGNMENT_CENTER
	details.add_child(center)
	center.add_child(UI.texture(UI.RANK, Vector2(140, 88)))
	for label in [summary, record]:
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		center.add_child(label)
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stats = UI.column(3)
	center.add_child(stats)
	var rules := PanelContainer.new()
	rules.add_theme_stylebox_override("panel", UI.plate(UI.SLOT, 14, 9))
	details.add_child(rules)
	var points := UI.column(4)
	rules.add_child(points)
	_stat(points, "Старт", "1000 очков", GOLD)
	_stat(points, "Победа", "+25", UI.LIME)
	_stat(points, "Поражение", "−25", UI.PINK)

	var leaders := UI.glass_panel()
	leaders.size_flags_horizontal = SIZE_EXPAND_FILL
	layout.add_child(leaders)
	var content := UI.column(12)
	leaders.add_child(content)
	_add_header(content, "Таблица лидеров", 24)
	placeholder = UI.column(10)
	placeholder.size_flags_vertical = SIZE_EXPAND_FILL
	placeholder.alignment = BoxContainer.ALIGNMENT_CENTER
	content.add_child(placeholder)
	placeholder.add_child(UI.texture(UI.CROWN, Vector2(76, 76)))
	status = UI.heading("", 20, UI.AMBER)
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status.custom_minimum_size.x = 560
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	placeholder.add_child(status)
	table = UI.column(8)
	table.size_flags_vertical = SIZE_EXPAND_FILL
	content.add_child(table)
	podium = UI.row(8)
	table.add_child(podium)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	table.add_child(scroll)
	rows = UI.column(3)
	rows.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(rows)

func _stat(parent: VBoxContainer, caption: String, value: String, color: Color) -> void:
	var line := UI.row()
	parent.add_child(line)
	var label := UI.heading(caption, 15)
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	line.add_child(label)
	line.add_child(UI.heading(value, 15, color))

func _set_status(message: String) -> void:
	if table:
		table.hide()
		placeholder.show()
		status.text = message
		summary.text = "—"
		stats.hide()
	else:
		summary.text = message

func _refresh() -> void:
	requested = false
	_sync()
	if library_key != null:
		community.show()
		if metrics:
			metrics.hide()
		community.text = "Загрузка…"
		exchange.request({"action": "own", "community": true}, func(result: Dictionary):
			if result.has("error") or not result.has("creator"):
				community.text = Exchange.message(result) if result.has("error") else "Сервер не прислал данные библиотеки."
				return
			community.hide()
			if metrics:
				library_stats.remove_child(metrics)
				metrics.queue_free()
			metrics = UI.library_metrics(result.creator)
			library_stats.add_child(metrics)
		)

func _sync() -> void:
	if requested and social.ratings_available:
		return
	response_timeout.stop()
	requested = social.ratings_available
	if rows:
		for tile in podium.get_children():
			tile.queue_free()
		for row in rows.get_children():
			row.queue_free()
	record.text = ""
	record.visible = false
	if record_metrics:
		record_metrics.hide()
	if requested:
		_set_status("Загрузка рейтинга…")
		response_timeout.start(6)
		social.request_standings()
	elif social.connected:
		_set_status("Сервер не поддерживает боевой рейтинг")
	elif social.connecting:
		_set_status("Подключение к серверу рейтинга…")
	elif social.reconnecting:
		_set_status("Нет связи с сервером рейтинга. Переподключение…")
	else:
		_set_status("Нет связи с сервером рейтинга")

func _show_data(data: Dictionary) -> void:
	response_timeout.stop()
	record.hide()
	if record_metrics:
		record_metrics.hide()
	var me: Dictionary = data.own
	if stats:
		stats.hide()
	if me.is_empty():
		summary.text = "Без рейтинга"
		record.text = "Завершите первый матч в режиме «Рейтинг»."
		record.show()
	else:
		summary.text = "Ваше место  №%d    ·    %d очков" % [me.place, me.points]
		var target: Container = stats if stats else record_metrics
		if stats:
			summary.text = "№%d  ·  %d очков" % [me.place, me.points]
		for tile in target.get_children():
			target.remove_child(tile)
			tile.queue_free()
		var values := {"Победы": me.wins, "Поражения": me.losses, "% побед": _percent(me),
			"Серия": me.streak, "Лучшая серия": me.best}
		for caption: String in values:
			var value: Variant = values[caption]
			var formatted: String = value if value is String else "%d" % value
			if stats:
				_stat(stats, caption, formatted, UI.AMBER)
			else:
				record_metrics.add_child(UI.metric(caption, formatted))
		target.show()
	if library_key != null:
		return
	for row in rows.get_children():
		row.queue_free()
	for tile in podium.get_children():
		tile.queue_free()
	placeholder.visible = data.rows.is_empty()
	table.visible = not placeholder.visible
	if data.rows.is_empty():
		status.text = "Пока нет рейтинговых матчей"
		return
	rows.add_child(_line(["Место", "Игрок", "Рейтинг", "Победы", "Поражения", "% побед", "Серия"], UI.AMBER))
	for index in [1, 0, 2]:
		if index < data.rows.size():
			_podium_card(data.rows[index])
	for entry: Dictionary in data.rows:
		var mine := str(entry.id) == social.player_id
		var color := GOLD if entry.place <= 3 else UI.INK
		var panel := PanelContainer.new()
		panel.add_theme_stylebox_override("panel", UI.plate(UI.RED if mine else UI.SLOT, 0, 6))
		panel.add_child(_line([entry.place, entry.name, entry.points, entry.wins, entry.losses, _percent(entry), entry.streak], color))
		rows.add_child(panel)

func _podium_card(entry: Dictionary) -> void:
	var place := int(entry.place)
	var tile := PanelContainer.new()
	tile.size_flags_horizontal = SIZE_EXPAND_FILL
	tile.add_theme_stylebox_override("panel", UI.plate([UI.RED, UI.SILVER, UI.BRONZE][place - 1], 12, 10))
	podium.add_child(tile)
	var line := UI.row(9)
	tile.add_child(line)
	line.add_child(UI.texture(UI.RANK if place == 1 else UI.STAR, Vector2(42, 42)))
	var copy := UI.column(4)
	copy.size_flags_horizontal = SIZE_EXPAND_FILL
	line.add_child(copy)
	var player := UI.heading("%d. %s" % [place, entry.name], 17)
	player.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	copy.add_child(player)
	copy.add_child(UI.heading("%d очков" % entry.points, 15))

func _percent(entry: Dictionary) -> String:
	return "%d%%" % roundi(100.0 * entry.wins / maxf(1, entry.wins + entry.losses))

func _line(values: Array, color: Color) -> HBoxContainer:
	var line := UI.row(8)
	for i in values.size():
		var label := UI.heading(str(values[i]) if values[i] is String else "%d" % values[i], 14, color)
		if i == 1:
			label.size_flags_horizontal = SIZE_EXPAND_FILL
			label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		else:
			label.custom_minimum_size.x = 102 if i == 4 else 76
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		line.add_child(label)
	return line
