extends RefCounted

const Take = preload("res://game/motion/take.gd")
const CACHE := "user://online_clips_v1"
const BONES := 77
const FRAMES := 31
const DANCE_FRAMES := 151
const DANCE_BYTES := DANCE_FRAMES * BONES * 8 + 2
const BYTES := BONES * FRAMES * 8
const CACHE_LIMIT := 64
const SCALE := 32767.0

static func bone_names(skeleton: Skeleton3D) -> PackedStringArray:
	var result := PackedStringArray()
	if skeleton == null:
		return result
	for i in skeleton.get_bone_count():
		var name := str(skeleton.get_bone_name(i))
		# Spring chains are simulated locally and are outside the SOMA clip format.
		if not name.begins_with("Spring_"):
			result.append(name)
	result.sort()
	return result

static func digest(data: PackedByteArray) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(data)
	return context.finish().hex_encode()

static func is_digest(id: String) -> bool:
	if id.length() != 64:
		return false
	for i in id.length():
		if not "0123456789abcdef".contains(id[i]):
			return false
	return true

static func encode(take: Take, move: Dictionary, bones: PackedStringArray, frames := FRAMES) -> PackedByteArray:
	var data := PackedByteArray()
	if take == null or bones.size() != BONES:
		return data
	for bone in bones:
		if not take.rotations.has(bone):
			return data
	data.resize(frames * BONES * 8)
	var offset := 0
	for bone in bones:
		for frame in frames:
			var fraction := float(frame) / (frames - 1)
			var rotation := take.sample(bone, take.source_time(move, fraction)).normalized()
			if not rotation.is_finite() or not is_equal_approx(rotation.length_squared(), 1.0):
				return PackedByteArray()
			for component: float in [rotation.x, rotation.y, rotation.z, rotation.w]:
				data.encode_s16(offset, roundi(component * SCALE))
				offset += 2
	return data

static func victory_packet(take: Take, move: Dictionary, bones: PackedStringArray) -> PackedByteArray:
	var data := encode(take, move, bones, DANCE_FRAMES)
	if data.is_empty():
		return data
	var body := PackedByteArray([0, 0])
	body.encode_u16(0, clampi(roundi(take.length() * 1000), 1, 5000))
	body.append_array(data)
	return wrap_victory(body)

static func wrap_victory(body: PackedByteArray) -> PackedByteArray:
	var packet := "WIN".to_ascii_buffer()
	packet.append_array(digest(body).hex_decode())
	packet.append_array(body)
	return packet

static func catalog_size(kind: String) -> int:
	return DANCE_BYTES if kind == "victory" else BYTES

static func valid_catalog(data: PackedByteArray, kind: String) -> bool:
	if kind == "victory":
		return data.size() == DANCE_BYTES and data.decode_u16(0) in range(1, 5001) and valid_binary(data.slice(2), DANCE_FRAMES)
	return valid_binary(data)

static func catalog_take(data: PackedByteArray, bones: PackedStringArray) -> Take:
	if data.size() == DANCE_BYTES:
		var ms := data.decode_u16(0)
		return decode(data.slice(2), bones, DANCE_FRAMES, ms * .001) if ms > 0 and ms <= 5000 else null
	return decode(data, bones)

static func decode(data: PackedByteArray, bones: PackedStringArray, frames := FRAMES, seconds := 1.0) -> Take:
	if data.size() != frames * BONES * 8 or bones.size() != BONES:
		return null
	var take := Take.new()
	take.clip = Animation.new()
	take.clip.length = seconds
	var offset := 0
	for bone in bones:
		var track := take.clip.add_track(Animation.TYPE_ROTATION_3D)
		take.clip.track_set_path(track, NodePath("Skeleton3D:" + bone))
		take.rotations[bone] = track
		for frame in frames:
			var rotation := Quaternion(data.decode_s16(offset) / SCALE, data.decode_s16(offset + 2) / SCALE,
				data.decode_s16(offset + 4) / SCALE, data.decode_s16(offset + 6) / SCALE)
			if absf(rotation.length_squared() - 1.0) > .0005:
				return null
			take.clip.rotation_track_insert_key(track, seconds * float(frame) / (frames - 1), rotation.normalized())
			offset += 8
	return take

static func valid_binary(data: PackedByteArray, frames := FRAMES) -> bool:
	if data.size() != frames * BONES * 8:
		return false
	for offset in range(0, data.size(), 8):
		var x := data.decode_s16(offset)
		var y := data.decode_s16(offset + 2)
		var z := data.decode_s16(offset + 4)
		var w := data.decode_s16(offset + 6)
		var magnitude := x * x + y * y + z * z + w * w
		if magnitude < 32760 * 32760 or magnitude > 32774 * 32774:
			return false
	return true

static func cached(id: String, bones: PackedStringArray, directory := CACHE) -> Take:
	if not is_digest(id):
		return null
	return load_verified(directory.path_join(id + ".bin"), id, bones)

static func load_verified(path: String, id: String, bones: PackedStringArray, kind := "") -> Take:
	if not FileAccess.file_exists(path):
		return null
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() != catalog_size(kind):
		return null
	var data := file.get_buffer(catalog_size(kind))
	return catalog_take(data, bones) if digest(data) == id else null

static func store(id: String, data: PackedByteArray, directory := CACHE) -> void:
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		return
	var path := directory.path_join(id + ".bin")
	var staging := path + ".%d.tmp" % OS.get_process_id()
	var file := FileAccess.open(staging, FileAccess.WRITE)
	if file == null:
		return
	var written := file.store_buffer(data)
	file.close()
	if not written or DirAccess.rename_absolute(staging, path) != OK:
		DirAccess.remove_absolute(staging)
		return
	var files := Array(DirAccess.get_files_at(directory)).filter(func(name: String):
		return name.ends_with(".bin") and is_digest(name.get_basename()))
	if files.size() <= CACHE_LIMIT:
		return
	files.sort_custom(func(a: String, b: String):
		return FileAccess.get_modified_time(directory.path_join(a)) < FileAccess.get_modified_time(directory.path_join(b)))
	for i in files.size() - CACHE_LIMIT:
		DirAccess.remove_absolute(directory.path_join(files[i]))
