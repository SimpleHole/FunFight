extends RefCounted

const ACTIONS := [&"fight_forward", &"fight_back", &"fight_attack_1", &"fight_attack_2", &"fight_block_1", &"fight_block_2", &"fight_pause"]
const LABELS := ["Вперёд", "Назад", "Удар №1", "Удар №2", "Блок №1", "Блок №2", "Пауза"]
const DEFAULTS := [KEY_D, KEY_A, KEY_J, KEY_K, KEY_U, KEY_I, KEY_ESCAPE]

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
