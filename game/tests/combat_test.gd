extends SceneTree

const Combat = preload("res://game/combat/combat_state.gd")
var failures := 0

func _initialize() -> void:
	var attacker := Combat.new()
	var defender := Combat.new()
	check(attacker.health == 100 and defender.health == 100, "start at 100 HP")
	attacker.tick(.01, 1)
	check(attacker.state == Combat.State.MOVE_FORWARD, "move forward")
	attacker.tick(.01, -1)
	check(attacker.state == Combat.State.MOVE_BACKWARD, "move backward")
	for slot in range(4):
		var action := Combat.new()
		check(action.begin_action(slot), "start without a target")
		var duration := .8
		check(is_equal_approx(action.duration, duration), "fixed duration for slot %d" % slot)
		for i in 10:
			check(not action.begin_action(i % 4), "actions are exclusive")
		action.tick(duration - .001, 0)
		check(not action.begin_action(slot), "cannot restart just before expiration")
		action.tick(.001, 0)
		check(action.can_move() and action.begin_action(slot), "release at exactly %f" % duration)
	check(attacker.begin_action(0), "start an attack")
	check(contact(attacker, defender) == Combat.Contact.INACTIVE, "startup has no damage")
	attacker.tick(.4, 0)
	check(contact(attacker, null) == Combat.Contact.INACTIVE, "missing target is harmless")
	check(contact(attacker, defender, Vector3(2, 0, 0)) == Combat.Contact.INACTIVE, "out of reach")
	check(contact(attacker, defender, Vector3(-1, 0, 0)) == Combat.Contact.INACTIVE, "behind fighter")
	check(contact(attacker, defender, Vector3(1, 0, 1)) == Combat.Contact.INACTIVE, "outside hit lane")
	attacker.tick(.27, 0)
	check(contact(attacker, defender) == Combat.Contact.INACTIVE, "recovery has no damage")
	attacker.tick(.34, 0)
	for block in [2, 3]:
		for time in [0.0, .40, .799]:
			attacker.begin_action(0)
			defender.begin_action(block)
			attacker.tick(.40, 0)
			defender.tick(time, 0)
			check(contact(attacker, defender) == Combat.Contact.BLOCKED, "block absorbs damage from start to finish")
			check(contact(attacker, defender) == Combat.Contact.INACTIVE, "blocked swing cannot hit again")
			check(defender.health == 100 and defender.slot == block, "successful defense preserves HP and action")
			attacker.tick(.8, 0)
			defender.tick(.8, 0)
	for i in 4:
		if i == 0:
			defender.begin_action(1)
		attacker.begin_action(i % 2)
		attacker.tick(.45, 0)
		check(contact(attacker, defender) == Combat.Contact.DAMAGED, "valid hit %d" % i)
		check(defender.health == 75 - 25 * i, "fixed damage")
		check(contact(attacker, defender) == Combat.Contact.INACTIVE, "a swing deals damage once")
		if i == 0:
			check(defender.slot == 1, "incoming damage does not interrupt the active action")
		attacker.tick(.8, 0)
		defender.tick(.8, 0)
	check(defender.state == Combat.State.DEFEATED and not defender.begin_action(0), "four hits cause defeat")
	check_arsenal()
	print("Combat checks: ", "PASS" if failures == 0 else "FAIL")
	quit(failures)

func contact(attacker: Combat, defender: Combat, target := Vector3(1, 0, 0)) -> int:
	return attacker.try_strike(defender, Vector3.ZERO, Vector3.RIGHT, target)

func check(condition: bool, description: String) -> void:
	if not condition:
		failures += 1
		push_error(description)

func check_arsenal() -> void:
	for spec in [[0,8,.35,40], [1,14,.55,65], [4,24,.95,100], [5,10,.5,40], [6,18,1.1,100], [7,30,1.3,100]]:
		var a := Combat.new()
		var b := Combat.new()
		check(a.begin_command(spec[0]) and is_equal_approx(a.duration, spec[2]), "duration %d" % spec[0])
		a.tick(a.duration * .4, 0)
		check(contact(a,b) == Combat.Contact.DAMAGED and b.health == 100-spec[1] and a.stop_ms == spec[3], "damage and stop %d" % spec[0])
		check(contact(a,b) == Combat.Contact.INACTIVE, "single contact")
	for spec in [[5,2,Combat.Contact.DAMAGED], [4,3,Combat.Contact.DAMAGED],
			[5,3,Combat.Contact.BLOCKED], [6,2,Combat.Contact.BROKEN],
			[1,8,Combat.Contact.PARRIED], [0,9,Combat.Contact.EVADED]]:
		var a := Combat.new()
		var b := Combat.new()
		a.begin_command(spec[0])
		a.tick(a.duration * .4, 0)
		b.begin_command(spec[1])
		b.tick(.08, 0)
		check(contact(a,b) == spec[2], "counter %d vs %d" % [spec[0], spec[1]])
		if spec[2] == Combat.Contact.BROKEN:
			check(b.stunned and b.guard == 0 and not b.begin_command(1), "guard break stun")
		if spec[2] == Combat.Contact.PARRIED:
			check(a.stunned and a.stop_ms == 120, "parry timing")
	var special := Combat.new()
	special.energy = 49
	check(not special.begin_command(7), "insufficient energy")
	special.energy = 50
	check(special.begin_command(7) and special.energy == 0, "special cost")
	var target := Combat.new()
	target.health = 30
	special.tick(.5, 0)
	check(contact(special,target) == Combat.Contact.DAMAGED and special.stop_ms == 180, "KO hitstop")
