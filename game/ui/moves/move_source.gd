extends Node

signal connected(result: Dictionary)

const Clips = preload("res://game/online/clips.gd")
const Exchange = preload("res://game/ui/moves/move_exchange.gd")
const Profiles = preload("res://game/data/profiles.gd")
const CHUNK_SIZE := 4096

var _directory := ""
var _key := ""
var _peer: WebSocketPeer
var _sent := false
var _hosting := false
var _connect_until := 0
var _retry_at := 0
var _retry_delay := 5_000

func _ready() -> void:
	set_process(false)

func start(profiles: Profiles) -> void:
	var directory := profiles.directory().path_join("share")
	if _directory != directory:
		stop()
		_directory = directory
		_key = profiles.exchange_key()
	if _peer == null and not _key.is_empty() and _has_clips():
		set_process(true)

func stop() -> void:
	if _peer:
		_peer.close()
	_peer = null
	_hosting = false
	_directory = ""
	_key = ""
	_retry_at = 0
	_retry_delay = 5_000
	set_process(false)

func _exit_tree() -> void:
	stop()

func stage(id: String, checksum: String, data: PackedByteArray) -> bool:
	if _directory.is_empty() or DirAccess.make_dir_recursive_absolute(_directory) != OK:
		return false
	var path := _path(id, checksum)
	if FileAccess.file_exists(path) and FileAccess.get_sha256(path) == checksum:
		return true
	var staging := Profiles._staging_path(path)
	var file := FileAccess.open(staging, FileAccess.WRITE)
	if file == null:
		return false
	var written := file.store_buffer(data)
	file.flush()
	written = written and file.get_error() == OK
	file.close()
	if not written or DirAccess.rename_absolute(staging, path) != OK:
		DirAccess.remove_absolute(staging)
		return false
	return true

func _path(id: String, checksum: String) -> String:
	return _directory.path_join(id + "-" + checksum + ".bin")

func drop(id: String) -> void:
	if _directory.is_empty() or not DirAccess.dir_exists_absolute(_directory):
		return
	for name in DirAccess.get_files_at(_directory):
		if _is_snapshot(name) and name.left(32) == id:
			DirAccess.remove_absolute(_directory.path_join(name))
	if not _has_clips():
		if _peer:
			_peer.close()
			_peer = null
		_hosting = false
		set_process(false)

func _has_clips() -> bool:
	if _directory.is_empty() or not DirAccess.dir_exists_absolute(_directory):
		return false
	for name in DirAccess.get_files_at(_directory):
		if _is_snapshot(name):
			return true
	return false

static func _is_snapshot(name: String) -> bool:
	return name.length() == 101 and name.ends_with(".bin") and name[32] == "-" \
		and Clips.is_digest(name.left(32).repeat(2)) and Clips.is_digest(name.substr(33, 64))

func connect_now() -> void:
	if _hosting:
		connected.emit({})
		return
	if _key.is_empty():
		connected.emit({"error": "profile"})
		return
	_retry_at = 0
	set_process(true)

func _connect() -> void:
	_peer = WebSocketPeer.new()
	_peer.inbound_buffer_size = 8192
	_peer.outbound_buffer_size = 8192
	_peer.max_queued_packets = 4
	var address := Exchange.address()
	if address.is_empty() or _peer.connect_to_url(address) != OK:
		_disconnected({"error": "connection"})
		return
	_sent = false
	_connect_until = Time.get_ticks_msec() + 8000

func _disconnected(result: Dictionary) -> void:
	if _peer:
		_peer.close()
	_peer = null
	_hosting = false
	_retry_at = Time.get_ticks_msec() + _retry_delay
	_retry_delay = mini(_retry_delay * 2, 120_000)
	connected.emit(result)

func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if _peer == null:
		if now >= _retry_at:
			_connect()
		return
	_peer.poll()
	var state := _peer.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN and not _sent:
		if _peer.send_text(JSON.stringify({"action": "host", "key": _key})) != OK:
			_disconnected({"error": "connection"})
			return
		_sent = true
	while _peer.get_available_packet_count() > 0:
		var raw := _peer.get_packet()
		var message: Variant = JSON.parse_string(raw.get_string_from_utf8()) if _peer.was_string_packet() and raw.size() <= 1024 else null
		if message is not Dictionary:
			_disconnected({"error": "connection"})
			return
		if not _hosting:
			if message.get("hosting") != true:
				_disconnected(message)
				return
			_hosting = true
			_retry_delay = 5_000
			connected.emit({})
		elif not _send_block(message):
			_disconnected({"error": "connection"})
			return
	if state == WebSocketPeer.STATE_CLOSED or (not _hosting and now >= _connect_until):
		_disconnected({"error": "connection"})

func _send_block(message: Dictionary) -> bool:
	var id := str(message.get("id", ""))
	var checksum := str(message.get("checksum", ""))
	var offset := int(message.get("offset", -1))
	var sequence := int(message.get("sequence", -1))
	if not Clips.is_digest(id + id) or not Clips.is_digest(checksum) or offset < 0 \
			or offset >= Clips.DANCE_BYTES or offset % CHUNK_SIZE != 0 or sequence < 0 or sequence > 0xffffffff:
		return false
	var packet := PackedByteArray()
	packet.resize(4)
	packet.encode_u32(0, sequence)
	var file := FileAccess.open(_path(id, checksum), FileAccess.READ)
	if file and file.get_length() in [Clips.BYTES, Clips.DANCE_BYTES] and offset < file.get_length():
		file.seek(offset)
		packet.append_array(file.get_buffer(mini(CHUNK_SIZE, file.get_length() - offset)))
	return _peer.send(packet) == OK
