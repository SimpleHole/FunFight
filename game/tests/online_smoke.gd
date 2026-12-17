extends SceneTree

const Game = preload("res://game/main.tscn")
const Controls = preload("res://game/data/controls.gd")
const Online = preload("res://game/online/online.gd")
const Clips = preload("res://game/online/clips.gd")
const Take = preload("res://game/motion/take.gd")
const Heroes = preload("res://game/data/hero_models.gd")

var _failed := false
var _fixture := ""
var _test_friends := false
var _community := false
var _folder := "/tmp/funfight-online-smoke-%d/" % OS.get_process_id()

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--fixture="):
			_fixture = arg.trim_prefix("--fixture=")
		elif arg == "--community":
			_community = true
		elif arg == "--friends":
			_test_friends = true
	var a = _client("fighter-a", Heroes.GORN_ID)
	if a != null and "--offline" in OS.get_cmdline_user_args():
		await _offline(a)
		return
	var b = _client("fighter-b", Heroes.VETERAN_ID)
	if a == null or b == null:
		quit(1)
		return
	if _test_friends and not await _until(
		func(): return a._friends.connected and b._friends.connected, "friends service connected"):
		return
	if _test_friends and not await _add_by_id(a, b):
		return
	if not _fixture.is_empty():
		var path := _fixture.path_join("fighter.glb")
		var dance := Take.load_file(path) as Take
		if dance == null:
			push_error("Fixture must contain a 77-track SOMA fighter.glb")
			quit(1)
			return
		a._show_studio(true)
		var studio = a._screen.get_child(-1)
		studio._kind.select(2)
		studio._import_video(path)
		_check(is_equal_approx(studio._preview.duration, minf(5.0, dance.length())), "victory preview uses source length")
		studio._save()
		_check(not a.profiles.profile.victory.is_empty() and a.profiles.profile.moves.is_empty(), "personal victory slot")
		if _community and not await _shared_dance(a, b, path):
			return
		a._show_menu()
		var move := str(a.profiles.save_import("online smoke", "Тестовый удар", "attack",
			_fixture.path_join("fighter.glb")))
		if not a.profiles.assign(move, 0) or move.is_empty():
			push_error("Fixture failed: " + a.profiles.error)
			quit(1)
			return

	_press(a._screen, "В БОЙ")
	var left := _online(a)
	if not await _until(func(): return left._phase == "waiting", "public search"):
		return
	_press(left, "Отменить поиск")
	if not await _until(func(): return a._page == "menu", "cancel returns to menu"):
		return
	_press(a._screen, "Лобби")
	_press(b._screen, "Лобби")
	left = _online(a)
	var right := _online(b)
	_toolbar_classic(left)
	_press(left, "Создать приватное лобби")
	if not await _until(func(): return left._phase == "waiting" and left._invite.text.length() == 8, "invite code"):
		return
	right._code.text = left._invite.text
	right._code.text_changed.emit(right._code.text)
	_press(right, "Войти")
	if not await _until(func(): return left._phase == "fight" and right._phase == "fight", "both clients ready"):
		return
	_check(a.arena.actor.fighter_id == Heroes.GORN_ID and a.arena.rival.fighter_id == Heroes.VETERAN_ID
		and b.arena.actor.fighter_id == Heroes.VETERAN_ID and b.arena.rival.fighter_id == Heroes.GORN_ID,
		"both hero models")
	if not _fixture.is_empty():
		_check(not right._victories[0].is_empty() and left._victories[0].seconds == right._victories[0].seconds, "verified personal victory on both clients")
		_check(a.profiles.set_victory(), "reset victory to default")
		var id: String = left._duel.slots[0][0]
		var original := Take.load_file(_fixture.path_join("fighter.glb")) as Take
		var received := right._clips[0].get(id) as Take
		_check(Clips.is_digest(id) and received != null and FileAccess.file_exists(
			right.cache_directory.path_join(id + ".bin")), "real user clip loaded and cached")
		if received != null:
			var alignment := absf(original.sample("RightArm", original.length() * .4).dot(
				received.sample("RightArm", .4)))
			_check(alignment > .999, "normalized remote pose matches the imported clip")
	if not await _round_active(left, 1):
		return
	right._duel.set_physics_process(false)
	var opponent_start := float(left._duel._last.f[1][0])
	var in_contact := await _approach(left)
	var position_after_contact := float(left._duel._last.f[1][0])
	right._duel.set_physics_process(true)
	if not in_contact:
		return
	_check(is_equal_approx(position_after_contact, opponent_start), "contact does not push the stationary fighter")
	_check(left._duel.find_children("*", "Button", true, false).is_empty(), "duel has no surrender button")
	_slot(right, 2)
	if not await _until(func(): return int(left._duel._last.f[1][5]) == 2, "opponent block synced"):
		return
	_slot(left, 0)
	# Both clients must have received the impact before comparing their snapshots.
	var contact_received := func():
		return int(right._duel._last.f[1][9]) > 0 and int(left._duel._last.f[1][9]) > 0
	if not await _until(contact_received, "confirmed block contact"):
		return
	_check(int(right._duel._last.f[1][3]) == 100 and bool(left._duel._last.f[1][10]), "block prevents damage")

	right._net.stop()
	right._lost()
	if not await _until(func(): return left._duel.paused, "opponent sees disconnect"):
		return
	if not await _until(func(): return not left._duel.paused and not right._duel.paused, "resume same match"):
		return

	for number in range(1, 4):
		if number > 1:
			if not await _until(func():
				return int(left._duel._last["round"]) == number and int(right._duel._last["round"]) == number and int(left._duel._last.tick) < 0,
				"round %d resets with a countdown" % number, 7.0):
				return
			_check(int(left._duel._last.f[0][3]) == 100 and int(right._duel._last.f[1][3]) == 100,
				"both fighters regain full health")
			if not await _round_active(left, number) or not await _approach(left):
				return
		var attacker := right if number == 2 else left
		var defender := left if number == 2 else right
		if not await _win_round(attacker, defender):
			return
		var expected_wins := [[1, 0], [1, 1], [2, 1]][number - 1] as Array
		var score_received := func():
			return _score_matches(left, expected_wins) and _score_matches(right, expected_wins)
		if not await _until(score_received, "both clients score round %d" % number):
			return
		_check(_markers_match(left, expected_wins) and _markers_match(right, expected_wins), "round win indicators")
		if number < 3:
			_check(left._phase == "fight" and right._phase == "fight", "the match continues until two wins")
	if not await _until(func(): return left._phase == "result" and right._phase == "result" and left._duel._result_panel.visible and right._duel._result_panel.visible, "both result screens after knockout"):
		return
	_check(_contains_label(left, "Победа") and _contains_label(right, "Поражение"), "winner and loser UI")
	if _community:
		for client in [left, right]:
			_check(client._duel.find_children("*", "Label", true, false).any(func(label: Label):
				return "Автор победного танца · fighter-b" in label.text and label.is_visible_in_tree()),
				"downloaded victory credits the creator on both clients")
	if _test_friends:
		_press(left._duel, "Запрос дружбы")
		if not await _until(func(): return b._friends.unread_count() == 1, "friend request reaches the opponent"):
			return
		await create_timer(5.7).timeout
		_check(left._phase == "result" and right._phase == "result", "result stays until Exit")
	_check(a.arena.spotlight == a.arena.actor and b.arena.spotlight == b.arena.rival, "both cameras follow winner")
	_press(left._duel, "Реванш")
	if not await _until(func(): return right._rematch.text == "Принять реванш", "rematch offer"):
		return
	_press(right._duel, "Принять реванш")
	if not await _until(func(): return left._phase == "fight" and right._phase == "fight", "rematch starts"):
		return
	_check(a.arena.rival.visible and b.arena.actor.visible, "fighters visible after rematch")
	if not await _round_active(left, 1) or not await _approach(left):
		return
	_slot(left, 0)
	_slot(right, 0)
	if not await _until(func(): return int(left._duel._last.f[0][3]) == 75 and int(right._duel._last.f[1][3]) == 75, "both attacks land on two clients"):
		return
	if not await _win_round(right, left, 3):
		return
	if not await _round_active(left, 2) or not await _approach(left) or not await _win_round(right, left):
		return
	if not await _until(func(): return right._phase == "result" and left._phase == "result" and right._duel._result_panel.visible and left._duel._result_panel.visible, "second player wins rematch"):
		return
	_check(b.arena.spotlight == b.arena.actor and a.arena.spotlight == a.arena.rival and right._duel._celebration.is_empty(), "default victory on rematch")
	_press(left._duel, "Реванш")
	_press(right._duel, "Выйти")
	if not await _until(func(): return left._rematch.text == "Соперник вышел", "exit cancels offer"):
		return
	_press(left._duel, "Выйти")
	if not await _until(func(): return a._page == "menu" and b._page == "menu", "exit returns to main menu"):
		return
	_check(a.arena.rival == null and b.arena.rival == null, "opponent nodes released")
	if _test_friends:
		if not await _accept_friend(a, b):
			return
		b._show_menu()

	_press(a._screen, "В БОЙ")
	_press(b._screen, "В БОЙ")
	left = _online(a)
	right = _online(b)
	var downloads := [0]
	right._net.binary_received.connect(func(_data: PackedByteArray): downloads[0] += 1)
	if not await _until(func(): return left._phase == "fight" and right._phase == "fight", "fresh public match"):
		return
	if not _fixture.is_empty():
		var id: String = left._duel.slots[left._side][0]
		_check(downloads[0] == 0 and right._clips[left._side].get(id) != null, "cached clip skips transfer")
	_check(left._duel.advanced and right._duel.advanced, "advanced combat negotiated")
	if not await _round_active(left, 1) or not await _approach(left):
		return
	var stops := [0, 0]
	for client in [left, right]:
		var idx: int = client._side
		client._net.received.connect(func(message: Dictionary):
			if message.t == "state" and int(message.get("freeze", 0)) > 0:
				stops[idx] = maxi(stops[idx], int(message.freeze))
		)
	_slot(right, 2)
	if not await _until(func(): return int(left._duel._last.f[right._side][12]) == 2, "high guard"):
		return
	var input := InputEventKey.new()
	input.pressed = true
	input.ctrl_pressed = true
	input.physical_keycode = KEY_J
	left._duel._unhandled_input(input)
	if not await _until(func(): return int(right._duel._last.f[right._side][13]) == 0, "piercing breaks guard"):
		return
	if not await _until(func(): return stops == [6, 6], "clients agree on guard break hitstop"):
		return
	b._show_menu()
	if not await _until(func(): return left._phase == "result", "disconnect resolves the match", 16.0):
		return
	_check(_contains_label(left, "Победа"), "connected player wins after disconnect")
	_press(left._duel, "Выйти")
	if not await _until(func(): return a._page == "menu", "exit after disconnect"):
		return
	if _test_friends and not await _friend_invite(a, b):
		return
	quit(1 if _failed else 0)

