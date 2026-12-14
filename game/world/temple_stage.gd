extends Node3D

const LEAVES := preload("res://game/assets/arena/maple_canopy.png")
const LACQUER := preload("res://game/assets/arena/temple_lacquer.jpg")
const TIMBER := preload("res://game/assets/arena/temple_timber.jpg")
const CERAMIC := preload("res://game/assets/arena/temple_ceramic.jpg")
const STONE := preload("res://game/assets/arena/temple_stone.jpg")
const VALLEY := preload("res://game/assets/arena/temple_valley.jpg")
const SLABS := preload("res://game/world/courtyard_stone.gdshader")
const SHOJI := preload("res://game/world/shoji_paper.gdshader")

var _outdoors := Node3D.new()
var _hall := Node3D.new()
var _plinth := Node3D.new()
var _rng := RandomNumberGenerator.new()
var _clock := 0.0
var _branches: Array[Node3D] = []
var _pendulums: Array[Node3D] = []
var _lamp_lights: Array[OmniLight3D] = []
var _leaf_tips: Array[MeshInstance3D] = []
var _wood: Material
var _red: Material
var _tile: Material
var _stone: Material
var _bark: Material
var _slabs: ShaderMaterial
var _dark_shoji: ShaderMaterial
var _lit_shoji: ShaderMaterial
var _paper_light: Material
var _gold: Material
var _foliage: StandardMaterial3D
var _boxes: Dictionary = {}

func _ready() -> void:
	_rng.seed = 309
	_outdoors.name = "Courtyard"
	_hall.name = "TempleHall"
	_plinth.name = "DisplayPlatform"
	add_child(_outdoors)
	add_child(_hall)
	_make_materials()
	_build_courtyard()
	_build_hall()
	set_view("menu")

func set_view(mode: String) -> void:
	var indoor := mode in ["menu", "preview", "gallery"]
	_hall.visible = indoor
	_outdoors.visible = not indoor
	_plinth.visible = mode == "home"

func _process(delta: float) -> void:
	_clock += delta
	var wind := 0.55 + sin(_clock * .43) * .24 + sin(_clock * .89 - .7) * .19
	for branch in _branches:
		if branch.is_visible_in_tree():
			var phase: float = branch.get_meta("phase")
			branch.rotation.z = wind * (.042 * sin(_clock * 1.38 + phase) + .018 * sin(_clock * 2.8 - phase))
			branch.rotation.y = wind * .037 * sin(_clock * 1.08 + phase)
	for foliage in _leaf_tips:
		if foliage.is_visible_in_tree():
			var rest: Vector2 = foliage.get_meta("rest_angles")
			var phase: float = foliage.get_meta("phase")
			foliage.rotation.x = rest.x + wind * .085 * sin(_clock * 4.32 + phase)
			foliage.rotation.z = rest.y + wind * .052 * sin(_clock * 3.12 - phase)
	for i in _pendulums.size():
		var pivot := _pendulums[i]
		if pivot.is_visible_in_tree():
			var phase: float = pivot.get_meta("phase")
			pivot.rotation.z = (.016 + wind * .035) * sin(_clock * 2.3 + phase)
			pivot.rotation.x = .020 * sin(_clock * 1.64 + phase)
			_lamp_lights[i].light_energy = 1.08 + .086 * sin(_clock * 5.2 + phase) + .045 * sin(_clock * 9.7 - phase)

