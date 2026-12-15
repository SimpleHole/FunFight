extends "res://game/tests/online_smoke.gd"

func key(value: Key, down: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = value
	event.keycode = value
	event.pressed = down
	Input.parse_input_event(event)
	await process_frame
	await process_frame

func chord() -> void:
	await key(KEY_X, true)
	await key(KEY_I, true)
	await key(KEY_I, false)
	await key(KEY_X, false)

func run() -> void:
	if not OS.get_environment("FUNFIGHT_SERVER_URL").begins_with("ws://127.0.0.1:"):
		quit(1)
		return
	var b = _client("frog-b", Heroes.VETERAN_ID)
	b._overlay.hide()
	b.arena.hide()
	var a = _client("frog-a", Heroes.FROG_ID)
	var old := Controls.validate([KEY_D, KEY_A, KEY_H, KEY_K, KEY_U, KEY_I, KEY_ESCAPE])
	_check(old[7] == [KEY_SHIFT, KEY_H], "migrate seven keys")
	a._show_settings()
	var page = a._screen.get_child(-1)
	await process_frame
	page._select_section(2)
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_RIGHT
	var pad := InputEventJoypadButton.new()
	pad.button_index = JOY_BUTTON_A
	for button in [mouse, pad]:
		a._key_buttons[2].pressed.emit()
		button.pressed = true
		a._input(button)
		button.pressed = false
		a._input(button)
		_check(a.profiles.profile.keys[2] == Controls.code(button), "mouse or pad saved")
		var input := Controls.new()
		button.pressed = true
		_check(input.resolve(button, a.profiles.profile.keys, true, true) == 2, "mouse or pad attack")
	page.reset_bindings.emit()
	_check(a.profiles.profile.keys == Controls.DEFAULTS, "reset all bindings")
	a._key_buttons[11].pressed.emit()
	await chord()
	_check(a.profiles.profile.keys[11] == [KEY_X, KEY_I], "record X+I")
	a._key_buttons[7].pressed.emit()
	await key(KEY_F, true)
	await key(KEY_F, false)
	_check(a.profiles.profile.keys[7] == KEY_F, "replace modifier chord with single key")
	a._key_buttons[8].pressed.emit()
	await chord()
	_check(a._waiting_key == 8, "reject duplicate chord")
	await key(KEY_Z, true)
	await key(KEY_K, true)
	await key(KEY_K, false)
	await key(KEY_Z, false)
	_check(a.profiles.profile.keys[8] == [KEY_Z, KEY_K], "new custom prefix")
	if "--shots" in OS.get_cmdline_user_args():
		await create_timer(.4).timeout
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("/tmp/ff-bindings.png")
	a.profiles.sign_out()
	_check(a.profiles.authenticate("frog-a", "Online-Isolated-Test-Password", false) and a.profiles.profile.keys[11] == [KEY_X, KEY_I], "reload chord")
	a._start_training()
	var training = a._screen.get_child(-1)
	await chord()
	_check(training.combat.command == 8, "parry wins over lower block")
	await create_timer(.55).timeout
	await key(KEY_I, true)
	_check(training.combat.command == 3, "I alone blocks")
	await key(KEY_I, false)
	await create_timer(.9).timeout
	await key(KEY_F, true)
	_check(training.combat.command == 4, "single heavy attack")
	await key(KEY_F, false)
	a._show_menu()
	for game in [a,b]:
		_press(game._screen, "Лобби")
	var left := _online(a)
	var right := _online(b)
	_press(left, "Создать приватное лобби")
	if not await _until(func(): return left._invite.text.length() == 8, "invite", 10):
		return
	right._code.text = left._invite.text
	right._code.text_changed.emit(right._code.text)
	_press(right, "Войти")
	if not await _until(func(): return left._phase == "fight" and right._phase == "fight", "frogs paired", 15):
		return
	_check(a.arena.rival.fighter_id == Heroes.VETERAN_ID and b.arena.rival.fighter_id == Heroes.FROG_ID, "both frog models")
	_check(Clips.bone_names(a.arena.actor.skeleton) == left._bones and Clips.bone_names(a.arena.rival.skeleton) == left._bones, "compatible SOMA tracks")
	if not await _round_active(left,1):
		return
	await chord()
	if not await _until(func(): return int(right._duel._last.f[0][12]) == 8, "remote parry X+I"):
		return
	if "--shots" in OS.get_cmdline_user_args():
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("/tmp/ff-frogs.png")
	a._show_menu()
	b._show_menu()
	quit(int(_failed))
