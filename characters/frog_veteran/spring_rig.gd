extends RefCounted

# Chest-mounted scarf. Keep the two tips free to trail behind the torso.
const CHAINS := [
	["Spring_ScarfLong", 7, 510.0, 29.0, 3.2, .38, .029, 7.0, .0, [0, 1, 2, 3], -1.0],
	["Spring_ScarfShort", 7, 605.0, 32.0, 2.4, .31, .023, 6.0, .0, [0, 1, 2, 3], -1.0],
]
# Capsules in model rest space along the upper back, ribs, belt and shoulder.
const COLLIDERS := [
	["Chest", Vector3(-.21, .89, -.073), Vector3(.20, .89, -.073), .161],
	["Spine2", Vector3(-.17, .741, -.063), Vector3(.16, .741, -.063), .164],
	["Hips", Vector3(-.19, .527, -.06), Vector3(.18, .527, -.06), .159],
	["RightArm", Vector3(-.36, .88, 0), Vector3(-.49, .74, .044), .162],
]

static func is_valid(rig: Skeleton3D) -> bool:
	var count := 77
	for chain: Array in CHAINS:
		var parent := rig.find_bone("Chest")
		for i in range(1, chain[1]+1):
			var bone := rig.find_bone(chain[0] + "_%02d" % i)
			if parent < 0 or bone < 0 or rig.get_bone_parent(bone) != parent:
				return false
			if rig.get_bone_rest(bone).origin.length_squared() < .000001:
				return false
			parent = bone
			count += 1
	for capsule: Array in COLLIDERS:
		if rig.find_bone(capsule[0]) < 0:
			return false
	return rig.get_bone_count() == count
