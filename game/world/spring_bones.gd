extends RefCounted

const STEP := 1.0 / 60.0
const MAX_STEPS := 5
const TELEPORT_DISTANCE := .8

class Chain:
	var bones := PackedInt32Array()
	var rests: Array[Transform3D] = []
	var tips := PackedVector3Array()
	var previous_tips := PackedVector3Array()
	var previous_anchor := Transform3D.IDENTITY
	var simulation_anchor := Vector3.ZERO
	var anchor := Transform3D.IDENTITY
	var stiffness: float
	var damping: float
	var gravity: float
	var inertia: float
	var radius: float
	var angle: float
	var idle: float
	var panel_side: float
	var fabric: bool
	var colliders := PackedInt32Array()

class Collider:
	var bone: int
	var start: Vector3
	var end: Vector3
	var radius: float
	var last_start := Vector3.ZERO
	var last_end := Vector3.ZERO
	var world_start := Vector3.ZERO
	var world_end := Vector3.ZERO

var _rig: Skeleton3D
var _chains: Array[Chain] = []
var _colliders: Array[Collider] = []
var _previous_root := Vector3.ZERO
var _front := Vector3.BACK
var _time := 0.0
var _remainder := 0.0
var _reset := true

func configure(rig: Skeleton3D, chain_settings: Array, collider_settings: Array) -> void:
	_rig = rig
	for setting: Array in collider_settings:
		var collider := Collider.new()
		collider.bone = rig.find_bone(setting[0])
		var inverse := rig.get_bone_global_rest(collider.bone).affine_inverse()
		collider.start = inverse * setting[1]
		collider.end = inverse * setting[2]
		collider.radius = setting[3]
		_colliders.append(collider)
	for setting: Array in chain_settings:
		var chain := Chain.new()
		var bone := rig.find_bone(setting[0] + "_%02d" % setting[1])
		for i in setting[1]:
			chain.bones.insert(0, bone)
			chain.rests.push_front(rig.get_bone_rest(bone))
			bone = rig.get_bone_parent(bone)
		chain.tips.resize(chain.bones.size() - 1)
		chain.previous_tips.resize(chain.tips.size())
		chain.stiffness = setting[2]
		chain.damping = exp(-float(setting[3]) * STEP)
		chain.gravity = setting[4]
		chain.inertia = setting[5]
		chain.radius = setting[6]
		chain.angle = deg_to_rad(setting[7])
		chain.idle = setting[8]
		chain.colliders = PackedInt32Array(setting[9])
		chain.fabric = setting[0].begins_with("Spring_Cloth") or setting[0].begins_with("Spring_Scarf")
		chain.panel_side = float(setting[10]) if setting.size() > 10 else 0.0
		_chains.append(chain)

func impulse(force: float) -> void:
	for chain in _chains:
		if not chain.fabric or _reset:
			continue
		for i in chain.tips.size():
			chain.previous_tips[i] += _front * (.012 * force * (i + 1) / chain.tips.size())

func reset() -> void:
	_reset = true

func advance(delta: float) -> void:
	var frame := _rig.global_transform
	# Integrate in rig units so scaled costumes keep their collision radii and bend limits.
	var unit := frame.basis.x.length()
	if not is_equal_approx(unit, 1.0) and unit > .00001:
		frame.basis = frame.basis.orthonormalized()
		frame.origin /= unit
	_front = frame.basis.z.normalized()
	var reset_now := _reset or delta > STEP * MAX_STEPS \
		or frame.origin.distance_squared_to(_previous_root) > TELEPORT_DISTANCE * TELEPORT_DISTANCE
	_reset = false
	_previous_root = frame.origin
	for collider in _colliders:
		var pose := frame * _rig.get_bone_global_pose(collider.bone)
		collider.world_start = pose * collider.start
		collider.world_end = pose * collider.end
	for chain in _chains:
		chain.anchor = frame * _rig.get_bone_global_pose(_rig.get_bone_parent(chain.bones[0]))
		if reset_now:
			chain.simulation_anchor = chain.anchor.origin
			var rest := chain.anchor
			for i in chain.tips.size():
				rest *= chain.rests[i]
				chain.tips[i] = rest * chain.rests[i + 1].origin
				chain.previous_tips[i] = chain.tips[i]
	if reset_now:
		_remainder = 0.0
	else:
		var until_step := STEP - _remainder
		while until_step <= delta + 0.000001:
			_time += STEP
			_step(clampf(until_step / delta, 0.0, 1.0))
			until_step += STEP
		_remainder = maxf(0.0, delta + STEP - until_step)
	for chain in _chains:
		_apply(chain)
		chain.previous_anchor = chain.anchor
	for collider in _colliders:
		collider.last_start = collider.world_start
		collider.last_end = collider.world_end

