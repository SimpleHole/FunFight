extends SceneTree

const Game = preload("res://game/main.tscn")
const Profiles = preload("res://game/data/profiles.gd")
const Combat = preload("res://game/combat/combat_state.gd")
const Controls = preload("res://game/data/controls.gd")
const Arena = preload("res://game/world/arena.gd")
const Heroes = preload("res://game/ui/heroes/heroes.gd")
const HeroModels = preload("res://game/data/hero_models.gd")
const HeroTile = preload("res://game/ui/heroes/hero_tile.gd")
const Take = preload("res://game/motion/take.gd")
const MovePreview = preload("res://game/ui/moves/move_preview.gd")

var failures := 0
var game
var screenshots := ""
var fixture := ""
var real_video := ""
var reopen := ""
var check_job_errors := false
var benchmark_glass := false
var benchmark_library := false

func _initialize() -> void:
	if OS.get_environment("FUNFIGHT_SERVER_URL").is_empty():
		OS.set_environment("FUNFIGHT_SERVER_URL", "ws://127.0.0.1:1/play")
	run.call_deferred()

func run() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--fixture="):
			fixture = arg.trim_prefix("--fixture=")
		elif arg.begins_with("--shots="):
			screenshots = arg.trim_prefix("--shots=")
		elif arg.begins_with("--video="):
			real_video = arg.trim_prefix("--video=")
		elif arg.begins_with("--reopen="):
			reopen = arg.trim_prefix("--reopen=")
		elif arg == "--job-checks":
			check_job_errors = true
		elif arg == "--glass-benchmark":
			benchmark_glass = true
		elif arg == "--library-benchmark":
			benchmark_library = true
	if not reopen.is_empty():
		check_reopen(reopen, not fixture.is_empty())
		quit(failures)
		return
	game = Game.instantiate()
	var path := "/tmp/funfight-smoke-%d/" % OS.get_process_id()
	game.profiles.storage_root = path
	root.add_child(game)
	check(game.arena.actor.skeleton != null and game.arena.actor.skeleton.get_bone_count() == 77, "Eclipse rig loaded")
	await shot("auth")
	var profiles: Profiles = game.profiles
	var fields := game._screen.find_children("*", "LineEdit", true, false) as Array[Node]
	fields[0].text = "tester"
	fields[1].text = "Eclipse-Test-Password"
	for button: Button in game._screen.find_children("*", "Button", true, false):
		if button.text == "Создать аккаунт":
			button.pressed.emit()
			break
	check(game._page == "menu", "register from the main screen: " + profiles.error)
	if profiles.account.is_empty():
		quit(1)
		return
	var auth := Profiles.read_dict(profiles.directory() + "auth.json")
	check(auth.verifier.length() == 64 and auth.salt.length() == 48, "hashed password")
	check(not profiles.authenticate("tester", "Wrong-Password", false), "reject wrong password")
	var profile := profiles.profile.duplicate(true)
	profile.nickname = "Роман"
	check(profiles.save(profile), "save nickname")
	game._show_menu()
	await shot("menu")
	if benchmark_glass:
		await measure_glass()
	game._show_profile()
	await shot("profile")
	check(profiles.profile.victory.is_empty(), "old profile defaults to standard victory")
	for button: Button in game._screen.find_children("*", "Button", true, false):
		if button.text == "Победа · Стандартная":
			button.pressed.emit()
			break
	check(game._page == "moves" and game._screen.get_child(-1)._preview.playing, "profile opens the standard victory preview")
	game.job.draft_kind = "attack"
	game._show_settings()
	game._key_buttons[2].pressed.emit()
	await press(KEY_K)
	check(game._waiting_key == 2, "conflicting binding rejected")
	await press(KEY_H)
	check(int(profiles.profile.keys[2]) == KEY_H, "new key saved")
	await shot("settings")
	await check_friends_navigation()
	game._show_settings()

	var menu: Control = game._top_bar
	check(menu.find_children("*", "Button", true, false).size() == 8, "top-level navigation is present")
	for button: Button in menu.find_children("*", "Button", true, false):
		if button.text == "БИБЛИОТЕКА":
			button.pressed.emit()
			break
	check(game._page == "moves", "library opens from top navigation")
	var browse = game._screen.get_child(game._screen.get_child_count() - 1)
	check(browse._slots.size() == 5, "library opens with four combat slots and a victory slot")
	# The creator is a subtab, not a top-level destination.
	var subtabs: Control = game._screen.get_child(game._screen.get_child_count() - 2)
	subtabs.get_child(1).pressed.emit()
	var studio = game._screen.get_child(game._screen.get_child_count() - 1)
	if check_job_errors and not real_video.is_empty():
		var invalid := FileAccess.open(path + "broken.mp4", FileAccess.WRITE)
		invalid.store_string("Invalid video for the job recovery test.")
		invalid.close()
		studio._files_dropped(PackedStringArray([path + "broken.mp4"]))
		while game.job.pid > 0:
			await process_frame
		check(game.job.detector_state == "ERROR" and game.job.percent < 100 and studio._submit.disabled, "broken video fails without an animation")
		studio._files_dropped(PackedStringArray([real_video]))
		while game.job.pid > 0 and game.job.stage < 1:
			await process_frame
		check(game.job.pid > 0 and not studio._cancel.disabled, "new job can start and shows cancellation after failure")
		await shot("processing", .2)
		studio._cancel.pressed.emit()
		while game.job.pid > 0:
			await process_frame
		check(game.job.detector_state == "CANCELLED" and game.job.take == null, "cancel stops the job without an animation")
		check(not studio._upload.disabled and studio._submit.disabled, "creator is usable after cancellation")
	if not real_video.is_empty():
		studio._import_video(real_video)
		while game.job.pid > 0:
			await create_timer(1).timeout
		check(not game.job.metadata.is_empty(), "fresh GEM-X import: " + game.job.status)
	elif not fixture.is_empty():
		game.job.folder = profiles.directory() + "takes/live-finish"
		stage_fixture(fixture, game.job.folder)
		FileAccess.open(game.job.folder + "/draft", FileAccess.WRITE).close()
		game.job.metadata = Profiles.read_dict(game.job.folder + "/clip.json")
		game.job.source_name = str(game.job.metadata.get("name", ""))
		game.job.take = Take.load_file(game.job.motion_path())
		game.job.finished.emit(game.job.take != null)
	if not fixture.is_empty() or not real_video.is_empty():
		check(profiles.profile.moves.is_empty() and game.job.saved_id.is_empty(), "preview waits for explicit save")
		var draft_reopen := Profiles.new()
		draft_reopen.storage_root = path
		check(draft_reopen.authenticate("tester", "Eclipse-Test-Password", false) and draft_reopen.profile.moves.is_empty(),
			"an unsaved draft stays out of the library on restart")
		var take: Take = game.job.take
		check(take != null and take.rotations.size() == 77, "all tracks mapped")
		if take:
			exercise_soma_take(take)
			var still := true
			for bone in ["RightArm", "LeftArm", "RightLeg", "LeftLeg"]:
				var origin := take.sample(bone, 0)
				for sample in range(1, 13):
					still = still and absf(origin.dot(take.sample(bone, take.length() * sample / 12.0))) >= .998
			check(not still, "pose changes across the take")
			check(is_equal_approx(studio._preview.duration, .8), "attack preview has fixed duration")
			studio._toggle_playback()
			var paused_at: float = studio._preview.elapsed
			await create_timer(.1).timeout
			check(studio._preview.elapsed == paused_at, "creator pauses the current pose")
			studio._toggle_playback()
			await create_timer(.12).timeout
			check(studio._preview.elapsed != paused_at, "creator resumes playback")
			studio._kind.select(1)
			studio._kind.item_selected.emit(1)
			check(is_equal_approx(studio._preview.duration, .8), "block preview has fixed duration")
			if int(game.job.metadata.get("version", 0)) == 2:
				if not real_video.is_empty():
					check(game.job.percent == 100 and is_equal_approx(take.length(), .8), "ready imported file is normalized")
					check(game.job.frames < game.job.total, "recognition stopped before the remaining source frames")
				var block_path := path + "retimed-block.glb"
				check(Take.retime_import(game.job.motion_path(), block_path, .8), "export same take at block duration")
				var block: Take = Take.load_file(block_path)
				check(block != null and is_equal_approx(block.length(), .8), "saved block takes exactly 800 ms")
				if block:
					check(absf(take.sample("RightArm", take.length() * .4).dot(
						block.sample("RightArm", block.length() * .4))) > .999, "retiming preserves the same pose")
			studio._kind.select(0)
			studio._kind.item_selected.emit(0)
			studio._name.text = "Хук из видео"
			await shot("creator")
			if DisplayServer.get_name() != "headless":
				await exercise_creator_camera(studio)
			studio._save()
			browse = game._screen.get_child(-1)
			var id: String = game.job.saved_id
			check(browse.reveal_id == id and browse._cards.has(id), "save returns to the collection and reveals the new card")
			check(profiles.profile.moves.size() == 1 and not profiles.profile.slots.has(id),
				"new move is closed and inactive")
			var avatar := Image.create(8, 8, false, Image.FORMAT_RGBA8)
			avatar.fill(Color.BLUE)
			avatar.save_png(path + "test-avatar.png")
			check(profiles.set_avatar(path + "test-avatar.png") and profiles.avatar() != null, "save and reload avatar")
			await exercise_library(browse, profiles, id)

	game._show_studio(false, true)
	await create_timer(.45).timeout
	var foreign = game._screen.get_child(-1)
	check(foreign.foreign and foreign._previous_button.text == "Предыдущие 10"
		and foreign._next_button.text == "Загрузить ещё 10", "foreign section opens the paginated catalog")
	game._show_studio(false)
	await shot("library")

	for button: Button in game._top_bar.find_children("*", "Button", true, false):
		if button.text == "ГЕРОИ":
			button.pressed.emit()
			break
	check(game._page == "heroes", "gallery opens from top navigation")
	check(not game._screen.get_children().any(func(node): return node is Label and node.text == "ГЕРОИ"),
		"gallery has no extra page title")
	var gallery := game._screen.get_child(-1) as Heroes
	var deadline := Time.get_ticks_msec() + 8000
	while not (gallery._tiles.has("aster") and gallery._live_id == "eclipse") and Time.get_ticks_msec() < deadline:
		await process_frame
	check(gallery._tiles.has("aster") and gallery._live_id == "eclipse", "both models are discovered and Eclipse is initially selected")
	if not gallery._tiles.has("aster") or gallery._live == null:
		quit(1)
		return
	# A centered row moves when the third thumbnail arrives. Wait for layout
	# before picking points, then inject viewport-local coordinates exactly once.
	while gallery._tiles.size() < 3 and not gallery._remaining.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	await process_frame
	await process_frame
	await shot("heroes-eclipse")
	var aster_tile: HeroTile = gallery._tiles.aster
	if DisplayServer.get_name() == "headless":
		gallery._choose("aster")
	else:
		var hit := Vector2(180, 228)
		check(aster_tile._hits_model(hit), "Aster's torso is inside its rendered mask")
		var point := aster_tile.get_global_transform_with_canvas() * hit
		var blank := aster_tile.get_global_transform_with_canvas() * Vector2(18, 18)
		await hero_click(blank)
		check(gallery._selected == "eclipse", "the empty part of a preview is not selectable")
		await hero_click(point, Vector2(65, 0))
		check(gallery._selected == "eclipse", "dragging a nonselected model never selects it")
		await hero_click(point)
	check(profiles.profile.get("hero") == "aster", "one click selects Aster and saves immediately")
	deadline = Time.get_ticks_msec() + 8000
	while gallery._live_id != "aster" and Time.get_ticks_msec() < deadline:
		await process_frame
	check(gallery._live_id == "aster" and not gallery._tiles.eclipse._selected, "only Aster has the selection after switching")
	if gallery._live_id == "aster" and DisplayServer.get_name() != "headless":
		var point := aster_tile.get_global_transform_with_canvas() * Vector2(180, 228)
		var unchanged := gallery._live._yaw
		await shot("heroes-aster")
		await hero_click(point, Vector2(140, 0))
		check(absf(gallery._live._yaw - unchanged) > .8, "drag rotates the selected 3D model")
		await shot("heroes-orbit", .45)
		var wheel := InputEventMouseButton.new()
		wheel.position = point + Vector2(140, 0)
		wheel.button_index = MOUSE_BUTTON_WHEEL_UP
		wheel.pressed = true
		root.push_input(wheel, true)
		await process_frame
		check(gallery._live._zoom < 1.0, "mouse wheel zooms the selected 3D model")
		var before := gallery._live._yaw
		await create_timer(2.8).timeout
		check(gallery._live._yaw > before + .04, "selected model rotates after inactivity")

	await exercise_soma_gallery(gallery)
	var hero_count := HeroModels.discover().size()
	game._show_menu()
	game._show_heroes()
	gallery = game._screen.get_child(-1) as Heroes
	if DisplayServer.get_name() != "headless":
		check(gallery._tiles.size() == hero_count and gallery._tiles.aster._selected,
			"cached thumbnails and saved selection are restored on opening")
	await click_navigation(game._friends_tab.text)
	check(game._page == "friends", "Friends opens from the gallery")
	var eclipse: Skeleton3D = game.arena.actor.skeleton
	await click_navigation("ТРЕНИРОВКА")
	if game._page != "training":
		check(false, "mouse starts training from Friends")
		quit(failures)
		return
	var training = game._screen.get_child(-1)
	check(training.find_children("*", "OptionButton", true, false).is_empty(), "training uses the saved hero from the gallery")
	check(training._meters.guard.value == 100 and training._meters.energy.value == 100, "guard and energy meters")
	var aster: Skeleton3D = game.arena.actor.skeleton
	var same_rig := aster != eclipse and aster.get_bone_count() == eclipse.get_bone_count()
	if same_rig:
		for i in aster.get_bone_count():
			same_rig = same_rig and aster.get_bone_name(i) == eclipse.get_bone_name(i)
			same_rig = same_rig and aster.get_bone_parent(i) == eclipse.get_bone_parent(i)
			same_rig = same_rig and aster.get_bone_rest(i).is_equal_approx(eclipse.get_bone_rest(i))
	check(game.arena.actor.fighter_id == "aster" and same_rig, "training uses Aster with the same imported rig as Eclipse")
	var meshes: Array[Node] = game.arena.actor.find_children("*", "MeshInstance3D", true, false)
	check(meshes.size() == 1 and (meshes[0] as MeshInstance3D).skin != null, "Aster loads with a skinned mesh")
	var start_x: float = game.arena.actor.global_position.x
	await press(KEY_D, .26)
	var forward_x: float = game.arena.actor.global_position.x
	check(forward_x > start_x + .14, "forward movement")
	await press(KEY_A, .34)
	check(game.arena.actor.global_position.x < forward_x - .14, "backward movement")
	check(absf(game.arena.actor.global_position.y) < .45, "stays near the arena floor")
	var slots := [KEY_H, KEY_K, KEY_U, KEY_I]
	for i in slots.size():
		await press(slots[i])
		check(training.combat.slot == i, "training slot %d" % i)
		if i == 0:
			if not fixture.is_empty() or not real_video.is_empty():
				check(training._take != null, "training uses imported motion")
			await shot("training", .2)
		await create_timer(float(training._moves[i].seconds) + .08).timeout
	await press(KEY_U, 1.05)
	check(training.combat.slot == -1, "held block does not restart")
	var equipped_block: Dictionary = training._moves[3]
	training._moves[3] = {}
	await press(KEY_I)
	check(training.combat.slot == -1, "a key bound to an empty slot cannot start an action")
	training._moves[3] = equipped_block
	# Start near the boundary so held movement and action checks do not depend on elapsed render time.
	var body: CharacterBody3D = game.arena._body
	if not game.profiles.profile.moves.is_empty():
		var take: Take = game._resolve_take(game.profiles.equipped(0))
		var translation := take.clip.add_track(Animation.TYPE_POSITION_3D)
		take.clip.track_set_path(translation, NodePath("Skeleton3D:Hips"))
		take.clip.position_track_insert_key(translation, 0.0, Vector3.ZERO)
		take.clip.position_track_insert_key(translation, take.length() * .3, Vector3(900, -600, 400))
	body.position = Vector3(Arena.PLAY_LIMIT.x - .02, .015, 0)
	await press(KEY_D, .35)
	check(body.position.x <= Arena.PLAY_LIMIT.x and body.position.x > Arena.PLAY_LIMIT.x - .05, "held movement stops at the deck edge")
	var on_screen: Vector2 = game.arena.camera.unproject_position(body.position + Vector3.UP)
	check(root.get_visible_rect().has_point(on_screen), "camera keeps the character visible at the edge")
	for key: Key in [KEY_H, KEY_U]:
		await press(key)
		await press(KEY_D, .28)
		check(body.position.x <= Arena.PLAY_LIMIT.x and body.position.y >= Arena.FLOOR_TOP, "action and root motion stay on the deck")
		check(absf(game.arena.actor.position.x) < .001 and absf(game.arena.actor.position.z) < .001, "captured root translation is ignored")
		await create_timer(1.01).timeout
	body.position = Vector3(-Arena.PLAY_LIMIT.x - .3, -.1, Arena.PLAY_LIMIT.y + .3)
	await physics_frame
	await physics_frame
	check(body.position.x >= -Arena.PLAY_LIMIT.x and body.position.z <= Arena.PLAY_LIMIT.y and body.position.y >= Arena.FLOOR_TOP, "fallback clamps all arena bounds")

	await press(KEY_ESCAPE)
	check(training.paused, "keyboard pause")
	await shot("pause")
	await press(KEY_ESCAPE)
	check(not training.paused, "keyboard resume")
	training._cycle_target()
	training._target.health = 1
	training._begin(1)
	await create_timer(.68).timeout
	check(game.arena.falls.has(game.arena.rival), "training knockout after hitstop")
	await create_timer(2.15).timeout
	check(game.arena.falls.is_empty() and training._target.health == 100, "dummy recovers after knockout")
	training._cycle_target()
	var breaker := InputEventKey.new()
	breaker.pressed = true
	breaker.ctrl_pressed = true
	breaker.physical_keycode = KEY_H
	training._input(breaker)
	await create_timer(.55).timeout
	check(training._target.stunned and training._target.guard == 0, "rebound piercing strike breaks training guard")
	training._cycle_target()
	training._cycle_target()
	await create_timer(1.4).timeout
	check(training.combat.health == 86, "training opponent attacks")
	training._cycle_target()
	check(game.arena.rival == null and training.combat.health == 100, "return to solo training")
	game._show_menu()
	if benchmark_library:
		await measure_library(profiles)
	game._sign_out()
	var reopened := Profiles.new()
	reopened.storage_root = path
	check(reopened.authenticate("other", "Separate-Password", true), "separate account")
	check(reopened.profile.moves.is_empty() and reopened.profile.keys == Controls.DEFAULTS, "account data isolation")
	if not fixture.is_empty():
		var abandoned := reopened.directory() + "takes/recover-after-restart"
		stage_fixture(fixture, abandoned)
		var partial := reopened.directory() + "takes/unfinished"
		DirAccess.make_dir_recursive_absolute(partial)
		DirAccess.copy_absolute(fixture + "/clip.json", partial + "/clip.json")
		reopened.sign_out()
		check(reopened.authenticate("other", "Separate-Password", false), "recover previous completed import after restart")
		check(reopened.profile.moves.size() == 1, "only complete imports recover")
		var recovered_id := str(reopened.profile.moves[0].id) if not reopened.profile.moves.is_empty() else ""
		check(not recovered_id.is_empty() and reopened.edit_move(recovered_id, "", true), "delete recovered import")
		reopened.sign_out()
		reopened.authenticate("other", "Separate-Password", false)
		check(reopened.profile.moves.is_empty(), "deleting a move prevents recovery on next launch")
	reopened.sign_out()
	check_reopen(path, not fixture.is_empty() or not real_video.is_empty())
	print("Test storage: ", path)
	print("Game checks: ", "PASS" if failures == 0 else "FAIL")
	quit(failures)

