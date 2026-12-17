extends Node3D

const CROWD := preload("res://game/world/grandstand.gd")
const CLOTH := preload("res://game/world/castle.gdshader")
const ROCK := preload("res://game/assets/arena/temple_stone.jpg")
const TIMBER := preload("res://game/assets/arena/temple_timber.jpg")
const PALE := 0
const SLATE := 1
const BRASS := 2
const WOOD := 3
const IRON := 4
const LIGHT := 5
const ROYAL := 6
const RIDGE := 7
const JADE := 8

var _materials: Array[Material] = []
var _shapes: Array[PrimitiveMesh] = []
var _batches := {}
var _rng := RandomNumberGenerator.new()
var _seats: Array[Vector3] = []
var _crowd := CROWD.new()
var _cloth := ShaderMaterial.new()
var _fires: Array[OmniLight3D] = []
var _elapsed := 0.0
var _reaction := 0.0
var _victory := 0.0

func _ready() -> void:
	_rng.seed = 812
	_palette()
	# The playing surface and the breakable lamps belong to Arena.
	_block(Vector3(0,-.59,-12),Vector3(52,.62,32),SLATE)
	_deck_trim()
	_stairs()
	_portal()
	var wash := DirectionalLight3D.new()
	wash.rotation_degrees = Vector3(-35,-32,0)
	wash.light_color = Color("#b0cbff")
	wash.light_energy = .84
	wash.light_cull_mask = 4
	add_child(wash)
	_gate()
	for side: int in [-1,1]:
		_gallery(side)
		_tower(side * 5.55,-13.6,4.7,1.32)
		_tower(side * 12.9,-12.1,6.6,1.75)
		_tower(side * 3.9,-23.6,6.8,1.2)
		_brazier(Vector3(side * 2.22,.12,-5.02),1.0)
		_brazier(Vector3(side * 8.1,-.25,-3.3),1.25)
		_brazier(Vector3(side * 3.18,1.25,-10.89),.82)
		_wing(side)
	_landscape()
	_finish()
	_crowd.name = "Spectators"
	add_child(_crowd)
	_crowd.populate(_seats)
	_seats.clear()

func react(strength: float) -> void:
	_reaction = maxf(_reaction,minf(strength,1.0))

func celebrate() -> void:
	_victory = 1.0
	react(1.0)

func reset_round() -> void:
	_reaction = 0.0
	_victory = 0.0

func advance(delta: float) -> void:
	_elapsed += delta
	_victory = move_toward(_victory,0,delta*.39)
	_reaction = move_toward(_reaction,0,delta*.79)
	_crowd.animate(_elapsed,maxf(_reaction,_victory))
	_cloth.set_shader_parameter("seconds",_elapsed)
	for i in _fires.size():
		var phase := i*7.26 + _elapsed*8.4
		_fires[i].light_energy = 3.3 + .41*sin(phase) + .29*sin(phase*1.72) + _victory*1.6

func _palette() -> void:
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	_shapes.append(box)
	for top: float in [1.0, .55, 0.0, 1.65]:
		var cylinder := CylinderMesh.new()
		cylinder.radial_segments = 16
		cylinder.rings = 0
		cylinder.height = 1
		cylinder.top_radius = top
		cylinder.bottom_radius = 1
		_shapes.append(cylinder)
	var orb := SphereMesh.new()
	orb.radial_segments = 12
	orb.rings = 6
	_shapes.append(orb)
	for tint in ["#d9c4ac","#74677a","#f2ac42","#834136","#29273c","#ffac4a","#153d97","#364968","#21505b"]:
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(tint)
		m.vertex_color_use_as_albedo = true
		m.roughness = .79
		_materials.append(m)
		match _materials.size()-1:
			PALE, SLATE, WOOD:
				m.albedo_color *= 1.95 if _materials.size()-1 == PALE else 1.2
				m.albedo_texture = TIMBER if _materials.size()-1 == WOOD else ROCK
				m.uv1_triplanar = true
				m.uv1_world_triplanar = true
				m.uv1_scale = Vector3.ONE*.74
			BRASS, IRON:
				m.metallic = .58
				m.roughness = .31
			LIGHT:
				m.emission_enabled = true
				m.emission = Color("#ffad49")
				m.emission_energy_multiplier = 3.4
	_cloth.shader = CLOTH

