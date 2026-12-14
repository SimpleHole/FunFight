extends RefCounted

const ROOT := "res://characters/"
const DEFAULT_ID := "eclipse"
const DEFAULT_PATH := ROOT + "eclipse_samurai/Eclipse.glb"
const ASTER_PATH := ROOT + "aster/Aster.glb"
const DEMON_ID := "demon/Demon.glb"
const RED_FIGHTER_ID := "red_fighter/Боец_в_красном.glb"
const FROG_ID := "frog_brawler/Kvak.glb"
const VETERAN_ID := "frog_veteran/Veteran.glb"
# Match Aster's 1.77 m guard, including the Veteran's deeper crouch.
const VETERAN_SCALE := 1.77 / .756
const SOMA_HERO_NAMES := {
	"soma_77/Standard.glb": "SOMA-77 · Обычное",
	"soma_77/Heavy.glb": "SOMA-77 · Крупное",
	"soma_77/Female.glb": "SOMA-77 · Женское",
}
const SPRING_RIGS := {
	VETERAN_ID: preload("res://characters/frog_veteran/spring_rig.gd"),
	DEMON_ID: preload("res://characters/demon/spring_rig.gd"),
	RED_FIGHTER_ID: preload("res://characters/red_fighter/spring_rig.gd"),
}

static var _paths: Dictionary = {}

static func discover() -> Dictionary:
	var files: Array[String] = []
	for entry in ResourceLoader.list_directory(ROOT):
		if entry.ends_with("/"):
			for file in ResourceLoader.list_directory(ROOT + entry):
				files.append(ROOT + entry + file)
		else:
			files.append(ROOT + entry)
	files.sort()
	_paths = {}
	if ResourceLoader.exists(DEFAULT_PATH, "PackedScene"):
		_paths[DEFAULT_ID] = DEFAULT_PATH
	for path in files:
		if path != DEFAULT_PATH and not path.get_file().begins_with(".") \
				and path.get_extension().to_lower() in ["glb", "gltf"] \
				and ResourceLoader.exists(path, "PackedScene"):
			_paths["aster" if path == ASTER_PATH else path.trim_prefix(ROOT)] = path
	return _paths.duplicate()

static func path_for(id: String) -> String:
	if id == DEFAULT_ID:
		return DEFAULT_PATH
	if _paths.is_empty():
		discover()
	return _paths.get(id, "")

static func display_name(id: String, path: String) -> String:
	if id == "aster":
		return "Астер"
	if id == DEMON_ID:
		return "Демон"
	if id == FROG_ID:
		return "Квак"
	if id == VETERAN_ID:
		return "Квак · Ветеран"
	return SOMA_HERO_NAMES.get(id, path.get_file().get_basename().replace("_", " "))

static func gallery_animation(id: String) -> String:
	return "clap" if SOMA_HERO_NAMES.has(id) else ""

static func is_frog(id: String) -> bool:
	return id == FROG_ID or id == VETERAN_ID

static func model_scale(id: String) -> float:
	return VETERAN_SCALE if id == VETERAN_ID else 1.0

static func procedural_pose_scale(id: String) -> float:
	return .5 if is_frog(id) else 1.0

static func find_skeleton(model: Node) -> Skeleton3D:
	var skeleton := model as Skeleton3D
	if skeleton != null:
		return skeleton
	var rigs := model.find_children("*", "Skeleton3D", true, false)
	return null if rigs.is_empty() else rigs[0] as Skeleton3D

static var _requested_path := ""

static func request_scene(path: String) -> bool:
	if not _requested_path.is_empty():
		return _requested_path == path
	if ResourceLoader.load_threaded_request(path, "PackedScene") != OK:
		return false
	_requested_path = path
	return true

static func loading_scene() -> bool:
	return not _requested_path.is_empty() \
		and ResourceLoader.load_threaded_get_status(_requested_path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS

static func take_requested_scene() -> PackedScene:
	if _requested_path.is_empty() or loading_scene():
		return null
	var path := _requested_path
	_requested_path = ""
	return ResourceLoader.load_threaded_get(path) as PackedScene

static func requested_path() -> String:
	return _requested_path
