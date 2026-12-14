extends RefCounted
## Fixed-step rules in world units, independent of models, input and rendering.

signal action_started(slot: int)
signal active_started(slot: int)
signal health_changed(health: int)
signal impact(blocked: bool)

enum State { IDLE, MOVE_FORWARD, MOVE_BACKWARD, ATTACK_1, ATTACK_2, BLOCK_1, BLOCK_2, HIT_REACTION, DEFEATED }
enum Contact { INACTIVE, BLOCKED, DAMAGED, PARRIED, BROKEN, EVADED }
const Rules = preload("res://game/combat/rules.gd")
const MAX_HEALTH := int(Rules.DATA.health)
const DAMAGE := Rules.DAMAGE
const REACH := Rules.DATA.reach

var state := State.IDLE
var health := MAX_HEALTH
var elapsed := 0.0
var duration := 0.0
var slot := -1
var advanced := false
var command := -1
var guard := 100.0
var energy := 100.0
var recover := 0.0
var stunned := false
var stop_ms := 0
var _spent := false
var _announced := false
var _window := Vector2.ZERO

func can_move() -> bool:
	return state <= State.MOVE_BACKWARD

func begin_command(id: int) -> bool:
	if not can_move() or id < 0 or id >= Rules.DATA.techniques.size():
		return false
	var spec: Dictionary = Rules.DATA.techniques[id]
	var cost := float(spec.get("cost", 0))
	if energy < cost or (id in [2, 3] and guard < 1):
		return false
	advanced = true
	command = id
	energy -= cost
	slot = int(spec.slot)
	state = (State.ATTACK_1 + maxi(0, slot)) as State
	duration = float(spec.ms) / 1000
	_window = Rules.window(slot) if slot >= 0 else Vector2.ZERO
	elapsed = 0
	_spent = false
	_announced = false
	action_started.emit(slot)
	return true

func stun(ms: int, broken := true) -> void:
	state = State.HIT_REACTION
	stunned = broken
	duration = ms * .001
	elapsed = 0
	command = -1
	slot = -1

func begin_action(new_slot: int) -> bool:
	if not can_move() or new_slot < 0 or new_slot >= 4:
		return false
	slot = new_slot
	state = (State.ATTACK_1 + slot) as State
	duration = Rules.slot_duration(slot)
	_window = Rules.window(slot)
	elapsed = 0.0
	_spent = false
	_announced = false
	action_started.emit(slot)
	return true

func tick(delta: float, axis: float) -> void:
	if advanced:
		energy = minf(100, energy + delta * float(Rules.DATA.energy_regen))
		if recover > 0:
			recover -= delta
		elif can_move():
			guard = minf(100, guard + delta * float(Rules.DATA.guard_regen))
	if can_move():
		state = State.MOVE_FORWARD if axis > 0 else (State.MOVE_BACKWARD if axis < 0 else State.IDLE)
		return
	if state == State.DEFEATED:
		return
	elapsed += delta
	if elapsed + .000001 >= duration:
		elapsed = duration
		command = -1
		stunned = false
		slot = -1
		state = State.DEFEATED if health == 0 else State.IDLE
	elif slot >= 0 and not _announced and is_active():
		_announced = true
		active_started.emit(slot)

func progress() -> float:
	return clampf(elapsed / maxf(duration, .001), 0, 1)

func is_active() -> bool:
	if slot < 0:
		return false
	var fraction := progress()
	return fraction >= _window.x and fraction <= _window.y

func try_strike(opponent, origin: Vector3, forward: Vector3, target: Vector3) -> Contact:
	if slot < 0 or slot >= 2 or health <= 0 or _spent or not is_active():
		return Contact.INACTIVE
	if opponent == null or opponent == self or opponent.health <= 0:
		return Contact.INACTIVE
	var facing := Vector3(forward.x, 0, forward.z).normalized()
	var separation := target - origin
	var depth := separation.dot(facing)
	var width := absf(separation.dot(facing.cross(Vector3.UP)))
	if depth <= 0 or depth > float(REACH[slot][0]) or width > float(REACH[slot][1]) or absf(separation.y) > .65:
		return Contact.INACTIVE
	_spent = true
	if advanced:
		return _resolve(opponent)
	if opponent.slot >= 2:
		opponent.impact.emit(true)
		return Contact.BLOCKED
	opponent.health = maxi(opponent.health - DAMAGE, 0)
	if opponent.slot < 0:
		opponent.elapsed = 0.0
		opponent.duration = float(Rules.DATA.hit_reaction_ms) / 1000.0
		opponent.state = State.DEFEATED if opponent.health == 0 else State.HIT_REACTION
	opponent.health_changed.emit(opponent.health)
	opponent.impact.emit(false)
	return Contact.DAMAGED

func _resolve(opponent) -> Contact:
	var spec: Dictionary = Rules.DATA.techniques[command]
	stop_ms = 0
	if opponent.command == 9 and opponent.elapsed <= .200001:
		return Contact.EVADED
	if opponent.command == 8 and opponent.elapsed <= float(Rules.DATA.parry_ms) * .001 + .000001:
		stun(int(Rules.DATA.counter_ms))
		opponent.elapsed = opponent.duration - 2.0 / 60
		opponent.energy = minf(100, opponent.energy + 15)
		stop_ms = 120
		opponent.impact.emit(true)
		return Contact.PARRIED
	if (opponent.command == 3 and command != 4) or (opponent.command == 2 and command != 5):
		opponent.guard = maxf(0, opponent.guard - float(spec.guard))
		opponent.recover = 1.0
		opponent.impact.emit(true)
		if opponent.guard <= 0:
			opponent.stun(int(Rules.DATA.stun_ms))
			stop_ms = 100
			return Contact.BROKEN
		stop_ms = 40
		return Contact.BLOCKED
	opponent.health = maxi(0, opponent.health - int(spec.damage))
	stop_ms = int(spec.stop)
	if opponent.health == 0:
		opponent.state = State.DEFEATED
		opponent.slot = -1
		opponent.command = -1
		opponent.elapsed = 0
		stop_ms = 180
	elif opponent.can_move() or opponent.command in [2, 3, 8, 9, 10]:
		opponent.stun(int(Rules.DATA.hit_reaction_ms), false)
	opponent.health_changed.emit(opponent.health)
	opponent.impact.emit(false)
	return Contact.DAMAGED
