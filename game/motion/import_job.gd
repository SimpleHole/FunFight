extends RefCounted

signal updated
signal finished(success: bool)

const Profiles = preload("res://game/data/profiles.gd")
const Take = preload("res://game/motion/take.gd")
const Rules = preload("res://game/combat/rules.gd")
const WORKER_RESOURCES := [
	"res://game/motion/import_video.py",
	"res://game/motion/gemx_bundle.py",
	"res://game/motion/video_stream.py",
	"res://game/motion/pose_trim.py",
	"res://game/motion/soma_clip.py",
	"res://game/motion/soma_template.bin",
	"res://game/motion/detection.json",
	"res://game/combat/rules.json",
]
const STAGES := [
	"Чтение видео", "Распознавание исходной позы", "Поиск начала движения",
	"Анализ изменения позы", "Обнаружение возвращения в исходную стойку",
	"Автоматическая обрезка первого приёма", "Нормализация длительности",
	"Преобразование движений в анимацию", "Подготовка предварительного просмотра", "Готово",
]

var pid := -1
var folder := ""
var status := ""
var detail := ""
var metadata: Dictionary = {}
var source_name := ""
var draft_kind := "attack"
var draft_name := ""
var saved_id := ""
var take: Take
var percent := 0
var frames := 0
var total := 0
var stage := 0
var detector_state := ""
var started_at := 0
var elapsed := 0.0
var cancelling := false
var _poll_timer := 0.0

func start(path: String, account_folder: String, move_kind := "attack") -> void:
	if pid > 0:
		return
	cancelling = false
	draft_kind = move_kind
	saved_id = ""
	source_name = path.get_file()
	metadata.clear()
	take = null
	percent = 0
	frames = 0
	total = 0
	stage = 0
	detector_state = ""
	elapsed = 0.0
	detail = ""
	_poll_timer = 0.0
	started_at = Time.get_ticks_msec()
	folder = account_folder + "takes/" + Crypto.new().generate_random_bytes(12).hex_encode()
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		_fail("Не удалось создать папку обработки.")
		return
	# Explicit-save imports are drafts, including after a restart.
	var draft := FileAccess.open(folder.path_join("draft"), FileAccess.WRITE)
	if draft == null:
		_fail("Не удалось подготовить папку обработки.")
		return
	draft.close()
	if path.get_extension().to_lower() == "glb":
		_import_animation(path)
		return
	var worker := _worker_path()
	if worker.is_empty():
		_fail("Не удалось подготовить файлы обработчика видео.")
		return
	var args := PackedStringArray(["-B", worker, path, ProjectSettings.globalize_path(folder), move_kind,
		"--owner", str(OS.get_process_id())])
	var python := Profiles.python_executable()
	if not OS.has_feature("editor"):
		args.append_array(["--runtime", _runtime_directory()])
		if OS.get_name() in ["Windows", "Linux"]:
			var executable := OS.get_executable_path()
			args.append_array(["--bundled-runtime", executable,
				ProjectSettings.globalize_path("user://gemx-runtime")])
			var runtime := executable.get_base_dir().path_join("runtime")
			var python_path := "python/python.exe" if OS.get_name() == "Windows" else "python/bin/python3"
			var bundled_python := runtime.path_join(python_path)
			if OS.get_environment("MOTION_PYTHON").is_empty() and FileAccess.file_exists(bundled_python):
				python = bundled_python
				args.insert(0, "-s")
				args.insert(0, "-E")
			var ffmpeg_dir := runtime.path_join("ffmpeg/bin")
			if DirAccess.dir_exists_absolute(ffmpeg_dir):
				args.append_array(["--ffmpeg-dir", ffmpeg_dir])
	if debug_enabled():
		args.append("--debug")
	pid = OS.create_process(python, args)
	if pid <= 0:
		_fail("Не удалось запустить обработчик. Проверьте Python 3.")
	else:
		status = STAGES[0]
		updated.emit()

func _runtime_directory() -> String:
	var executable_dir := OS.get_executable_path().get_base_dir()
	if OS.get_name() == "macOS" and executable_dir.ends_with(".app/Contents/MacOS"):
		var bundled := executable_dir.get_base_dir().path_join("Resources/gemx")
		if DirAccess.dir_exists_absolute(bundled):
			return bundled
		executable_dir = executable_dir.get_base_dir().get_base_dir().get_base_dir()
	var adjacent := executable_dir.path_join("gemx")
	return adjacent if DirAccess.dir_exists_absolute(adjacent) else ProjectSettings.globalize_path("user://gemx")

func _worker_path() -> String:
	if OS.has_feature("editor"):
		return ProjectSettings.globalize_path("res://game/motion/import_video.py")
	var target := folder.path_join("worker")
	if DirAccess.make_dir_recursive_absolute(target) != OK:
		return ""
	for source: String in WORKER_RESOURCES:
		if not _copy_resource(source, target.path_join(source.get_file())):
			return ""
	return ProjectSettings.globalize_path(target.path_join("import_video.py"))

