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
var _controls := Controls.new()
var profiles: Profiles
var resolve_take: Callable
var paused := false
var _moves: Array[Dictionary] = []
var _pause_overlay := Control.new()
var _take: Take
var _stride := 0.0
var _queued := -1
const Meters = preload("res://game/combat/meters.gd")
const TARGETS := ["Добавить манекен", "Манекен", "Верхний блок", "Нижний блок", "Атакует"]
var _target_mode := 0
var _target := Combat.new()
var _switch: Button
var _meters := Meters.new()
var _other := Meters.new()
var _freeze := 0.0
var _ko := 0.0
var _finisher := -1
var _next_strike := .9
var _step_timer := .04

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	UiStyle.shade(self, Vector2(0, 0), Vector2(0, .31), [Color("#111013ca"), Color(0, 0, 0, 0)], [0, 1])
	UiStyle.shade(self, Vector2(0, .76), Vector2(0, 1), [Color(0, 0, 0, 0), Color("#101011cb")], [0, 1])
	get_window().focus_exited.connect(_controls.reset)
	combat.advanced = true
	_meters.setup(self, profiles.profile.nickname, false, true)
	_other.setup(self, TARGETS[1], true, false)
	_other.hide()
	combat.health_changed.connect(_meters.set_health)
	var title := UiStyle.heading("ТРЕНИРОВКА", 23)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.place(title, self, Vector2(470, 10), Vector2(340, 20))
	_switch = UiStyle.button(TARGETS[0], _cycle_target)
	_switch.tooltip_text = "Сменить поведение соперника"
	UiStyle.place(_switch, self, Vector2(495, 48), Vector2(186, 32))
	UiStyle.place(UiStyle.button("Пауза", _toggle_pause), self, Vector2(691, 48), Vector2(94, 32))
	var tips := UiStyle.title(Controls.hints(profiles.profile.keys), 15, UiStyle.INK)
	tips.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	tips.add_theme_stylebox_override("normal", UiStyle.plate(UiStyle.SLOT, 14, 6))
	tips.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UiStyle.place(tips, self, Vector2(80, 647), Vector2(1120, 58))
	for slot in 4:
		_moves.append(profiles.equipped(slot))
	combat.action_started.connect(func(slot: int):
		if slot in [0, 1]:
			arena.effects.windup(arena.actor)
	)
	combat.active_started.connect(_effect)
	_build_pause()

func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and get_viewport().gui_get_hovered_control() is BaseButton and event.pressed:
		return
	var index := _controls.resolve(event, profiles.profile.keys, true, true)
	if index == Controls.PAUSE:
		_toggle_pause()
		get_viewport().set_input_as_handled()
		return
	if paused:
		return
	if _ko > 0:
		return
	var cmd := Controls.command(index)
	if cmd < 0:
		return
	get_viewport().set_input_as_handled()
	var base := int(Combat.Rules.DATA.techniques[cmd].slot)
	if cmd < 8 and _moves[base].is_empty():
		return
	if combat.can_move() and _freeze <= 0:
		_begin(cmd)
	elif _queued < 0 and combat.duration - combat.elapsed <= .12:
		_queued = cmd

func _begin(cmd: int) -> void:
	if not combat.begin_command(cmd):
		if cmd == 7:
			_meters.announce("Нужно 50 энергии")
		return
	_take = resolve_take.call(_moves[combat.slot]) if cmd < 8 else null
	if cmd in [9, 10]:
		arena.effects.skid(arena.actor, -1 if cmd == 9 else 1)

func _exit_tree() -> void:
	if is_instance_valid(arena):
		arena.end_duel()
		arena.actor.technique = -1

func _cycle_target() -> void:
	_target_mode = (_target_mode + 1) % TARGETS.size()
	_switch.text = TARGETS[_target_mode]
	_switch.release_focus()
	_reset_pair()