# Each material/primitive pair becomes a single instanced draw.
func _piece(kind: int, p: Vector3, size: Vector3, mat: int, turn := Basis.IDENTITY) -> void:
	var key := Vector2i(kind,mat)
	if not _batches.has(key):
		_batches[key] = []
	_batches[key].append(Transform3D(turn * Basis.from_scale(size),p))

func _block(p: Vector3, dimensions: Vector3, mat: int, angle := 0.0) -> void:
	_piece(0,p,dimensions,mat,Basis(Vector3.BACK,angle))

func _round(p: Vector3, radius: float, height: float, mat: int, kind := 1) -> void:
	_piece(kind,p,Vector3(radius,height,radius),mat)

func _finish() -> void:
	for key: Vector2i in _batches:
		var list: Array = _batches[key]
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.use_colors = true
		batch.mesh = _shapes[key.x]
		batch.instance_count = list.size()
		for i in list.size():
			batch.set_instance_transform(i,list[i])
			var tone := _rng.randf_range(.72,1.05) if key.y in [PALE,SLATE,RIDGE] else 1.0
			batch.set_instance_color(i,Color(tone,tone,tone))
		var group := MultiMeshInstance3D.new()
		group.layers = 4
		group.multimesh = batch
		group.material_override = _materials[key.y]
		add_child(group)
	_batches.clear()

func _stairs() -> void:
	for i in 12:
		var z := -5.44 - i*.42
		var h := .37 + .105*i
		_block(Vector3(0,h*.5-.28,z),Vector3(3.92,h,.44),PALE)
		_block(Vector3(0,h-.27,z),Vector3(1.39,.028,.44),ROYAL)
		_block(Vector3(0,h-.33,z+.224),Vector3(1.39,.11,.015),ROYAL)
		for s: int in [-1,1]:
			_block(Vector3(s*.621,h-.25,z),Vector3(.035,.013,.43),BRASS)
			_block(Vector3(s*2.22,h*.5-.14,z),Vector3(.56,h+.26,.41),SLATE)
			_block(Vector3(s*2.22,h+.016,z),Vector3(.59,.078,.42),PALE)
	_block(Vector3(0,.477,-15.5),Vector3(9,1.53,10.48),SLATE)
	_block(Vector3(0,1.25,-14),Vector3(1.39,.02,7.5),ROYAL)

func _arch(x: float, y: float, z: float, radius: float, thickness: float, depth: float, mat: int) -> void:
	var mid := radius + thickness*.5
	for i in 21:
		var a := PI*(i+.5)/21
		var v := Vector3(cos(a),sin(a),0)
		_block(Vector3(x,y,z)+v*mid,Vector3(thickness,PI*mid/21,depth),mat,a)

func _gate() -> void:
	for s: int in [-1,1]:
		for i in 6:
			_block(Vector3(s*1.59,1.395+i*.30,-12.2),Vector3(.55,.292,1.13),PALE)
		for y: float in [1.4,2.96]:
			_block(Vector3(s*1.59,y,-12.2),Vector3(.73,.2,1.36),SLATE)
			_block(Vector3(s*1.59,y+.105,-12.2),Vector3(.77,.047,1.38),BRASS)
		for row in 9:
			for col in 4:
				_block(Vector3(s*(2.18+col*.682),1.43+row*.36,-12.55),Vector3(.674,.352,.87),PALE)
		_block(Vector3(s*3.2,4.51,-12.5),Vector3(2.85,.21,1.12),SLATE)
		for j in 4:
			_block(Vector3(s*(2.08+j*.73),4.79,-12.5),Vector3(.44,.44,.74),PALE)
		_banner(Vector3(s*3.17,4.35,-11.91),1.32,2.32)
		_round(Vector3(s*1.19,2.91,-15.3),.15,3.38,BRASS)
		_round(Vector3(s*1.19,2.91,-18.3),.15,3.38,BRASS)
	_arch(0,3.05,-12.2,1.31,.55,1.13,PALE)
	_arch(0,3.05,-11.605,1.32,.058,.07,BRASS)
	_arch(0,3.05,-11.605,1.79,.064,.08,BRASS)
	_arch(0,3.05,-15.3,1.05,.26,.45,SLATE)
	# Cast brass crown with sapphire inset on the central keystone.
	_block(Vector3(0,4.67,-11.48),Vector3(1.14,.28,.37),BRASS)
	_block(Vector3(0,4.65,-11.28),Vector3(.92,.10,.045),ROYAL)
	for i in range(-1,2):
		var p := Vector3(i*.43,4.92,-11.45)
		_block(p,Vector3(.235,.55,.31),BRASS,-i*.57)
		_round(p+Vector3(i*.15,.27,0),.195,.19,BRASS,5)
	_block(Vector3(0,4.78,-11.19),Vector3(.21,.21,.08),ROYAL,PI/4)

