extends Node3D

const Heroes = preload("res://game/data/hero_models.gd")
const Combat = preload("res://game/combat/combat_state.gd")
const Take = preload("res://game/motion/take.gd")
const SomaRetarget = preload("res://game/motion/soma_retarget.gd")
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
var _soma_corrections: Dictionary = {}
var _rest_feet := 0.0
var _ground_offset := 0.0
var _pose_scale := 1.0
var technique := -1
var knocked_out := 0.0

func cloth_impulse(force: float) -> void:
	if _springs:
		_springs.impulse(force)

var recoil := 0.0
var _limbs := {}
var _speed := {}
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
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		mesh.set_layer_mask_value(2, true)
	fighter_id = id
	# Keep IK targets in the authored rig space, scale only the displayed model.
	if id == Heroes.VETERAN_ID:
		model.scale *= Heroes.model_scale(id)
		_enable_veteran_colors(model)
	_pose_scale = Heroes.procedural_pose_scale(id)
	_ground_offset = 0.0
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
	_soma_corrections = SomaRetarget.for_skeleton(skeleton)
	_build_hand_pose()
	_rest_feet = _lowest_foot()
	_walk = 0.0
	_stride_strength = 0.0
	animate(.2, 0, Combat.State.IDLE, -1, 0)
	return true

# Godot can import the first GLB material with COLOR_0 disabled.
# The embedded skin material is shared by all instances of this GLB.
func _enable_veteran_colors(model: Node3D) -> void:
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var part := node as MeshInstance3D
		if part.mesh == null:
			continue
		for i in part.mesh.get_surface_count():
			var material := part.get_active_material(i) as BaseMaterial3D
			if material == null or material.vertex_color_use_as_albedo:
				continue
			if part.mesh.surface_get_format(i) & Mesh.ARRAY_FORMAT_COLOR:
				material.vertex_color_use_as_albedo = true

func animate(delta: float, stride: float, state: int, slot: int, fraction: float, move: Dictionary = {}, take: Take = null, pose_weight := 1.0) -> void:
	if skeleton == null:
		return
	_time = 0.0 if static_stance else _time + delta
	var pace := clampf(stride, -1.0, 1.0)
	_walk = fposmod(_walk + pace * delta * WALK_CYCLE_RATE, TAU)
	_stride_strength = move_toward(_stride_strength, absf(pace), delta * 10.0)
	var breath := sin(_time * 2.7)
	if fighter_id == Heroes.VETERAN_ID:
		_veteran_pose(state, slot if take == null else -1, fraction, move, breath)
	else:
		_standard_pose(state, slot, fraction, move, take, breath)
	for finger in _closed_hand:
		skeleton.set_bone_pose_rotation(finger, _closed_hand[finger])
	if take != null and slot >= 0:
		var seconds := take.source_time(move, fraction)
		var blend := smoothstep(0.0, .14, fraction) * (1.0 - smoothstep(.83, 1.0, fraction))
		if move.get("kind") == "victory":
			blend = smoothstep(0, .035, fraction) * (1.0 - smoothstep(.965, 1, fraction))
		for name: String in take.rotations:
			if _bones.has(name):
				var i: int = _bones[name]
				var rotation := take.sample(name, seconds)
				if _soma_corrections.has(i):
					var correction: Array = _soma_corrections[i]
					rotation = (correction[0] * rotation * correction[1]).normalized()
				var pose := skeleton.get_bone_pose_rotation(i).slerp(rotation, blend)
				skeleton.set_bone_pose_rotation(i, pose)
	if move.get("kind") == "victory" and take == null:
		var lift := smoothstep(.02, .28, fraction) * (1 - smoothstep(.76, 1, fraction))
		_turn("Chest", Vector3.RIGHT, -.18 * lift)
		for side: String in ["Left", "Right"]:
			var sign_x := 1.0 if side == "Left" else -1.0
			var shoulder := skeleton.get_bone_global_pose(_bones[side + "Arm"]).origin
			var reach := _rest[_bones[side + "ForeArm"]].origin.length() + _rest[_bones[side + "Hand"]].origin.length()
			var goal := shoulder + Vector3(.46 * sign_x, .79 + .12 * sin(fraction * TAU * 3), .19) * reach
			var hand := skeleton.get_bone_global_pose(_bones[side + "Hand"]).origin
			_solve(side + "Arm", side + "ForeArm", side + "Hand", hand.lerp(goal, lift), Vector3(sign_x, 0, -.3))
	if technique >= 0:
		var weight := sin(PI * clampf(fraction, 0, 1))
		match technique:
			3, 5:
				_turn("Spine1", Vector3.RIGHT, .64 * weight)
				_turn("Chest", Vector3.RIGHT, .27 * weight)
			4:
				_turn("Chest", Vector3.UP, -.60 * weight)
			6:
				_turn("Spine1", Vector3.RIGHT, .46 * weight)
			7:
				_turn("Spine2", Vector3.UP, .72 * sin(TAU * fraction))
			8:
				_turn("Chest", Vector3.UP, -.53 * sin(PI * minf(1, fraction * 3)))
			9, 10:
				_turn("Spine1", Vector3.RIGHT, (-.55 if technique == 9 else .52) * weight)
	if state == Combat.State.DEFEATED:
		knocked_out = minf(1, knocked_out + delta * 2.1)
		_turn("Spine2", Vector3.RIGHT, -1.13 * knocked_out)
	else:
		knocked_out = 0
	if recoil > 0:
		_turn("Chest", Vector3.RIGHT, -recoil)
		recoil = move_toward(recoil, 0, 1.7 * delta)
	# Camera and gameplay root remain in place even for clips with captured translation.
	var smoothing := 1.0 if take != null and slot >= 0 else 1.0 - exp(-delta * 22.0)
	_apply_pose(delta, minf(smoothing, pose_weight))

