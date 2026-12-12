extends RefCounted

const ROOT := "res://characters/"
const DEFAULT_ID := "eclipse"
const DEFAULT_PATH := ROOT + "eclipse_samurai/Eclipse.glb"
const ASTER_PATH := ROOT + "aster/Aster.glb"
const DEMON_ID := "demon/Demon.glb"
const RED_FIGHTER_ID := "red_fighter/Боец_в_красном.glb"
const SPRING_RIGS := {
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
	return path.get_file().get_basename().replace("_", " ")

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
