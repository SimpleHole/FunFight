extends SceneTree

const Game = preload("res://game/main.tscn")
const Profiles = preload("res://game/data/profiles.gd")
const Library = preload("res://game/ui/moves/move_library.gd")
const Clips = preload("res://game/online/clips.gd")

var _directory := "/tmp/funfight-exchange-smoke-%d/" % OS.get_process_id()
var _failed := false

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var fixture := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--fixture="):
			fixture = arg.trim_prefix("--fixture=")
	if fixture.is_empty():
		push_error("Supply -- --fixture=/path/to/folder")
		quit(1)
		return
	var game = Game.instantiate()
	root.add_child(game)
	var author := _profile("author")
	var reader := _profile("reader")
	if author == null or reader == null:
		quit(1)
		return
	var renamed := author.profile.duplicate(true)
	renamed.nickname = "Автор Ёж"
	_check(author.save(renamed), "save author nickname")
	var id := author.save_import("test", "Хук", "attack", fixture.path_join("fighter.glb"))
	if id.is_empty():
		push_error(author.error)
		quit(1)
		return
	game.profiles = author
	game._show_studio(false)
	var own := game._screen.get_child(-1) as Library
	if not await _until(func(): return not own._publication_busy, "load publication state"):
		return
	own._cards[id].visibility.item_selected.emit(1)
	if not await _until(func(): return own._published.has(id), "publish real imported animation"):
		print(own._status.text)
		return

	if not await _until(func(): return not own._publication_busy, "refresh stats"):
		return
	_check(author.set_victory(fixture.path_join("fighter.glb"), "Танец", 3.0), "save dance")
	var dance_id: String = author.profile.victory.id
	var remote := dance_id.trim_prefix("victory_")
	game._show_studio(false)
	own = game._screen.get_child(-1) as Library
	if not await _until(func(): return not own._publication_busy, "load dance"):
		return
	own._cards[dance_id].visibility.item_selected.emit(1)
	if not await _until(func(): return own._published.has(remote), "publish dance"):
		print(own._status.text)
		return
	game._move_source.stop()
	game.profiles = reader
	game._show_studio(false, true)
	var foreign := game._screen.get_child(-1) as Library
	if not await _until(func(): return foreign._page_data.has(id), "receive stored clip with author offline"):
		print(foreign._status.text)
		return
	if not await _until(func(): return foreign._page_data.has(remote), "receive dance"):
		return
	var dance_card: Library.Card = foreign._cards[remote]
	_check(foreign._take_for(dance_card.move).length() > 0, "preview dance")
	dance_card.download.pressed.emit()
	_check(reader.assign_victory("shared_" + remote), "equip downloaded dance")
	_check(game._resolve_take(reader.profile.victory) != null, "decode saved dance")
	dance_card.like.pressed.emit()
	dance_card.favorite.pressed.emit()
	if not await _until(func(): return dance_card.move.liked and dance_card.move.favorite, "like and favorite"):
		return
	foreign._creator_page(dance_card.move.creator)
	if not await _until(func(): return foreign._banner.visible, "open creator page"):
		return
	foreign._follow.pressed.emit()
	if not await _until(func(): return foreign._follow.text == "Отписаться" and foreign._page_data.has(id), "follow author"):
		return
	var card: Library.Card = foreign._cards[id]
	_check(card.move.author == "Автор Ёж" and card.move.kind == "attack", "original nickname and move type")
	foreign.set_process(false)
	foreign._set_hover(card)
	var preview = foreign._hover_previews[0]
	_check(preview.playing and preview.target == card.image, "hover starts client preview")
	await create_timer(.1).timeout
	_check(preview.elapsed > 0.0, "preview loops through real animation")
	foreign._set_hover(null)
	await create_timer(.32).timeout
	_check(not preview.playing and preview.target == null, "preview returns to static stance")

	card.download.pressed.emit()
	_check(reader.has_shared(id, card.move.checksum), "save preview from page cache")
	card.download.pressed.emit()
	_check(reader.profile.moves.size() == 1 and card.download.text == "В коллекции", "duplicate prevented")
	foreign._search.text = "АВТОР"
	foreign._search.text_submitted.emit("АВТОР")
	_check(foreign._page_data.is_empty() and foreign._fetch.is_empty() and preview._take == null,
		"new search releases previous page assets")
	if not await _until(func(): return foreign._cards.has(id), "search by author nickname"):
		return

	game.profiles = author
	game._show_studio(false)
	own = game._screen.get_child(-1) as Library
	if not await _until(func(): return own._published.has(id), "server remembers publication"):
		return
	own._cards[dance_id].visibility.item_selected.emit(0)
	if not await _until(func(): return not own._publication_busy and not own._published.has(remote), "close dance"):
		return
	own._cards[id].visibility.item_selected.emit(0)
	if not await _until(func(): return not own._published.has(id), "close publication"):
		return
	game._move_source.stop()

	var reopened := Profiles.new()
	reopened.storage_root = _directory
	_check(reopened.authenticate("reader", "Exchange-test-password", false), "reopen local reader profile")
	game.profiles = reopened
	game._show_studio(false, true)
	foreign = game._screen.get_child(-1) as Library
	if not await _until(func(): return foreign._empty.visible, "closed publication disappears"):
		return
	OS.set_environment("FUNFIGHT_SERVER_URL", "ws://127.0.0.1:1/play")
	game._show_studio(false)
	own = game._screen.get_child(-1) as Library
	var local_id := "shared_" + id
	_check(own._cards[local_id].visibility == null, "downloaded move has no publish action")
	_check(own._cards["shared_" + remote].visibility == null and reopened.profile.victory.author == "Автор Ёж",
		"dance credit and no republication after restart")
	var downloaded := reopened.get_move(local_id)
	_check(reopened.assign(local_id, 0), "assign downloaded move offline")
	var take = game._resolve_take(downloaded)
	_check(take != null and take.rotations.size() == Clips.BONES and downloaded.author == "Автор Ёж",
		"load original rotation data offline from permanent collection")
	game._start_training()
	_check(game._page == "training" and reopened.equipped(0).id == local_id, "training uses downloaded loadout")
	var updated := reopened.profile.duplicate(true)
	updated.keys[2] = KEY_H
	_check(reopened.save(updated), "store a custom key in the profile")
	preload("res://game/data/controls.gd").apply(updated.keys)
	var training = game._screen.get_child(-1)
	var attack := InputEventKey.new()
	attack.physical_keycode = KEY_H
	attack.pressed = true
	training._input(attack)
	_check(training.combat.slot == 0 and training._take == take, "activate downloaded move with the rebound key")
	print("Move exchange smoke: ", "FAIL" if _failed else "PASS")
	quit(1 if _failed else 0)

func _profile(login: String) -> Profiles:
	var profile := Profiles.new()
	profile.storage_root = _directory
	if profile.authenticate(login, "Exchange-test-password", true):
		return profile
	push_error(profile.error)
	return null

func _until(predicate: Callable, label: String) -> bool:
	var deadline := Time.get_ticks_msec() + 15_000
	while Time.get_ticks_msec() < deadline:
		if predicate.call():
			return true
		await create_timer(.03).timeout
	_check(false, label)
	quit(1)
	return false

func _check(ok: bool, label: String) -> void:
	if not ok:
		_failed = true
		push_error(label)