func _step(weight: float) -> void:
	var starts := PackedVector3Array()
	var ends := PackedVector3Array()
	for collider in _colliders:
		starts.append(collider.last_start.lerp(collider.world_start, weight))
		ends.append(collider.last_end.lerp(collider.world_end, weight))
	for chain in _chains:
		var parent := chain.previous_anchor.interpolate_with(chain.anchor, weight)
		var carry := (parent.origin - chain.simulation_anchor) * (1.0 - chain.inertia)
		chain.simulation_anchor = parent.origin
		for i in chain.tips.size():
			var rest := parent * chain.rests[i]
			var axis := rest.basis * chain.rests[i + 1].origin
			var length := axis.length()
			var direction := axis / length
			var target := rest.origin + axis
			var tip := chain.tips[i]
			var gravity := chain.gravity * Vector3.DOWN
			var idle := rest.basis.x * (chain.idle * sin(_time * 2.4 - i * .42))
			var next := tip + (tip - chain.previous_tips[i]) * chain.damping + carry \
				+ ((target - tip) * chain.stiffness + gravity + idle) * STEP * STEP
			next = rest.origin + _limit(next - rest.origin, direction, chain.angle) * length
			var clearance := _front * chain.panel_side
			for collider_id in chain.colliders:
				var radius := _colliders[collider_id].radius + chain.radius
				if chain.panel_side != 0.0:
					var middle := rest.origin.lerp(next, .55)
					var push := _collision_push(middle, starts[collider_id], ends[collider_id], radius, clearance)
					if not push.is_zero_approx():
						next = rest.origin + _limit(next + push / .55 - rest.origin, direction, chain.angle) * length
				var push := _collision_push(next, starts[collider_id], ends[collider_id], radius, clearance)
				if not push.is_zero_approx():
					next = rest.origin + _limit(next + push - rest.origin, direction, chain.angle) * length
			chain.previous_tips[i] = tip + carry
			chain.tips[i] = next
			parent = _rotate(rest, direction, (next - rest.origin) / length)

func _apply(chain: Chain) -> void:
	var parent := chain.anchor
	for i in chain.tips.size():
		var rest := parent * chain.rests[i]
		var direction := (rest.basis * chain.rests[i + 1].origin).normalized()
		var solved := _rotate(rest, direction, _limit(chain.tips[i] - rest.origin, direction, chain.angle))
		var local := parent.basis.inverse() * solved.basis
		_rig.set_bone_pose_rotation(chain.bones[i], local.get_rotation_quaternion().normalized())
		parent = solved

static func _collision_push(point: Vector3, start: Vector3, end: Vector3, radius: float,
		clearance: Vector3) -> Vector3:
	var segment := end - start
	var on_axis := start
	var squared := segment.length_squared()
	if squared > 0.000001:
		on_axis += segment * clampf((point - start).dot(segment) / squared, 0.0, 1.0)
	var away := point - on_axis
	if clearance != Vector3.ZERO:
		# Give the front and back panels a consistent side to slide to as a knee moves.
		var along := away.dot(clearance)
		var lateral_squared := maxf(0.0, away.length_squared() - along * along)
		if absf(along) < radius * 1.75 and lateral_squared < radius * radius:
			return clearance * maxf(0.0, sqrt(radius * radius - lateral_squared) - along)
	var distance_squared := away.length_squared()
	if distance_squared >= radius * radius or distance_squared < 0.00000001:
		return Vector3.ZERO
	return away * (radius / sqrt(distance_squared) - 1.0)

static func _limit(offset: Vector3, reference: Vector3, limit: float) -> Vector3:
	if offset.length_squared() < 0.00000001:
		return reference
	var direction := offset.normalized()
	var dot := reference.dot(direction)
	if dot >= cos(limit):
		return direction
	var tangent := direction - reference * dot
	if tangent.length_squared() < 0.00000001:
		return reference
	return reference * cos(limit) + tangent.normalized() * sin(limit)

static func _rotate(rest: Transform3D, from: Vector3, to: Vector3) -> Transform3D:
	return Transform3D(Basis(Quaternion(from, to)) * rest.basis, rest.origin)
