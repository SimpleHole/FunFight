extends "res://game/ui/heroes/hero_preview.gd"

signal rested

const Take = preload("res://game/motion/take.gd")
const Rules = preload("res://game/combat/rules.gd")
const RETURN_TIME := .23
const THUMBNAIL_SIZE := Vector2i(256, 216)

var interactive := false
var playing := false
var elapsed := 0.0
var duration := 0.0
var _return_left := 0.0
var _entry_left := 0.0
var _slot := -1
var _move: Dictionary
var _take: Take
var target: TextureRect

func _ready() -> void:
	motion_size = Vector2i(520, 480) if interactive else THUMBNAIL_SIZE
	super._ready()
	if interactive:
		msaa_3d = Viewport.MSAA_2X

func present_in(image: TextureRect, fallback: Texture2D) -> void:
	target = image
	image.texture = fallback
	if DisplayServer.get_name() == "headless":
		return
	# Render the new pose before exposing the reused viewport texture.
	render_target_update_mode = SubViewport.UPDATE_ALWAYS
	if not RenderingServer.frame_post_draw.is_connected(_present_frame):
		RenderingServer.frame_post_draw.connect(_present_frame, CONNECT_ONE_SHOT)

func _present_frame() -> void:
	if target:
		target.texture = get_texture()
		if is_processing():
			render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE

func still() -> void:
	playing = false
	_return_left = 0
	_slot = -1
	_take = null
	_move = {}
	actor.animate(.6, 0, 0, -1, 0)
	render_target_update_mode = SubViewport.UPDATE_ONCE
	set_process(false)

func play(move: Dictionary, take: Take) -> void:
	_move = move
	_take = take
	_slot = int(move.get("standard", 0 if move.kind == "attack" else 2))
	duration = Rules.duration(move.kind)
	if move.kind == "victory":
		duration = minf(take.length(), 5.0) if take != null else 2.4
		_slot = 0 if take != null else -1
	elapsed = 0.0
	_entry_left = .12 if _return_left > 0 else 0.0
	_return_left = 0.0
	playing = true
	if _entry_left == 0.0:
		actor.animate(.6, 0, 0, _slot, 0, _move, _take)
	activate()

func pose(move: Dictionary, take: Take) -> void:
	play(move, take)
	actor.animate(.6, 0, 0, _slot, .43, move, take)
	playing = false
	set_process(false)
	render_target_update_mode = SubViewport.UPDATE_ALWAYS

func release() -> void:
	playing = false
	_return_left = RETURN_TIME

func clear() -> void:
	target = null
	playing = false
	_return_left = 0.0
	_take = null
	_move = {}
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	set_process(false)

func _process(delta: float) -> void:
	if interactive:
		super._process(delta)
	if playing:
		var pose_weight := 1.0
		if _entry_left > 0.0:
			pose_weight = clampf(delta / _entry_left, 0.0, 1.0)
			_entry_left -= delta
		actor.animate(delta, 0, 0, _slot, elapsed / duration, _move, _take, pose_weight)
		elapsed = fposmod(elapsed + delta, duration)
	elif _return_left > 0.0:
		_return_left -= delta
		if _return_left > 0.0:
			actor.animate(delta, 0, 0, -1, 0)
		else:
			still()
			rested.emit()