func _standard_pose(state: int, slot: int, fraction: float, move: Dictionary, take: Take, breath: float) -> void:
	_reset_pose(Vector3(0, -.027 + breath * .004 + cos(_walk * 2.0) * _stride_strength * .008, 0) * _pose_scale)
	var step := sin(_walk) * _stride_strength
	var lift := cos(_walk) * _stride_strength
	var stagger := lerpf(.12, .035, _stride_strength)
	var left_boot := skeleton.get_bone_global_rest(_bones.LeftFoot).origin
	var right_boot := skeleton.get_bone_global_rest(_bones.RightFoot).origin
	left_boot += Vector3(.035, maxf(0.0, lift) * STEP_LIFT, stagger + step * STEP_LENGTH) * _pose_scale
	right_boot += Vector3(-.035, maxf(0.0, -lift) * STEP_LIFT, -stagger - step * STEP_LENGTH) * _pose_scale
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
			4, 5, 6, 7:
				var t := smoothstep(.12, .58, fraction)
				_turn("Chest", Vector3.UP, (.46 if style != 6 else -.52) * weight)
				match style:
					4: right_hand = right_hand.lerp(Vector3(-.11, 1.04 + .72 * t, .55), weight)
					5: right_hand = right_hand.lerp(Vector3(-.08, 1.90 - .72 * t, .59), weight)
					6:
						_turn("Spine1", Vector3.RIGHT, .32 * weight)
						left_hand = left_hand.lerp(Vector3(.14, .96, .68), weight)
					7:
						left_hand = left_hand.lerp(Vector3(.14, 1.37, .66), weight)
						right_hand = right_hand.lerp(Vector3(-.14, 1.37, .66), weight)
			8, 9, 10, 11:
				var guards := [
					[Vector3(.1, 1.78, .29), Vector3(-.12, 1.14, .42)],
					[Vector3(.36, 1.56, .46), Vector3(-.36, 1.56, .46)],
					[Vector3(.13, 1.04, .42), Vector3(-.12, 1.06, .42)],
					[Vector3(-.25, 1.67, .36), Vector3(.25, 1.22, .34)]]
				left_hand = left_hand.lerp(guards[style - 8][0], weight)
				right_hand = right_hand.lerp(guards[style - 8][1], weight)
	if state == Combat.State.HIT_REACTION:
		_turn("Spine1", Vector3.RIGHT, -.29 * sin(fraction * PI))
	if state == Combat.State.DEFEATED:
		_turn("Spine1", Vector3.RIGHT, .67)
		left_hand.y -= .48
		right_hand.y -= .48
	if fighter_id == Heroes.FROG_ID:
		# Keep the guard below the wide face and leave clearance for the gauntlet.
		left_hand += Vector3(.035, -.13, .085)
		right_hand += Vector3(-.05, -.15, .10)
	_solve("LeftArm", "LeftForeArm", "LeftHand", left_hand * _pose_scale, Vector3(.69, -1, -.12))
	_solve("RightArm", "RightForeArm", "RightHand", right_hand * _pose_scale, Vector3(-.75, -1, -.16))

