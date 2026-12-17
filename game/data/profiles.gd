extends RefCounted

const Heroes = preload("res://game/data/hero_models.gd")
const Rules = preload("res://game/combat/rules.gd")
const Controls = preload("res://game/data/controls.gd")
const Take = preload("res://game/motion/take.gd")
const Clips = preload("res://game/online/clips.gd")
const ROOT := "user://fighters/"
const ROUNDS := 600000
const SLOTS := ["Удар №1", "Удар №2", "Блок №1", "Блок №2"]
const STANDARD := [
	{"id": "standard_0", "name": "Прямой удар", "kind": "attack", "standard": 0},
	{"id": "standard_1", "name": "Удар сбоку", "kind": "attack", "standard": 1},
	{"id": "standard_2", "name": "Верхний блок", "kind": "block", "standard": 2},
	{"id": "standard_3", "name": "Скрестный блок", "kind": "block", "standard": 3},
]
const DEFAULT_SLOTS := ["standard_0", "standard_1", "standard_2", "standard_3"]

var storage_root := ROOT
var account := ""
var profile: Dictionary = {}
var error := ""

static func python_executable() -> String:
	var path := OS.get_environment("MOTION_PYTHON")
	if not path.is_empty():
		return path
	match OS.get_name():
		"macOS": return "/usr/bin/python3"
		"Windows": return "python.exe"
		_: return "python3"

func authenticate(login: String, password: String, create: bool) -> bool:
	login = login.strip_edges().to_lower()
	var pattern := RegEx.create_from_string("^[a-z0-9_.-]{3,32}$")
	if pattern.search(login) == null:
		error = "Логин: от 3 до 32 символов, латиница, цифры, точка, дефис или подчёркивание."
		return false
	if password.length() > 128 or (create and password.length() < 8) or password.is_empty():
		error = "Введите пароль длиной от 8 до 128 символов."
		return false
	var id := login.sha256_text()
	var directory := storage_root + id
	var credentials := directory + "/auth.json"
	var exists := FileAccess.file_exists(credentials)
	if (create and exists) or (not create and not exists):
		error = "Этот логин уже занят." if create else "Неверный логин или пароль."
		return false
	var record := read_dict(credentials) if exists else {
		"salt": Crypto.new().generate_random_bytes(24).hex_encode(),
		"rounds": ROUNDS,
		"algorithm": "pbkdf2-sha256",
	}
	if record.get("salt", "").length() != 48 or int(record.get("rounds", 0)) != ROUNDS:
		error = "Не удалось прочитать данные аккаунта."
		return false
	var verifier := _derive(password, record.salt)
	if verifier.is_empty():
		error = "Не удалось проверить пароль."
		return false
	if create:
		record["verifier"] = verifier
		var starter := {"nickname": login, "trainings": 0, "moves": [], "slots": DEFAULT_SLOTS.duplicate(), "keys": Controls.DEFAULTS.duplicate()}
		var staging := storage_root + ".new-" + Crypto.new().generate_random_bytes(12).hex_encode()
		var registered := DirAccess.make_dir_recursive_absolute(staging + "/moves") == OK
		registered = registered and _write(staging + "/profile.json", starter) == OK
		registered = registered and _write(staging + "/auth.json", record) == OK
		registered = registered and DirAccess.rename_absolute(staging, directory) == OK
		if not registered:
			for name: String in ["/profile.json", "/auth.json", "/moves", ""]:
				DirAccess.remove_absolute(staging + name)
			error = "Этот логин уже занят." if FileAccess.file_exists(credentials) else "Не удалось записать аккаунт."
			return false
	elif not Crypto.new().constant_time_compare(verifier.to_utf8_buffer(), str(record.get("verifier", "")).to_utf8_buffer()):
		error = "Неверный логин или пароль."
		return false
	var stored := read_dict(directory + "/profile.json")
	if stored.is_empty():
		error = "Не удалось открыть файл профиля."
		return false
	account = id
	profile = stored
	if profile.has("hero") and Heroes.path_for(str(profile.hero)).is_empty():
		profile.hero = Heroes.DEFAULT_ID
	profile["keys"] = Controls.validate(profile.get("keys"))
	profile["slots"] = _validated_slots()
	if not profile.has("victory"):
		profile.victory = {}
	if not profile.has("victories"):
		profile.victories = [] if profile.victory.is_empty() else [profile.victory.duplicate()]
	Controls.apply(profile.keys)
	recover_imports()
	error = ""
	return true