func _shared_dance(a: Node, b: Node, path: String) -> bool:
	if not OS.get_environment("FUNFIGHT_SERVER_URL").begins_with("ws://127.0.0.1:"):
		push_error("Use a disposable loopback catalog for --community")
		quit(1)
		return false
	if not b.profiles.set_victory(path, "Победа друга", 5.0):
		quit(1)
		return false
	var id: String = b.profiles.profile.victory.id
	var remote := id.trim_prefix("victory_")
	b._show_studio(false)
	var own = b._screen.get_child(-1)
	if not await _until(func(): return not own._publication_busy, "publisher ready"):
		return false
	own._cards[id].visibility.item_selected.emit(1)
	if not await _until(func(): return own._published.has(remote), "publish friend's dance"):
		return false
	b.profiles.assign_victory("")
	b._show_menu()
	a._show_studio(false, true)
	var catalog = a._screen.get_child(-1)
	if not await _until(func(): return catalog._page_data.has(remote), "preview friend's dance"):
		return false
	catalog._cards[remote].download.pressed.emit()
	if not a.profiles.assign_victory("shared_" + remote):
		quit(1)
		return false
	return true

func _add_by_id(a: Node, b: Node) -> bool:
	_press(a._screen, "ДРУЗЬЯ")
	var input := a._screen.find_children("*", "LineEdit", true, false)[0] as LineEdit
	input.text = b._friends.player_id
	input.text_changed.emit(input.text)
	_press(a._screen, "Добавить по ID")
	if not await _until(func(): return b._friends.unread_count() == 1, "manual ID sends a friend request"):
		return false
	_press(b._screen, "ДРУЗЬЯ · 1")
	_press(b._screen, "🔔  1")
	_press(b._screen, "Отклонить")
	if not await _until(func(): return b._friends.incoming.is_empty() and a._friends.outgoing.is_empty(),
		"declining clears the request for both players"):
		return false
	a._show_menu()
	b._show_menu()
	return true