func _make_materials() -> void:
	_wood = _textured(TIMBER, Color("#b1a19a"), Vector3(2.9, .56, 2.9), .82)
	_red = _textured(LACQUER, Color("#bc8f7f"), Vector3(3.5, .62, 3.5), .73)
	_tile = _textured(CERAMIC, Color("#a19da0"), Vector3(2.3, 2.0, 2.3), .64)
	_stone = _textured(STONE, Color("#aaa4a0"), Vector3(1.8, 1.8, 1.8), .73)
	_bark = _textured(TIMBER, Color("#807776"), Vector3(4.7, .70, 4.7), .96)
	_slabs = ShaderMaterial.new()
	_slabs.shader = SLABS
	_slabs.set_shader_parameter("stone", Color("#47413e"))
	_slabs.set_shader_parameter("stone_surface", STONE)
	_dark_shoji = ShaderMaterial.new()
	_dark_shoji.shader = SHOJI
	_dark_shoji.set_shader_parameter("backlight", .055)
	_lit_shoji = _dark_shoji.duplicate() as ShaderMaterial
	_lit_shoji.set_shader_parameter("backlight", .46)
	_paper_light = _emissive(Color("#bc8050"), Color("#ffc185"), .71)
	_gold = _plain(Color("#916747"), .50, .35)
	_foliage = _plain(Color("#dfac9e"), .88)
	_foliage.albedo_texture = LEAVES
	_foliage.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	_foliage.alpha_scissor_threshold = .40
	_foliage.cull_mode = BaseMaterial3D.CULL_DISABLED
	_foliage.emission_enabled = true
	_foliage.emission = Color("#9e4b37")
	_foliage.emission_energy_multiplier = .075

func _build_courtyard() -> void:
	_box(_outdoors, Vector3(0, -.24, -10), Vector3(42, .32, 18), _slabs, "CourtyardGround")
	for i in 4:
		_box(_outdoors, Vector3(0, -.18 + i * .13, -3.8 - i * .42),
			Vector3(19, .25, .48), _stone, "StoneStep")
	_box(_outdoors, Vector3(0, .10, -9.05), Vector3(28, .25, 8), _slabs, "UpperTerrace")

	var gate := _group(_outdoors, Vector3(0, .22, -5.7), "Torii")
	gate.scale.y = .76
	for x in [-2.55, 2.55]:
		_cylinder(gate, Vector3(x, .14, 0), .32, .37, .28, _stone, 12, "GateFoot")
		_cylinder(gate, Vector3(x, 1.63, 0), .24, .285, 3.18, _red, 14, "GatePost")
		_cylinder(gate, Vector3(x, .41, 0), .29, .29, .20, _wood, 12, "PostCollar")
		var suspension_x: float = x - signf(x) * .46
		_box(gate, Vector3(suspension_x, 2.57, .21), Vector3(.017, .37, .017), _wood, "FixedLanternCord")
		_lantern(gate, Vector3(suspension_x, 2.39, .21))
	_box(gate, Vector3(0, 2.76, 0), Vector3(6.19, .19, .42), _red, "Crossbeam")
	_box(gate, Vector3(0, 3.14, 0), Vector3(6.62, .25, .56), _red, "Lintel")
	_box(gate, Vector3(0, 3.32, 0), Vector3(6.85, .14, .70), _tile, "GateCap")
	_box(gate, Vector3(0, 2.94, .14), Vector3(.36, .32, .24), _wood, "LintelBrace")
	for side in [-1, 1]:
		var tip := _box(gate, Vector3(side * 3.59, 3.37, 0), Vector3(.62, .14, .70), _tile, "RaisedEave")
		tip.rotation.z = side * .18
		var pavilion := _group(_outdoors, Vector3(side * 5.92, .24, -8.6), "Pavilion")
		_build_facade(pavilion, 3, 1.78, 2.16, -.68, true)
		_roof(pavilion, Vector3(0, 2.27, -.73), 6.02, 3.05, .72)
		_stone_lantern(_outdoors, Vector3(side * 2.00, .22, -4.15))
		_tree(_outdoors, Vector3(side * 4.68, -.07, -4.62), 1.06, -side)
		_tree(_outdoors, Vector3(side * 7.85, .22, -11.60), 1.34, -side)
	_install_valley()

	_outdoors.add_child(_plinth)
	_plinth.position = Vector3(.12, .0, -.03)
	_cylinder(_plinth, Vector3(0, .09, 0), 1.14, 1.22, .18, _stone, 44, "PlatformBase")
	_cylinder(_plinth, Vector3(0, .20, 0), 1.11, 1.15, .09, _stone, 44, "PlatformStone")

