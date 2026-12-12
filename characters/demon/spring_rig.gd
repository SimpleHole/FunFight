extends RefCounted

# Name, number of bones (including tip), stiffness, damping, gravity, inertia,
# radius, angular limit in degrees, idle force, collider indices, optional panel side.
const CHAINS := [
	["Spring_Tail", 11, 265.0, 12.0, 1.65, .78, .022, 15.0, 2.0, [0, 1, 2, 3, 4, 5, 6]],
	["Spring_HairBackRight", 4, 205.0, 13.0, 2.8, .74, .012, 22.0, 0.0, [7, 8, 9, 10, 11, 12]],
	["Spring_HairBackCenter", 4, 205.0, 13.0, 2.9, .74, .012, 22.0, 0.0, [7, 8, 9, 10, 11, 12]],
	["Spring_HairBackLeft", 4, 205.0, 13.0, 2.8, .74, .012, 22.0, 0.0, [7, 8, 9, 10, 11, 12]],
	["Spring_HairRight", 4, 220.0, 14.0, 2.3, .76, .009, 25.0, 0.0, [7, 8, 9, 10, 12]],
	["Spring_HairLeft", 4, 220.0, 14.0, 2.3, .76, .009, 25.0, 0.0, [7, 8, 9, 10, 11]],
	["Spring_ClothFrontRight", 4, 166.0, 15.0, 5.5, .70, .020, 38.0, 0.0, [0, 1, 2, 3, 4, 5, 6], 1],
	["Spring_ClothFrontCenter", 4, 172.0, 15.0, 5.5, .72, .019, 39.0, 0.0, [0, 1, 2, 3, 4, 5, 6], 1],
	["Spring_ClothFrontLeft", 4, 166.0, 15.0, 5.5, .70, .020, 38.0, 0.0, [0, 1, 2, 3, 4, 5, 6], 1],
	["Spring_ClothBackRight", 4, 152.0, 15.0, 4.7, .74, .021, 40.0, 0.0, [0, 1, 2, 3, 4, 5, 6], -1],
	["Spring_ClothBackCenter", 4, 155.0, 15.0, 4.7, .74, .019, 38.0, 0.0, [0, 1, 2, 3, 4, 5, 6], -1],
	["Spring_ClothBackLeft", 4, 152.0, 15.0, 4.7, .74, .021, 40.0, 0.0, [0, 1, 2, 3, 4, 5, 6], -1],
]

# Capsule endpoints are in skeleton rest space. Equal endpoints form a sphere.
const COLLIDERS := [
	["Hips", Vector3(-.087, .99, -.007), Vector3(.087, .99, -.007), .125],
	["LeftLeg", Vector3(.106, .87, .018), Vector3(.106, .49, .031), .087],
	["RightLeg", Vector3(-.106, .87, .018), Vector3(-.106, .49, .031), .087],
	["LeftShin", Vector3(.103, .51, .027), Vector3(.103, .15, .025), .069],
	["RightShin", Vector3(-.103, .51, .027), Vector3(-.103, .15, .025), .069],
	["LeftFoot", Vector3(.104, .094, .018), Vector3(.104, .062, .135), .065],
	["RightFoot", Vector3(-.104, .094, .018), Vector3(-.104, .062, .135), .065],
	["Head", Vector3(0, 1.667, .041), Vector3(0, 1.735, .047), .086],
	["Head", Vector3(.078, 1.737, .055), Vector3(.152, 1.822, .012), .048],
	["Head", Vector3(-.078, 1.737, .055), Vector3(-.152, 1.822, .012), .048],
	["Neck1", Vector3(0, 1.48, .002), Vector3(0, 1.58, .029), .077],
	["LeftArm", Vector3(.152, 1.458, -.007), Vector3(.236, 1.458, -.007), .098],
	["RightArm", Vector3(-.152, 1.458, -.007), Vector3(-.236, 1.458, -.007), .098],
]

static func is_valid(rig: Skeleton3D) -> bool:
	var found := 0
	for chain: Array in CHAINS:
		var previous := -1
		for i in range(1, chain[1] + 1):
			var bone := rig.find_bone(chain[0] + "_%02d" % i)
			if bone < 0:
				return false
			var parent := rig.get_bone_parent(bone)
			if i == 1:
				var anchor := "Head" if chain[0].begins_with("Spring_Hair") else "Hips"
				if parent != rig.find_bone(anchor):
					return false
			elif parent != previous or rig.get_bone_rest(bone).origin.length_squared() < .000001:
				return false
			previous = bone
			found += 1
	for collider: Array in COLLIDERS:
		if rig.find_bone(collider[0]) < 0:
			return false
	return rig.get_bone_count() == 77 + found