func sign_out() -> void:
	account = ""
	profile = {}
	Controls.apply(Controls.DEFAULTS)

func directory() -> String:
	return storage_root + account + "/"

func save(next: Dictionary) -> bool:
	if account.is_empty() or _write(directory() + "profile.json", next) != OK:
		error = "Не удалось сохранить данные профиля."
		return false
	profile = next
	error = ""
	return true

func avatar() -> ImageTexture:
	var path := directory() + "avatar.png"
	if account.is_empty() or not FileAccess.file_exists(path):
		return null
	var image := Image.load_from_file(path)
	return ImageTexture.create_from_image(image) if image and not image.is_empty() else null

func set_avatar(path: String) -> bool:
	var image := Image.load_from_file(path)
	if image == null or image.is_empty():
		error = "Выберите читаемый JPG, PNG или WEBP."
		return false
	var side := mini(image.get_width(), image.get_height())
	image = image.get_region(Rect2i((image.get_width() - side) / 2, (image.get_height() - side) / 2, side, side))
	image.resize(192, 192, Image.INTERPOLATE_LANCZOS)
	var target := directory() + "avatar.png"
	var staging := _staging_path(target)
	if image.save_png(staging) != OK or _replace(staging, target) != OK:
		DirAccess.remove_absolute(staging)
		error = "Не удалось сохранить аватар."
		return false
	error = ""
	return true

func moves() -> Array:
	var result: Array = []
	for move: Dictionary in STANDARD + profile.get("moves", []):
		result.append(_move_details(move))
	return result

func _move_details(move: Dictionary) -> Dictionary:
	var record := move.duplicate()
	record.seconds = Rules.duration(move.kind)
	return record

func get_move(id: String) -> Dictionary:
	if id.is_empty():
		return {}
	for dance: Dictionary in profile.get("victories", []):
		if dance.id == id:
			return dance.duplicate()
	for move: Dictionary in STANDARD + profile.get("moves", []):
		if move.id == id:
			return _move_details(move)
	return {}

static func slot_kind(slot: int) -> String:
	return "attack" if slot < 2 else "block"

func equipped(slot: int) -> Dictionary:
	return get_move(profile.get("slots", DEFAULT_SLOTS)[slot])

func _validated_slots() -> Array:
	var saved: Variant = profile.get("slots", DEFAULT_SLOTS)
	if not saved is Array:
		return DEFAULT_SLOTS.duplicate()
	var slots: Array = ["", "", "", ""]
	for i in mini(saved.size(), slots.size()):
		var id := str(saved[i])
		if not slots.has(id) and get_move(id).get("kind") == slot_kind(i):
			slots[i] = id
	return slots

func assign(id: String, slot: int) -> bool:
	if slot < 0 or slot >= SLOTS.size() or (not id.is_empty() and get_move(id).get("kind") != slot_kind(slot)):
		error = "Тип приёма должен соответствовать слоту."
		return false
	var next := profile.duplicate(true)
	if not id.is_empty():
		for i in next.slots.size():
			if next.slots[i] == id:
				next.slots[i] = ""
	next.slots[slot] = id
	return save(next)

func exchange_key() -> String:
	return _service_key("exchange_key")

func friends_key() -> String:
	return _service_key("friends_key")

func _service_key(field: String) -> String:
	if account.is_empty():
		return ""
	var path := directory() + "auth.json"
	var credentials := read_dict(path)
	if credentials.is_empty():
		return ""
	var key := str(credentials.get(field, ""))
	if not Clips.is_digest(key):
		key = Crypto.new().generate_random_bytes(32).hex_encode()
		credentials[field] = key
		if _write(path, credentials) != OK:
			return ""
	return key

func has_shared(remote_id: String, checksum: String) -> bool:
	var move := get_move("shared_" + remote_id)
	if move.get("checksum") != checksum:
		return false
	var path := motion_path(move)
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() != Clips.catalog_size(move.kind):
		return false
	return Clips.digest(file.get_buffer(file.get_length())) == checksum

