extends Control

signal library_changed(id: String)

const UiStyle = preload("res://game/ui/skin.gd")
const Profiles = preload("res://game/data/profiles.gd")
const HeroModels = preload("res://game/data/hero_models.gd")
const Take = preload("res://game/motion/take.gd")
const Job = preload("res://game/motion/import_job.gd")
const Preview = preload("res://game/ui/moves/move_preview.gd")
const VIDEO_TYPES := ["mp4", "mov", "m4v", "webm", "mkv", "avi"]

var profiles: Profiles
var job: Job
var _preview: Preview
var _view: TextureRect
var _orbiting := false
var _status: Label
var _submit: Button
var _upload: Button
var _cancel: Button
var _playback: Button
var _name: LineEdit
var _kind: OptionButton
var _filename: Label
var _progress_panel: PanelContainer
var _progress: ProgressBar

func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	var layout := UiStyle.row(18)
	add_child(layout)
	layout.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var pane := UiStyle.glass_panel()
	pane.custom_minimum_size.x = 390
	pane.size_flags_vertical = SIZE_SHRINK_BEGIN
	layout.add_child(pane)
	var col := UiStyle.column(10)
	pane.add_child(col)
	_make_editor(col)

	var preview_panel := PanelContainer.new()
	preview_panel.add_theme_stylebox_override("panel", UiStyle.card_frame())
	preview_panel.size_flags_horizontal = SIZE_EXPAND_FILL
	layout.add_child(preview_panel)
	var preview_content := UiStyle.column(8)
	preview_panel.add_child(preview_content)
	_view = UiStyle.texture(null, Vector2(280, 200))
	_view.size_flags_vertical = SIZE_EXPAND_FILL
	_view.mouse_filter = MOUSE_FILTER_STOP
	_view.gui_input.connect(_orbit)
	preview_content.add_child(_view)
	_playback = UiStyle.button("Приостановить", _toggle_playback)
	_playback.size_flags_horizontal = SIZE_SHRINK_CENTER
	_playback.disabled = true
	preview_content.add_child(_playback)

	job.updated.connect(_job_updated)
	job.finished.connect(_job_finished)
	if job.saved_id.is_empty():
		_kind.select(1 if job.draft_kind == "block" else 0)
		_name.text = job.draft_name
		_job_updated()
		if job.take != null:
			_job_finished(true)
	else:
		_filename.hide()
		_progress_panel.hide()
	get_window().files_dropped.connect(_files_dropped)

func _make_editor(col: VBoxContainer) -> void:
	var picker := FileDialog.new()
	picker.theme = UiStyle.theme()
	picker.use_native_dialog = true
	picker.title = "Выберите видео"
	picker.access = FileDialog.ACCESS_FILESYSTEM
	picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	picker.filters = ["*.mp4, *.mov, *.m4v, *.webm, *.mkv, *.avi ; Видеозаписи"]
	picker.file_selected.connect(_import_video)
	add_child(picker)
	_upload = UiStyle.button("↑    Выбрать видео", func(): picker.popup_centered_ratio(.73), true)
	_upload.custom_minimum_size.y = 66
	col.add_child(_upload)
	var hint := UiStyle.title("Можно перетащить видео прямо в окно", 13, UiStyle.MUTED)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(hint)
	_filename = UiStyle.notice("", 14)
	_filename.max_lines_visible = 2
	_filename.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(_filename)
	_make_progress(col)
	_name = UiStyle.field("Название приёма")
	_name.text_changed.connect(func(value: String): job.draft_name = value)
	_name.text_submitted.connect(func(_value: String): _save())
	col.add_child(_name)
	_kind = OptionButton.new()
	_kind.accessibility_name = "Тип приёма"
	_kind.add_item("Удар")
	_kind.add_item("Блок")
	_kind.item_selected.connect(func(_index: int):
		job.draft_kind = _selected_kind()
		if _preview and job.take:
			_show_take()
	)
	col.add_child(_kind)
	_submit = UiStyle.button("Сохранить", _save, true)
	_submit.disabled = true
	col.add_child(_submit)
	_status = UiStyle.notice("", 14)
	_status.hide()
	col.add_child(_status)