func _banner(top: Vector3, width: float, height: float) -> void:
	_block(top,Vector3(width+.31,.072,.076),BRASS)
	for s: int in [-1,1]:
		_round(top+Vector3(s*(width*.5+.15),0,0),.16,.16,BRASS,5)
	var fabric := PlaneMesh.new()
	fabric.orientation = PlaneMesh.FACE_Z
	fabric.size = Vector2(width,height)
	fabric.subdivide_width = 23
	fabric.subdivide_depth = 21
	var flag := MeshInstance3D.new()
	flag.layers = 4
	flag.mesh = fabric
	flag.position = top-Vector3.UP*height*.5
	flag.material_override = _cloth
	flag.extra_cull_margin = .5
	add_child(flag)

func _tower(x: float, z: float, h: float, r: float) -> void:
	var center := Vector3(x,0,z)
	_round(center+Vector3.UP*(h*.5-.25),r,h+.5,PALE)
	for y: float in [1.22,h-.49,h-.2]:
		_round(center+Vector3.UP*y,r*1.06,.16,SLATE)
	_round(center+Vector3.UP*h,r*1.15,.22,PALE)
	for i in 12:
		var yaw := Basis(Vector3.UP,i*TAU/12)
		var out := yaw.z
		_piece(0,center+out*r+Vector3.UP*(h+.35),Vector3(.36*r,.49,.27*r),PALE,yaw)
		if i % 2 == 0:
			_piece(0,center+out*r+Vector3.UP*(h-1.28),Vector3(.21,.82,.09),IRON,yaw)
			_piece(0,center+out*(r+.055)+Vector3.UP*(h-1.28),Vector3(.089,.66,.03),LIGHT,yaw)
	_round(center+Vector3.UP*(h+.43),r*.74,.85,SLATE)
	_round(center+Vector3.UP*(h+1.62),r*.97,1.94,ROYAL,3)
	_round(center+Vector3.UP*(h+.68),r,.079,BRASS)
	_round(center+Vector3.UP*(h+2.65),.23,.33,BRASS,5)

func _gallery(s: int) -> void:
	for row in 4:
		var z := -6.68-row*1.04
		var h := .37+row*.43
		_block(Vector3(s*8.01,(h-.28)*.5,z),Vector3(10.82,h+.28,1.05),SLATE)
		_block(Vector3(s*8.01,h,z),Vector3(10.84,.12,1.05),WOOD)
		for j in 13:
			_seats.append(Vector3(s*(3.13+j*.803+row%2*.26),h+.06,z+_rng.randf_range(-.11,.11)))
	for i in 14:
		var x := s*(2.99+i*.78)
		for course in 4:
			_block(Vector3(x,-.1+.312*course,-5.95),Vector3(.767,.302,.44),PALE)
	_block(Vector3(s*8.04,1.02,-5.95),Vector3(11.02,.16,.59),SLATE)
	_block(Vector3(s*8.04,1.29,-5.95),Vector3(11.02,.087,.12),WOOD)
	for j in 15:
		var x := s*(2.63+j*.77)
		_block(Vector3(x,1.20,-5.95),Vector3(.09,.34,.1),BRASS)
		if j%4 == 2:
			_banner(Vector3(x,1.19,-5.51),.83,.81)
	for j in 4:
		var x := s*(6.37+j*1.87)
		_block(Vector3(x,2.1,-12.56),Vector3(1.86,4.76,.81),SLATE)
		_block(Vector3(x,3.54,-12.1),Vector3(1.17,1.88,.18),IRON)
		_arch(x,3.89,-11.99,.56,.18,.27,PALE)
		for d: int in [-1,1]:
			_block(Vector3(x+d*.65,3.13,-11.99),Vector3(.18,1.54,.27),PALE)
			_block(Vector3(x+d*.21,3.44,-11.98),Vector3(.092,1.11,.067),LIGHT)
		_block(Vector3(x,4.65,-12.5),Vector3(1.87,.28,1.31),PALE)