func save_shared(move: Dictionary, data: PackedByteArray) -> bool:
	error = "Не удалось сохранить приём в коллекцию."
	var remote_id := str(move.get("id", ""))
	var checksum := str(move.get("checksum", ""))
	if account.is_empty() or not Clips.is_digest(remote_id + remote_id) \
			or not move.get("name") is String or not move.get("author") is String \
			or move.get("kind") not in ["attack", "block", "victory"] \
			or not Clips.is_digest(checksum) or not Clips.valid_catalog(data, move.kind) or Clips.digest(data) != checksum:
		return false
	var record := {
		"id": "shared_" + remote_id, "name": move.name, "kind": move.kind, "author": move.author,
		"checksum": checksum, "created": Time.get_datetime_string_from_system(),
	}
	if move.kind == "victory":
		record.seconds = data.decode_u16(0) * .001
		record.end = record.seconds
	var path := motion_path(record)
	if has_shared(remote_id, checksum):
		error = ""
		return true
	var staging := _staging_path(path)
	if DirAccess.make_dir_recursive_absolute(directory() + "moves") != OK:
		return false
	var file := FileAccess.open(staging, FileAccess.WRITE)
	if file == null:
		return false
	var written := file.store_buffer(data)
	file.flush()
	written = written and file.get_error() == OK
	file.close()
	if not written or _replace(staging, path) != OK:
		DirAccess.remove_absolute(staging)
		return false
	var next := profile.duplicate(true)
	var collection: Array = next.victories if move.kind == "victory" else next.moves
	for i in collection.size():
		if collection[i].id == record.id:
			collection[i] = record
			return save(next)
	collection.append(record)
	if save(next):
		return true
	DirAccess.remove_absolute(path)
	return false

func assign_victory(id: String) -> bool:
	var next := profile.duplicate(true)
	next.victory = {}
	if not id.is_empty():
		for move: Dictionary in next.get("victories", []):
			if move.id == id and FileAccess.file_exists(motion_path(move)):
				next.victory = move
				break
		if next.victory.is_empty():
			error = "Файл победной анимации не найден."
			return false
	return save(next)

func set_victory(path := "", title := "", seconds := 0.0) -> bool:
	if path.is_empty():
		return assign_victory("")
	if seconds <= 0 or not is_finite(seconds):
		error = "Некорректная длительность победы."
		return false
	var next := profile.duplicate(true)
	next.victory = {"id": "victory_" + Crypto.new().generate_random_bytes(16).hex_encode(),
		"kind": "victory", "name": title, "seconds": minf(5.0, seconds), "end": minf(5.0, seconds)}
	if DirAccess.copy_absolute(path, motion_path(next.victory)) != OK:
		error = "Не удалось сохранить победу."
		return false
	next.victories.append(next.victory)
	if save(next):
		return true
	DirAccess.remove_absolute(motion_path(next.victory))
	return false

func save_import(source: String, move_name: String, kind: String, animation: String) -> String:
	if account.is_empty() or source.is_empty() or kind not in ["attack", "block"]:
		error = "Не удалось сохранить приём."
		return ""

	var next := profile.duplicate(true)
	var imports: Dictionary = next.get("imports", {})
	var id := str(imports.get(source, ""))
	var index := -1
	for i in next.moves.size():
		if next.moves[i].id == id:
			index = i
			break
	if not id.is_empty() and index < 0:
		error = "Приём был удалён из библиотеки."
		return ""
	var record: Dictionary = next.moves[index] if index >= 0 else {
		"id": Crypto.new().generate_random_bytes(16).hex_encode(),
		"created": Time.get_datetime_string_from_system(),
	}
	var previous_path := motion_path(record) if index >= 0 else ""
	var copy_animation: bool = index < 0 or record.kind != kind or not FileAccess.file_exists(previous_path)
	if index >= 0 and record.kind != kind:
		record["variant"] = kind
	record["name"] = move_name
	record["kind"] = kind
	record["seconds"] = Rules.duration(kind)
	var target := motion_path(record)
	if copy_animation:
		var staging := _staging_path(target)
		if (DirAccess.make_dir_recursive_absolute(directory() + "moves") != OK
				or DirAccess.copy_absolute(animation, staging) != OK or _replace(staging, target) != OK):
			DirAccess.remove_absolute(staging)
			error = "Не удалось записать анимацию в библиотеку."
			return ""
	id = record.id
	if index < 0:
		next.moves.append(record)
	for i in next.slots.size():
		if next.slots[i] == id and kind != slot_kind(i):
			next.slots[i] = ""
	imports[source] = id
	next["imports"] = imports
	if not save(next):
		if copy_animation and target != previous_path:
			DirAccess.remove_absolute(target)
		return ""
	if not previous_path.is_empty() and previous_path != target:
		DirAccess.remove_absolute(previous_path)
	return id

