extends MultiMeshInstance3D

const CROWD := preload("res://game/world/grandstand.gdshader")
const ROBE := Color(0,0,1)
const SKIN := Color(.61,.32,.18)
const HAIR := Color(.038,.021,.029)
const GOLD := Color(.87,.41,.075)
const PALETTE := [Color("#1649ac"),Color("#bb2822"),Color("#d08c29"),Color("#215c63"),Color("#702d58")]
var _surface := SurfaceTool.new()
var _cloth := ShaderMaterial.new()

func populate(seats: Array[Vector3]) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 72
	_cloth.shader = CROWD
	material_override = _cloth
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_custom_data = true
	batch.mesh = _spectator()
	batch.instance_count = seats.size()
	for i in seats.size():
		var p := seats[i]
		var yaw := -atan2(p.x, -p.z) * .63 + rng.randf_range(-.24,.24)
		var basis := Basis(Vector3.UP, yaw).scaled(Vector3.ONE * rng.randf_range(.85,1.03))
		batch.set_instance_transform(i, Transform3D(basis,p))
		var dye: Color = PALETTE[rng.randi_range(0,PALETTE.size()-1)].srgb_to_linear()
		batch.set_instance_custom_data(i,Color(rng.randf(),dye.r,dye.g,dye.b))
	multimesh = batch

func animate(seconds: float, cheer: float) -> void:
	_cloth.set_shader_parameter("seconds",seconds)
	_cloth.set_shader_parameter("cheer",cheer)

func _spectator() -> ArrayMesh:
	_surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	_round(Vector3(0,.71,0),Vector3(.25,.51,.17),ROBE)
	_round(Vector3(0,.75,0),Vector3(.26,.043,.19),GOLD)
	_round(Vector3(0,1.13,0),Vector3(.18,.056,.16),HAIR)
	_round(Vector3(0,1.33,0),Vector3(.18,.218,.173),SKIN)
	_round(Vector3(0,1.42,-.036),Vector3(.201,.182,.194),HAIR)
	_round(Vector3(0,1.56,-.075),Vector3(.089,.112,.09),HAIR)
	_round(Vector3(0,1.444,0),Vector3(.205,.033,.195),ROBE)
	_round(Vector3(0,1.249,.14),Vector3(.046,.012,.02),HAIR)
	_round(Vector3(0,1.299,.17),Vector3(.023,.037,.026),SKIN)
	_round(Vector3(0,1.04,.138),Vector3(.046,.058,.02),GOLD)
	for s: int in [-1,1]:
		_round(Vector3(s*.183,1.08,0),Vector3(.109,.095,.15),HAIR)
		_round(Vector3(s*.183,1.06,0),Vector3(.117,.038,.16),GOLD)
		_round(Vector3(s*.066,1.33,.16),Vector3(.03,.017,.016),HAIR)
		_round(Vector3(s*.12,.3,0),Vector3(.104,.31,.123),HAIR)
		_round(Vector3(s*.32,.94,0),Vector3(.10,.255,.112),ROBE, s*.55)
		_round(Vector3(s*.43,.78,0),Vector3(.091,.056,.095),GOLD,s*.55)
		_round(Vector3(s*.475,.71,0),Vector3(.078,.093,.074),SKIN,s*.55)
	_surface.index()
	return _surface.commit()

func _round(center: Vector3, radii: Vector3, color: Color, angle := 0.0) -> void:
	var shape := SphereMesh.new()
	shape.radial_segments = 8
	shape.rings = 4
	var data := shape.get_mesh_arrays()
	var points: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = data[Mesh.ARRAY_NORMAL]
	var turn := Basis(Vector3.BACK,angle)
	color.a = 0 if angle != 0 else 1
	_surface.set_color(color)
	for i in data[Mesh.ARRAY_INDEX]:
		_surface.set_normal(turn * (normals[i]/radii).normalized())
		_surface.add_vertex(center + turn * (points[i] * 2.0 * radii))