func exercise_creator_camera(studio: Control) -> void:
	var preview = studio._preview
	var center: Vector2 = studio._view.get_global_rect().get_center()
	var yaw: float = preview._yaw
	var zoom: float = preview._zoom
	await mouse_button(center, true)
	for i in 4:
		var motion := InputEventMouseMotion.new()
		motion.position = center
		motion.relative = Vector2(128, 0)
		motion.button_mask = MOUSE_BUTTON_MASK_LEFT
		root.push_input(motion, true)
		await process_frame
	await mouse_button(center, false)
	check(preview._yaw - yaw > TAU, "creator mouse drag rotates the model through 360 degrees")
	var wheel := InputEventMouseButton.new()
	wheel.position = center
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.factor = 1
	wheel.pressed = true
	root.push_input(wheel, true)
	await process_frame
	check(preview._zoom < zoom, "creator wheel zooms the model")

func exercise_library(browse: Control, profiles: Profiles, id: String) -> void:
	if DisplayServer.get_name() == "headless":
		browse.set_process(false)
	var card = browse._cards[id]
	var image: TextureRect = card.image
	var pose_label: Label = card.activity
	browse._search.text = "хУк"
	browse._search.text_changed.emit("хУк")
	check(card.visible and not browse._cards.standard_0.visible, "case-insensitive search includes the imported card")
	browse._filter.select(2)
	browse._filter.item_selected.emit(2)
	check(not card.visible, "type filter combines with search")
	browse._filter.select(1)
	browse._filter.item_selected.emit(1)
	check(card.visible, "matching search and type reveals the imported card")
	browse._search.clear()
	browse._search.text_changed.emit("")
	browse._filter.select(0)
	browse._filter.item_selected.emit(0)
	var publication := card.find_children("*", "OptionButton", true, false)[0] as OptionButton
	check(publication.item_count == 2, "authored move offers publish and close actions")

	await process_frame
	await process_frame
	if DisplayServer.get_name() != "headless":
		await move_pointer(image.get_global_rect().get_center())
	else:
		browse._set_hover(card)
	var playing: Array = browse._hover_previews.filter(func(preview): return preview.target == image)
	check(playing.size() == 1 and playing[0].playing, "hover starts the selected card preview")
	if not playing.is_empty():
		var preview = playing[0]
		var reference: Quaternion = preview.actor.skeleton.get_bone_pose_rotation(20)
		await create_timer(.34).timeout
		check(preview.elapsed > .1, "hover progresses through the motion")
		if DisplayServer.get_name() != "headless":
			await move_pointer(publication.get_global_rect().get_center())
		var elapsed: float = preview.elapsed
		check(elapsed > .1, "moving inside the card keeps playback")
		await create_timer(.8).timeout
		check(preview.playing and absf(preview.elapsed - elapsed) < .15, "hover loops the animation")
		if DisplayServer.get_name() != "headless":
			await move_pointer(browse._search.get_global_rect().get_center())
		else:
			browse._set_hover(null)
		check(not preview.playing, "leaving the card stops playback")
		await create_timer(.27).timeout
		check(not preview.is_processing() and absf(reference.dot(preview.actor.skeleton.get_bone_pose_rotation(20))) > .995,
			"preview returns to the static pose and stops processing")
		for next in [browse._cards.standard_0, browse._cards.standard_1, card]:
			if DisplayServer.get_name() != "headless":
				var image_area: TextureRect = next.image
				await move_pointer(image_area.get_global_rect().get_center())
			else:
				browse._set_hover(next)
		check(browse._hover_previews.filter(func(player): return player.playing).size() == 1, "rapid hover only plays the last card")
		check(preview.elapsed < .12 or browse._hover_previews.any(func(player): return player.target == image and player.elapsed < .12),
			"re-entering a card starts its animation from the beginning")

	var target: PanelContainer = browse._slots[0]
	if DisplayServer.get_name() != "headless":
		await mouse_button(image.get_global_rect().get_center(), true)
		check(browse._candidate == card, "press starts dragging from the card")
		await move_pointer(target.get_global_rect().get_center())
	else:
		browse._candidate = card
		browse._begin_drag()
		browse._drop_slot = 0
		browse._highlight_slots()
	await create_timer(.18).timeout
	check(browse._ghost != null and browse._slots[2].modulate.a < .7, "drag highlights compatible slots and dims block slots")
	if browse._ghost:
		check(browse._compatible_slot(browse._slots[2].get_global_rect().get_center()) == -1, "a block slot rejects an attack")
		await press(KEY_ESCAPE)
		await create_timer(.25).timeout
		check(browse._ghost == null and not profiles.profile.slots.has(id), "Escape cancels the drag without equipping")
	if DisplayServer.get_name() != "headless":
		await mouse_button(target.get_global_rect().get_center(), false)
		await mouse_button(image.get_global_rect().get_center(), true)
		check(browse._candidate == card, "press starts dragging from the card")
		await move_pointer(target.get_global_rect().get_center())
		await mouse_button(target.get_global_rect().get_center(), false)
	else:
		browse._candidate = card
		browse._begin_drag()
		browse._finish_drag(0)
	await create_timer(.26).timeout
	check(profiles.equipped(0).get("id") == id and pose_label.text == "Активен", "drop equips the move and updates card activity")
	var replaced: Label = browse._cards.standard_0.activity
	check(replaced.text == "Неактивен" and not profiles.get_move("standard_0").is_empty(), "the replaced move stays in the collection")
	await exercise_slot_preview(browse)
	check(profiles.assign(id, 1) and profiles.equipped(0).is_empty(), "one move cannot fill two slots")
	browse._clear_slot(1)
	check(profiles.equipped(1).is_empty() and browse._slots[1].image.texture == null, "slot can be cleared")
	check(profiles.assign(id, 0) and int(profiles.profile.keys[2]) == KEY_H, "assigning a move preserves the slot binding")
	check(profiles.assign("standard_1", 1), "restore slot two for training checks")

