extends RefCounted
## Fixed-step rules in world units, independent of models, input and rendering.

signal action_started(slot: int)
signal active_started(slot: int)
signal health_changed(health: int)
signal impact(blocked: bool)

enum State { IDLE, MOVE_FORWARD, MOVE_BACKWARD, ATTACK_1, ATTACK_2, BLOCK_1, BLOCK_2, HIT_REACTION, DEFEATED }
enum Contact { INACTIVE, BLOCKED, DAMAGED }
const Rules = preload("res://game/combat/rules.gd")
const MAX_HEALTH := int(Rules.DATA.health)
const DAMAGE := Rules.DAMAGE
const REACH := Rules.DATA.reach

var state := State.IDLE
var health := MAX_HEALTH
var elapsed := 0.0
var duration := 0.0
var slot := -1
var _spent := false
var _announced := false
var _window := Vector2.ZERO

func can_move() -> bool:
	return state <= State.MOVE_BACKWARD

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
	if can_move():
		state = State.MOVE_FORWARD if axis > 0 else (State.MOVE_BACKWARD if axis < 0 else State.IDLE)
		return
	if state == State.DEFEATED:
		return
	elapsed += delta
	if elapsed + .000001 >= duration:
		elapsed = duration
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