func _accept_friend(a: Node, b: Node) -> bool:
	_press(b._screen, "ДРУЗЬЯ · 1")
	_press(b._screen, "🔔  1")
	if not await _until(func(): return b._friends.unread_count() == 0, "opening the bell marks the request read"):
		return false
	_press(b._screen, "Принять")
	if not await _until(func():
		return a._friends.friends.size() == 1 and b._friends.friends.size() == 1, "accepted friendship is mutual"):
		return false
	var id: String = b._friends.player_id
	b._friends._net._wire.close()
	if not await _until(func(): return b._friends.reconnecting and _contains_label(
		b._screen, "Связь с друзьями недоступна. Повторяем подключение…"), "connection loss is visible on the Friends tab"):
		return false
	if not await _until(func(): return not a._friends.friends[0].online, "friend goes offline"):
		return false
	return await _until(func():
		return b._friends.connected and not b._friends.reconnecting and b._friends.player_id == id \
			and b._friends.friends.size() == 1 and a._friends.friends[0].online,
		"same player and friends after automatic reconnect")

func _toolbar_classic(client: Online) -> void:
	client._mode.select(0)
	client._mode.item_selected.emit(0)

func _friend_invite(a: Node, b: Node) -> bool:
	_press(a._screen, "ДРУЗЬЯ")
	_press(a._screen, "fighter-b  ·  В сети")
	var selector := a._screen.find_children("*", "OptionButton", true, false)[0] as OptionButton
	selector.select(1)
	selector.item_selected.emit(1)
	var share := a._screen.find_children("*", "CheckBox", true, false)[0] as CheckBox
	share.button_pressed = true
	_press(a._screen, "Пригласить на дуэль")
	if not await _until(func(): return b._friends.invites.size() == 1, "friend receives a private lobby invitation"):
		return false
	_check(b._friends.invites[0].mode == "random", "friend sees mode before joining")
	_press(b._screen, "ДРУЗЬЯ •")
	_press(b._screen, "🔔  •")
	_press(b._screen, "Принять дуэль")
	return await _until(func():
		var left := _online(a)
		var right := _online(b)
		return left != null and right != null and left._phase == "fight" and right._phase == "fight" and left._duel._hand != null and right._duel._hand != null and left._duel.slots == right._duel.slots,
		"friend invitation starts a random duel with previews")