func exercise_slot_preview(browse: Control) -> void:
	var slot = browse._slots[0]
	var headless := DisplayServer.get_name() == "headless"
	if headless:
		browse._set_hover(null)
	else:
		await move_pointer(browse._search.get_global_rect().get_center())
	await create_timer(.27).timeout
	check(not browse._hover_previews.any(func(preview): return preview.is_processing()), "the active panel stays still away from the pointer")
	if headless:
		browse._set_hover(slot)
	else:
		await move_pointer(slot.image.get_global_rect().get_center())
	var players: Array = browse._hover_previews.filter(func(preview): return preview.target == slot.image and preview.playing)
	check(players.size() == 1, "hover plays the assigned preview using the shared pool")
	if players.is_empty():
		return
	var preview = players[0]
	await create_timer(.25).timeout
	var elapsed: float = preview.elapsed
	check(elapsed > .1, "the slot preview advances while hovered")
	if not headless:
		await move_pointer(slot.caption.get_global_rect().get_center())
		check(preview.elapsed >= elapsed, "moving from the 3D model to the slot caption keeps playback")
	await create_timer(preview.duration).timeout
	check(preview.playing and absf(preview.elapsed - elapsed) < .15, "the slot preview loops while hovered")
	if headless:
		browse._set_hover(null)
	else:
		await move_pointer(browse._search.get_global_rect().get_center())
	check(not preview.playing and preview.is_processing(), "leaving the slot starts a smooth return to stance")
	await create_timer(.27).timeout
	check(not preview.is_processing() and slot.image.texture == browse._texture(slot.move), "the slot returns to the cached pose")
	if headless:
		browse._set_hover(slot)
	else:
		await move_pointer(slot.image.get_global_rect().get_center())
	check(browse._hover_previews.any(func(other): return other.target == slot.image and other.playing and other.elapsed < .12),
		"returning to the slot restarts the animation")

