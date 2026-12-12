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
    first_hit_tick: int = 0

    def status(self):
        return [round(self.x, 4), round(self.velocity, 3), self.direction, self.health,
                self.state, self.slot, self.elapsed, self.duration, self.swings,
                self.impacts, self.blocked]


class Bout:
    def __init__(self, rules):
        self.rules = rules
        self.fighters = [Fighter(-1.55, 1, rules["health"]), Fighter(1.55, -1, rules["health"])]
        self.clock = -COUNTDOWN_TICKS
        self.left = rules["body_radius"] + .02 - rules["deck_width"] / 2
        self.right = -self.left
        self.separation = 2 * rules["body_radius"]
        self.durations = [round(rules["attack_ms"] * TICK_RATE / 1000)] * 2
        self.durations += [round(rules["block_ms"] * TICK_RATE / 1000)] * 2

    def tick(self):
        self.clock += 1
        if self.clock <= 0:
            return
        for fighter in self.fighters:
            self._advance(fighter)
        self._move()
        left, right = self.fighters
        # Evaluate both eligible strikes before changing either health value.
        contacts = [self._contact(left, right), self._contact(right, left)]
        for attacker, target, blocked in zip((left, right), (right, left), contacts):
            if blocked is not None:
                if not blocked and not attacker.first_hit_tick:
                    attacker.first_hit_tick = self.clock
                self._impact(target, blocked)

    def _advance(self, fighter):
        if fighter.state <= BACKWARD:
            fighter.state = FORWARD if fighter.axis > 0 else BACKWARD if fighter.axis < 0 else IDLE
            if fighter.request >= 0:
                fighter.slot = fighter.request
                fighter.state = ATTACK_1 + fighter.slot
                fighter.elapsed = 0
                fighter.duration = self.durations[fighter.slot]
                fighter.spent = fighter.active = False
        if fighter.state not in (IDLE, FORWARD, BACKWARD, DEFEATED):
            fighter.elapsed += 1
            if fighter.elapsed >= fighter.duration:
                fighter.state = IDLE
                fighter.slot = -1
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
            positions.append(max(self.left, min(self.right, f.x + (f.velocity + change) / TICK_RATE)))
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
        if not start <= attacker.elapsed / attacker.duration <= end:
            return None
        if not attacker.active:
            attacker.active = True
            attacker.swings += 1
        distance = (target.x - attacker.x) * attacker.direction
        if attacker.spent or not 0 < distance <= self.rules["reach"][attacker.slot][0]:
            return None
        attacker.spent = True
        return target.slot >= 2

    def _impact(self, fighter, blocked):
        fighter.impacts += 1
        fighter.blocked = blocked
        if blocked:
            return
        fighter.health = max(0, fighter.health - self.rules["damage"])
        if fighter.health == 0:
            fighter.state, fighter.slot = DEFEATED, -1
        elif fighter.slot < 0:
            fighter.state, fighter.elapsed = HIT, 0
            fighter.duration = round(self.rules["hit_reaction_ms"] * TICK_RATE / 1000)

    def finished(self):
        return self.clock >= ROUND_TICKS or any(f.health == 0 for f in self.fighters)

    def outcome(self):
        a, b = self.fighters
        if a.health != b.health:
            return (0 if a.health > b.health else 1), ""
        if a.first_hit_tick != b.first_hit_tick:
            first_a = a.first_hit_tick and (not b.first_hit_tick or a.first_hit_tick < b.first_hit_tick)
            return (0 if first_a else 1), "first_hit"
        return randbelow(2), "lot"