func recover_imports() -> void:
	var path := directory() + "takes"
	if not DirAccess.dir_exists_absolute(path):
		return
	for source in DirAccess.get_directories_at(path):
		var imports: Dictionary = profile.get("imports", {})
		if imports.has(source):
			continue
		var folder := path.path_join(source)
		var motion := folder.path_join("fighter.glb")
		var metadata := read_dict(folder.path_join("clip.json"))
		if metadata.is_empty() or FileAccess.file_exists(folder.path_join("cancel")) \
				or FileAccess.file_exists(folder.path_join("draft")) or not FileAccess.file_exists(motion):
			continue
		var checksum := FileAccess.get_sha256(motion)
		var existing := ""
		for move: Dictionary in profile.moves:
			var saved_path := motion_path(move)
			if not checksum.is_empty() and FileAccess.file_exists(saved_path) and FileAccess.get_sha256(saved_path) == checksum:
				existing = move.id
				break
		if not existing.is_empty():
			var next := profile.duplicate(true)
			next["imports"] = imports.duplicate()
			next.imports[source] = existing
			save(next)
		elif Take.load_file(motion) != null:
			var recovered_name := str(metadata.get("name", "")).get_file().get_basename().left(48).strip_edges()
			var kind := "block" if metadata.get("kind") == "block" else "attack"
			save_import(source, recovered_name if not recovered_name.is_empty() else "Импортированный приём", kind, motion)

func edit_move(id: String, name: String, remove: bool) -> bool:
	var next := profile.duplicate(true)
	for i in next.moves.size():
		if next.moves[i].id != id:
			continue
		var removed: Dictionary = next.moves[i]
		if remove:
			next.moves.remove_at(i)
			for slot in next.slots.size():
				if next.slots[slot] == id:
					next.slots[slot] = ""
		else:
			next.moves[i].name = name
		if not save(next):
			return false
		if remove:
			DirAccess.remove_absolute(motion_path(removed))
			DirAccess.remove_absolute(directory() + "moves/" + id + ".jpg")
		return true
	return false

func motion_path(move: Dictionary) -> String:
	if move.has("checksum"):
		return directory() + "moves/" + move.id + ".bin"
	var variant := str(move.get("variant", ""))
	var suffix := "-" + variant if variant in ["attack", "block"] else ""
	return directory() + "moves/" + move.id + suffix + ".glb"

static func read_dict(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return value if value is Dictionary else {}

static func _derive(password: String, salt: String) -> String:
	if not OS.has_feature("editor"):
		return _derive_exported(password, salt)
	var helper := ProjectSettings.globalize_path("res://game/data/password.py")
	var process := OS.execute_with_pipe(python_executable(), [helper, salt, str(ROUNDS)])
	if process.is_empty():
		return ""
	var pipe: FileAccess = process.stdio
	pipe.store_line(JSON.stringify(password))
	pipe.flush()
	var result := pipe.get_line().strip_edges()
	return result if result.length() == 64 else ""

# PBKDF2-HMAC-SHA256 derives the same 32-byte verifier as the editor's helper.
static func _derive_exported(password: String, salt: String) -> String:
	var key := password.to_utf8_buffer()
	var block := salt.hex_decode()
	block.append_array(PackedByteArray([0, 0, 0, 1]))
	var crypto := Crypto.new()
	var value := crypto.hmac_digest(HashingContext.HASH_SHA256, key, block)
	var a := value.decode_u64(0)
	var b := value.decode_u64(8)
	var c := value.decode_u64(16)
	var d := value.decode_u64(24)
	for iteration in range(1, ROUNDS):
		value = crypto.hmac_digest(HashingContext.HASH_SHA256, key, value)
		a ^= value.decode_u64(0)
		b ^= value.decode_u64(8)
		c ^= value.decode_u64(16)
		d ^= value.decode_u64(24)
	value.encode_u64(0, a)
	value.encode_u64(8, b)
	value.encode_u64(16, c)
	value.encode_u64(24, d)
	return value.hex_encode()

static func _write(path: String, value: Dictionary) -> Error:
	var staging := _staging_path(path)
	var file := FileAccess.open(staging, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(value))
	file.flush()
	var error_code := file.get_error()
	file.close()
	if error_code != OK:
		DirAccess.remove_absolute(staging)
		return error_code
	return _replace(staging, path)

static func _staging_path(path: String) -> String:
	return path + ".tmp-" + Crypto.new().generate_random_bytes(8).hex_encode()

static func _replace(staging: String, path: String) -> Error:
	var result := DirAccess.rename_absolute(staging, path)
	if result != OK:
		DirAccess.remove_absolute(staging)
	return result
