extends RefCounted

const ACTIONS := [&"fight_forward", &"fight_back", &"fight_attack_1", &"fight_attack_2", &"fight_block_1", &"fight_block_2", &"fight_pause"]
const LABELS := ["Вперёд", "Назад", "Удар №1", "Удар №2", "Блок №1", "Блок №2", "Пауза"]
const DEFAULTS := [KEY_D, KEY_A, KEY_J, KEY_K, KEY_U, KEY_I, KEY_ESCAPE]

# Command IDs match techniques in combat/rules.json. Keep the saved seven-key layout.
static func command(event: InputEvent, advanced: bool) -> int:
	var shift: bool = advanced and event is InputEventKey and event.shift_pressed
	var ctrl: bool = advanced and event is InputEventKey and event.ctrl_pressed
	if shift:
		if event.is_action_pressed(ACTIONS[0], false):
			return 10
		if event.is_action_pressed(ACTIONS[1], false):
			return 9
	for slot in 4:
		if event.is_action_pressed(ACTIONS[slot + 2], false):
			if slot < 2:
				return slot + (6 if ctrl else (4 if shift else 0))
			return 8 if shift and slot == 2 else slot
	return -1

static func hints(keys: Array) -> String:
	var names := []
	for key in keys:
		names.append(label(key))
	return "%s быстрый   %s обычный   Shift+%s тяжёлый   Shift+%s низкий   Ctrl+%s пробой   Ctrl+%s особый%s%s верх   %s низ   Shift+%s парирование   Shift+%s уклон   Shift+%s рывок" % [
		names[2], names[3], names[2], names[3], names[2], names[3], "\n", names[4], names[5], names[4], names[1], names[0]]

static func apply(keys: Array) -> void:
	for i in ACTIONS.size():
		var action: StringName = ACTIONS[i]
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		InputMap.action_erase_events(action)
		Input.action_release(action)
		var binding := InputEventKey.new()
		binding.physical_keycode = int(keys[i]) as Key
		InputMap.action_add_event(action, binding)

static func label(key: int) -> String:
	var mapped := key as Key
	if DisplayServer.get_name() != "headless":
		mapped = DisplayServer.keyboard_get_keycode_from_physical(mapped)
	return OS.get_keycode_string(mapped if mapped != KEY_NONE else key as Key)

static func validate(keys: Variant) -> Array:
	if keys is Array and keys.size() == DEFAULTS.size():
		var result: Array = []
		for key in keys:
			if (key is int or key is float) and key > 0 and not result.has(int(key)):
				result.append(int(key))
		if result.size() == DEFAULTS.size():
			return result
	return DEFAULTS.duplicate()
