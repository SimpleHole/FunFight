extends "res://game/tests/online_smoke.gd"

func run() -> void:
	if not OS.get_environment("FUNFIGHT_SERVER_URL").begins_with("ws://127.0.0.1:"):
		quit(1)
		return
	var a = _client("evo-a", Heroes.GORN_ID)
	var b = _client("evo-b", Heroes.VETERAN_ID)
	b._overlay.hide()
	b.arena.hide()
	_press(a._screen, "Лобби")
	_press(b._screen, "Лобби")
	var left := _online(a)
	var right := _online(b)
	left._mode.select(3)
	left._mode.item_selected.emit(3)
	_press(left, "Создать приватное лобби")
	if not await _until(func(): return left._invite.text.length() == 8, "invite"):
		return
	right._code.text = left._invite.text
	right._code.text_changed.emit(right._code.text)
	_press(right, "Войти")
	if not await _until(func(): return left._phase == "fight" and right._phase == "fight", "evolution starts", 12):
		return
	var clients := [left, right]
	for number in range(1, 6):
		if not await _round_active(left, number):
			return
		_check(left._duel.slots == right._duel.slots, "identical active moves")
		if number == 1:
			_check(left._duel.slots[0] == ["s0", "", "s2", ""], "initial hand")
		var winner := number % 2
		if number >= 3:
			_check(not left._duel.slots[0].has("") and not left._duel.slots[1].has(""), "all slots filled")
		if not await _approach(left) or not await _win_round(clients[winner], clients[1 - winner]):
			return
		if not await _until(func(): return a.arena.falls.has(a.arena.actor if winner == 1 else a.arena.rival), "KO begins"):
			return
		if number == 5:
			break
		for turn in [1 - winner, winner]:
			var picking: Online = clients[turn]
			if not await _until(func(): return picking._duel._picker == turn, "turn %d" % turn):
				return
			await create_timer(.3).timeout
			var panel := picking._duel._options
			_check(panel.find_children("*", "SubViewport", true, false).size() == (2 if turn == winner else 3), "preview count")
			if "--shots" in OS.get_cmdline_user_args():
				await RenderingServer.frame_post_draw
				var shot := root.get_texture().get_image()
				shot.resize(960, 540)
				shot.save_png("/tmp/ff3-pick-%d-%d.png" % [number, turn])
			var buttons := panel.find_children("*", "Button", true, false)
			if buttons.is_empty():
				quit(1)
				return
			buttons[0].pressed.emit()
	if not await _until(func(): return left._phase == "result" and a.arena.falls.is_empty(), "victory after physics"):
		return
	_check(_score_matches(left, [2, 3]) and a.arena.spotlight == a.arena.rival, "three wins")
	_press(left._duel, "Реванш")
	if not await _until(func(): return right._rematch.text == "Принять реванш", "rematch"):
		return
	_press(right._duel, "Принять реванш")
	if not await _until(func(): return left._phase == "fight" and not left._duel._last.is_empty(), "new match"):
		return
	_check(left._duel.slots[0] == ["s0", "", "s2", ""] and _score_matches(left, [0,0]), "progress reset")
	quit(int(_failed))