func _wing(s: int) -> void:
	for i in 9:
		var z := -10.0+2.35*i
		_block(Vector3(s*14.15,1.27,z),Vector3(.84,3.1,2.345),SLATE)
		_block(Vector3(s*14.15,2.86,z),Vector3(1.05,.24,2.35),PALE)
		_round(Vector3(s*13.85,1.7,z),.32,4,PALE)
		_round(Vector3(s*13.85,3.73,z),.39,.14,BRASS)
		_round(Vector3(s*13.85,3.98,z),.46,.46,LIGHT,5)
	# Tall standard at the ends of the fighting platform.
	var post := Vector3(s*9.38,0,-3.3)
	_round(post+Vector3.UP*2.35,.094,5.25,WOOD)
	_round(post+Vector3.UP*.13,.43,.8,SLATE,2)
	for y: float in [.53,3.92,4.87]:
		_round(post+Vector3.UP*y,.138,.13,BRASS)
	_round(post+Vector3.UP*5.12,.28,.42,BRASS,5)
	_banner(post+Vector3(-s*.84,4.77,0),1.31,2.13)

func _landscape() -> void:
	for i in 45:
		var a := i*TAU/45
		var distance := _rng.randf_range(38,61)
		var h := _rng.randf_range(7,19)
		var p := Vector3(cos(a)*distance,-5,sin(a)*distance)
		_piece(3,p+Vector3.UP*h*.5,Vector3(10,h,9),RIDGE,Basis(Vector3.BACK,_rng.randf_range(-.35,.35)))
	for i in 105:
		var x := _rng.randf_range(-26,26)
		if absf(x) < 6: continue
		var z := _rng.randf_range(-32,-22)
		var h := _rng.randf_range(2.4,6.45)
		for j in 3:
			_round(Vector3(x,h*(.30+j*.224),z),h*(.265-.044*j),h*.55,JADE,3)

func _brazier(p: Vector3, scale_factor: float) -> void:
	var k := scale_factor
	_round(p+Vector3.UP*.15*k,.42*k,.39*k,SLATE,2)
	_round(p+Vector3.UP*.63*k,.16*k,.76*k,IRON)
	for h: float in [.35,.47,.88,1.02]:
		_round(p+Vector3.UP*h*k,.21*k,.06*k,BRASS)
	_round(p+Vector3.UP*1.17*k,.27*k,.29*k,BRASS,4)
	_round(p+Vector3.UP*1.31*k,.46*k,.081*k,IRON)
	_round(p+Vector3.UP*1.37*k,.44*k,.05*k,BRASS)
	_round(p+Vector3.UP*1.40*k,.365*k,.04*k,LIGHT)
	var lamp := OmniLight3D.new()
	lamp.light_color = Color("#ff8031")
	lamp.omni_range = 4.65*k
	lamp.position = p+Vector3.UP*1.79*k
	add_child(lamp)
	_fires.append(lamp)
	for sparks in [false,true]:
		var particles := CPUParticles3D.new()

		particles.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		particles.emission_sphere_radius = .14*k
		particles.direction = Vector3.UP
		particles.spread = 22 if sparks else 12
		particles.initial_velocity_min = .32*k
		particles.initial_velocity_max = 1.17*k
		particles.gravity = Vector3(.73,1.45,0)*k
		particles.scale_amount_min = .012*k if sparks else .135*k
		particles.scale_amount_max = .037*k if sparks else .36*k
		var gradient := Gradient.new()
		gradient.colors = PackedColorArray([Color(3,1.7,.34),Color(1,.17,.008),Color(.66,.035,.002)])
		gradient.offsets = PackedFloat32Array([0,.52,1])
		particles.color_ramp = gradient
		var taper := Curve.new()
		taper.add_point(Vector2(0,1))
		taper.add_point(Vector2(1,0))
		particles.scale_amount_curve = taper
		var flame := SphereMesh.new()
		flame.radial_segments = 6
		flame.rings = 2
		flame.height = 1.8
		var hot := StandardMaterial3D.new()
		hot.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		hot.vertex_color_use_as_albedo = true
		hot.emission_enabled = true
		hot.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
		hot.emission = Color.WHITE
		hot.emission_energy_multiplier = 3
		flame.material = hot
		particles.mesh = flame
		particles.amount = 22 if sparks else 45
		particles.lifetime = 1.29 if sparks else .57
		particles.preprocess = .54
		particles.position = p+Vector3.UP*1.42*k
		particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(particles)

