"""Fixed-step one-axis bout using the same rules.json as the Godot client."""

from dataclasses import dataclass
from secrets import randbelow

TICK_RATE = 60
COUNTDOWN_TICKS = 3 * TICK_RATE
ROUND_TICKS = 90 * TICK_RATE
IDLE, FORWARD, BACKWARD, ATTACK_1, ATTACK_2, BLOCK_1, BLOCK_2, HIT, DEFEATED = range(9)


@dataclass
class Fighter:
    x: float
    direction: int
    health: int
    velocity: float = 0.0
    axis: int = 0
    request: int = -1
    state: int = IDLE
    slot: int = -1
    elapsed: int = 0
    duration: int = 0
    spent: bool = False
    active: bool = False
    swings: int = 0
    impacts: int = 0
    blocked: bool = False
    misses: int = 0
    first_hit_tick: int = 0
    command: int = -1
    guard: float = 100
    energy: float = 100
    recover: int = 0
    impact: str = ""
    stop_ms: int = 0
    incoming: int = -1
    stunned: bool = False

    def status(self):
        return [round(self.x, 4), round(self.velocity, 3), self.direction, self.health,
                self.state, self.slot, self.elapsed, self.duration, self.swings,
                self.impacts, self.blocked, self.misses, self.command,
                round(self.guard, 1), round(self.energy, 1), self.impact,
                self.stop_ms, self.incoming, self.stunned]


