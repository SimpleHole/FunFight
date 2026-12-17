extends Node

signal changed
signal standings(data: Dictionary)

var ratings_available := false
signal feedback(action: String, player_id: String, code: String)

const Connection = preload("res://game/online/connection.gd")
const Profiles = preload("res://game/data/profiles.gd")
const MESSAGES := {
	"sent": "Запрос дружбы отправлен.",
	"pending": "Запрос уже отправлен.",
	"incoming": "Этот игрок уже отправил вам запрос.",
	"already_friends": "Вы уже друзья.",
	"accepted": "Друг добавлен.",
	"declined": "Запрос отклонён.",
	"no_request": "Этот запрос уже обработан.",
	"invalid_id": "Проверьте ID игрока.",
	"unknown_id": "Игрок с таким ID не найден.",
	"friend_limit": "Достигнут лимит друзей и заявок.",
	"offline": "Связь с друзьями недоступна. Повторите попытку.",
}

var player_id := ""
var friends: Array = []
var incoming: Array = []
var outgoing: Array = []
var invites: Array = []
var connected := false
var connecting := false
var reconnecting := false
var _account := ""
var _key := ""
var _name := ""
var _endpoint := ""
var _retry_at := 0
var _retry_delay := 1500
var _net := Connection.new()

func _ready() -> void:
	add_child(_net)
	_net.received.connect(_receive)
	_net.lost.connect(_lost)
	set_process(false)

func _exit_tree() -> void:
	_net.stop()

func start(profiles: Profiles) -> void:
	if _account == profiles.account:
		return
	stop()
	_account = profiles.account
	_key = profiles.friends_key()
	_name = str(profiles.profile.nickname).strip_edges().left(32)
	var address := Connection.server_address()
	if address.begins_with("wss://") or address.begins_with("ws://127.0.0.1:"):
		_endpoint = address.trim_suffix("/play") + "/friends"
	if not _key.is_empty() and not _endpoint.is_empty():
		connecting = true
		_net.open(_endpoint)

func stop() -> void:
	_net.stop()
	_account = ""
	_key = ""
	_name = ""
	_endpoint = ""
	player_id = ""
	friends = []
	incoming = []
	outgoing = []
	invites = []
	ratings_available = false
	connected = false
	connecting = false
	reconnecting = false
	_retry_delay = 1500
	set_process(false)
	changed.emit()

func update_name(value: String) -> void:
	_name = value.strip_edges().left(32)
	if connected:
		_net.send({"t": "name", "name": _name})

func attach_to(intent: Dictionary) -> void:
	if not _key.is_empty() and not _endpoint.is_empty():
		intent.merge({"friend_key": _key, "nickname": _name})

func unread_count() -> int:
	var count := 0
	for request: Dictionary in incoming:
		if request.unread:
			count += 1
	return count

func request_friend(value: String) -> void:
	var target := value.strip_edges().to_upper()
	if not connected:
		feedback.emit("request", target, "offline")
		return
	_net.send({"t": "request", "id": target})

func answer(target: String, accept: bool) -> void:
	if connected:
		_net.send({"t": "answer", "id": target, "accept": accept})

func mark_seen() -> void:
	var ids: Array[String] = []
	for request: Dictionary in incoming:
		if request.unread:
			ids.append(request.id)
	if connected and not ids.is_empty():
		_net.send({"t": "seen", "ids": ids})

func request_standings() -> void:
	if ratings_available:
		_net.send({"t": "leaderboard"})

func _receive(message: Dictionary) -> void:
	match message.get("t"):
		"friends_connected":
			_net.send({"t": "auth", "key": _key, "name": _name})
		"leaderboard":
			standings.emit(message)
		"friends":
			ratings_available = message.get("ratings", false)
			player_id = message.id
			friends = message.friends
			incoming = message.incoming
			outgoing = message.outgoing
			invites = message.invites
			connected = true
			connecting = false
			reconnecting = false
			_retry_delay = 1500
			changed.emit()
		"friend_feedback":
			feedback.emit(message.action, message.id, message.code)

func _lost() -> void:
	ratings_available = false
	connected = false
	connecting = false
	invites = []
	for friend: Dictionary in friends:
		friend.online = false
	reconnecting = not _account.is_empty() and not _endpoint.is_empty()
	if reconnecting:
		_retry_at = Time.get_ticks_msec() + _retry_delay
		_retry_delay = mini(20000, _retry_delay * 2)
		set_process(true)
	changed.emit()

func _process(_delta: float) -> void:
	if Time.get_ticks_msec() >= _retry_at:
		set_process(false)
		_net.open(_endpoint)
