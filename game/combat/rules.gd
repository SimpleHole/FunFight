extends RefCounted

const DATA: Dictionary = preload("res://game/combat/rules.json").data
const DAMAGE: int = int(DATA.damage)

static func duration(kind: String) -> float:
	return float(DATA.block_ms if kind == "block" else DATA.attack_ms) / 1000.0

static func slot_duration(slot: int) -> float:
	return duration("block" if slot >= 2 else "attack")

static func window(slot: int) -> Vector2:
	if slot >= 2:
		return Vector2(0.0, 1.0)
	var phase: Array = DATA.attack_windows[slot]
	return Vector2(float(phase[0]), float(phase[1]))
