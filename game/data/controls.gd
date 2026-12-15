extends RefCounted

const ACTIONS := [&"fight_forward", &"fight_back", &"fight_attack_1", &"fight_attack_2", &"fight_block_1", &"fight_block_2", &"fight_pause"]
const LABELS := ["Вперёд", "Назад", "Быстрый удар", "Обычный удар", "Верхний блок", "Нижний блок", "Пауза",
	"Тяжёлый удар", "Низкий удар", "Пробой", "Особый удар", "Парирование", "Уклонение", "Рывок"]
const DEFAULTS := [KEY_D, KEY_A, KEY_J, KEY_K, KEY_U, KEY_I, KEY_ESCAPE,
	[KEY_SHIFT, KEY_J], [KEY_SHIFT, KEY_K], [KEY_CTRL, KEY_J], [KEY_CTRL, KEY_K],
	[KEY_SHIFT, KEY_U], [KEY_SHIFT, KEY_A], [KEY_SHIFT, KEY_D]]
const PARENTS := [2, 3, 2, 3, 4, 1, 0]
const PAD := 100
const PAUSE := 6
var _held := {}
var _pending := {}
var _suppressed := {}

# Positive codes are physical keys, negative codes represent mouse and pad buttons.
static func code(event: InputEvent) -> int:
	if event is InputEventKey:
		return event.physical_keycode if event.physical_keycode else event.keycode
	if event is InputEventMouseButton:
		return -int(event.button_index)
	if event is InputEventJoypadButton:
		return -PAD - int(event.button_index)
	return 0

static func wheel(key: int) -> bool:
	return key <= -MOUSE_BUTTON_WHEEL_UP and key >= -MOUSE_BUTTON_WHEEL_RIGHT

static func label(binding: Variant) -> String:
	if binding is Array:
		return label(binding[0]) + "+" + label(binding[1])
	var key := int(binding)
	if key <= -PAD:
		return "Pad " + str(-key - PAD + 1)
	if key < 0:
		return ["", "ЛКМ", "ПКМ", "СКМ", "Колесо ↑", "Колесо ↓", "Колесо ←", "Колесо →", "Мышь 4", "Мышь 5"][-key]
	var mapped := key as Key
	if DisplayServer.get_name() != "headless":
		mapped = DisplayServer.keyboard_get_keycode_from_physical(mapped)
	return OS.get_keycode_string(mapped if mapped != KEY_NONE else key as Key)

static func hints(keys: Array) -> String:
	var names := []
	for index in [2, 3, 7, 8, 9, 10, 4, 5, 11, 12, 13]:
		names.append(label(keys[index]))
	return "%s быстрый   %s обычный   %s тяжёлый   %s низкий   %s пробой   %s особый\n%s верх   %s низ   %s парирование   %s уклон   %s рывок" % names

static func apply(keys: Array) -> void:
	for i in ACTIONS.size():
		var action: StringName = ACTIONS[i]
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		InputMap.action_erase_events(action)
		Input.action_release(action)
		if keys[i] is Array:
			continue
		var key := int(keys[i])
		if key <= -PAD:
			var pad := InputEventJoypadButton.new()
			pad.button_index = (-key - PAD) as JoyButton
			InputMap.action_add_event(action, pad)
		elif key < 0:
			var mouse := InputEventMouseButton.new()
			mouse.button_index = -key as MouseButton
			InputMap.action_add_event(action, mouse)
		else:
			var binding := InputEventKey.new()
			binding.physical_keycode = key as Key
			InputMap.action_add_event(action, binding)

static func _valid(key: Variant) -> bool:
	return (key is int or key is float) and (key > 0 or (key >= -9 and key < 0) or (key <= -PAD and key > -PAD - JOY_BUTTON_MAX))

static func validate(keys: Variant) -> Array:
	if not keys is Array or keys.size() not in [ACTIONS.size(), DEFAULTS.size()]:
		return DEFAULTS.duplicate(true)
	var result := []
	for item in keys:
		var value: Variant
		if _valid(item):
			value = int(item)
		elif item is Array and item.size() == 2 and _valid(item[0]) and _valid(item[1]) and item[0] != item[1]:
			value = [int(item[0]), int(item[1])]
		else:
			return DEFAULTS.duplicate(true)
		if result.has(value):
			return DEFAULTS.duplicate(true)
		result.append(value)
	if result.size() == ACTIONS.size():
		if result.any(func(item): return item is Array):
			return DEFAULTS.duplicate(true)
		for i in PARENTS.size():
			var mod: int = DEFAULTS[i + ACTIONS.size()][0]
			var trigger: int = result[PARENTS[i]]
			result.append([mod if mod != trigger else KEY_ALT, trigger])
	return result

static func rebind(keys: Array, index: int, value: Variant) -> Array:
	var updated := keys.duplicate(true)
	updated[index] = value
	# Preserve the old layout's linked shortcuts until a shortcut is customized.
	if index < ACTIONS.size() and not value is Array and not keys[index] is Array:
		for i in PARENTS.size():
			var slot := i + ACTIONS.size()
			var mod: int = DEFAULTS[slot][0]
			if PARENTS[i] == index and keys[slot] is Array and keys[slot] == [mod, keys[index]] and value != mod and not updated.has([mod, value]):
				updated[slot] = [mod, value]
	return updated

func reset() -> void:
	_held.clear()
	_pending.clear()
	_suppressed.clear()

func _down(key: int, event: InputEvent) -> bool:
	if event is InputEventWithModifiers:
		if key == KEY_SHIFT and event.shift_pressed: return true
		if key == KEY_CTRL and event.ctrl_pressed: return true
		if key == KEY_ALT and event.alt_pressed: return true
		if key == KEY_META and event.meta_pressed: return true
	return _held.has(key) or (key > 0 and Input.is_physical_key_pressed(key as Key))

# An action used as the first half of a chord fires on release only if unused.
func resolve(event: InputEvent, keys: Array, advanced: bool, training: bool) -> int:
	if event.is_echo():
		return -1
	if event is InputEventAction:
		return ACTIONS.find(event.action) if event.pressed else -1
	var key := code(event)
	if not key:
		return -1
	if not event.is_pressed():
		_held.erase(key)
		_suppressed.erase(key)
		var deferred := int(_pending.get(key, -1))
		_pending.erase(key)
		return deferred
	if not wheel(key):
		_held[key] = true
	var single := -1
	var prefix := false
	for i in (keys.size() if advanced else ACTIONS.size()):
		if i == PAUSE and not training:
			continue
		var binding: Variant = keys[i]
		if binding is Array:
			if binding[1] == key and _down(binding[0], event):
				_pending.erase(binding[0])
				if not wheel(key):
					_suppressed[key] = i
				return i
			if binding[0] == key:
				prefix = true
		elif binding == key:
			single = i
	if prefix and single >= 2:
		_pending[key] = single
		return -1
	return single

func axis(keys: Array) -> int:
	var direction := 0
	for i in 2:
		var binding: Variant = keys[i]
		var active: bool
		if binding is Array:
			active = _held.has(binding[0]) and _held.has(binding[1]) and _suppressed.get(binding[1], -1) == i
		else:
			active = Input.is_action_pressed(ACTIONS[i]) and not _suppressed.has(binding)
		if active:
			direction += 1 if i == 0 else -1
	return direction

static func command(index: int) -> int:
	if index >= 7:
		return index - 3
	return index - 2 if index >= 2 and index <= 5 else -1