func _round_active(client: Online, number: int) -> bool:
	var started := func():
		var frame: Dictionary = client._duel._last
		return not frame.is_empty() and int(frame["round"]) == number and int(frame.tick) >= 0
	return await _until(started, "round %d is live" % number, 7.0)

func _approach(client: Online) -> bool:
	Input.action_press(Controls.ACTIONS[0])
	var reached := await _until(func():
		var frames: Array = client._duel._last.f
		return float(frames[1][0]) - float(frames[0][0]) < .65, "fighters move to contact")
	Input.action_release(Controls.ACTIONS[0])
	return reached

func _win_round(attacker: Online, defender: Online, remaining := 4) -> bool:
	for strike in range(4 - remaining, 4):
		var both_free := func():
			var frames: Array = attacker._duel._last.f
			return int(frames[0][5]) == -1 and int(frames[1][5]) == -1
		if not await _until(both_free, "next strike available"):
			return false
		_slot(attacker, 0)
		var expected := 75 - strike * 25
		var hit_confirmed := func(): return int(defender._duel._last.f[defender._side][3]) == expected
		if not await _until(hit_confirmed, "authoritative hit %d" % (strike + 1)):
			return false
	return true

func _score_matches(client: Online, expected: Array) -> bool:
	return int(client._duel._last.wins[0]) == expected[0] and int(client._duel._last.wins[1]) == expected[1]