func _build_hall() -> void:
	_box(_hall, Vector3(0, -.18, -8.5), Vector3(21, .36, 14), _slabs, "HallFloor")
	for i in 3:
		_box(_hall, Vector3(0, -.13 + i * .115, -3.37 - i * .41),
			Vector3(21, .25, .44), _stone, "HallStep")
	_box(_hall, Vector3(0, .09, -7.78), Vector3(21, .30, 7.20), _slabs, "HallTerrace")
	_build_facade(_hall, 7, 2.08, 3.02, -8.25, true)
	_roof(_hall, Vector3(0, 3.19, -6.5), 17.1, 6.80, 1.7)
	for x in [-7.65, -5.0, -2.45, 2.45, 5.0, 7.65]:
		_post(_hall, Vector3(x, .25, -4.58), 2.98)
		var brace := _box(_hall, Vector3(x, 2.77, -4.97), Vector3(.20, .20, 1.18), _wood, "RafterBrace")
		brace.rotation.x = -.31
	for z in [-4.58, -5.95, -7.68]:
		_box(_hall, Vector3(0, 2.73, z), Vector3(16.22, .29, .30), _red, "HallBeam")
	for x in [-6.34, -3.86, -1.41, 3.76, 6.30]:
		_lantern(_hall, Vector3(x, 2.64, -4.70))
	_box(_hall, Vector3(1.09, 2.50, -4.70), Vector3(.018, .31, .018), _wood, "FixedLanternCord")
	_lantern(_hall, Vector3(1.09, 2.37, -4.70))
	_stone_lantern(_hall, Vector3(-3.60, .24, -3.2))
	_stone_lantern(_hall, Vector3(3.46, .24, -3.2))
	for side in [-1, 1]:
		_tree(_hall, Vector3(side * 9.1, .08, -9.0), .85, -side)

func _build_facade(parent: Node3D, bays: int, width: float, height: float, depth: float,
		lit: bool) -> void:
	for i in range(bays + 1):
		_post(parent, Vector3((i - bays * .5) * width, .18, depth), height)
	for i in bays:
		var x := (i + .5 - bays * .5) * width
		var panel := _group(parent, Vector3(x, .18, depth - .095), "ShojiBay")
		_box(panel, Vector3(0, .41, -.055), Vector3(width - .12, .82, .19), _wood, "WallPanel")
		_box(panel, Vector3(0, height - .30, -.055), Vector3(width - .12, .55, .19), _wood, "WallPanel")
		for board in range(1, 6):
			_box(panel, Vector3((board / 6.0 - .5) * (width - .17), .42, .047),
				Vector3(.018, .76, .018), _red, "PlankSeam")
		_box(panel, Vector3(0, .19, .049), Vector3(width - .13, .074, .042), _wood, "WallSkirting")
		var window_height := maxf(height - 1.46, .79)
		_box(panel, Vector3(0, .81 + window_height * .5, -.065),
			Vector3(width - .21, window_height, .076), _lit_shoji if lit and i % 3 != 1 else _dark_shoji, "PaperScreen")
		for j in range(1, 7):
			_box(panel, Vector3((j / 7.0 - .5) * (width - .2), .81 + window_height * .5, -.012),
				Vector3(.029, window_height, .059), _wood, "ScreenMullion")
		for k in range(1, 5):
			_box(panel, Vector3(0, .81 + k * window_height / 5.0, -.013),
				Vector3(width - .15, .025, .060), _wood, "ScreenLattice")
		_box(panel, Vector3(0, .82, .012), Vector3(width - .10, .055, .12), _red, "WindowSill")
	_box(parent, Vector3(0, height + .15, depth), Vector3(bays * width + .44, .24, .35), _red, "FacadeBeam")

func _post(parent: Node3D, at: Vector3, height: float) -> void:
	var post := _group(parent, at, "TimberPost")
	_box(post, Vector3(0, .082, 0), Vector3(.39, .16, .39), _stone, "StoneFoot")
	_box(post, Vector3(0, height * .5 + .11, 0), Vector3(.25, height, .27), _red, "PostShaft")
	for y in [.28, height - .08]:
		_box(post, Vector3(0, y, 0), Vector3(.283, .12, .293), _wood, "PostBand")