class Bout:
    def __init__(self, rules, trial=False, advanced=False):
        self.advanced = advanced
        self.freeze = 0
        self.slow = 0
        self.contact_frame = False
        self.trial = trial
        self.rules = rules
        self.fighters = [Fighter(-1.55, 1, rules["health"]), Fighter(1.55, -1, rules["health"])]
        self.clock = -COUNTDOWN_TICKS
        self.left = rules["body_radius"] + .02 - rules["deck_width"] / 2
        self.right = -self.left
        self.separation = 2 * rules["body_radius"]
        self.durations = [round(rules["attack_ms"] * TICK_RATE / 1000)] * 2
        self.durations += [round(rules["block_ms"] * TICK_RATE / 1000)] * 2

        if trial:
            self.durations = [36, 66, 48, 24]

    def tick(self):
        self.contact_frame = False
        if self.freeze:
            self.freeze -= 1
            return
        if self.slow:
            self.slow -= 1
            return
        self.clock += 1
        if self.clock <= 0:
            return
        for fighter in self.fighters:
            self._advance(fighter)
        self._move()
        left, right = self.fighters
        # Evaluate both eligible strikes before changing either health value.
        contacts = [self._contact(left, right), self._contact(right, left)]
        if self.advanced:
            commands = [left.command, right.command]
            for i, result in enumerate(contacts):
                if result is not None:
                    self._resolve(self.fighters[i], self.fighters[1-i], commands[i], result)
            return
        damage = [35 if self.trial and f.slot == 1 else self.rules["damage"] for f in self.fighters]
        for attacker, target, blocked, amount in zip((left, right), (right, left), contacts, damage):
            if blocked is not None:
                if not blocked and not attacker.first_hit_tick:
                    attacker.first_hit_tick = self.clock
                if blocked and self.trial and target.slot == 3:
                    attacker.state, attacker.slot = HIT, -1
                    attacker.elapsed, attacker.duration = 0, 34
                self._impact(target, blocked, amount)

    def _stun(self, fighter, ms):
        fighter.state, fighter.slot, fighter.command = HIT, -1, -1
        fighter.elapsed, fighter.duration = 0, round(ms * TICK_RATE / 1000)
        fighter.request = -1
        fighter.stunned = True

    def _resolve(self, attacker, target, command, result):
        spec = self.rules["techniques"][command]
        stop = spec["stop"]
        if result == "parry":
            self._stun(attacker, self.rules["counter_ms"])
            target.elapsed = target.duration - 2
            target.energy = min(100, target.energy + 15)
            stop = 120
        elif result == "block":
            target.guard = max(0, target.guard - spec["guard"])
            target.recover = TICK_RATE
            stop = 40
            if not target.guard:
                result, stop = "break", 100
                self._stun(target, self.rules["stun_ms"])
        else:
            if not attacker.first_hit_tick:
                attacker.first_hit_tick = self.clock
            target.health = max(0, target.health - spec["damage"])
            if not target.health:
                target.state, target.slot, target.command = DEFEATED, -1, -1
                target.elapsed, target.duration = 0, 1
                stop = 180
                self.slow = 30
            elif target.state <= BACKWARD or target.command in (2, 3, 8, 9, 10):
                self._stun(target, self.rules["hit_reaction_ms"])
                target.stunned = False
        target.impacts += 1
        target.impact, target.stop_ms, target.incoming = result, stop, command
        target.blocked = result != "hit"
        self.contact_frame = True
        self.freeze = max(self.freeze, round(stop * TICK_RATE / 1000))

    def _advance(self, fighter):
        if self.advanced:
            fighter.energy = min(100, fighter.energy + self.rules["energy_regen"] / TICK_RATE)
            if fighter.recover:
                fighter.recover -= 1
            elif fighter.state <= BACKWARD:
                fighter.guard = min(100, fighter.guard + self.rules["guard_regen"] / TICK_RATE)
        if fighter.state <= BACKWARD:
            fighter.state = FORWARD if fighter.axis > 0 else BACKWARD if fighter.axis < 0 else IDLE
            if fighter.request >= 0:
                cmd, fighter.request = fighter.request, -1
                if self.advanced:
                    spec = self.rules["techniques"][cmd]
                    cost = spec.get("cost", 0)
                    if fighter.energy < cost or (cmd in (2, 3) and fighter.guard < 1):
                        return
                    fighter.energy -= cost
                    fighter.slot = spec["slot"]
                    fighter.duration = round(spec["ms"] * TICK_RATE / 1000)
                else:
                    fighter.slot = cmd
                    fighter.duration = self.durations[cmd]
                fighter.command = cmd
                fighter.state = ATTACK_1 + max(0, fighter.slot)
                fighter.elapsed = 0
                fighter.spent = fighter.active = False
        if fighter.state not in (IDLE, FORWARD, BACKWARD, DEFEATED):
            fighter.elapsed += 1
            if fighter.elapsed >= fighter.duration:
                fighter.state = IDLE
                fighter.slot = fighter.command = -1
                fighter.stunned = False
        # Keep one press only during the last seven simulation ticks.
        if fighter.duration - fighter.elapsed >= 7 or fighter.state == DEFEATED:
            fighter.request = -1

    def _move(self):
        a, b = self.fighters
        old = [a.x, b.x]
        positions = []
        for f in self.fighters:
            axis = f.axis * f.direction if f.state <= BACKWARD else 0
            target = axis * self.rules["walk_speed"]
            rate = self.rules["walk_braking"] if f.velocity * axis <= 0 else self.rules["walk_acceleration"]
            change = max(-rate / TICK_RATE, min(rate / TICK_RATE, target - f.velocity))
            velocity = f.velocity + change
            if f.command in (9, 10):
                speed = -6 if f.command == 9 else 8
                velocity = f.direction * speed * min(1, (f.duration - f.elapsed) / 6)
            positions.append(max(self.left, min(self.right, f.x + velocity / TICK_RATE)))
        overlap = self.separation - (positions[1] - positions[0])
        if overlap > 0:
            # Clip inward travel proportionally. A stationary fighter keeps their position.
            inward_left = max(0.0, positions[0] - old[0])
            inward_right = max(0.0, old[1] - positions[1])
            inward = inward_left + inward_right
            if inward > 0:
                blocked = min(1.0, overlap / inward)
                positions[0] -= inward_left * blocked
                positions[1] += inward_right * blocked
        for f, previous, position in zip(self.fighters, old, positions):
            f.x = position
            f.velocity = (position - previous) * TICK_RATE

    def _contact(self, attacker, target):
        if attacker.slot not in (0, 1):
            if attacker.slot >= 2 and not attacker.active:
                attacker.active = True
                attacker.swings += 1
            return None
        start, end = self.rules["attack_windows"][attacker.slot]
        if attacker.elapsed / attacker.duration > end and not attacker.spent:
            attacker.misses += 1
            attacker.spent = True
        if not start <= attacker.elapsed / attacker.duration <= end:
            return None
        if not attacker.active:
            attacker.active = True
            attacker.swings += 1
        distance = (target.x - attacker.x) * attacker.direction
        if attacker.spent or not 0 < distance <= self.rules["reach"][attacker.slot][0]:
            return None
        attacker.spent = True
        if self.advanced:
            if target.command == 9 and target.elapsed <= 12:
                attacker.misses += 1
                return None
            if target.command == 8 and target.elapsed * 1000 <= self.rules["parry_ms"] * TICK_RATE:
                return "parry"
            if (target.command == 3 and attacker.command != 4) or (target.command == 2 and attacker.command != 5):
                return "block"
            return "hit"
        if self.trial and target.slot == 3:
            return target.elapsed <= 10
        return target.slot >= 2

    def _impact(self, fighter, blocked, damage):
        fighter.impacts += 1
        fighter.blocked = blocked
        if blocked:
            return
        fighter.health = max(0, fighter.health - damage)
        if fighter.health == 0:
            fighter.state, fighter.slot = DEFEATED, -1
        elif fighter.slot < 0:
            fighter.state, fighter.elapsed = HIT, 0
            fighter.duration = round(self.rules["hit_reaction_ms"] * TICK_RATE / 1000)

    def finished(self):
        return not (self.freeze or self.slow) and (
            self.clock >= ROUND_TICKS or any(f.health == 0 for f in self.fighters))

    def outcome(self):
        a, b = self.fighters
        if a.health != b.health:
            return (0 if a.health > b.health else 1), ""
        if a.first_hit_tick != b.first_hit_tick:
            first_a = a.first_hit_tick and (not b.first_hit_tick or a.first_hit_tick < b.first_hit_tick)
            return (0 if first_a else 1), "first_hit"
        return randbelow(2), "lot"
