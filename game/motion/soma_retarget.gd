extends RefCounted

const Heroes = preload("res://game/data/hero_models.gd")
const PRIMARY_CHILD := {
	&"Chest": &"Neck1",
	&"Head": &"HeadEnd",
	&"LeftHand": &"LeftHandMiddle2",
	&"RightHand": &"RightHandMiddle2",
}

static var _source_axes: Dictionary = {}

# GEM-X keys use SOMA's local axes. Eclipse is the game's neutral SOMA
# reference. The Atlas GLB wrapper is posed in a stance, so comparing its
# stored rest rotations directly would transfer that stance into every key.
static func for_skeleton(target: Skeleton3D) -> Dictionary:
	if _source_axes.is_empty():
		var scene := load(Heroes.DEFAULT_PATH) as PackedScene
		var model := scene.instantiate()
		_source_axes = _anatomical_axes(Heroes.find_skeleton(model))
		model.free()
	var target_axes := _anatomical_axes(target)
	var to_source: Dictionary[int, Quaternion] = {}
	for i in target.get_bone_count():
		var name := target.get_bone_name(i)
		if _source_axes.has(name):
			to_source[i] = (_source_axes[name] as Quaternion) * (target_axes[name] as Quaternion).inverse()
	var corrections := {}
	for i in to_source:
		var parent := target.get_bone_parent(i)
		var from_source: Quaternion = to_source[parent].inverse() if to_source.has(parent) else Quaternion.IDENTITY
		corrections[i] = [from_source, to_source[i]]
	return corrections

# For each joint, express its anatomical frame in the rig's actual bone axes.
# Segment directions account for different neutral poses, including arms down
# versus outstretched. A second direction stabilizes axial twist.
static func _anatomical_axes(rig: Skeleton3D) -> Dictionary:
	var across := _rest_position(rig, &"LeftLeg") - _rest_position(rig, &"RightLeg")
	var up := (_rest_position(rig, &"Chest") - _rest_position(rig, &"Hips")).normalized()
	var forward := across.cross(up).normalized()
	var pelvis := Basis(up.cross(forward), up, forward)
	var palm_normals := {}
	for side: String in ["Left", "Right"]:
		var wrist := _rest_position(rig, side + "Hand")
		var fingers := _rest_position(rig, side + "HandMiddle2") - wrist
		var palm_across := _rest_position(rig, side + "HandIndex2") - _rest_position(rig, side + "HandPinky2")
		palm_normals[side] = fingers.cross(palm_across).normalized()
	var frames: Array[Basis] = []
	frames.resize(rig.get_bone_count())
	var axes := {}
	for i in rig.get_bone_count():
		var name := rig.get_bone_name(i)
		var rest := rig.get_bone_global_rest(i)
		var parent := rig.get_bone_parent(i)
		var frame := frames[parent] if parent >= 0 else pelvis
		var children := rig.get_bone_children(i)
		var child := rig.find_bone(PRIMARY_CHILD[name]) if PRIMARY_CHILD.has(name) else -1
		if child < 0 and name != &"Hips":
			for index in children:
				if rig.get_bone_name(index).begins_with("Spring_"):
					continue
				if child >= 0:
					child = -1
					break
				child = index
		if child >= 0:
			var direction := (rig.get_bone_global_rest(child).origin - rest.origin).normalized()
			var normal := forward
			if "Hand" in name:
				normal = palm_normals["Left" if name.begins_with("Left") else "Right"]
			elif name.ends_with("Foot") or name.ends_with("ToeBase"):
				normal = up
			if absf(direction.dot(normal)) > .98:
				normal = frame.x
			if direction.length_squared() > .99 and direction.cross(normal).length_squared() > .001:
				frame = Basis.looking_at(direction, normal)
		frames[i] = frame
		axes[name] = (rest.basis.orthonormalized().inverse() * frame).get_rotation_quaternion()
	return axes

static func _rest_position(rig: Skeleton3D, name: StringName) -> Vector3:
	return rig.get_bone_global_rest(rig.find_bone(name)).origin
