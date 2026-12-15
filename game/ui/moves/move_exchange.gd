extends Node

signal completed(result: Dictionary)

const Clips = preload("res://game/online/clips.gd")
const SERVER := "wss://parlingmap.ru:8443/play"
const ERRORS := {
	"unavailable": "Каталог приёмов не запущен на игровом сервере.",
	"connection": "Не удалось связаться с библиотекой. Повторите попытку.",
	"offline": "Автор не в сети. Повторите попытку, когда он запустит игру.",
	"database": "Не удалось обновить каталог. Повторите попытку.",
	"busy": "Библиотека занята. Повторите попытку.",
	"disk": "На сервере недостаточно места для обновления каталога.",
	"invalid": "Проверьте название, тип приёма и никнейм.",
	"owner": "Управлять публикацией может только автор.",
	"quota": "Достигнут лимит зарегистрированных приёмов.",
	"asset": "Файл анимации не прошёл проверку или не был загружен.",
	"missing": "Этот приём больше не опубликован.",
	"duplicate": "Такая анимация уже зарегистрирована. Повторная публикация недоступна.",
	"changed": "Анимация отличается от зарегистрированной. Сохраните её как новый приём.",
	"profile": "Не удалось открыть данные профиля для обмена.",
}

var key := ""
var _peer: WebSocketPeer
var _message := ""
var _sent := false
var _reply: Callable
var _deadline := 0
var _asset := false
var _data := PackedByteArray()

static func address() -> String:
	var server := OS.get_environment("FUNFIGHT_SERVER_URL")
	if server.is_empty():
		server = SERVER
	if not server.begins_with("wss://") and not server.begins_with("ws://127.0.0.1:"):
		return ""
	return server.trim_suffix("/play") + "/library"

func _ready() -> void:
	set_process(false)

func request(payload: Dictionary, reply: Callable) -> void:
	cancel()
	if key.is_empty():
		reply.call({"error": "profile"})
		return
	payload.key = key
	_peer = WebSocketPeer.new()
	_peer.inbound_buffer_size = 128 * 1024
	_peer.outbound_buffer_size = 4096
	_peer.max_queued_packets = 32
	var endpoint := address()
	if endpoint.is_empty() or _peer.connect_to_url(endpoint) != OK:
		_peer = null
		reply.call({"error": "connection"})
		return
	_message = JSON.stringify(payload)
	_asset = payload.action == "asset"
	_reply = reply
	_sent = false
	_deadline = Time.get_ticks_msec() + 14_000
	set_process(true)

func cancel() -> void:
	if _peer:
		_peer.close()
		_peer = null
	_reply = Callable()
	_message = ""
	_data = PackedByteArray()
	set_process(false)

func _process(_delta: float) -> void:
	_peer.poll()
	var state := _peer.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN and not _sent:
		if _peer.send_text(_message) != OK:
			_finish({"error": "connection"})
			return
		_sent = true
		_message = ""
	while _peer.get_available_packet_count() > 0:
		var raw := _peer.get_packet()
		if not _peer.was_string_packet():
			if not _asset or raw.is_empty() or raw.size() > 4096 or _data.size() + raw.size() > Clips.DANCE_BYTES:
				_finish({"error": "asset"})
				return
			_data.append_array(raw)
			continue
		var response: Variant = JSON.parse_string(raw.get_string_from_utf8()) if raw.size() <= 32_768 else null
		if response is Dictionary and response.get("done") == true:
			response.data = _data
		_finish(response if response is Dictionary else {"error": "connection"})
		return
	if state == WebSocketPeer.STATE_CLOSED or Time.get_ticks_msec() >= _deadline:
		_finish({"error": "busy" if _peer.get_close_code() == 1013 else "connection"})

func _finish(result: Dictionary) -> void:
	var reply := _reply
	cancel()
	reply.call(result)

func _exit_tree() -> void:
	cancel()

static func message(result: Dictionary) -> String:
	return ERRORS.get(result.get("error"), ERRORS.connection)

func downloaded_bytes() -> int:
	return _data.size()

# One-shot requests live under the persistent source. Godot disconnects closed screens.
func submit(payload: Dictionary) -> void:
	request(payload, _submitted)

func _submitted(result: Dictionary) -> void:
	completed.emit(result)
	queue_free()
