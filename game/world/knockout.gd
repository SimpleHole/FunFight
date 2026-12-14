extends Node3D

# World-space bodies drive the visual skeleton only. The combat roots, wall
# colliders and server positions stay on their original layer.
const Fighter = preload("res://game/world/fighter_visual.gd")
const FLOOR := 2
const LIMB := 4
var fighter: Fighter
var rig: Skeleton3D
var bodies: Dictionary[String, RigidBody3D] = {}
var _offsets := {}
var _pose := {}
var _velocities := {}
var elapsed := 0.0
var paused := false

func launch(target: Fighter, direction: float, command: int) -> void:
	fighter = target
	rig = target.skeleton
	var scale_factor := clampf(target.joint("Hips").distance_to(target.joint("Chest")) / .20, .55, 1.3)
	_segment("Hips", "Chest", "", .145 * scale_factor, 10, 0)
	_segment("Chest", "Neck1", "Hips", .166 * scale_factor, 14, 26)
	_segment("Neck1", "HeadEnd", "Chest", .112 * scale_factor, 5, 38)
	for side in ["Left", "Right"]:
		_segment(side + "Leg", side + "Shin", "Hips", .087 * scale_factor, 7, 62)
		_segment(side + "Shin", side + "Foot", side + "Leg", .066 * scale_factor, 4, 47)
		_segment(side + "Foot", side + "ToeEnd", side + "Shin", .052 * scale_factor, 1.3, 26)
		_segment(side + "Arm", side + "ForeArm", "Chest", .062 * scale_factor, 3, 83)
		_segment(side + "ForeArm", side + "Hand", side + "Arm", .056 * scale_factor, 2, 63)
	var low := command == 5
	var speed := 3.55 if command in [4, 6, 7] else (1.95 if command == 0 else 2.65)
	var axis := Vector3(direction, 0, -.065).normalized()
	var impact := target.joint("LeftShin" if low else "Chest")
	for body: RigidBody3D in bodies.values():
		var distance := body.global_position.distance_to(impact)
		body.linear_velocity = axis * speed * (.47 + .84 * exp(-distance * 2.6))
		body.linear_velocity.y = .38 if low else .88
		body.angular_velocity = Vector3(.12, .35, direction * (2.4 if low else -2.15))

func _segment(bone: String, tip: String, parent: String, radius: float, mass_kg: float, limit: float) -> void:
	var index := rig.find_bone(bone)
	var start := fighter.joint(bone)
	var end := fighter.joint(tip)
	var axis := (end - start).normalized()
	var body := RigidBody3D.new()
	body.collision_layer = LIMB
	body.collision_mask = FLOOR
	body.mass = mass_kg
	body.angular_damp = 1.45
	body.linear_damp = .28
	body.continuous_cd = true
	body.name = bone
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = radius
	capsule.height = maxf(radius * 2.05, start.distance_to(end) + radius * .74)
	shape.shape = capsule
	body.add_child(shape)
	add_child(body)
	body.global_transform = Transform3D(Basis(Quaternion(Vector3.UP, axis)), (start + end) * .5)
	bodies[bone] = body
	_pose[index] = rig.get_bone_pose(index)
	_offsets[bone] = body.global_transform.affine_inverse() * rig.global_transform * rig.get_bone_global_pose(index)
	if parent.is_empty():
		return
	var joint := ConeTwistJoint3D.new()
	add_child(joint)
	joint.global_transform = Transform3D(Basis(Quaternion(Vector3.BACK, axis)), start)
	joint.set_param(ConeTwistJoint3D.PARAM_SWING_SPAN, deg_to_rad(limit))
	joint.set_param(ConeTwistJoint3D.PARAM_TWIST_SPAN, deg_to_rad(limit * .45))
	joint.node_a = joint.get_path_to(bodies[parent])
	joint.node_b = joint.get_path_to(body)

func _process(delta: float) -> void:
	if paused or not is_instance_valid(rig):
		return
	elapsed += delta
	var local := rig.global_transform.affine_inverse()
	# Parent before child. Preserve bone lengths, including intermediary spine bones.
	for bone: String in bodies:
		var index := rig.find_bone(bone)
		var pose: Transform3D = local * bodies[bone].global_transform * _offsets[bone]
		var parent := rig.get_bone_parent(index)
		if parent >= 0:
			pose = rig.get_bone_global_pose(parent).affine_inverse() * pose
		else:
			rig.set_bone_pose_position(index, pose.origin)
		rig.set_bone_pose_rotation(index, pose.basis.orthonormalized().get_rotation_quaternion())

func set_paused(value: bool) -> void:
	if value == paused:
		return
	paused = value
	for body: RigidBody3D in bodies.values():
		if value:
			_velocities[body] = [body.linear_velocity, body.angular_velocity]
			body.freeze = true
		else:
			body.freeze = false
			body.linear_velocity = _velocities[body][0]
			body.angular_velocity = _velocities[body][1]
	if not value:
		_velocities.clear()

func restore() -> void:
	if is_instance_valid(rig):
		for index: int in _pose:
			rig.set_bone_pose(index, _pose[index])
		fighter.recoil = 0
		fighter.knocked_out = 0
		fighter.reset_springs()
	set_process(false)
	queue_free()
