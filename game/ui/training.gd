extends Control

signal menu_requested

const Combat = preload("res://game/combat/combat_state.gd")
const Controls = preload("res://game/data/controls.gd")
const UiStyle = preload("res://game/ui/skin.gd")
const Profiles = preload("res://game/data/profiles.gd")
const Arena = preload("res://game/world/arena.gd")
const Take = preload("res://game/motion/take.gd")

var arena: Arena
var combat := Combat.new()
var profiles: Profiles
var resolve_take: Callable
var paused := false
var _health := ProgressBar.new()
var _number: Label
var _moves: Array[Dictionary] = []
var _pause_overlay := Control.new()
var _take: Take
var _stride := 0.0
var _step_timer := .04

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	UiStyle.shade(self, Vector2(0, 0), Vector2(0, .31), [Color("#111013ca"), Color(0, 0, 0, 0)], [0, 1])
	UiStyle.shade(self, Vector2(0, .76), Vector2(0, 1), [Color(0, 0, 0, 0), Color("#101011cb")], [0, 1])
	var vitals := UiStyle.glass_panel()
	add_child(vitals)
	vitals.anchor_right = .5
	vitals.offset_left = 32
	vitals.offset_top = 81
	vitals.offset_right = 18
	vitals.offset_bottom = 167
	var readout := UiStyle.column(5)
	vitals.add_child(readout)
	readout.add_child(UiStyle.title("ТРЕНИРОВКА", 12, UiStyle.AMBER))
	var caption := UiStyle.row(12)
	readout.add_child(caption)
	var fighter_name := UiStyle.display_title(profiles.profile.nickname, 25)
	fighter_name.size_flags_horizontal = SIZE_EXPAND_FILL
	fighter_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	caption.add_child(fighter_name)
	_number = UiStyle.title("100 / 100 HP", 13, UiStyle.MUTED)
	_number.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	caption.add_child(_number)
	_health.show_percentage = false
	_health.mouse_filter = MOUSE_FILTER_IGNORE
	_health.max_value = Combat.MAX_HEALTH
	_health.value = Combat.MAX_HEALTH
	_health.custom_minimum_size.y = 16
	_health.add_theme_stylebox_override("background", UiStyle.box(Color("#0b0b0dfa"), Color("#8c746762"), 1, 0, 0, 3))
	_health.add_theme_stylebox_override("fill", UiStyle.theme().get_stylebox("normal", "PrimaryButton"))
	readout.add_child(_health)
	combat.health_changed.connect(_health_changed)
	UiStyle.place(UiStyle.button("Закончить", func(): menu_requested.emit()), self, Vector2(1096, 83), Vector2(144, 40))
	for slot in 4:
		_moves.append(profiles.equipped(slot))
	combat.active_started.connect(_effect)
	_build_pause()

func _input(event: InputEvent) -> void:
	if event.is_action_pressed(Controls.ACTIONS[6], false):
		_toggle_pause()
		get_viewport().set_input_as_handled()
		return
	if paused:
		return
	for slot in 4:
		if event.is_action_pressed(Controls.ACTIONS[slot + 2], false):
			var move := _moves[slot]
			if not move.is_empty() and combat.begin_action(slot):
				_take = resolve_take.call(move)
			get_viewport().set_input_as_handled()
			return

func _physics_process(delta: float) -> void:
	if paused:
		return
	var axis := Input.get_axis(Controls.ACTIONS[1], Controls.ACTIONS[0])
	var previous := combat.slot
	combat.tick(delta, axis)
	_stride = arena.move_fighter(axis if combat.can_move() else 0, delta)
	if previous >= 0 and combat.slot < 0:
		_take = null
	if absf(_stride) > .35:
		_step_timer -= delta
		if _step_timer <= 0:
			_step_timer = .34
			arena.effects.step(arena.actor.global_position)
	else:
		_step_timer = .04

func _process(delta: float) -> void:
	if paused:
		return
	var move := _moves[combat.slot] if combat.slot >= 0 else {}
	arena.actor.animate(delta, _stride, combat.state, combat.slot, combat.progress(), move, _take)

func _health_changed(health: int) -> void:
	create_tween().tween_property(_health, "value", health, .18)
	_number.text = "%d / 100 HP" % health

func _effect(slot: int) -> void:
	var right := slot == 1
	var hand := arena.actor.joint("RightHand" if right else "LeftHand")
	arena.effects.action(slot, hand)

func _toggle_pause() -> void:
	paused = not paused
	_pause_overlay.visible = paused
	if paused:
		_pause_overlay.modulate.a = .2
		create_tween().tween_property(_pause_overlay, "modulate:a", 1.0, .16)
	arena.effects.process_mode = Node.PROCESS_MODE_DISABLED if paused else Node.PROCESS_MODE_INHERIT
	get_viewport().gui_release_focus()

func _build_pause() -> void:
	add_child(_pause_overlay)
	_pause_overlay.z_index = 2
	_pause_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = Color("#100d11c4")
	_pause_overlay.add_child(dim)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := UiStyle.glass_panel()
	UiStyle.place(panel, _pause_overlay, Vector2(470, 226), Vector2(340, 252))
	var col := UiStyle.column(16)
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	panel.add_child(col)
	var title := UiStyle.heading("Пауза", 45)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(title)
	col.add_child(UiStyle.button("Продолжить", _toggle_pause, true))
	col.add_child(UiStyle.button("Главное меню", func(): menu_requested.emit()))
	_pause_overlay.hide()
