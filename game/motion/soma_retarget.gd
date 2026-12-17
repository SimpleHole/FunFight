extends RefCounted

const PRIMARY_CHILD := {
	&"Chest": &"Neck1",
	&"Head": &"HeadEnd",
	&"LeftHand": &"LeftHandMiddle2",
	&"RightHand": &"RightHandMiddle2",
}

# Neutral SOMA joint frames for existing GEM-X clips. Keep independent of
# the selected fighter and of the combat stance stored in the Atlas wrapper.
const SOURCE_AXES := {
	&"Hips": Quaternion(0.5095682144, 0.4902449846, 0.5095683336, -0.4902451336),
	&"LeftLeg": Quaternion(0.7071067691, 0.0000001272, -0.7071067691, 0.0000003495),
	&"LeftShin": Quaternion(0.7071068287, 0.0000000088, -0.7071067095, 0.0000002317),
	&"LeftFoot": Quaternion(-0.7071067691, 0.0000000714, 0.7071067691, 0.0000000761),
	&"LeftToeBase": Quaternion(0.7070800662, -0.0061477488, -0.7070795894, -0.0061936551),
	&"LeftToeEnd": Quaternion(-0.7071067691, -0.0000228972, 0.7071067691, 0.0000230025),
	&"RightLeg": Quaternion(-0.0000001155, 0.7071067691, 0.0000003368, 0.7071067691),
	&"RightShin": Quaternion(-0.0000000096, 0.7071067691, 0.0000002309, 0.7071067691),
	&"RightFoot": Quaternion(0.0000000317, 0.7071067691, -0.0000000525, 0.7071067691),
	&"RightToeBase": Quaternion(0.0061936178, 0.7070795894, -0.0061477250, 0.7070800662),
	&"RightToeEnd": Quaternion(0.0000230339, 0.7071067691, 0.0000228442, 0.7071067691),
	&"Spine1": Quaternion(-0.0000003108, -0.7071067691, -0.0000005703, 0.7071067691),
	&"Spine2": Quaternion(0.0000001273, -0.7071067691, -0.0000001326, 0.7071067691),
	&"Chest": Quaternion(0.0000002222, -0.7071068287, -0.0000000333, 0.7071067095),
	&"LeftShoulder": Quaternion(-0.0158137344, -0.7069299221, 0.0158137362, 0.7069299221),
	&"LeftArm": Quaternion(-0.0148381377, -0.7069510221, 0.0148382746, 0.7069511414),
	&"LeftForeArm": Quaternion(-0.0148380622, -0.7069512010, 0.0148383519, 0.7069509625),
	&"LeftHand": Quaternion(0.4035255015, -0.5806621313, -0.4035238028, 0.5806609988),
	&"LeftHandIndex1": Quaternion(0.4106535017, -0.5756438375, -0.4106505811, 0.5756422877),
	&"LeftHandIndex2": Quaternion(0.4512294531, -0.5444189310, -0.4512296319, 0.5444188714),
	&"LeftHandIndex3": Quaternion(0.4512295425, -0.5444188714, -0.4512295425, 0.5444189310),
	&"LeftHandIndex4": Quaternion(0.4618030488, -0.5354803205, -0.4618019760, 0.5354788899),
	&"LeftHandIndexEnd": Quaternion(0.4618030488, -0.5354803205, -0.4618019164, 0.5354788899),
	&"LeftHandMiddle1": Quaternion(0.4204930663, -0.5684961081, -0.4204916060, 0.5684933066),
	&"LeftHandMiddle2": Quaternion(0.4512306750, -0.5444203019, -0.4512284696, 0.5444174409),
	&"LeftHandMiddle3": Quaternion(0.4512303770, -0.5444199443, -0.4512286484, 0.5444177985),
	&"LeftHandMiddle4": Quaternion(0.4667415321, -0.5311799645, -0.4667412639, 0.5311805606),
	&"LeftHandMiddleEnd": Quaternion(0.4667417407, -0.5311800838, -0.4667411447, 0.5311804414),
	&"LeftHandPinky1": Quaternion(0.4352326393, -0.5572893023, -0.4352337122, 0.5572906137),
	&"LeftHandPinky2": Quaternion(0.4512295127, -0.5444188714, -0.4512295127, 0.5444189310),
	&"LeftHandPinky3": Quaternion(0.4512295127, -0.5444189310, -0.4512296021, 0.5444188714),
	&"LeftHandPinky4": Quaternion(0.4595867097, -0.5373812914, -0.4595883191, 0.5373826027),
	&"LeftHandPinkyEnd": Quaternion(0.4595866501, -0.5373812914, -0.4595883489, 0.5373826027),
	&"LeftHandRing1": Quaternion(0.4250355065, -0.5651070476, -0.4250352085, 0.5651052594),
	&"LeftHandRing2": Quaternion(0.4512294829, -0.5444188118, -0.4512295723, 0.5444189310),
	&"LeftHandRing3": Quaternion(0.4512294531, -0.5444188118, -0.4512295723, 0.5444189310),
	&"LeftHandRing4": Quaternion(0.4460513890, -0.5486683846, -0.4460529387, 0.5486692786),
	&"LeftHandRingEnd": Quaternion(0.4460513890, -0.5486683846, -0.4460529387, 0.5486692786),
	&"LeftHandThumb1": Quaternion(0.0937848240, -0.7008607984, -0.0937823281, 0.7008590698),
	&"LeftHandThumb2": Quaternion(-0.0658949539, -0.7040297389, 0.0658947825, 0.7040297389),
	&"LeftHandThumb3": Quaternion(-0.0658948943, -0.7040297389, 0.0658948123, 0.7040297389),
	&"LeftHandThumbEnd": Quaternion(-0.0658948943, -0.7040297389, 0.0658948123, 0.7040297389),
	&"Neck1": Quaternion(0.0000002688, -0.7071068883, 0.0000000684, 0.7071066499),
	&"Neck2": Quaternion(-0.0000005672, -0.7071070075, -0.0000007815, 0.7071065307),
	&"Head": Quaternion(0.0000004028, -0.7071072459, -0.0000002500, 0.7071062922),
	&"HeadEnd": Quaternion(0.0000002139, -0.7071067691, -0.0000000612, 0.7071067691),
	&"Jaw": Quaternion(0.0000004054, -0.7071077228, -0.0000002473, 0.7071058154),
	&"LeftEye": Quaternion(-0.0886855572, -0.7042894363, -0.0418741368, 0.7031058073),
	&"RightEye": Quaternion(-0.0418735780, -0.7031077743, -0.0886860192, 0.7042875290),
	&"RightShoulder": Quaternion(0.7069301605, 0.0158137549, 0.7069296837, 0.0158137009),
	&"RightArm": Quaternion(0.7069507241, 0.0148381498, 0.7069514394, 0.0148382895),
	&"RightForeArm": Quaternion(0.7069510221, 0.0148381041, 0.7069511414, 0.0148383379),
	&"RightHand": Quaternion(0.4035207331, 0.5806642175, 0.4035208225, 0.5806643963),
	&"RightHandIndex1": Quaternion(0.4106345773, 0.5756545067, 0.4106360078, 0.5756554604),
	&"RightHandIndex2": Quaternion(0.4512257874, 0.5444219708, 0.4512259960, 0.5444218516),
	&"RightHandIndex3": Quaternion(0.4512258470, 0.5444219112, 0.4512259364, 0.5444219112),
	&"RightHandIndex4": Quaternion(0.4617980123, 0.5354816318, 0.4617997110, 0.5354839563),
	&"RightHandIndexEnd": Quaternion(0.4617980421, 0.5354816914, 0.4617997706, 0.5354838967),
	&"RightHandMiddle1": Quaternion(0.4204895496, 0.5684955120, 0.4204916060, 0.5684965253),
	&"RightHandMiddle2": Quaternion(0.4512258768, 0.5444219112, 0.4512259066, 0.5444219112),
	&"RightHandMiddle3": Quaternion(0.4512258768, 0.5444219112, 0.4512259066, 0.5444219112),
	&"RightHandMiddle4": Quaternion(0.4667410851, 0.5311828256, 0.4667383432, 0.5311806798),
	&"RightHandMiddleEnd": Quaternion(0.4667410254, 0.5311828256, 0.4667383432, 0.5311806798),
	&"RightHandPinky1": Quaternion(0.4352313280, 0.5572901964, 0.4352308214, 0.5572929382),
	&"RightHandPinky2": Quaternion(0.4512259364, 0.5444218516, 0.4512257874, 0.5444219708),
	&"RightHandPinky3": Quaternion(0.4512259066, 0.5444219112, 0.4512259066, 0.5444219112),
	&"RightHandPinky4": Quaternion(0.4595768154, 0.5373883843, 0.4595791698, 0.5373917222),
	&"RightHandPinkyEnd": Quaternion(0.4595767856, 0.5373883843, 0.4595791698, 0.5373917222),
	&"RightHandRing1": Quaternion(0.4250312448, 0.5651080012, 0.4250316918, 0.5651101470),
	&"RightHandRing2": Quaternion(0.4512258172, 0.5444219112, 0.4512259364, 0.5444219112),
	&"RightHandRing3": Quaternion(0.4512258470, 0.5444218516, 0.4512258768, 0.5444219708),
	&"RightHandRing4": Quaternion(0.4460546672, 0.5486704111, 0.4460505545, 0.5486665368),
	&"RightHandRingEnd": Quaternion(0.4460546672, 0.5486704111, 0.4460505843, 0.5486664772),
	&"RightHandThumb1": Quaternion(0.0937662050, 0.7008622885, 0.0937661529, 0.7008622289),
	&"RightHandThumb2": Quaternion(-0.0658996180, 0.7040292621, -0.0658995211, 0.7040293217),
	&"RightHandThumb3": Quaternion(-0.0658983216, 0.7040295005, -0.0659008399, 0.7040290833),
	&"RightHandThumbEnd": Quaternion(-0.0658983216, 0.7040295005, -0.0659008399, 0.7040290833),
}

static func for_skeleton(target: Skeleton3D) -> Dictionary:
	var target_axes := _anatomical_axes(target)
	var to_source: Dictionary[int, Quaternion] = {}
	for i in target.get_bone_count():
		var name := target.get_bone_name(i)
		if SOURCE_AXES.has(name):
			to_source[i] = (SOURCE_AXES[name] as Quaternion) * (target_axes[name] as Quaternion).inverse()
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
