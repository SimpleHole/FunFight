extends Node3D

const Heroes = preload("res://game/data/hero_models.gd")
const Combat = preload("res://game/combat/combat_state.gd")
const Take = preload("res://game/motion/take.gd")
const SpringBones = preload("res://game/world/spring_bones.gd")
const WALK_CYCLE_RATE := 13.0
const STEP_LENGTH := .32
const STEP_LIFT := .065
const FINGER_CURL := [.86, 1.22, .91]
# Thumb direction in the hand frame, ordered from base to tip.
const THUMB_DIRECTIONS := [
	Vector3(.87, -.14, .42),
	Vector3(.73, .40, .55),
	Vector3(.47, .82, .34),
]

var fighter_id := Heroes.DEFAULT_ID
var load_on_ready := true
var static_stance := false
var skeleton: Skeleton3D
var _model_node: Node
var _springs: SpringBones
var _animation_bones := PackedInt32Array()
var _bones: Dictionary = {}
var _rest: Array[Transform3D] = []
var _previous: Array[Quaternion] = []
var _closed_hand: Dictionary[int, Quaternion] = {}
var _rest_feet := 0.0
var _ground_offset := 0.0
var _walk := 0.0
var _stride_strength := 0.0
var _time := 0.0

func _ready() -> void:
	if load_on_ready and not set_fighter(fighter_id):
		push_error("Не удалось загрузить модель бойца. Импортируйте ресурсы в редакторе Godot.")

func set_fighter(id: String, packed: PackedScene = null) -> bool:
	if _model_node != null and id == fighter_id:
		return true
	if packed == null:
		var path := Heroes.path_for(id)
		if path.is_empty() or not ResourceLoader.exists(path, "PackedScene"):
			return false
		packed = load(path) as PackedScene
	if packed == null:
		return false
	var model := packed.instantiate()
	if not model is Node3D:
		model.free()
		return false
	var candidate := Heroes.find_skeleton(model)
	if candidate == null:
		model.free()
		return false
	var spring_rig: GDScript = Heroes.SPRING_RIGS.get(id)
	_springs = null
	if _model_node != null:
		remove_child(_model_node)
		_model_node.queue_free()
	_model_node = model
	fighter_id = id
	skeleton = candidate
	add_child(_model_node)
	_bones.clear()
	_rest.resize(skeleton.get_bone_count())
	_previous.resize(skeleton.get_bone_count())
	_animation_bones.clear()
	for i in skeleton.get_bone_count():
		var bone_name := skeleton.get_bone_name(i)
		if spring_rig != null and bone_name.begins_with("Spring_"):
			continue
		_bones[bone_name] = i
		_rest[i] = skeleton.get_bone_rest(i)
		_previous[i] = skeleton.get_bone_pose_rotation(i)
		_animation_bones.append(i)
	if spring_rig != null and spring_rig.is_valid(skeleton):
		_springs = SpringBones.new()
		_springs.configure(skeleton, spring_rig.CHAINS, spring_rig.COLLIDERS)
	_build_hand_pose()
	_rest_feet = _lowest_foot()
	_walk = 0.0
	_stride_strength = 0.0
	animate(.2, 0, Combat.State.IDLE, -1, 0)
	return true

