extends "res://game/tests/online_smoke.gd"

# Run with a local FunFight server and -- --fixture=<directory containing fighter.glb>.
var shots := ""

func run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--fixture="):
			_fixture = arg.trim_prefix("--fixture=")
		if arg.begins_with("--shots="):
			shots = arg.trim_prefix("--shots=")
	if not OS.get_environment("FUNFIGHT_SERVER_URL").begins_with("ws://127.0.0.1:") or _fixture.is_empty():
		push_error("Expected loopback test server and existing GLB fixture")
		quit(1)
		return
	var b = _client("test-b", Heroes.VETERAN_ID)
	b._overlay.hide()
	b.arena.hide()
	var a = _client("test-a", Heroes.GORN_ID)
	var path := _fixture.path_join("fighter.glb")
	var dance := Take.load_file(path) as Take
	if dance == null:
		quit(1)
		return
	var profiles = a.profiles
	_check(profiles.set_victory(path, "Танец " + "длинное название ".repeat(5), dance.length()), "save victory")
	var id: String = profiles.profile.victory.id
	_check(profiles.set_victory(path, "Другой финал", dance.length()) and profiles.set_victory(), "keep both dances after reset")
	for size in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		root.mode = Window.MODE_WINDOWED
		root.size = size
		await capture("menu")
		_check(root.size == size, "window %s" % root.size)
		a._show_studio(false)
		var library = a._screen.get_child(-1)
		await capture("collection")
		_check(library._poses.size() >= 4, "distinct stills")
		_check(library._cards.size() == 6, "both saved victories are available")
		library._search.text = "тАнЕц"
		library._search.text_changed.emit(library._search.text)
		library._filter.select(3)
		library._filter.item_selected.emit(3)
		await create_timer(.4).timeout
		var card = library._cards[id]
		_check(card.visible and not library._cards.standard_0.visible and card.size.x < 320, "filter and title fit")
		var at: Vector2 = card.image.get_global_rect().get_center()
		await motion(at)
		_check(library._hover_previews.any(func(p): return p.playing and p.target == card.image), "hover plays dance")
		await pointer(at, true)
		await pointer(at, false)
		await capture("preview")
		if not await _until(func(): return library._viewer != null and library._viewer.playing, "looping viewer"):
			return
		_check(library._viewer.actor.fighter_id == Heroes.GORN_ID, "current hero")
		_press(library._modal, "Назначить  ·  Победа")
		await capture("assigned")
		_check(profiles.profile.victory.get("id") == id and library._slots[4].get_global_rect().end.x <= 1280, "assigned, slots fit")
		library._clear_slot(4)
		await pointer(at, true)
		var target: Vector2 = library._slots[4].get_global_rect().get_center()
		await motion(target)
		if not await _until(func(): return library._ghost != null, "drag"):
			return
		_check(library._compatible_slot(library._slots[0].get_global_rect().get_center()) == -1, "reject combat slot")
		await pointer(target, false)
		await create_timer(.45).timeout
		_check(profiles.profile.victory.get("id") == id, "drop victory")
		a._start_training()
		var training = a._screen.get_child(-1)
		training._switch.pressed.emit()
		await capture("dummy")
		_check(a.arena.rival != null and not is_instance_valid(a._top_bar), "dummy without navigation")
		_press(training, "Пауза")
		_press(training, "Главное меню")
		_press(a._screen, "Лобби")
		_press(b._screen, "Лобби")
		var left := _online(a)
		var right := _online(b)
		_toolbar_classic(left)
		_press(left, "Создать приватное лобби")
		if not await _until(func(): return left._invite.text.length() == 8, "invite", 12):
			return
		right._code.text = left._invite.text
		right._code.text_changed.emit(right._code.text)
		_press(right, "Войти")
		if not await _until(func(): return left._phase == "fight" and right._phase == "fight", "fight", 15):
			return
		_check(not right._victories[0].is_empty(), "opponent receives victory")
		await capture("duel")
		a._show_menu()
		b._show_menu()
		profiles.set_victory()
	quit(int(_failed))

func motion(at: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	root.push_input(event, true)
	await process_frame
	await process_frame

func pointer(at: Vector2, down: bool) -> void:
	await motion(at)
	var event := InputEventMouseButton.new()
	event.position = at
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = down
	root.push_input(event, true)
	await process_frame

func capture(label: String) -> void:
	await create_timer(.85).timeout
	if shots.is_empty():
		return
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	var name := shots.path_join("%s-%d" % [label, frame.get_width()])
	frame.save_png(name + ".png")
	frame.resize(800, 450)
	frame.save_png(name + "-small.png")
