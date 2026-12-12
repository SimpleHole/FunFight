extends RefCounted

const PATH := "user://display_and_audio.cfg"
const EFFECTS_BUS := &"Fight Effects"
const DEFAULTS := {
	"fullscreen": false,
	"width": 1280,
	"vsync": true,
	"quality": 1,
	"taa": false,
	"shadows": true,
	"glow": true,
	"master": 100,
	"effects": 100,
	"fps": false,
}

var values := DEFAULTS.duplicate()
var storage_path := PATH

func load_saved() -> void:
	var config := ConfigFile.new()
	if config.load(storage_path) != OK:
		return
	for key: String in DEFAULTS:
		var setting: Variant = config.get_value("settings", key, DEFAULTS[key])
		if typeof(setting) == typeof(DEFAULTS[key]):
			values[key] = setting
	values.width = clampi(values.width, 960, 7680)
	values.quality = clampi(values.quality, 0, 2)
	values.master = clampi(values.master, 0, 100)
	values.effects = clampi(values.effects, 0, 100)

func save(next: Dictionary) -> Error:
	var config := ConfigFile.new()
	for key: String in DEFAULTS:
		config.set_value("settings", key, next[key])
	var staging := storage_path + ".pending"
	var result := config.save(staging)
	if result == OK:
		result = DirAccess.rename_absolute(staging, storage_path)
	if result != OK:
		if FileAccess.file_exists(staging):
			DirAccess.remove_absolute(staging)
		return result
	values = next.duplicate()
	return OK

func apply(window: Window, arena: Node3D) -> void:
	window.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X][values.quality]
	window.use_taa = values.taa
	arena.apply_graphics(values.shadows, values.glow)
	if DisplayServer.get_name() != "headless":
		var mode := Window.MODE_FULLSCREEN if values.fullscreen else Window.MODE_WINDOWED
		if window.mode != mode:
			window.mode = mode
		if mode == Window.MODE_WINDOWED:
			window.size = display_size(window.current_screen, values.width)
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if values.vsync else DisplayServer.VSYNC_DISABLED)
	var effects := AudioServer.get_bus_index(EFFECTS_BUS)
	if effects < 0:
		AudioServer.add_bus()
		effects = AudioServer.bus_count - 1
		AudioServer.set_bus_name(effects, EFFECTS_BUS)
	AudioServer.set_bus_volume_linear(0, values.master / 100.0)
	AudioServer.set_bus_volume_linear(effects, values.effects / 100.0)

static func display_size(screen: int, width: int) -> Vector2i:
	var area := DisplayServer.screen_get_usable_rect(screen).size
	if area.x > 0 and area.y > 0:
		width = mini(width, mini(area.x, floori(area.y * 16.0 / 9)))
	return Vector2i(width, floori(width * 9.0 / 16))
