extends Control

signal action(axis: int, slot: int, round_number: int)

const Arena = preload("res://game/world/arena.gd")
const Combat = preload("res://game/combat/combat_state.gd")
const Controls = preload("res://game/data/controls.gd")
const UiStyle = preload("res://game/ui/skin.gd")

const TICK_RATE := 60.0
const FRAME_TIME := 2.0 / TICK_RATE
const WINS_TO_MATCH := 2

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
var _bars: Array[ProgressBar] = []
var _health: Array[Label] = []
var _clock: Label
var _notice: Label
var _connection: Label
var _round_label: Label
var _win_markers: Array[Array] = []
var _marker_empty := UiStyle.box(Color("#241d22"), UiStyle.LINE, 1, 0, 0, 2)
var _marker_filled := [
	UiStyle.box(UiStyle.AMBER, Color.TRANSPARENT, 0, 0, 0, 2),
	UiStyle.box(UiStyle.PINK, Color.TRANSPARENT, 0, 0, 0, 2),
]

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	UiStyle.shade(self, Vector2.ZERO, Vector2(0, .32), [Color("#111013dc"), Color.TRANSPARENT], [0, 1])
	_build_health(0)
	_build_health(1)
	_round_label = _center_line(14, 15)
	_round_label.text = "РАУНД 1"
	_clock = _center_line(32, 47)
	_notice = _center_line(110, 33)
	_connection = UiStyle.title("", 14, UiStyle.MUTED)
	UiStyle.place(_connection, self, Vector2(32, 660), Vector2(430, 36))

func _build_health(index: int) -> void:
	var panel := UiStyle.glass_panel()
	UiStyle.place(panel, self, Vector2(32 if index == 0 else 766, 36), Vector2(482, 72))
	var column := UiStyle.column(4)
	panel.add_child(column)
	var title := UiStyle.row(12)
	column.add_child(title)
	var name := UiStyle.display_title(names[index], 22)
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name.size_flags_horizontal = SIZE_EXPAND_FILL
	title.add_child(name)
	var markers := UiStyle.row(5)
	title.add_child(markers)
	var round_markers := []
	for _i in WINS_TO_MATCH:
		var marker := Panel.new()
		marker.custom_minimum_size = Vector2(18, 9)
		marker.size_flags_vertical = SIZE_SHRINK_CENTER
		marker.mouse_filter = MOUSE_FILTER_IGNORE
		marker.add_theme_stylebox_override("panel", _marker_empty)
		markers.add_child(marker)
		round_markers.append(marker)
	_win_markers.append(round_markers)
	var hp := UiStyle.title("%d HP" % Combat.MAX_HEALTH, 14, UiStyle.AMBER if index == side else UiStyle.MUTED)
	title.add_child(hp)
	_health.append(hp)
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.value = Combat.MAX_HEALTH
	bar.max_value = Combat.MAX_HEALTH
	bar.custom_minimum_size.y = 13
	bar.fill_mode = ProgressBar.FILL_BEGIN_TO_END if index == 0 else ProgressBar.FILL_END_TO_BEGIN
	bar.add_theme_stylebox_override("background", UiStyle.box(Color("#100e12"), UiStyle.LINE, 1, 0, 0, 3))
	bar.add_theme_stylebox_override("fill", UiStyle.box(UiStyle.AMBER if index == side else UiStyle.PINK, Color.TRANSPARENT, 0, 0, 0, 3))
	column.add_child(bar)
	_bars.append(bar)

func _center_line(y: float, font_size: int) -> Label:
	var label := UiStyle.heading("", font_size, UiStyle.AMBER)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.place(label, self, Vector2(310, y), Vector2(660, 55))
	return label

func receive(message: Dictionary) -> void:
	var new_round: bool = _last.is_empty() or message["round"] != _last["round"]
	_previous = message if new_round or int(message.tick) - int(_last.tick) > 6 else _last
	if new_round:
		_swings = [int(message.f[0][8]), int(message.f[1][8])]
		_impacts = [int(message.f[0][9]), int(message.f[1][9])]
		_steps = [0.0, 0.0]
		_slot = -1
		_keepalive = 0
		_round_label.text = "РАУНД %d" % int(message["round"])
	_last = message
	_received_at = Time.get_ticks_msec()
	for i in 2:
		var f: Array = _last.f[i]
		_bars[i].value = f[3]
		_health[i].text = "%d HP" % int(f[3])
		var wins := int(_last.wins[i])
		for n in WINS_TO_MATCH:
			var marker: Panel = _win_markers[i][n]
			var style: StyleBox = _marker_filled[0 if i == side else 1] if n < wins else _marker_empty
			if marker.get_theme_stylebox("panel") != style:
				marker.add_theme_stylebox_override("panel", style)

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
	finished = true
	var panel := UiStyle.glass_panel()
	UiStyle.place(panel, self, Vector2(367, 229), Vector2(546, 225))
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
	for slot in 4:
		if slots[side][slot] != "" and event.is_action_pressed(Controls.ACTIONS[slot + 2], false):
			_slot = slot
			get_viewport().set_input_as_handled()
			return

func _physics_process(_delta: float) -> void:
	if not _can_play():
		_slot = -1
		return
	var now := Time.get_ticks_msec()
	var axis := int(Input.get_axis(Controls.ACTIONS[1], Controls.ACTIONS[0]))
	if now >= _send_after and (axis != _axis or _slot >= 0 or now >= _keepalive):
		_axis = axis
		action.emit(axis, _slot, int(_last["round"]))
		_slot = -1
		_send_after = now + 45
		_keepalive = now + 180

func _can_play() -> bool:
	return not finished and not paused and not _last.is_empty() and int(_last.tick) >= 0 and int(_last.round_winner) < 0

func _process(delta: float) -> void:
	if _last.is_empty():
		return
	var round_over := int(_last.round_winner) >= 0
	var frozen := paused or finished or round_over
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
		if slot >= 0:
			var id: String = slots[i][slot]
			if id.begins_with("s"):
				style.standard = int(id.substr(1))
			else:
				take = clips[i].get(id)
		actor.animate(delta, 0.0 if frozen else stride, int(frame[4]), slot, fraction, style, take)
		if _swings[i] != int(frame[8]) and slot >= 0 and not paused:
			arena.effects.action(slot, actor.joint("RightHand" if slot == 1 else "LeftHand"))
		if _impacts[i] != int(frame[9]) and not paused:
			arena.effects.action(2 if frame[10] else 0, actor.joint("Chest"))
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
