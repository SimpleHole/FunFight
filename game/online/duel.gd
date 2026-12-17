extends Control

signal pick(message: Dictionary)
signal action(axis: int, slot: int, round_number: int)

const Arena = preload("res://game/world/arena.gd")
const Combat = preload("res://game/combat/combat_state.gd")
const Controls = preload("res://game/data/controls.gd")
const UiStyle = preload("res://game/ui/skin.gd")

const TICK_RATE := 60.0
const FRAME_TIME := 2.0 / TICK_RATE
var _options: PanelContainer
var _turn_label: Label
var _picker := -1
var _goal := 2

const Preview = preload("res://game/ui/moves/move_preview.gd")
const Meters = preload("res://game/combat/meters.gd")
var advanced := false
var _meters: Array[Meters] = []
var _tips: Label
var mode := "classic"
var keys: Array = []
var _controls := Controls.new()
var hero := ""
var _hand: HBoxContainer
var _celebration := {}
var _dance_time := 0.0
var _result_panel: PanelContainer
var _misses := [0, 0]
var arena: Arena
var side := 0
var names: Array[String] = []
var slots: Array = []
var clips: Array = []
var paused := false
var finished := false
var network_note := ""
var _last: Dictionary = {}
var _previous: Dictionary = {}
var _received_at := 0
var _send_after := 0
var _keepalive := 0
var _slot := -1
var _axis := 0
var _swings := [0, 0]
var _impacts := [0, 0]
var _steps := [0.0, 0.0]
var _clock: Label
var _notice: Label
var _connection: Label
var _round_label: Label
var _win_markers: Array[Array] = []
var _marker_empty := UiStyle.box(Color("#152236"), UiStyle.LINE, 1, 0, 0, 2)
var _marker_filled := [
	UiStyle.box(UiStyle.AMBER, Color.TRANSPARENT, 0, 0, 0, 2),
	UiStyle.box(UiStyle.PINK, Color.TRANSPARENT, 0, 0, 0, 2),
]

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	UiStyle.shade(self, Vector2.ZERO, Vector2(0, .32), [Color("#111013dc"), Color.TRANSPARENT], [0, 1])
	get_window().focus_exited.connect(_controls.reset)
	_goal = 3 if mode == "evolution" else 2
	_build_health(0)
	_build_health(1)
	if advanced:
		_tips = UiStyle.title(Controls.hints(keys), 15, UiStyle.INK)
		_tips.add_theme_stylebox_override("normal", UiStyle.plate(UiStyle.SLOT, 14, 5))
		_tips.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_tips.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		UiStyle.place(_tips, self, Vector2(80, 652), Vector2(1120, 55))
	_round_label = _center_line(14, 15)
	_round_label.text = "РАУНД 1"
	_clock = _center_line(32, 47)
	_notice = _center_line(110, 33)
	_connection = UiStyle.title("", 14, UiStyle.MUTED)
	UiStyle.place(_connection, self, Vector2(32, 660), Vector2(430, 36))

func _build_health(index: int) -> void:
	var meters := Meters.new()
	meters.setup(self, names[index], index == 1, index == side, advanced)
	_meters.append(meters)
	var round_markers := []
	for _i in _goal:
		var marker := Panel.new()
		marker.custom_minimum_size = Vector2(16, 9)
		marker.size_flags_vertical = SIZE_SHRINK_CENTER
		marker.mouse_filter = MOUSE_FILTER_IGNORE
		marker.add_theme_stylebox_override("panel", _marker_empty)
		meters.markers.add_child(marker)
		round_markers.append(marker)
	_win_markers.append(round_markers)

func _center_line(y: float, font_size: int) -> Label:
	var label := UiStyle.heading("", font_size, UiStyle.AMBER)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.place(label, self, Vector2(310, y), Vector2(660, 55))
	return label

