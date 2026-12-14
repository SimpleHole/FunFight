extends RefCounted

# Five moving sections and a terminal joint on each ribbon.
const CHAINS := [
	["Spring_ScarfHigh", 6, 340.0, 17.0, .68, .58, .028, 11.0, .98, [0, 1, 2]],
	["Spring_ScarfLow", 6, 290.0, 16.0, .77, .64, .024, 13.0, .69, [0, 1, 2]],
]
const COLLIDERS := [
	["Head", Vector3(0, .674, .042), Vector3(0, .74, .026), .126],
	["RightArm", Vector3(-.137, .544, -.003), Vector3(-.203, .428, .006), .061],
	["Chest", Vector3(0, .485, 0), Vector3(0, .565, 0), .107],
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