func _copy_resource(source: String, target: String) -> bool:
	var input := FileAccess.open(source, FileAccess.READ)
	var output := FileAccess.open(target, FileAccess.WRITE)
	return input != null and output != null and output.store_buffer(input.get_buffer(input.get_length()))

func _import_animation(path: String) -> void:
	take = Take.load_file(path)
	if take == null:
		_fail("Выберите GLB-анимацию с 77 треками вращения SOMA.")
		return
	if DirAccess.copy_absolute(path, motion_path()) != OK:
		_fail("Не удалось сохранить файл анимации.")
		return
	metadata = {"name": source_name, "kind": draft_kind}
	var record := FileAccess.open(folder.path_join("clip.json"), FileAccess.WRITE)
	if record == null:
		_fail("Не удалось сохранить данные анимации.")
		return
	record.store_string(JSON.stringify(metadata))
	record.close()
	stage = 9
	percent = 100
	detector_state = "READY"
	status = STAGES[stage]
	updated.emit()
	finished.emit(true)

func cancel() -> void:
	if pid <= 0 or cancelling:
		return
	var marker := FileAccess.open(folder + "/cancel", FileAccess.WRITE)
	if marker == null:
		detail = "Не удалось отменить обработку."
	else:
		marker.close()
		cancelling = true
		status = "Останавливаю обработку…"
	updated.emit()

func poll(delta: float) -> void:
	if pid <= 0:
		return
	_poll_timer -= delta
	if _poll_timer > 0:
		return
	_poll_timer = .15
	elapsed = (Time.get_ticks_msec() - started_at) / 1000.0
	var state := Profiles.read_dict(folder + "/progress.json")
	if not state.is_empty() and not cancelling:
		detector_state = str(state.get("state", detector_state))
		stage = clampi(int(state.stage), 0, STAGES.size() - 2)
		status = STAGES[stage]
		if draft_kind == "victory" and stage in [2, 3, 4, 5]:
			status = "Распознавание победной анимации"
		percent = clampi(int(state.percent), percent, 99)
		frames = int(state.frames)
		total = int(state.total)
	if OS.is_process_running(pid):
		updated.emit()
		return
	pid = -1
	if cancelling or state.get("terminal") == "cancelled":
		_fail("Обработка отменена.")
		return
	metadata = Profiles.read_dict(folder + "/clip.json")
	if state.get("terminal") != "preview" or metadata.is_empty() or not FileAccess.file_exists(motion_path()):
		_fail(state.get("message", "Обработка прервалась. Проверьте видео и повторите импорт."))
		return
	stage = 8
	status = STAGES[stage]
	updated.emit()
	take = Take.load_file(motion_path())
	if take == null:
		_fail("В полученном файле нет совместимой анимации SOMA.")
		return
	stage = 9
	detector_state = "READY"
	percent = 100
	status = STAGES[stage]
	updated.emit()
	finished.emit(true)

func store_in_library(profiles: Profiles) -> bool:
	if take == null:
		return false
	var move_name := draft_name.strip_edges()
	if move_name.is_empty():
		move_name = source_name.get_basename().left(48).strip_edges()
	if move_name.is_empty():
		move_name = "Импортированный приём"
	var motion := motion_path()
	if draft_kind == "victory":
		if not profiles.set_victory(motion, move_name, take.length()):
			return false
		saved_id = profiles.profile.victory.id
		return true
	var duration := Rules.duration(draft_kind)
	var retimed := int(metadata.get("version", 0)) == 2 and not is_equal_approx(take.length(), duration)
	if retimed:
		motion = folder.path_join("retimed.glb")
		if not Take.retime_import(motion_path(), motion, duration):
			profiles.error = "Не удалось сохранить анимацию с выбранной длительностью."
			return false
	var id := profiles.save_import(folder.get_file(), move_name, draft_kind, motion)
	if retimed:
		DirAccess.remove_absolute(motion)
	if id.is_empty():
		return false
	saved_id = id
	draft_name = move_name
	return true

static func debug_enabled() -> bool:
	return OS.is_debug_build() and OS.get_environment("FUNFIGHT_POSE_DEBUG") == "1"

func debug_graph_path() -> String:
	return folder.path_join("pose-debug.svg")

func motion_path() -> String:
	return folder + "/fighter.glb"

func _fail(message: String) -> void:
	metadata.clear()
	take = null
	detector_state = "CANCELLED" if cancelling else "ERROR"
	detail = message if not message.is_empty() else "Обработка прервалась. Повторите импорт."
	status = "Отменено" if cancelling else "Обработка прервана"
	updated.emit()
	finished.emit(false)