func _reset_pair() -> void:
	arena.end_duel()
	arena.set_mode("training")
	combat.health = Combat.MAX_HEALTH
	combat.state = Combat.State.IDLE
	combat.command = -1
	combat.slot = -1
	combat.stunned = false
	combat.guard = 100
	combat.recover = 0
	combat.energy = 100
	_meters.set_health(combat.health)
	_meters.update_values(combat.guard, combat.energy, false)
	_take = null
	_queued = -1
	_freeze = 0
	_ko = 0
	_next_strike = .9
	_target = Combat.new()
	_target.advanced = true
	_other.visible = _target_mode > 0
	if _target_mode:
		_other.fighter_name.text = "Манекен" if _target_mode < 4 else "Спарринг-партнёр"
		_other.set_health(_target.health)
		_other.update_values(_target.guard, _target.energy, false)
		_target.health_changed.connect(_other.set_health)
		arena.rival = Arena.Fighter.new()
		arena.add_child(arena.rival)
		arena.set_duel_pose(false, -.53, 1)
		arena.set_duel_pose(true, .53, -1)

func _strike(source: Combat, target: Combat, reverse: bool) -> void:
	var actor := arena.rival if reverse else arena.actor
	var receiver := arena.actor if reverse else arena.rival
	var low := source.command == 5
	var result := source.try_strike(target, actor.global_position, Vector3.LEFT if reverse else Vector3.RIGHT, receiver.global_position)
	if result == Combat.Contact.INACTIVE or result == Combat.Contact.EVADED:
		return
	var kind: String = ["", "block", "hit", "parry", "break"][result]
	var meters := _meters if reverse else _other
	if kind != "hit":
		meters.announce({"parry":"ПАРИРОВАНИЕ", "block":"БЛОК", "break":"ЗАЩИТА СЛОМАНА"}[kind])
	arena.effects.impact(receiver, kind != "hit", source.stop_ms, kind, low)
	_freeze = maxf(_freeze, source.stop_ms * .001)
	if target.health == 0:
		_ko = 2.0
		_finisher = source.command

func _physics_process(delta: float) -> void:
	if paused:
		return
	if _freeze > 0:
		_freeze -= delta
		return
	if _ko > 0:
		if combat.health == 0:
			arena.knock_out(arena.actor, -1, _finisher)
		if _target.health == 0:
			arena.knock_out(arena.rival, 1, _finisher)
		_ko -= delta
		if _ko <= 0:
			_reset_pair()
		return
	var axis := float(_controls.axis(profiles.profile.keys))
	var previous := combat.slot
	combat.tick(delta, axis)
	if combat.command in [9, 10]:
		var speed := -6.0 if combat.command == 9 else 8.0
		arena._body.velocity.x = speed * minf(1, (combat.duration - combat.elapsed) / .1)
		axis = arena._body.velocity.x / Arena.WALK_SPEED
	elif not combat.can_move():
		axis = 0
	_stride = arena.move_fighter(axis, delta)
	if previous >= 0 and combat.slot < 0:
		_take = null
		if previous < 2 and not combat._spent:
			arena.effects.miss(arena.actor)
	if combat.can_move() and _queued >= 0:
		_begin(_queued)
		_queued = -1
	if _target_mode:
		var limit := arena.rival.position.x - 2 * Arena.BODY_RADIUS
		if arena._body.position.x > limit:
			arena._body.position.x = limit
			arena._body.velocity.x = 0
		_next_strike -= delta
		if _target.can_move():
			if _target_mode in [2, 3]:
				_target.begin_command(_target_mode)
			elif _target_mode == 4 and _next_strike <= 0:
				_target.begin_command(1)
				_next_strike = 1.35
				arena.effects.windup(arena.rival)
		_target.tick(delta, 0)
		_strike(combat, _target, false)
		_strike(_target, combat, true)
		_other.update_values(_target.guard, _target.energy, _target.stunned)
	_meters.update_values(combat.guard, combat.energy, combat.stunned)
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
	if _freeze > 0:
		return
	if _ko > 0:
		delta *= .35
	if _target_mode:
		arena.rival.technique = _target.command
		if not arena.falls.has(arena.rival):
			arena.rival.animate(delta, 0, _target.state, _target.slot, _target.progress())
	if arena.falls.has(arena.actor):
		return
	arena.actor.technique = combat.command
	var move := _moves[combat.slot] if combat.slot >= 0 and combat.command != 8 else {}
	arena.actor.animate(delta, _stride, combat.state, combat.slot, combat.progress(), move, _take)
	arena.actor.track_limbs(delta, _take != null)

func _effect(slot: int) -> void:
	arena.effects.action(int(_moves[slot].get("standard", slot)), arena.actor, _take != null)

func _toggle_pause() -> void:
	_controls.reset()
	paused = not paused
	arena.pause_falls(paused)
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
	dim.color = Color("#091632c4")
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