func receive(message: Dictionary) -> void:
	var new_round: bool = _last.is_empty() or message["round"] != _last["round"]
	_previous = message if new_round or int(message.tick) - int(_last.tick) > 6 else _last
	if new_round:
		_controls.reset()
		arena.clear_falls()
		_clear_options()
		if mode in ["random", "evolution"] and int(message.tick) < 0:
			_show_hand()
		_misses = [int(message.f[0][11]), int(message.f[1][11])]
		_swings = [int(message.f[0][8]), int(message.f[1][8])]
		_impacts = [int(message.f[0][9]), int(message.f[1][9])]
		_steps = [0.0, 0.0]
		_slot = -1
		_keepalive = 0
		_round_label.text = "РАУНД %d" % int(message["round"])
	if _hand != null and int(message.tick) >= 0:
		_hand.queue_free()
		_hand = null
	if mode == "trial" and not advanced and (new_round or (int(_last.tick) < 0 and int(message.tick) >= 0)):
		_notice.add_theme_font_size_override("font_size", 22 if int(message.tick) < 0 else 33)
	_last = message
	_received_at = Time.get_ticks_msec()
	for i in 2:
		var f: Array = _last.f[i]
		if not new_round and not paused and int(f[5]) in [0, 1] and (f[5] != _previous.f[i][5] or f[6] < _previous.f[i][6]):
			if int(f[6]) < int(f[7]) * .3:
				arena.effects.windup(arena.actor if i == side else arena.rival)
		if advanced:
			_meters[i].update_values(f[13], f[14], f[18])
			if not new_round and f[12] in [9, 10] and _previous.f[i][12] != f[12]:
				arena.effects.skid(arena.actor if i == side else arena.rival, f[2] * (-1 if int(f[12]) == 9 else 1))
		_meters[i].set_health(int(f[3]))
		var wins := int(_last.wins[i])
		for n in _goal:
			var marker: Panel = _win_markers[i][n]
			var style: StyleBox = _marker_filled[0 if i == side else 1] if n < wins else _marker_empty
			if marker.get_theme_stylebox("panel") != style:
				marker.add_theme_stylebox_override("panel", style)

func _show_hand() -> void:
	if _hand != null:
		_hand.queue_free()
	_hand = UiStyle.row(12)
	_hand.alignment = BoxContainer.ALIGNMENT_CENTER
	UiStyle.place(_hand, self, Vector2(140, 435), Vector2(1000, 214))
	for index in 4:
		if slots[side][index] == "":
			continue
		var panel := UiStyle.glass_panel()
		_hand.add_child(panel)
		var col := UiStyle.column(2)
		panel.add_child(col)
		var preview := Preview.new()
		panel.add_child(preview)
		var id: String = slots[side][index]
		var move := {"kind": "attack" if index < 2 else "block"}
		if id.begins_with("s"):
			move.standard = int(id.substr(1))
		if preview.open_model(hero, null):
			preview.play(move, clips[side].get(id))
			col.add_child(UiStyle.texture(preview.get_texture(), Vector2(168, 145)))
		var label := UiStyle.title("%s  ·  %s" % [Controls.label(keys[index + 2]), "Удар" if index < 2 else "Блок"], 16, UiStyle.AMBER)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		col.add_child(label)

func celebrate(winner: int, dance: Dictionary) -> void:
	_celebration = dance
	arena.actor.technique = -1
	arena.rival.technique = -1
	arena.spotlight = arena.actor if winner == side else arena.rival
	if not _last.is_empty() and int(_last.f[1 - winner][3]) == 0:
		var loser := 1 - winner
		var hit: Array = _last.f[loser]
		if _impacts[loser] != int(hit[9]):
			arena.effects.impact(arena.actor if loser == side else arena.rival, false, 180, "hit", advanced and int(hit[17]) == 5)
		_start_fall(loser)
		_result_panel.hide()
	else:
		_begin_dance()

func _start_fall(index: int) -> void:
	var frame: Array = _last.f[index]
	var target := arena.actor if index == side else arena.rival
	if arena.falls.has(target):
		return
	arena.set_duel_pose(index != side, frame[0], int(frame[2]))
	var direction := signf(float(frame[0]) - float(_last.f[1 - index][0]))
	arena.knock_out(target, direction if direction else -float(frame[2]), int(frame[17]) if advanced else -1)

func _begin_dance() -> void:
	arena.clear_falls()
	_result_panel.show()
	arena.actor.visible = arena.spotlight == arena.actor
	arena.rival.visible = arena.spotlight == arena.rival
	arena.spotlight.rotation.y = .2
	_dance_time = .001

func result_details() -> String:
	if _last.is_empty():
		return ""
	var score := "Счёт %d:%d" % [int(_last.wins[side]), int(_last.wins[1 - side])]
	var decider := _decider_text()
	return score if decider.is_empty() else score + " · решающий раунд " + decider

func _decider_text() -> String:
	match str(_last.decider):
		"first_hit":
			return "по первому попаданию"
		"lot":
			return "по жребию"
	return ""