func animate(delta: float, stride: float, state: int, slot: int, fraction: float, move: Dictionary = {}, take: Take = null, pose_weight := 1.0) -> void:
	if skeleton == null:
		return
	_time = 0.0 if static_stance else _time + delta
	var pace := clampf(stride, -1.0, 1.0)
	_walk = fposmod(_walk + pace * delta * WALK_CYCLE_RATE, TAU)
	_stride_strength = move_toward(_stride_strength, absf(pace), delta * 10.0)
	var breath := sin(_time * 2.7)
	_reset_pose(Vector3(0, -.027 + breath * .004 + cos(_walk * 2.0) * _stride_strength * .008, 0))
	var step := sin(_walk) * _stride_strength
	var lift := cos(_walk) * _stride_strength
	var stagger := lerpf(.12, .035, _stride_strength)
	var left_boot := skeleton.get_bone_global_rest(_bones.LeftFoot).origin
	var right_boot := skeleton.get_bone_global_rest(_bones.RightFoot).origin
	left_boot += Vector3(.035, maxf(0.0, lift) * STEP_LIFT, stagger + step * STEP_LENGTH)
	right_boot += Vector3(-.035, maxf(0.0, -lift) * STEP_LIFT, -stagger - step * STEP_LENGTH)
	_solve("LeftLeg", "LeftShin", "LeftFoot", left_boot, Vector3(.17, 0, 1))
	_solve("RightLeg", "RightShin", "RightFoot", right_boot, Vector3(-.18, 0, 1))
	_level_feet()
	_turn("Spine2", Vector3.UP, -.14 + step * .14)
	_turn("Chest", Vector3.RIGHT, .035 + breath * .01)
	var left_hand := Vector3(.25, 1.43 + breath * .008, .34)
	var right_hand := Vector3(-.23, 1.49 + breath * .008, .29)
	if slot >= 0 and take == null:
		var style: int = int(move.get("standard", slot))
		var weight := smoothstep(0, .34, fraction) * (1.0 - smoothstep(.54, 1, fraction))
		match style:
			0:
				_turn("Chest", Vector3.UP, -.36 * weight)
				left_hand = left_hand.lerp(Vector3(.10, 1.52, .72), weight)
				right_hand.z -= .14 * weight
			1:
				var arc := Vector3(-.49 + fraction * 1.25, 1.48, .53 + .16 * sin(fraction * PI))
				_turn("Chest", Vector3.UP, .80 * weight)
				right_hand = right_hand.lerp(arc, weight)
			2:
				left_hand = left_hand.lerp(Vector3(.10, 1.74, .37), weight)
				right_hand = right_hand.lerp(Vector3(-.12, 1.72, .34), weight)
			3:
				left_hand = left_hand.lerp(Vector3(-.18, 1.50, .39), weight)
				right_hand = right_hand.lerp(Vector3(.17, 1.54, .42), weight)
	if state == Combat.State.HIT_REACTION:
		_turn("Spine1", Vector3.RIGHT, -.29 * sin(fraction * PI))
	if state == Combat.State.DEFEATED:
		_turn("Spine1", Vector3.RIGHT, .67)
		left_hand.y -= .48
		right_hand.y -= .48
	_solve("LeftArm", "LeftForeArm", "LeftHand", left_hand, Vector3(.69, -1, -.12))
	_solve("RightArm", "RightForeArm", "RightHand", right_hand, Vector3(-.75, -1, -.16))
	for finger in _closed_hand:
		skeleton.set_bone_pose_rotation(finger, _closed_hand[finger])
	if take != null and slot >= 0:
		var seconds := take.source_time(move, fraction)
		var blend := smoothstep(0.0, .14, fraction) * (1.0 - smoothstep(.83, 1.0, fraction))
		for name: String in take.rotations:
			if _bones.has(name):
				var i: int = _bones[name]
				var pose := skeleton.get_bone_pose_rotation(i).slerp(take.sample(name, seconds), blend)
				skeleton.set_bone_pose_rotation(i, pose)
	# Camera and gameplay root remain in place even for clips with captured translation.
	var smoothing := 1.0 if take != null and slot >= 0 else 1.0 - exp(-delta * 22.0)
	_apply_pose(delta, minf(smoothing, pose_weight))

func animate_standing(delta: float) -> void:
	if skeleton == null:
		return
	_time += delta
	var shift := sin(_time * 1.65)
	var breath := sin(_time * 2.7)
	_reset_pose(Vector3(.026 * shift, -.008 + .003 * absf(shift), .001))
	_solve("LeftLeg", "LeftShin", "LeftFoot", Vector3(.134, .072, .043), Vector3(.16, 0, 1))
	_solve("RightLeg", "RightShin", "RightFoot", Vector3(-.137, .072, .001), Vector3(-.18, 0, 1))
	_level_feet()
	_turn("Spine1", Vector3.BACK, .030 * shift)
	_turn("Chest", Vector3.UP, .035 * shift)
	_turn("Chest", Vector3.RIGHT, .028 + .009 * breath)
	for side in ["Left", "Right"]:
		var sign := 1.0 if side == "Left" else -1.0
		var wrist := Vector3(.36 * sign + .015 * shift, .92 + .008 * shift * sign, .045 + .012 * shift * sign)
		_solve(side + "Arm", side + "ForeArm", side + "Hand", wrist, Vector3(.54 * sign, .12, -.82))
		var hand: int = _bones[side + "Hand"]
		var elbow: int = _bones[side + "ForeArm"]
		var along := (skeleton.get_bone_global_pose(hand).origin - skeleton.get_bone_global_pose(elbow).origin).normalized() * sign
		var inward := Vector3(-sign, 0, -.30)
		var palm := (inward - along * inward.dot(along)).normalized() * sign
		_global_rotation(hand, Basis(along, palm.cross(along), palm).get_rotation_quaternion())
	for finger in _closed_hand:
		var relaxed := _rest[finger].basis.get_rotation_quaternion().slerp(_closed_hand[finger], .31)
		skeleton.set_bone_pose_rotation(finger, relaxed)
	_apply_pose(delta, 1.0 - exp(-delta * 15.0))

func _reset_pose(hip_offset: Vector3) -> void:
	var hips: int = _bones.Hips
	for i in _animation_bones:
		skeleton.set_bone_pose_rotation(i, _rest[i].basis.get_rotation_quaternion())
	skeleton.set_bone_pose_position(hips, _rest[hips].origin + hip_offset)

