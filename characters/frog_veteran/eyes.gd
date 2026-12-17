extends RefCounted

var _lids: MeshInstance3D
var _narrow: int
var _blink: int
var _eyes: Array[int]
var _rig: Skeleton3D
var _rng := RandomNumberGenerator.new()
var _next_blink := 1.65
var _next_look := .78
var _target := Vector2.ZERO
var _look := Vector2.ZERO

func _init(model: Node3D, rig: Skeleton3D) -> void:
	_rig = rig
	_eyes = [rig.find_bone("LeftEye"), rig.find_bone("RightEye")]
	_rng.randomize()
	_next_blink += _rng.randf_range(-.3, .3)
	for part: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if part.get_blend_shape_count() == 0:
			continue
		_narrow = part.find_blend_shape_by_name("Narrow")
		_blink = part.find_blend_shape_by_name("Blink")
		if _narrow >= 0 and _blink >= 0:
			_lids = part
			break

func advance(delta: float, defeated: bool) -> void:
	if _lids == null:
		return
	_next_blink -= delta
	if _next_blink < -.22:
		_next_blink = _rng.randf_range(2.15, 4.65)
	var t := -_next_blink
	var closure := smoothstep(0.0, .073, t) * (1.0 - smoothstep(.102, .215, t))
	if defeated:
		closure = 1.0
	_lids.set_blend_shape_value(_narrow, 1.0 - absf(2.0 * closure - 1.0))
	_lids.set_blend_shape_value(_blink, maxf(0.0, 2.0 * closure - 1.0))

	_next_look -= delta
	if _next_look <= 0.0:
		if _target == Vector2.ZERO:
			_target = Vector2(_rng.randf_range(.063, .105) * (-1 if _rng.randi() % 2 else 1), _rng.randf_range(-.038, .034))
			_next_look = _rng.randf_range(.38, .85)
		else:
			_target = Vector2.ZERO
			_next_look = _rng.randf_range(.84, 2.3)
	_look = _look.lerp(_target, 1.0 - exp(-delta * 27.0))
	# Rotate only the iris assemblies in head space. Both eyes share a target.
	var gaze := Quaternion(Vector3.UP, _look.x) * Quaternion(Vector3.RIGHT, _look.y)
	for eye in _eyes:
		_rig.set_bone_pose_rotation(eye, gaze * _rig.get_bone_rest(eye).basis.get_rotation_quaternion())