func show_result(title: String, description: String, actions: Control) -> void:
	_clear_options()
	finished = true
	if _hand != null:
		_hand.queue_free()
		_hand = null
	var panel := UiStyle.glass_panel()
	_result_panel = panel
	_notice.hide()
	_clock.hide()
	if _tips:
		_tips.hide()
	UiStyle.place(panel, self, Vector2(592, 229), Vector2(635, 225))
	var content := UiStyle.column(11)
	content.alignment = BoxContainer.ALIGNMENT_CENTER
	panel.add_child(content)
	var head := UiStyle.heading(title, 47, UiStyle.AMBER)
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	content.add_child(head)
	if not description.is_empty():
		var details := UiStyle.title(description, 16, UiStyle.MUTED)
		details.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		content.add_child(details)
	content.add_child(actions)

func set_connection(text: String) -> void:
	_connection.text = text

func _unhandled_input(event: InputEvent) -> void:
	if not _can_play():
		return
	var cmd := Controls.command(_controls.resolve(event, keys, advanced, false))
	if cmd < 0 or _slot >= 0:
		return
	var base := int(Combat.Rules.DATA.techniques[cmd].slot)
	if cmd < 8 and slots[side][base] == "":
		return
	if cmd == 7 and _last.f[side][14] < 50:
		_meters[side].announce("Нужно 50 энергии")
		return
	_slot = cmd
	get_viewport().set_input_as_handled()

func _physics_process(_delta: float) -> void:
	if not _can_play():
		_controls.reset()
		_slot = -1
		return
	var now := Time.get_ticks_msec()
	var axis := _controls.axis(keys)
	if now >= _send_after and (axis != _axis or _slot >= 0 or now >= _keepalive):
		_axis = axis
		action.emit(axis, _slot, int(_last["round"]))
		_slot = -1
		_send_after = now + 45
		_keepalive = now + 180

func _can_play() -> bool:
	return _options == null and not finished and not paused and not _last.is_empty() and int(_last.get("slow", 0)) == 0 and int(_last.tick) >= 0 and int(_last.round_winner) < 0

func _process(delta: float) -> void:
	if _last.is_empty():
		return
	if finished and arena.spotlight != null and _dance_time == 0:
		for fall: Arena.Knockout in arena.falls.values():
			if fall.elapsed < 1.35:
				return
		_begin_dance()
	if finished and arena.spotlight != null and _dance_time > 0:
		var duration := float(_celebration.get("seconds", 2.4))
		_dance_time = minf(duration, _dance_time + delta)
		var winner := arena.actor if arena.actor.visible else arena.rival
		winner.rotation.y = .2
		winner.animate(delta, 0, 0, 0 if _celebration.has("take") else -1,
			_dance_time / duration, {"kind": "victory"}, _celebration.get("take"))
		return
	var round_over := int(_last.round_winner) >= 0
	var stopped := int(_last.get("freeze", 0)) > 0
	var first_contact: bool = _impacts[0] != int(_last.f[0][9]) or _impacts[1] != int(_last.f[1][9])
	var slow := int(_last.get("slow", 0)) > 0
	var frozen := paused or finished or round_over or stopped or slow
	if advanced:
		_tips.visible = not finished and not round_over and not slow
	var age := (Time.get_ticks_msec() - _received_at) / 1000.0
	var alpha := 1.0 if frozen else clampf(age / FRAME_TIME, 0.0, 1.0)
	var tick := int(_last.tick)
	var seconds := ceili(float(_last.left) / TICK_RATE)
	_clock.text = "%d:%02d" % [seconds / 60, seconds % 60] if tick >= 0 else ""
	if finished:
		_notice.text = ""
	elif paused:
		_notice.text = network_note
	elif round_over:
		_notice.text = "Раунд за вами" if int(_last.round_winner) == side else "Раунд за соперником"
		var decider := _decider_text()
		if not decider.is_empty():
			_notice.text += " · " + decider
	else:
		_notice.text = _countdown(tick)
		if mode == "trial" and not advanced and tick < 0:
			_notice.text += "  ·  %s быстрый  %s тяжёлый  %s блок  %s парирование" % [
				Controls.label(keys[2]), Controls.label(keys[3]), Controls.label(keys[4]), Controls.label(keys[5])]

	for i in 2:
		var frame: Array = _last.f[i]
		var before: Array = _previous.f[i]
		var actor := arena.rival if i != side else arena.actor
		var direction := int(frame[2])
		arena.set_duel_pose(i != side, lerpf(before[0], frame[0], alpha), direction)
		var slot := int(frame[5])
		var elapsed: float = frame[6]
		if not frozen:
			elapsed += minf(age, FRAME_TIME) * TICK_RATE
		var fraction := clampf(elapsed / maxf(float(frame[7]), 1.0), 0, 1)
		var stride := lerpf(before[1], frame[1], alpha) * direction / Arena.WALK_SPEED
		var style := {}
		var take = null
		if advanced and int(frame[12]) == 8:
			style.standard = 2
		elif slot >= 0:
			var id: String = slots[i][slot]
			if id.begins_with("s"):
				style.standard = int(id.substr(1))
			else:
				take = clips[i].get(id)
		actor.technique = int(frame[12]) if advanced else -1
		if int(frame[3]) == 0 and not stopped:
			_start_fall(i)
		elif not stopped or first_contact:
			actor.animate(delta * (.35 if slow else 1.0), 0.0 if frozen else stride, int(frame[4]), slot, fraction, style, take)
			actor.track_limbs(delta, take != null)
		if _swings[i] != int(frame[8]) and slot >= 0 and not paused:
			var flash := int(style.get("standard", slot))
			if flash >= 4 and flash <= 7:
				flash = 1 if flash < 6 else 0
			arena.effects.action(flash, actor, take != null)
		if _impacts[i] != int(frame[9]) and not paused:
			if advanced:
				var kind := str(frame[15])
				arena.effects.impact(actor, bool(frame[10]), int(frame[16]), kind, int(frame[17]) == 5)
				if kind != "hit":
					_meters[i].announce({"parry":"ПАРИРОВАНИЕ", "block":"БЛОК", "break":"ЗАЩИТА СЛОМАНА"}[kind])
			else:
				arena.effects.impact(actor, bool(frame[10]))
		if _misses[i] != int(frame[11]) and not paused:
			arena.effects.miss(actor)
		_misses[i] = int(frame[11])
		_swings[i] = int(frame[8])
		_impacts[i] = int(frame[9])
		if absf(stride) > .35 and not frozen:
			_steps[i] -= delta
			if _steps[i] <= 0:
				_steps[i] = .34
				arena.effects.step(actor.global_position)
		else:
			_steps[i] = .06


