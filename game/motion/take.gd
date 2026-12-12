extends RefCounted

var clip: Animation
var rotations: Dictionary = {}
var heading := Quaternion.IDENTITY

static func load_file(path: String):
	var loader := GLTFDocument.new()
	var gltf := GLTFState.new()
	if loader.append_from_file(ProjectSettings.globalize_path(path), gltf) != OK:
		return null
	var scene := loader.generate_scene(gltf, 30, false, false)
	if scene == null:
		return null
	var players := scene.find_children("*", "AnimationPlayer", true, false)
	var result = null
	if not players.is_empty():
		var player := players[0] as AnimationPlayer
		for name in player.get_animation_list():
			if name != "RESET":
				result = new()
				result._read(player.get_animation(name))
				break
	scene.free()
	return result if result != null and result.rotations.size() == 77 and result.length() > 0.0 else null

func _read(animation: Animation) -> void:
	clip = animation
	for track in clip.get_track_count():
		if clip.track_get_type(track) == Animation.TYPE_ROTATION_3D:
			var path := clip.track_get_path(track)
			if path.get_subname_count() == 1:
				rotations[String(path.get_subname(0))] = track
	if rotations.has("Hips"):
		var forward: Vector3 = clip.rotation_track_interpolate(rotations.Hips, 0.0) * Vector3.UP
		if Vector2(forward.x, forward.z).length() > .1:
			heading = Quaternion(Vector3.UP, -atan2(forward.x, forward.z))

func length() -> float:
	return clip.length

func source_time(move: Dictionary, fraction: float) -> float:
	var start := clampf(float(move.get("start", 0.0)), 0.0, clip.length)
	var end := clampf(float(move.get("end", clip.length)), 0.0, clip.length)
	if start >= end:
		start = 0.0
		end = clip.length
	return lerpf(start, end, clampf(fraction, 0.0, 1.0))

func sample(bone: String, seconds: float) -> Quaternion:
	var result := clip.rotation_track_interpolate(int(rotations[bone]), seconds)
	return heading * result if bone == "Hips" else result

# Version 2 game imports share a single time accessor across all 77 tracks.
static func retime_import(source: String, destination: String, seconds: float) -> bool:
	const MAGIC := 0x46546c67
	const JSON_CHUNK := 0x4e4f534a
	const BIN_CHUNK := 0x004e4942
	var input := FileAccess.open(source, FileAccess.READ)
	if input == null or input.get_32() != MAGIC or input.get_32() != 2:
		return false
	var file_size := input.get_32()
	var json_size := input.get_32()
	if input.get_32() != JSON_CHUNK or json_size > file_size - 28:
		return false
	var parsed: Variant = JSON.parse_string(input.get_buffer(json_size).get_string_from_utf8())
	var binary_size := input.get_32()
	if not parsed is Dictionary or input.get_32() != BIN_CHUNK or binary_size + json_size + 28 != file_size:
		return false
	var model: Dictionary = parsed
	var binary := input.get_buffer(binary_size)
	var samplers: Array = model.animations[0].samplers
	var time_index := int(samplers[0].input)
	for sampler: Dictionary in samplers:
		if int(sampler.input) != time_index:
			return false
	var times: Dictionary = model.accessors[time_index]
	var view: Dictionary = model.bufferViews[int(times.bufferView)]
	var begin := int(view.get("byteOffset", 0)) + int(times.get("byteOffset", 0))
	var count := int(times.count)
	const FLOAT_BYTES := 4
	if int(times.componentType) != 5126 or count < 2 or begin < 0 or begin + count * FLOAT_BYTES > binary.size():
		return false
	var previous_seconds := binary.decode_float(begin + (count - 1) * FLOAT_BYTES)
	if previous_seconds <= 0:
		return false
	for key in count:
		var offset := begin + key * FLOAT_BYTES
		binary.encode_float(offset, binary.decode_float(offset) * seconds / previous_seconds)
	times.max = [binary.decode_float(begin + (count - 1) * FLOAT_BYTES)]
	var header := JSON.stringify(model, "", false, true).to_utf8_buffer()
	while header.size() % 4:
		header.append(32)
	var output := FileAccess.open(destination, FileAccess.WRITE)
	if output == null:
		return false
	output.store_32(MAGIC)
	output.store_32(2)
	output.store_32(28 + header.size() + binary.size())
	output.store_32(header.size())
	output.store_32(JSON_CHUNK)
	output.store_buffer(header)
	output.store_32(binary.size())
	output.store_32(BIN_CHUNK)
	var written := output.store_buffer(binary)
	output.close()
	return written