func _level_feet() -> void:
	for foot in ["LeftFoot", "RightFoot"]:
		var index: int = _bones[foot]
		_global_rotation(index, skeleton.get_bone_global_rest(index).basis.get_rotation_quaternion())

func _apply_pose(delta: float, smoothing: float) -> void:
	for i in _animation_bones:
		_previous[i] = _previous[i].slerp(skeleton.get_bone_pose_rotation(i), smoothing)
		skeleton.set_bone_pose_rotation(i, _previous[i])
	var correction := clampf(_rest_feet - _lowest_foot(), -.12, .31)
	_ground_offset = lerpf(_ground_offset, correction, 1.0 - exp(-delta * 24))
	position.y = _ground_offset + .024
	if _springs != null:
		_springs.advance(delta)

func reset_springs() -> void:
	if _springs != null:
		_springs.reset()

func joint(name: String) -> Vector3:
	return skeleton.to_global(skeleton.get_bone_global_pose(_bones[name]).origin) if skeleton else global_position

func _lowest_foot() -> float:
	return minf(skeleton.get_bone_global_pose(_bones.LeftToeEnd).origin.y, skeleton.get_bone_global_pose(_bones.RightToeEnd).origin.y)

func _build_hand_pose() -> void:
	_closed_hand.clear()
	for side: String in ["Left", "Right"]:
		var mirror := 1.0 if side == "Left" else -1.0
		var palm := skeleton.get_bone_global_rest(_bones[side + "Hand"]).basis.orthonormalized()
		var inward := palm.z * mirror
		for finger: String in ["Index", "Middle", "Ring", "Pinky"]:
			var chain := side + "Hand" + finger
			for digit in range(2, 5):
				var index: int = _bones[chain + str(digit)]
				var next: int = _bones[chain + (str(digit + 1) if digit < 4 else "End")]
				var basis := skeleton.get_bone_global_rest(index).basis.orthonormalized()
				var forward := basis * _rest[next].origin.normalized()
				# SOMA's finger bones run along local X. Derive a hinge pointing across the palm.
				var hinge := basis.inverse() * forward.cross(inward).normalized()
				_closed_hand[index] = _rest[index].basis.get_rotation_quaternion() * Quaternion(hinge, FINGER_CURL[digit - 2])
		var chain := side + "HandThumb"
		var parent := palm
		for digit in range(1, 4):
			var index: int = _bones[chain + str(digit)]
			var next: int = _bones[chain + (str(digit + 1) if digit < 3 else "End")]
			var rest := parent * _rest[index].basis
			var along := (rest * _rest[next].origin).normalized()
			var target: Vector3 = palm * (THUMB_DIRECTIONS[digit - 1] * Vector3(mirror, -mirror, mirror))
			var folded := Basis(Quaternion(along, target.normalized())) * rest
			_closed_hand[index] = (parent.inverse() * folded).get_rotation_quaternion()
			parent = folded

func _solve(upper_name: String, lower_name: String, end_name: String, goal: Vector3, pole: Vector3) -> void:
	var upper: int = _bones[upper_name]
	var lower: int = _bones[lower_name]
	var end: int = _bones[end_name]
	var start := skeleton.get_bone_global_pose(upper).origin
	var first := _rest[lower].origin.length()
	var second := _rest[end].origin.length()
	var direction := (goal - start).normalized()
	var distance := clampf(goal.distance_to(start), absf(first - second) + .001, first + second - .002)
	var offset := (first * first - second * second + distance * distance) / (2 * distance)
	var bend := (pole - direction * pole.dot(direction)).normalized()
	var middle := direction * offset + bend * sqrt(maxf(0, first * first - offset * offset))
	_aim(upper, _rest[lower].origin, middle)
	_aim(lower, _rest[end].origin, start + direction * distance - skeleton.get_bone_global_pose(lower).origin)

func _aim(index: int, child_axis: Vector3, goal: Vector3) -> void:
	var rotation := skeleton.get_bone_global_pose(index).basis.get_rotation_quaternion()
	var adjustment := Quaternion((rotation * child_axis).normalized(), goal.normalized())
	_global_rotation(index, adjustment * rotation)

func _turn(name: String, axis: Vector3, angle: float) -> void:
	var index: int = _bones[name]
	_global_rotation(index, Quaternion(axis, angle) * skeleton.get_bone_global_pose(index).basis.get_rotation_quaternion())

func _global_rotation(index: int, rotation: Quaternion) -> void:
	var parent := skeleton.get_bone_parent(index)
	var local := rotation if parent < 0 else skeleton.get_bone_global_pose(parent).basis.get_rotation_quaternion().inverse() * rotation
	skeleton.set_bone_pose_rotation(index, local.normalized())