# Veteran's broad jaw extends beyond the shoulders. Keep the heavy rear fist
# outside the jaw and reserve the high guard for an explicit block.
func _veteran_pose(state: int, slot: int, fraction: float, move: Dictionary, breath: float) -> void:
	var step := sin(_walk) * _stride_strength
	var lift := cos(_walk) * _stride_strength
	var style := int(move.get("standard", slot)) if slot >= 0 else -1
	var action := smoothstep(0, .34, fraction) * (1.0 - smoothstep(.54, 1, fraction))
	var jab := action if style == 0 else 0.0
	var hook := action if style == 1 else 0.0
	var high := action if style == 2 else 0.0
	var low := action if style == 3 else 0.0
	var recoil := sin(fraction * PI) if state == Combat.State.HIT_REACTION else 0.0
	var down := 1.0 if state == Combat.State.DEFEATED else 0.0
	var leg := _rest[_bones.LeftShin].origin.length() + _rest[_bones.LeftFoot].origin.length()
	var width := skeleton.get_bone_global_rest(_bones.LeftArm).origin.x
	var sink := .255 + .045 * high + .10 * low + .17 * down - .018 * breath
	var forward := -.055 + .14 * jab + .11 * hook - .09 * recoil
	_reset_pose(Vector3(width * (-.09 + .12 * hook + .055 * step), -leg * sink, leg * forward))
	for side: String in ["Left", "Right"]:
		var sign := 1.0 if side == "Left" else -1.0
		var foot := skeleton.get_bone_global_rest(_bones[side + "Foot"]).origin
		foot.x += sign * width * .41
		foot.y += leg * .15 * maxf(0, lift * sign)
		foot.z += leg * sign * (lerpf(.32, .12, _stride_strength) + .43 * step)
		_solve(side + "Leg", side + "Shin", side + "Foot", foot, Vector3((1.08 if sign > 0 else .63) * sign, 0, 1))
	_level_feet()
	_turn("LeftFoot", Vector3.UP, .17)
	_turn("RightFoot", Vector3.UP, -.39)
	var yaw := -.34 - .28 * jab + .78 * hook + .055 * step
	var lean := .29 + .018 * breath + .08 * jab - .44 * recoil + .55 * down
	_turn("Spine1", Vector3.RIGHT, lean * .55)
	_turn("Spine2", Vector3.UP, yaw * .65)
	_turn("Chest", Vector3.RIGHT, lean * .45)
	_turn("Chest", Vector3.UP, yaw * .35)
	_turn("Neck1", Vector3.UP, -yaw * .84)
	_turn("Neck2", Vector3.RIGHT, -.22 + .085 * high)
	for side: String in ["Left", "Right"]:
		var lead := side == "Left"
		var sign := 1.0 if lead else -1.0
		var shoulder := skeleton.get_bone_global_pose(_bones[side + "Arm"]).origin
		var reach := _rest[_bones[side + "ForeArm"]].origin.length() + _rest[_bones[side + "Hand"]].origin.length()
		var offset := Vector3(.04, .04, .755) if lead else Vector3(-.27, -.20, .645)
		offset.y += .024 * breath + .04 * step * sign
		if lead:
			offset = offset.lerp(Vector3(-.32, .13, .98), jab)
			offset = offset.lerp(Vector3(.36, .06, .59), hook)
		else:
			offset = offset.lerp(Vector3(lerpf(-.48, .62, fraction), .12, .89), hook)
		var guard := Vector3(-.21, .37, .78) if lead else Vector3(.18, .31, .87)
		offset = offset.lerp(guard, high)
		offset = offset.lerp(Vector3(-sign * .22, -.26, .79), low)
		offset.y -= .18 * recoil + .62 * down
		var pole := Vector3(sign * (.57 + (0.0 if lead else hook)), -1, -.18)
		_solve(side + "Arm", side + "ForeArm", side + "Hand", shoulder + offset * reach, pole)
		_veteran_wrist(side, sign, jab if lead else hook)

