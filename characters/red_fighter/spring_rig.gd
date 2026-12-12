extends RefCounted

# Name, bone count with tip, stiffness, damping, gravity, inertia,
# radius, angular limit in degrees, idle force, collider indices.
const CHAINS := [
	["Spring_ChestLeft", 2, 420.0, 18.0, 0.0, .42, 0.0, 7.0, 0.0, []],
	["Spring_ChestRight", 2, 420.0, 18.0, 0.0, .42, 0.0, 7.0, 0.0, []],
]
const COLLIDERS := []

static func is_valid(rig: Skeleton3D) -> bool:
	var chest := rig.find_bone("Chest")
	if chest < 0 or rig.get_bone_count() != 77 + CHAINS.size() * 2:
		return false
	for chain: Array in CHAINS:
		var spring := rig.find_bone(chain[0] + "_01")
		var tip := rig.find_bone(chain[0] + "_02")
		if spring < 0 or tip < 0 or rig.get_bone_parent(spring) != chest \
				or rig.get_bone_parent(tip) != spring or rig.get_bone_rest(tip).origin.length_squared() < .000001:
			return false
	return true