func _roof(parent: Node3D, at: Vector3, width: float, depth: float, rise: float) -> void:
	var roof := _group(parent, at, "TiledRoof")
	var slope := atan2(rise, depth * .5)
	var slant := Vector2(rise, depth * .5).length()
	for side in [-1, 1]:
		var panel := _box(roof, Vector3(0, rise * .5, side * depth * .25), Vector3(width, .13, slant + .19), _tile, "RoofSlope")
		panel.rotation.x = side * slope
		var eave := _box(roof, Vector3(0, -.051, side * depth * .5), Vector3(width + .32, .20, .19), _wood, "RoofEave")
		eave.rotation.x = side * slope * .35
		var count := maxi(12, roundi(width / .32))
		for i in count:
			var x := (float(i) / (count - 1) - .5) * width
			var rib := _cylinder(roof, Vector3(x, rise * .5 + .080, side * depth * .25),
				.037, .037, slant + .14, _tile, 6, "TileRib")
			rib.rotation.x = PI * .5 + side * slope
	_box(roof, Vector3(0, rise + .09, 0), Vector3(width + .20, .17, .23), _tile, "RoofRidge")

func _lantern(parent: Node3D, at: Vector3) -> void:
	var pivot := _group(parent, at, "LanternHanger")
	_box(pivot, Vector3(0, -.12, 0), Vector3(.024, .24, .025), _wood, "HangingCord")
	_cylinder(pivot, Vector3(0, -.39, 0), .139, .119, .30, _paper_light, 14, "LanternPaper")
	for y in [-.54, -.47, -.39, -.31, -.235]:
		_cylinder(pivot, Vector3(0, y, 0), .145 if y > -.4 else .127,
			.145 if y > -.4 else .127, .014, _gold, 14, "LanternRing")
	_cylinder(pivot, Vector3(0, -.565, 0), .090, .065, .046, _wood, 10, "LanternCap")
	var light := _lamp(pivot, Vector3(0, -.42, .11), 1.08, 3.1)
	pivot.set_meta("phase", _rng.randf_range(0, TAU))
	_pendulums.append(pivot)
	_lamp_lights.append(light)

func _stone_lantern(parent: Node3D, at: Vector3) -> Node3D:
	var stand := _group(parent, at, "StoneLantern")
	_box(stand, Vector3(0, .06, 0), Vector3(.49, .12, .49), _stone, "Base")
	_cylinder(stand, Vector3(0, .28, 0), .095, .133, .34, _stone, 8, "Pedestal")
	_box(stand, Vector3(0, .49, 0), Vector3(.35, .095, .35), _stone, "Hearth")
	_box(stand, Vector3(0, .65, 0), Vector3(.207, .25, .207), _paper_light, "LampCore")
	for x in [-.132, .132]:
		for z in [-.132, .132]:
			_box(stand, Vector3(x, .67, z), Vector3(.052, .27, .052), _stone, "LatticeCorner")
	_cylinder(stand, Vector3(0, .85, 0), .098, .30, .21, _stone, 4, "StoneCanopy").rotation.y = PI / 4
	_lamp(stand, Vector3(0, .68, .13), .72, 2.6)
	return stand

func _tree(parent: Node3D, at: Vector3, scale_factor: float, toward: int) -> void:
	var tree := _group(parent, at, "Maple")
	tree.scale = Vector3.ONE * scale_factor
	_bough(tree, Vector3.ZERO, Vector3(.18 * toward, 1.33, -.10), .24, .14)
	_bough(tree, Vector3(.18 * toward, 1.30, -.10), Vector3(.55 * toward, 2.72, -.24), .15, .075)
	_bough(tree, Vector3(.55 * toward, 2.68, -.24), Vector3(.85 * toward, 4.02, -.37), .08, .020)
	for i in 5:
		var level := 1.60 + i * .48
		var direction := toward if i != 2 else -toward
		var stem := Vector3(toward * (level - .85) * .27, level, -.16)
		var branch := _group(tree, stem, "LiveBranch")
		branch.set_meta("phase", _rng.randf_range(0, TAU))
		_branches.append(branch)
		var tip := Vector3(direction * (1.44 + _rng.randf() * .51), .74, _rng.randf_range(-.58, .53))
		_bough(branch, Vector3.ZERO, tip * .57, .073, .037)
		_bough(branch, tip * .55, tip, .040, .009)
		for spray in 5:
			var center := tip * (.53 + .14 * spray) + Vector3(_rng.randf_range(-.29, .32),
				_rng.randf_range(-.12, .39), _rng.randf_range(-.55, .58))
			var leaf := _leaf_card(branch, center, _rng.randf_range(.99, 1.66), _rng.randf_range(-.48, .48))
			if spray % 2 == 1:
				leaf.set_meta("rest_angles", Vector2(leaf.rotation.x, leaf.rotation.z))
				leaf.set_meta("phase", _rng.randf_range(0, TAU))
				_leaf_tips.append(leaf)
			if spray % 2 == 0:
				_leaf_card(branch, center, 1.17, _rng.randf_range(.83, 1.7))