func _veteran_wrist(side: String, sign: float, strike: float) -> void:
	var wrist: int = _bones[side + "Hand"]
	var elbow: int = _bones[side + "ForeArm"]
	var direction := (skeleton.get_bone_global_pose(wrist).origin - skeleton.get_bone_global_pose(elbow).origin).normalized()
	var fist := direction.slerp(Vector3.BACK, .17)
	var dorsal := Vector3(sign, .32 + strike * .68, 0)
	var rest_wrist := skeleton.get_bone_global_rest(wrist)
	var middle := skeleton.get_bone_global_rest(_bones[side + "HandMiddle2"]).origin
	var index := skeleton.get_bone_global_rest(_bones[side + "HandIndex2"]).origin
	var pinky := skeleton.get_bone_global_rest(_bones[side + "HandPinky2"]).origin
	var axis := (middle - rest_wrist.origin).normalized()
	var normal := axis.cross(index - pinky) * -sign
	var neutral := Basis.looking_at(axis, normal)
	var posed := Basis.looking_at(fist, dorsal)
	_global_rotation(wrist, (posed * neutral.inverse() * rest_wrist.basis).get_rotation_quaternion())

func animate_standing(delta: float) -> void:
	if skeleton == null:
		return
	_time += delta
	var shift := sin(_time * 1.65)
	var breath := sin(_time * 2.7)
	_reset_pose(Vector3(.026 * shift, -.008 + .003 * absf(shift), .001) * _pose_scale)
	_solve("LeftLeg", "LeftShin", "LeftFoot", Vector3(.134, .072, .043) * _pose_scale, Vector3(.16, 0, 1))
	_solve("RightLeg", "RightShin", "RightFoot", Vector3(-.137, .072, .001) * _pose_scale, Vector3(-.18, 0, 1))
	_level_feet()
	_turn("Spine1", Vector3.BACK, .030 * shift)
	_turn("Chest", Vector3.UP, .035 * shift)
	_turn("Chest", Vector3.RIGHT, .028 + .009 * breath)
	for side in ["Left", "Right"]:
		var sign := 1.0 if side == "Left" else -1.0
		var wrist := Vector3(.36 * sign + .015 * shift, .92 + .008 * shift * sign, .045 + .012 * shift * sign)
		match fighter_id:
			Heroes.DEFAULT_ID:
				wrist = Vector3(.19, 1.35 + breath * .01, .34) if sign > 0 else Vector3(-.28, 1.08, .23)
			"aster":
				wrist = Vector3(.32, 1.03, .09) if sign > 0 else Vector3(-.16, 1.51 + breath * .01, .28)
			Heroes.DEMON_ID:
				wrist = Vector3(.49 * sign, 1.14 + .05 * sign, .33 + breath * .014)
			Heroes.RED_FIGHTER_ID:
				wrist = Vector3(.24 * sign, 1.36 + .10 * sign + breath * .01, .38)
			Heroes.FROG_ID:
				wrist = Vector3(.39 * sign, 1.21 + .13 * sign, .42)
			Heroes.VETERAN_ID:
				wrist = Vector3(.48 * sign + .01 * shift, .66 + .008 * shift * sign, .14)
		_solve(side + "Arm", side + "ForeArm", side + "Hand", wrist * _pose_scale, Vector3(.54 * sign, .12, -.82))
		var hand: int = _bones[side + "Hand"]
		var elbow: int = _bones[side + "ForeArm"]
		var along := (skeleton.get_bone_global_pose(hand).origin - skeleton.get_bone_global_pose(elbow).origin).normalized() * sign
		var inward := Vector3(-sign, 0, -.30)
		var palm := (inward - along * inward.dot(along)).normalized() * sign
		var hand_rotation := Basis(along, palm.cross(along), palm).get_rotation_quaternion()
		_global_rotation(hand, hand_rotation * _procedural_hand_axes(hand))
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
	var correction := clampf(_rest_feet - _lowest_foot(), -.12 * _pose_scale, .31 * _pose_scale)
	_ground_offset = lerpf(_ground_offset, correction, 1.0 - exp(-delta * 24))
	position.y = _ground_offset * Heroes.model_scale(fighter_id) + (0.0 if fighter_id == Heroes.VETERAN_ID else .024 * _pose_scale)
	if _springs != null:
		_springs.advance(delta)

