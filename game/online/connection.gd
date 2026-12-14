extends Node

signal received(message: Dictionary)
signal binary_received(data: PackedByteArray)
signal lost

const DEFAULT_URL := "wss://parlingmap.ru:8443/play"

var ping_ms := -1
var _wire: WebSocketPeer
var _last_message := 0
var _next_ping := 0

static func server_address() -> String:
	var url := OS.get_environment("FUNFIGHT_SERVER_URL")
	return DEFAULT_URL if url.is_empty() else url

func open(endpoint := "") -> void:
	stop()
	_wire = WebSocketPeer.new()
	_wire.inbound_buffer_size = 524288
	_wire.outbound_buffer_size = 524288
	_wire.max_queued_packets = 64
	_last_message = Time.get_ticks_msec()
	_next_ping = _last_message
	if _wire.connect_to_url(server_address() if endpoint.is_empty() else endpoint) != OK:
		_wire = null
		lost.emit()

func stop() -> void:
	if _wire != null:
		_wire.close(1000)
		_wire = null
	ping_ms = -1

func send(message: Dictionary) -> void:
	if _wire != null and _wire.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_wire.send_text(JSON.stringify(message))

func send_binary(data: PackedByteArray) -> void:
	if _wire != null and _wire.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_wire.send(data)

func _process(_delta: float) -> void:
	if _wire == null:
		return
	var now := Time.get_ticks_msec()
	var wire := _wire
	wire.poll()
	if wire.get_ready_state() == WebSocketPeer.STATE_OPEN:
		while wire.get_available_packet_count() > 0:
			var packet := wire.get_packet()
			_last_message = now
			if wire.was_string_packet():
				var value: Variant = JSON.parse_string(packet.get_string_from_utf8())
				if value is Dictionary:
					if value.get("t") == "pong":
						var sample := maxi(0, now - int(value.get("stamp", now)))
						ping_ms = sample if ping_ms < 0 else roundi(lerpf(ping_ms, sample, .35))
					else:
						received.emit(value)
			else:
				binary_received.emit(packet)
			if wire != _wire:
				return
		if now >= _next_ping:
			_next_ping = now + 750
			send({"t": "ping", "stamp": now})
	var state := wire.get_ready_state()
	var timeout := 8000 if state == WebSocketPeer.STATE_CONNECTING else 4500
	if state == WebSocketPeer.STATE_CLOSED or now - _last_message >= timeout:
		stop()
		lost.emit()