func move_pointer(point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	root.push_input(motion, true)
	await process_frame
	await process_frame

func mouse_button(point: Vector2, pressed: bool) -> void:
	await move_pointer(point)
	var button := InputEventMouseButton.new()
	button.position = point
	button.button_index = MOUSE_BUTTON_LEFT
	button.pressed = pressed
	root.push_input(button, true)
	await process_frame

func stage_fixture(source: String, destination: String) -> void:
	DirAccess.make_dir_recursive_absolute(destination)
	for name in ["clip.json", "fighter.glb"]:
		check(DirAccess.copy_absolute(source.path_join(name), destination.path_join(name)) == OK, "stage " + name)

func check_reopen(path: String, expect_take: bool) -> void:
	var reopened := Profiles.new()
	reopened.storage_root = path
	if not reopened.authenticate("tester", "Eclipse-Test-Password", false):
		check(false, "login after reopening storage")
		return
	check(reopened.profile.nickname == "Роман" and int(reopened.profile.trainings) == 1 and int(reopened.profile.keys[2]) == KEY_H, "persist profile and settings")
	check(reopened.profile.get("hero") == "aster", "hero selection persists after restarting")
	if expect_take:
		check(reopened.equipped(0).name == "Хук из видео", "persist saved take and equipped slot")
		check(reopened.avatar() != null, "avatar persists")
	print("Reload checks: ", "PASS" if failures == 0 else "FAIL")

func check_friends_navigation() -> void:
	var destinations := {
		"ГЛАВНОЕ": "menu", "БИБЛИОТЕКА": "moves", "ГЕРОИ": "heroes",
		"ПРОФИЛЬ": "profile", "НАСТРОЙКИ": "settings",
	}
	for title: String in destinations:
		await click_navigation(game._friends_tab.text)
		check(game._page == "friends", "mouse opens the Friends tab")
		await click_navigation(title)
		check(game._page == destinations[title], "mouse switches from Friends to " + title)

func click_navigation(title: String) -> void:
	await process_frame
	await process_frame
	for tab: Button in game._top_bar.find_children("*", "Button", true, false):
		if tab.text != title:
			continue
		var point := tab.get_global_transform_with_canvas() * (tab.size * .5)
		for pressed in [true, false]:
			var event := InputEventMouseButton.new()
			event.position = point
			event.global_position = point
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = pressed
			root.push_input(event, true)
		return

func exercise_soma_gallery(gallery: Heroes) -> void:
	var deadline := Time.get_ticks_msec() + 8000
	while not gallery._remaining.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	for id: String in HeroModels.SOMA_HERO_NAMES:
		var tile: HeroTile = gallery._tiles.get(id)
		check(tile != null, "gallery discovers " + id)
		if tile == null:
			continue
		check(tile._can_select_at(Vector2(12, 12)), "SOMA card is selectable outside its thin silhouette")
		tile.chosen.emit()
		deadline = Time.get_ticks_msec() + 8000
		while gallery._live_id != id and Time.get_ticks_msec() < deadline:
			await process_frame
		check(gallery._live_id == id and gallery.profiles.profile.get("hero") == id, "SOMA selection is saved")
		if gallery._live_id != id:
			continue
		var preview := gallery._live
		var rig: Skeleton3D = preview.actor.skeleton
		var player: AnimationPlayer = preview._preview_player
		check(rig.get_bone_count() == 77 and player != null and player.is_playing(),
			"SOMA-77 is animated in the selected card")
		if player == null or not player.is_playing():
			continue
		check(player.get_animation(player.current_animation).loop_mode == Animation.LOOP_LINEAR,
			"SOMA clapping repeats")
		var left := rig.find_bone("LeftHand")
		var right := rig.find_bone("RightHand")
		for frame in [22, 35, 48]:
			player.seek(frame / 30.0, true)
			var distance := rig.get_bone_global_pose(left).origin.distance_to(rig.get_bone_global_pose(right).origin)
			check(distance < .04, "SOMA hands meet on each clap")
		player.seek(29 / 30.0, true)
		check(rig.get_bone_global_pose(left).origin.distance_to(rig.get_bone_global_pose(right).origin) > .15,
			"SOMA hands separate between claps")
	gallery._choose("aster")

func exercise_soma_take(take: Take) -> void:
	var reference := MovePreview.new()
	var preview := MovePreview.new()
	root.add_child(reference)
	root.add_child(preview)
	reference.open_model("eclipse", null)
	var move := {"kind": "attack", "start": 0.0, "end": take.length()}
	var segments := [
		["RightArm", "RightForeArm"], ["RightForeArm", "RightHand"],
		["LeftArm", "LeftForeArm"], ["LeftLeg", "LeftShin"],
	]
	for id: String in HeroModels.SOMA_HERO_NAMES:
		if not preview.open_model(id, null):
			check(false, "move preview loads " + id)
			continue
		preview.play(move, take)
		reference.play(move, take)
		var same_directions := true
		var same_lengths := true
		for fraction in [.22, .41, .60, .80]:
			for viewport in [reference, preview]:
				viewport.elapsed = viewport.duration * fraction
				viewport._process(.016)
			for segment in segments:
				var from: String = segment[0]
				var to: String = segment[1]
				var source := reference.actor.joint(to) - reference.actor.joint(from)
				var target := preview.actor.joint(to) - preview.actor.joint(from)
				var rig := preview.actor.skeleton
				var rest_length := rig.get_bone_rest(rig.find_bone(to)).origin.length()
				same_directions = same_directions and source.normalized().dot(target.normalized()) > .99
				same_lengths = same_lengths and absf(rest_length - target.length()) < .0001
		check(same_directions, "imported limb directions transfer to " + id)
		check(same_lengths, "imported clip preserves limb lengths on " + id)
	reference.free()
	preview.free()

func hero_click(point: Vector2, drag_by := Vector2.ZERO) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	root.push_input(motion, true)
	await process_frame
	var button := InputEventMouseButton.new()
	button.position = point
	button.button_index = MOUSE_BUTTON_LEFT
	button.pressed = true
	root.push_input(button, true)
	await process_frame
	if drag_by != Vector2.ZERO:
		motion = InputEventMouseMotion.new()
		motion.position = point + drag_by
		motion.relative = drag_by
		motion.button_mask = MOUSE_BUTTON_MASK_LEFT
		root.push_input(motion, true)
		await process_frame
	button = button.duplicate()
	button.position = point + drag_by
	button.pressed = false
	root.push_input(button, true)
	await process_frame

func press(key: Key, seconds := .03) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.keycode = key
	event.pressed = true
	Input.parse_input_event(event)
	await create_timer(seconds).timeout
	event = event.duplicate()
	event.pressed = false
	Input.parse_input_event(event)
	await process_frame

func measure_library(profiles: Profiles) -> void:
	var original := profiles.profile
	profiles.profile = original.duplicate(true)
	for i in 500:
		profiles.profile.moves.append({"id": "load-%d" % i, "name": "Приём %04d" % i, "kind": "attack", "standard": 0})
	var started := Time.get_ticks_usec()
	game._show_studio(false)
	var library: Control = game._screen.get_child(-1)
	await process_frame
	await process_frame
	var ready_ms := (Time.get_ticks_usec() - started) / 1000.0
	check(library._cards.size() >= 500 and library.find_children("*", "SubViewport", true, false).size() <= 7,
		"500 cards share cached poses and a bounded number of live previews")
	var pinned: Vector2 = library._slots[0].global_position
	var begin := Time.get_ticks_usec()
	for i in 90:
		library._scroll.scroll_vertical = 12 * i
		await process_frame
	var fps := 90_000_000.0 / (Time.get_ticks_usec() - begin)
	check(library._scroll.scroll_vertical > 0 and library._slots[0].global_position == pinned, "active slots stay pinned while scrolling 500 cards")
	print("Library / 500 cards: %.0f ms to build, %.0f FPS scrolling" % [ready_ms, fps])
	profiles.profile = original
	game._show_studio(false)

func measure_glass() -> void:
	var previous := DisplayServer.window_get_vsync_mode()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var layers: Array[Node] = []
	for rect: ColorRect in game._screen.find_children("*", "ColorRect", true, false):
		if rect.material is ShaderMaterial:
			layers.append(rect)
	check(not layers.is_empty(), "glass backdrop layers available")
	var rates: Array[float] = []
	for enabled in [true, false, true, false]:
		for layer: ColorRect in layers:
			layer.visible = enabled
		await create_timer(.4).timeout
		var start := Time.get_ticks_usec()
		for _i in 90:
			await RenderingServer.frame_post_draw
		rates.append(90_000_000.0 / (Time.get_ticks_usec() - start))
	for layer: ColorRect in layers:
		layer.show()
	DisplayServer.window_set_vsync_mode(previous)
	print("Glass FPS at ", root.size, " (on/off/on/off): ", rates)

func shot(name: String, seconds := .55) -> void:
	if screenshots.is_empty():
		return
	await create_timer(seconds).timeout
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(screenshots.path_join(name + ".png"))

func check(condition: bool, description: String) -> void:
	if not condition:
		failures += 1
		push_error(description)
