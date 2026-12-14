extends SceneTree

const Arena = preload("res://game/world/arena.gd")
var failures := 0
var arena := Arena.new()

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	root.add_child(arena)
	arena.set_mode("training")
	arena.rival = Arena.Fighter.new()
	arena.add_child(arena.rival)
	for direction in [-1, 1]:
		var target := arena.actor if direction < 0 else arena.rival
		arena.set_duel_pose(direction > 0, direction * .55, -direction)
		arena.set_duel_pose(direction < 0, -direction * .55, direction)
		target.animate(.5, 0, 0, -1, 0)
		var start := target.joint("Hips")
		arena.knock_out(target, direction, 1)
		await wait_frames(14)
		var mid := target.joint("Hips")
		check((mid.x - start.x) * direction > .18, "impulse follows attacker")
		arena.pause_falls(true)
		await wait_frames(10)
		check(mid.distance_to(target.joint("Hips")) < .04, "pause")
		arena.pause_falls(false)
		await wait_frames(76)
		var end := target.joint("Hips")
		print("hips ", start, " -> ", mid, " -> ", end, " head ", target.joint("Head"))
		check(end.y > .04 and end.y < .52 and target.joint("Head").y > -.05, "lands on deck")
		arena.clear_falls()
		check(target.joint("Hips").distance_to(start) < .01, "restores pose")
		await wait_frames(2)
	arena.set_duel_pose(false, 5.1, 1)
	arena.set_duel_pose(true, 6.17, -1)
	arena.knock_out(arena.rival, 1, 4)
	await wait_frames(100)
	var hip := arena.rival.joint("Hips")
	print("edge ", hip, " debris ", arena._debris.size())
	check(hip.x > 6.6 and hip.y < .1 and hip.y > -.32, "lands below platform")
	check(not arena._debris.is_empty(), "breaks decoration")
	arena.end_duel()
	check(arena.falls.is_empty() and arena._debris.is_empty() and arena._lanterns[1].visible, "reset environment")
	await process_frame
	print("Knockout failures ", failures)
	quit(failures)

func wait_frames(count: int) -> void:
	for i in count:
		await physics_frame
		arena.present(1.0/60.0)
		if i == count - 2 and "--shots" in OS.get_cmdline_user_args():
			await RenderingServer.frame_post_draw
			var image := root.get_texture().get_image()
			image.resize(880, 495)
			image.save_png("/tmp/ff3-%d-%d.png" % [count, signi(int(arena.rival.position.x * 10))])

func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1