func _leaf_card(parent: Node3D, at: Vector3, width: float, yaw: float) -> MeshInstance3D:
	var foliage := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = Vector2(width, width * .91)
	foliage.mesh = mesh
	foliage.material_override = _foliage
	foliage.position = at
	foliage.rotation = Vector3(_rng.randf_range(-.36, .31), yaw, _rng.randf_range(-.51, .51))
	foliage.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(foliage)
	return foliage

func _install_valley() -> void:
	# Only the far landscape uses a matte. Every temple surface exists in world space in front of it.
	var mesh := QuadMesh.new()
	mesh.size = Vector2(20.5, 6.3)
	var material := _plain(Color("#c9cbd7"), 1.0)
	material.albedo_texture = VALLEY
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.disable_fog = true
	var matte := _part(_outdoors, Vector3(0, .84, -16.8), mesh, material, "DistantValley")
	matte.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _bough(parent: Node3D, from: Vector3, to: Vector3, base: float, tip: float) -> void:
	var axis := to - from
	var part := _cylinder(parent, (from + to) * .5, tip, base, axis.length(), _bark, 8, "BranchWood")
	part.quaternion = Quaternion(Vector3.UP, axis.normalized())

func _group(parent: Node3D, at: Vector3, label: String) -> Node3D:
	var node := Node3D.new()
	node.name = label
	node.position = at
	parent.add_child(node, true)
	return node

func _box(parent: Node3D, at: Vector3, size: Vector3, material: Material, label: String) -> MeshInstance3D:
	var mesh: BoxMesh = _boxes.get(size)
	if mesh == null:
		mesh = BoxMesh.new()
		mesh.size = size
		_boxes[size] = mesh
	return _part(parent, at, mesh, material, label)

func _cylinder(parent: Node3D, at: Vector3, upper: float, lower: float, length: float,
		material: Material, sides: int, label: String) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = upper
	mesh.bottom_radius = lower
	mesh.height = length
	mesh.radial_segments = sides
	mesh.rings = 0
	return _part(parent, at, mesh, material, label)

func _part(parent: Node3D, at: Vector3, mesh: Mesh, material: Material, label: String) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.name = label
	part.position = at
	part.mesh = mesh
	part.material_override = material
	parent.add_child(part, true)
	return part

func _lamp(parent: Node3D, at: Vector3, energy: float, radius: float) -> OmniLight3D:
	var light := OmniLight3D.new()
	light.position = at
	light.light_color = Color("#ffad6b")
	light.light_energy = energy
	light.omni_range = radius
	light.omni_attenuation = 1.45
	parent.add_child(light)
	return light

func _plain(color: Color, roughness: float, metal := 0.0) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = roughness
	material.metallic = metal
	return material

func _emissive(color: Color, emission_color: Color, energy: float) -> StandardMaterial3D:
	var material := _plain(color, .85)
	material.emission_enabled = true
	material.emission = emission_color
	material.emission_energy_multiplier = energy
	return material

func _textured(texture: Texture2D, color: Color, scale_xyz: Vector3,
		roughness: float) -> StandardMaterial3D:
	var material := _plain(color, roughness)
	material.albedo_texture = texture
	material.uv1_triplanar = true
	material.uv1_scale = scale_xyz
	return material