func _markers_match(client: Online, expected: Array) -> bool:
	for side in 2:
		for i in 2:
			var marker: Panel = client._duel._win_markers[side][i]
			var filled: bool = marker.get_theme_stylebox("panel") != client._duel._marker_empty
			if filled != (i < int(expected[side])):
				return false
	return true

func _offline(game: Node) -> void:
	_press(game._screen, "В БОЙ")
	var online := _online(game)
	var unavailable := func():
		return online._phase == "idle" and "сервером потеряна" in online._status.text
	if await _until(unavailable, "server unavailable status", 10.0):
		_press(online, "Главное меню")
		if await _until(func(): return game._page == "menu", "offline return"):
			quit(1 if _failed else 0)

func _client(login: String, hero: String) -> Node:
	var game := Game.instantiate()
	game.profiles.storage_root = _folder.path_join(login) + "/"
	game.preferences.storage_path = game.profiles.storage_root + "test-display.cfg"
	root.add_child(game)
	if not game.profiles.authenticate(login, "Online-Isolated-Test-Password", true):
		push_error(game.profiles.error)
		return null
	var profile: Dictionary = game.profiles.profile.duplicate(true)
	profile.hero = hero
	if not game.profiles.save(profile):
		return null
	Controls.apply(profile.keys)
	game._show_menu()
	return game

func _online(game: Node) -> Online:
	for child in game._screen.get_children():
		if child is Online:
			child.cache_directory = game.profiles.storage_root.path_join("clips")
			return child
	return null

func _press(node: Node, value: String) -> void:
	for button: Button in node.find_children("*", "Button", true, false):
		if button.text == value:
			if button.disabled:
				break
			button.pressed.emit()
			return
	_check(false, "button available: " + value)

func _slot(client: Online, slot: int) -> void:
	var event := InputEventAction.new()
	event.action = Controls.ACTIONS[slot + 2]
	event.pressed = true
	client._duel._unhandled_input(event)

func _contains_label(node: Node, value: String) -> bool:
	for label: Label in node.find_children("*", "Label", true, false):
		if label.text == value and label.is_visible_in_tree():
			return true
	return false

func _until(condition: Callable, name: String, seconds := 5.0) -> bool:
	var deadline := Time.get_ticks_msec() + roundi(seconds * 1000)
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	var passed: bool = condition.call()
	_check(passed, name)
	if not passed:
		quit(1)
	return passed

func _check(passed: bool, name: String) -> void:
	if passed:
		print("PASS · ", name)
	else:
		push_error("FAIL · " + name)
		_failed = true