func reset_springs() -> void:
	if _springs != null:
		_springs.reset()

func moving_limb() -> String:
	var best := ""
	var first := .0
	var second := .0
	for limb: String in _speed:
		var value: float = _speed[limb]
		if value > first:
			second = first
			first = value
			best = limb
		else:
			second = maxf(second, value)
	return best if first > .65 and first > second * 1.32 else ""

func track_limbs(delta: float, active: bool) -> void:
	if not active:
		_limbs.clear()
		_speed.clear()
		return
	for limb: String in ["LeftHand", "RightHand", "LeftFoot", "RightFoot"]:
		var at := joint(limb) - joint("Hips")
		if _limbs.has(limb):
			var speed := at.distance_to(_limbs[limb]) / maxf(.001, delta)
			_speed[limb] = lerpf(_speed.get(limb, 0.0), speed, 1.0 - exp(-delta * 24))
		_limbs[limb] = at

func joint(name: String) -> Vector3:
	return skeleton.to_global(skeleton.get_bone_global_pose(_bones[name]).origin) if skeleton else global_position

func _lowest_foot() -> float:
	return minf(skeleton.get_bone_global_pose(_bones.LeftToeEnd).origin.y, skeleton.get_bone_global_pose(_bones.RightToeEnd).origin.y)

func _build_hand_pose() -> void:
	_closed_hand.clear()
	if fighter_id == Heroes.VETERAN_ID:
		_build_veteran_fists()
		return
	for side: String in ["Left", "Right"]:
		var mirror := 1.0 if side == "Left" else -1.0
		var hand: int = _bones[side + "Hand"]
		var hand_rest := skeleton.get_bone_global_rest(hand).basis.orthonormalized()
		var palm := hand_rest * Basis(_procedural_hand_axes(hand).inverse())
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
		var parent := hand_rest
		for digit in range(1, 4):
			var index: int = _bones[chain + str(digit)]
			var next: int = _bones[chain + (str(digit + 1) if digit < 3 else "End")]
			var rest := parent * _rest[index].basis
			var along := (rest * _rest[next].origin).normalized()
			var target: Vector3 = palm * (THUMB_DIRECTIONS[digit - 1] * Vector3(mirror, -mirror, mirror))
			var folded := Basis(Quaternion(along, target.normalized())) * rest
			_closed_hand[index] = (parent.inverse() * folded).get_rotation_quaternion()
			parent = folded

# Directions in the Veteran's neutral skeleton space. The palm faces -Z.
# Align each segment relative to its already folded parent, keeping its roll.
func _build_veteran_fists() -> void:
	for side: String in ["Left", "Right"]:
		var mirror := 1.0 if side == "Left" else -1.0
		for finger: String in ["Index", "Middle", "Ring", "Pinky", "Thumb"]:
			var chain := side + "Hand" + finger
			var thumb := finger == "Thumb"
			var first := 1 if thumb else 2
			var base := skeleton.get_bone_parent(_bones[chain + str(first)])
			var parent := skeleton.get_bone_global_rest(base).basis.orthonormalized()
			var targets := [Vector3(0, -.69, -.72), Vector3(0, .26, -.97), Vector3(0, .99, .12)]
			if thumb:
				targets = [Vector3(-.6, -.25, -.76), Vector3(.23, -.24, -.94), Vector3(.75, -.52, -.44)]
			for j in 3:
				var index: int = _bones[chain + str(first+j)]
				var child: int = _bones[chain + (str(first+j+1) if j < 2 else "End")]
				var basis := parent * _rest[index].basis.orthonormalized()
				var along := (basis * _rest[child].origin).normalized()
				var target: Vector3 = targets[j] * Vector3(mirror, 1, 1)
				var folded := Basis(Quaternion(along, target.normalized())) * basis
				_closed_hand[index] = (parent.inverse() * folded).get_rotation_quaternion()
				parent = folded

func _procedural_hand_axes(hand: int) -> Quaternion:
	return _soma_corrections[hand][1] if Heroes.is_frog(fighter_id) else Quaternion.IDENTITY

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
