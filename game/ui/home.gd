extends Control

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

	var actions := UiStyle.column(6)
	add_child(actions)
	actions.set_anchors_and_offsets_preset(PRESET_BOTTOM_RIGHT)
	actions.offset_left = -282
	actions.offset_right = -26
	actions.offset_top = -158
	actions.offset_bottom = -38
	var feedback := UiStyle.title(notice, 13, UiStyle.MUTED)
	feedback.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	feedback.custom_minimum_size.y = 19
	actions.add_child(feedback)
	var play := UiStyle.button("⚔   ИГРАТЬ", func(): play_requested.emit(), true)
	play.custom_minimum_size.y = 67
	play.add_theme_font_size_override("font_size", 26)
	actions.add_child(play)
	var lobby := UiStyle.button("Лобби", func(): lobby_requested.emit())
	lobby.custom_minimum_size.y = 25
	lobby.flat = true
	lobby.size_flags_horizontal = SIZE_SHRINK_END
	lobby.add_theme_font_size_override("font_size", 13)
	actions.add_child(lobby)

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
	fighter.anchor_left = .339
	fighter.anchor_right = .724
	fighter.anchor_top = .056
	fighter.anchor_bottom = .847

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
	shadow.anchor_left = .446
	shadow.anchor_right = .604
	shadow.anchor_top = .812
	shadow.anchor_bottom = .858