func _make_progress(col: VBoxContainer) -> void:
	_progress_panel = PanelContainer.new()
	col.add_child(_progress_panel)
	var content := UiStyle.column(8)
	_progress_panel.add_child(content)
	_progress = ProgressBar.new()
	_progress.max_value = 100
	content.add_child(_progress)
	_cancel = UiStyle.button("Отменить обработку", job.cancel)
	content.add_child(_cancel)

func _selected_kind() -> String:
	return "attack" if _kind.selected == 0 else "block"

func _files_dropped(files: PackedStringArray) -> void:
	if not files.is_empty():
		_import_video(files[0])

func _import_video(path: String) -> void:
	if job.pid > 0:
		return
	if path.get_extension().to_lower() not in VIDEO_TYPES:
		_show_error("Выберите видео MP4, MOV, M4V, WebM, MKV или AVI.")
		return
	if _preview:
		_preview.clear()
		_view.texture = null
	_submit.disabled = true
	_playback.disabled = true
	_status.hide()
	if _name.text.strip_edges().is_empty():
		_name.text = path.get_file().get_basename().left(_name.max_length)
	job.draft_name = _name.text
	job.start(path, profiles.directory(), _selected_kind())

func _job_updated() -> void:
	var running := job.pid > 0
	_filename.text = job.source_name
	_filename.tooltip_text = job.source_name
	_filename.visible = not job.source_name.is_empty()
	_progress_panel.visible = _filename.visible
	_upload.disabled = running
	_kind.disabled = running
	_cancel.visible = running
	_cancel.disabled = job.cancelling
	_progress.value = job.percent
	_progress.tooltip_text = job.status
	if not job.detail.is_empty():
		_show_error(job.detail)

func _job_finished(ok: bool) -> void:
	if not ok:
		return
	if _name.text.strip_edges().is_empty():
		_name.text = job.source_name.get_basename().left(_name.max_length)
	_submit.disabled = false
	_show_take()

func _show_take() -> void:
	if not _preview:
		_preview = Preview.new()
		_preview.interactive = true
		add_child(_preview)
		var id := str(profiles.profile.get("hero", HeroModels.DEFAULT_ID))
		if not _preview.open_model(id, null) and not _preview.open_model(HeroModels.DEFAULT_ID, null):
			_show_error("Не удалось загрузить модель для предпросмотра.")
			_preview.queue_free()
			_preview = null
			return
	_view.texture = _preview.get_texture()
	_preview.play({"kind": _selected_kind()}, job.take)
	_playback.text = "Приостановить"
	_playback.disabled = false

func _toggle_playback() -> void:
	if _preview:
		_preview.playing = not _preview.playing
		_playback.text = "Приостановить" if _preview.playing else "Продолжить"

func _orbit(event: InputEvent) -> void:
	if _preview == null:
		return
	if event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				_orbiting = event.pressed
				_preview.drag(_orbiting)
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				if event.pressed:
					_preview.zoom(event.factor if event.button_index == MOUSE_BUTTON_WHEEL_UP else -event.factor)
		_view.accept_event()
	elif event is InputEventMouseMotion and _orbiting:
		_preview.turn(event.relative.x)
		_view.accept_event()

func _save() -> void:
	if _submit.disabled or job.take == null:
		return
	var name := _name.text.strip_edges()
	if name.is_empty():
		_show_error("Введите название приёма.")
		_name.grab_focus()
		return
	job.draft_name = name
	job.draft_kind = _selected_kind()
	if job.store_in_library(profiles):
		_submit.disabled = true
		library_changed.emit(job.saved_id)
	else:
		_show_error(profiles.error)

func _show_error(message: String) -> void:
	_status.text = message
	_status.show()
