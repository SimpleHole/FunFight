extends Control

signal friends_requested
signal create_requested
signal play_requested
signal lobby_requested

const UiStyle = preload("res://game/ui/skin.gd")
const Preview = preload("res://game/ui/heroes/hero_preview.gd")
const HeroModels = preload("res://game/data/hero_models.gd")

var notice := ""
var hero_id := HeroModels.DEFAULT_ID

func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	UiStyle.shade(self, Vector2(0, .69), Vector2(0, 1),
		[Color("#0b090800"), Color("#070608a8")], [0, 1])
	_add_hero()

	UiStyle.shade(self, Vector2.ZERO, Vector2(.56, 0),
		[Color("#0c1019d0"), Color("#0c101900")], [0, 1])
	var actions := UiStyle.column(12)
	UiStyle.place(actions, self, Vector2(74, 283), Vector2(355, 258))
	var friends := UiStyle.button("Играть с друзьями", func(): friends_requested.emit(), true)
	var create := UiStyle.button("Создать движение", func(): create_requested.emit())
	for button: Button in [friends, create]:
		button.custom_minimum_size.y = 68
		button.add_theme_font_size_override("font_size", 24)
		actions.add_child(button)
	var row := UiStyle.row(10)
	actions.add_child(row)
	var play := UiStyle.button("⚔   ИГРАТЬ", func(): play_requested.emit())
	play.tooltip_text = "Быстрый поиск соперника"
	play.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(play)
	var lobby := UiStyle.button("Лобби", func(): lobby_requested.emit())
	lobby.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(lobby)
	var feedback := UiStyle.notice(notice, 14, UiStyle.MUTED)
	actions.add_child(feedback)

func _add_hero() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var preview := Preview.new()
	preview.showcase = true
	add_child(preview)
	var path := HeroModels.path_for(hero_id)
	var model := ResourceLoader.load(path, "PackedScene") as PackedScene if not path.is_empty() else null
	if not preview.open_model(hero_id, model) and not preview.open_model(HeroModels.DEFAULT_ID, null):
		preview.queue_free()
		return
	preview.activate()
	_add_contact_shadow()
	var fighter := UiStyle.texture(preview.get_texture(), Vector2.ZERO)
	add_child(fighter)
	fighter.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	fighter.anchor_left = .458
	fighter.anchor_right = .968
	fighter.anchor_top = .063
	fighter.anchor_bottom = .989

func _add_contact_shadow() -> void:
	var gradient := Gradient.new()
	gradient.colors = PackedColorArray([Color("#0a0707a8"), Color("#0a070700")])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(.5, .5)
	texture.fill_to = Vector2(1, .5)
	var shadow := UiStyle.texture(texture, Vector2.ZERO)
	shadow.stretch_mode = TextureRect.STRETCH_SCALE
	add_child(shadow)
	shadow.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	shadow.anchor_left = .587
	shadow.anchor_right = .839
	shadow.anchor_top = .926
	shadow.anchor_bottom = .986