func _portal() -> void:
	# Planked double doors set back behind the outer arch.
	for i in range(-9,9):
		var x := (i+.5)*.24
		var h := 2.27+sqrt(2.2*2.2-x*x)
		_block(Vector3(x,1.24+h*.5,-19.5),Vector3(.234,h,.28),WOOD)
		for y: float in [1.71,2.1,3.54,4.19]:
			_piece(5,Vector3(x,y,-19.29),Vector3.ONE*.083,BRASS)
	for s: int in [-1,1]:
		_block(Vector3(s*.044,3.44,-19.30),Vector3(.055,4.33,.12),BRASS)
		for y: float in [1.71,2.1,3.54,4.19]:
			_block(Vector3(s*1.1,y,-19.33),Vector3(2.13,.14,.08),IRON)
		_block(Vector3(s*2.65,2.78,-19.57),Vector3(.97,3.1,.68),SLATE)
		_block(Vector3(s*1.9,1.88,-16.9),Vector3(.1,1.3,.1),BRASS)
		_round(Vector3(s*1.9,2.67,-16.9),.29,.57,LIGHT,5)
	_arch(0,3.5,-19.56,2.19,.47,.72,PALE)
	for i in 16:
		var a := i*TAU/16
		_block(Vector3(.64*cos(a),2.85+.64*sin(a),-19.135),Vector3(.27,.073,.06),BRASS,a)
	for i in 3:
		_piece(1,Vector3(0,2.85,-19.22+i*.056),Vector3(.56-i*.105,.081,.56-i*.105),
			BRASS if i != 1 else ROYAL,Basis(Vector3.RIGHT,PI*.5))
	var light := OmniLight3D.new()
	light.position = Vector3(.1,3.35,-17)
	light.light_color = Color("#ff9d49")
	light.light_energy = 5.2
	light.omni_range = 6.6
	add_child(light)

func _deck_trim() -> void:
	var half := float(preload("res://game/combat/rules.gd").DATA.deck_width)*.5
	for s: int in [-1,1]:
		for z: float in [1.34,1.46]:
			_block(Vector3(0,.002,z*s),Vector3(half*2,.004,.021),BRASS)
		_block(Vector3(0,-.12,s*1.541),Vector3(half*2,.19,.012),IRON)
		for y: float in [-.034,-.221]:
			_block(Vector3(0,y,s*1.552),Vector3(half*2,.029,.035),BRASS)
		for i in range(-6,7):
			_block(Vector3(i,-.126,s*1.557),Vector3(.123,.123,.028),BRASS,PI/4)
			_block(Vector3(i,-.126,s*1.575),Vector3(.073,.073,.018),ROYAL,PI/4)
			_piece(0,Vector3(i,.004,1.4*s),Vector3(.1,.004,.1),BRASS,Basis(Vector3.UP,PI/4))