func _countdown(tick: int) -> String:
	if tick < 0:
		return str(ceili(-tick / TICK_RATE))
	return "БОЙ" if tick < TICK_RATE else ""

func _clear_options() -> void:
	if _options:
		_options.queue_free()
		_options = null
	_picker = -1

func show_options(message: Dictionary) -> void:
	if message.choices.is_empty():
		_clear_options()
		return
	var turn := int(message.picker)
	if turn != _picker:
		_clear_options()
		_picker = turn
		_options = UiStyle.glass_panel()
		UiStyle.place(_options, self, Vector2(188, 192), Vector2(904, 414))
		var body := UiStyle.column(10)
		_options.add_child(body)
		_turn_label = UiStyle.heading("", 24, UiStyle.AMBER)
		_turn_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		body.add_child(_turn_label)
		var hint := UiStyle.title("Сначала выбирает проигравший. Когда время истечёт, сервер выберет за вас.", 16)
		hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		body.add_child(hint)
		var row := UiStyle.row(16)
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		body.add_child(row)
		for choice: Dictionary in message.choices:
			var col := UiStyle.column(6)
			row.add_child(col)
			var base := int(choice.base)
			var id: String = choice.id
			var move := {"kind": "attack" if base == 0 else "block"}
			var caption := "Удар" if base == 0 else "Блок"
			if id.begins_with("s"):
				move.standard = int(id.substr(1))
				caption = ["Прямой удар", "Удар сбоку", "Верхний блок", "Скрестный блок",
					"Апперкот", "Удар сверху", "Удар в корпус", "Двойной удар",
					"Раздельный блок", "Широкий блок", "Нижний блок", "Косой блок"][move.standard]
			var preview := Preview.new()
			col.add_child(preview)
			if preview.open_model(hero, null):
				preview.play(move, clips[side].get(id))
				col.add_child(UiStyle.texture(preview.get_texture(), Vector2(248, 183)))
			var title := UiStyle.title(caption, 18)
			title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			col.add_child(title)
			if turn != side:
				continue
			var free: bool = slots[side].slice(base, base + 2).has("")
			for index in [base, base + 1]:
				if free and slots[side][index] != "":
					continue
				var text := ("Взять" if free else "Заменить") + "  ·  " + Controls.label(keys[index + 2])
				var request := {"t":"pick", "round":int(message["round"]), "id":id, "slot":index}
				col.add_child(UiStyle.button(text, _submit_pick.bind(request), free))
	var status := "Выберите приём" if turn == side else "Соперник выбирает"
	_turn_label.text = "Эволюция   ·   %s   ·   %d с" % [status, int(message.seconds)]

func _submit_pick(request: Dictionary) -> void:
	if not paused and _picker == side and not finished:
		pick.emit(request)
