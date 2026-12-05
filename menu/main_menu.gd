extends Control

# Landing menu for the web/mobile build: pick the demo level or the editable
# sandbox, both of which keep the third-person character and its controls.

signal replace_main_scene(resource: PackedScene)
signal quit

const LEVEL_SCENE: String = "res://level/level.tscn"
const SANDBOX_SCENE: String = "res://sandbox/sandbox.tscn"
const ROLL_SCENE: String = "res://roll/roll.tscn"
const CHAT_SCENE: String = "res://chat/chat.tscn"

const LoadingOverlay = preload("res://menu/loading_overlay.gd")
# The switch used to happen after two frames, which on a phone is one blink: the
# spinner never visibly turned before the heavy instantiate froze the thread.
const MIN_OVERLAY_TIME: float = 0.75

var _content: VBoxContainer = null
var _status: Label = null
var _overlay: Control = null  # borrowed from main; survives the scene swap
var _multi: Dictionary = {}   # mode key -> true when the multiplayer pill is armed
var _lobby: Control = null
var _pending_path: String = ""
var _overlay_since: int = 0


func _ready() -> void:
	Net.joined.connect(_on_net_joined)
	call_deferred("_ready_debug_lobby")
	var bg: ColorRect = ColorRect.new()
	bg.color = Color(0.043, 0.055, 0.075)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var accent: ColorRect = ColorRect.new()
	accent.color = Color(0.95, 0.55, 0.24, 0.9)
	accent.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	accent.offset_top = 0
	accent.offset_bottom = 4
	accent.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(accent)

	var center: CenterContainer = CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	_content = VBoxContainer.new()
	_content.add_theme_constant_override("separation", 24)
	_content.alignment = BoxContainer.ALIGNMENT_CENTER
	center.add_child(_content)
	# keep the accent line just above the title block
	accent.position.y = 0

	var title: Label = Label.new()
	title.text = "GODOT TPS SANDBOX"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 76)
	title.add_theme_color_override("font_color", Color(0.95, 0.95, 0.97))
	_content.add_child(title)

	var subtitle: Label = Label.new()
	subtitle.text = "Third Person Shooter Demo  -  mobile web build"
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.add_theme_font_size_override("font_size", 30)
	subtitle.add_theme_color_override("font_color", Color(0.62, 0.66, 0.74))
	_content.add_child(subtitle)

	var spacer: Control = Control.new()
	spacer.custom_minimum_size = Vector2(0, 26)
	_content.add_child(spacer)

	_content.add_child(_mode_row("DEMO LEVEL", "Shooting gallery with enemies", "level", _on_level))
	_content.add_child(_mode_row("SANDBOX", "Empty stage, tap props to move / rotate / scale", "sandbox", _on_sandbox))
	_content.add_child(_mode_row("ROLL RUN", "Ramp derby: pick an object, let it roll, beat the robots", "roll", _on_roll))
	_content.add_child(_mode_row("ROBOT CHAT", "Talk to the robot: hold to speak or type", "chat", _on_chat))
	# EXIT sits in the same column as the mode buttons instead of stretching
	# across the whole row width.
	var exit_row: HBoxContainer = HBoxContainer.new()
	exit_row.add_theme_constant_override("separation", 12)
	var exit_btn: Button = _make_button("EXIT", "Close the build", _on_exit)
	exit_btn.custom_minimum_size = Vector2(430, 96)
	exit_btn.add_theme_font_size_override("font_size", 32)
	exit_row.add_child(exit_btn)
	var exit_pad: Control = Control.new()
	exit_pad.custom_minimum_size = Vector2(150, 0)
	exit_row.add_child(exit_pad)
	_content.add_child(exit_row)

	_status = Label.new()
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 28)
	_status.add_theme_color_override("font_color", Color(0.55, 0.9, 0.72))
	_content.add_child(_status)

	var note: Label = Label.new()
	note.text = "left stick to move  -  right side to look  -  FIRE / JUMP / AIM"
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.add_theme_font_size_override("font_size", 26)
	note.add_theme_color_override("font_color", Color(0.45, 0.48, 0.55))
	add_child(note)
	note.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	note.offset_top = -84
	note.offset_bottom = -32


func _mode_row(text: String, hint: String, key: String, callback: Callable) -> Control:
	# One row per mode: the big button starts the game, the pill next to it
	# decides whether that start is a solo run or a multiplayer room.
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var main: Button = _make_button(text, hint, callback)
	main.custom_minimum_size = Vector2(430, 110)
	row.add_child(main)
	var pill: Button = Button.new()
	pill.text = "SOLO"
	pill.custom_minimum_size = Vector2(150, 110)
	pill.add_theme_font_size_override("font_size", 28)
	pill.add_theme_stylebox_override("normal", _panel_style(Color(0.09, 0.11, 0.15, 0.92), Color(0.30, 0.34, 0.44, 0.9)))
	pill.add_theme_stylebox_override("hover", _panel_style(Color(0.16, 0.19, 0.26, 0.96), Color(0.95, 0.55, 0.24, 0.9)))
	pill.add_theme_stylebox_override("pressed", _panel_style(Color(0.95, 0.55, 0.24, 0.9), Color(1, 1, 1, 0.9)))
	pill.add_theme_stylebox_override("focus", _panel_style(Color(0.16, 0.19, 0.26, 0.96), Color(0.95, 0.55, 0.24, 0.9)))
	pill.add_theme_color_override("font_color", Color(0.72, 0.78, 0.9))
	pill.pressed.connect(func() -> void:
		var on: bool = not bool(_multi.get(key, false))
		_multi[key] = on
		pill.text = "MP" if on else "SOLO"
		pill.add_theme_color_override("font_color", Color(0.95, 0.78, 0.35) if on else Color(0.72, 0.78, 0.9))
	)
	row.add_child(pill)
	_multi[key] = false
	return row


func _make_button(text: String, hint: String, callback: Callable) -> Button:
	var button: Button = Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(560, 110)
	button.add_theme_font_size_override("font_size", 40)
	button.add_theme_color_override("font_color", Color(0.92, 0.93, 0.96))
	button.add_theme_color_override("font_hover_color", Color(1, 1, 1))
	button.add_theme_color_override("font_pressed_color", Color(1, 1, 1))
	button.tooltip_text = hint

	var normal: StyleBoxFlat = _panel_style(Color(0.11, 0.13, 0.18, 0.92), Color(0.30, 0.34, 0.44, 0.9))
	var hover: StyleBoxFlat = _panel_style(Color(0.16, 0.19, 0.26, 0.96), Color(0.95, 0.55, 0.24, 0.9))
	var pressed: StyleBoxFlat = _panel_style(Color(0.95, 0.55, 0.24, 0.9), Color(1, 1, 1, 0.9))
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", pressed)
	button.add_theme_stylebox_override("focus", hover)
	button.pressed.connect(callback)
	return button


func _panel_style(fill: Color, border: Color) -> StyleBoxFlat:
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(2)
	style.set_corner_radius_all(14)
	style.content_margin_left = 24
	style.content_margin_right = 24
	return style


func _loading() -> Control:
	if _overlay == null or not _overlay.is_inside_tree():
		var root: Node = get_parent()
		if root != null and "loading" in root:
			_overlay = root.loading
		if _overlay == null:
			_overlay = LoadingOverlay.new()
			add_child(_overlay)
	return _overlay


func _enter(key: String, path: String, label: String) -> void:
	if bool(_multi.get(key, false)):
		_open_lobby(key, label)
		return
	_begin_scene(path, label)


func _ready_debug_lobby() -> void:
	# Local only: LOBBY_DEBUG=sandbox|join jumps straight into the 2P panel.
	if not OS.has_environment("LOBBY_DEBUG"):
		return
	_open_lobby("sandbox", "SANDBOX")
	if OS.get_environment("LOBBY_DEBUG") == "join":
		_lobby._on_join()


func _open_lobby(key: String, label: String) -> void:
	_status.text = ""
	_set_buttons_enabled(false)
	if _lobby == null or not is_instance_valid(_lobby):
		_lobby = preload("res://net/net_lobby.gd").new()
		add_child(_lobby)
		_lobby.closed.connect(func() -> void: _set_buttons_enabled(true))
	_lobby.open(key, label)


func _on_level() -> void:
	if bool(_multi.get("level", false)):
		_open_lobby("level", "DEMO LEVEL")
		return
	_status.text = ""
	if LevelHost.has_level():
		_begin_scene(LEVEL_SCENE, "LOADING DEMO LEVEL")
		return
	_set_buttons_enabled(false)
	var ov: Control = _loading()
	ov.open("DOWNLOADING LEVEL")
	_overlay.set_note("first run only - cached afterwards")
	_status.add_theme_color_override("font_color", Color(0.95, 0.72, 0.35))
	_status.text = "DOWNLOADING LEVEL 0%"
	var on_progress: Callable = func(ratio: float) -> void:
		_status.text = "DOWNLOADING LEVEL %d%%" % int(ratio * 100.0)
		if _overlay != null:
			_overlay.set_progress(ratio)
	var on_fail: Callable = func(reason: String) -> void:
		_status.text = reason
		if _overlay != null:
			_overlay.set_note(reason)
		_set_buttons_enabled(true)
	LevelHost.progress.connect(on_progress)
	LevelHost.failed.connect(on_fail)
	LevelHost.ensure(func(ok: bool) -> void:
		if LevelHost.progress.is_connected(on_progress):
			LevelHost.progress.disconnect(on_progress)
		if LevelHost.failed.is_connected(on_fail):
			LevelHost.failed.disconnect(on_fail)
		if not ok:
			return
		_status.add_theme_color_override("font_color", Color(0.55, 0.9, 0.72))
		_status.text = "LEVEL READY"
		_begin_scene(LEVEL_SCENE, "LOADING DEMO LEVEL")
	)


func _set_buttons_enabled(on: bool) -> void:
	for child in _content.get_children():
		if child is Button:
			child.disabled = not on
		elif child is HBoxContainer:
			for sub in child.get_children():
				if sub is Button:
					sub.disabled = not on


func _on_sandbox() -> void:
	_enter("sandbox", SANDBOX_SCENE, "SANDBOX")


func _on_roll() -> void:
	_enter("roll", ROLL_SCENE, "ROLL RUN")


func _on_chat() -> void:
	_enter("chat", CHAT_SCENE, "ROBOT CHAT")


# Scene hand-off: the spinner is drawn first, the scene is read on a worker
# thread, and only then does the switch happen. Reading it on the main thread
# was what froze the screen: the frame that would have shown the click never got
# presented.
func _begin_scene(path: String, label: String) -> void:
	_set_buttons_enabled(false)
	var ov: Control = _loading()
	ov.open(label)
	_overlay_since = Time.get_ticks_msec()
	var err: int = ResourceLoader.load_threaded_request(path, "PackedScene", true)
	if err != OK:
		replace_main_scene.emit(ResourceLoader.load(path))
		return
	_pending_path = path
	set_process(true)


func _hold_overlay() -> void:
	# Let the wheel turn for a real moment, and make sure the overlay frame is
	# actually presented before the thread blocks on instantiate.
	var deadline: int = _overlay_since + int(MIN_OVERLAY_TIME * 1000.0)
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw


func _process(_delta: float) -> void:
	if _pending_path == "":
		return
	var info: Array = []
	var status: int = ResourceLoader.load_threaded_get_status(_pending_path, info)
	if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		if info.size() > 0 and _overlay != null:
			_overlay.set_progress(clampf(float(info[0]), 0.0, 0.99))
		return
	if status == ResourceLoader.THREAD_LOAD_LOADED:
		var scene: PackedScene = ResourceLoader.load_threaded_get(_pending_path) as PackedScene
		_pending_path = ""
		if _overlay != null:
			_overlay.set_progress(1.0)
			_overlay.set_note("building scene...")
		await _hold_overlay()
		set_process(false)
		replace_main_scene.emit(scene)
		return
	_pending_path = ""
	set_process(false)
	if _overlay != null:
		_overlay.set_note("LOAD FAILED - TAP AGAIN")
	_set_buttons_enabled(true)


func _on_net_joined() -> void:
	if _lobby != null and is_instance_valid(_lobby):
		_lobby.visible = false
	_set_buttons_enabled(true)
	var key: String = Net.mode_id
	var path: String = SANDBOX_SCENE
	var label: String = "MP SANDBOX"
	match key:
		"level":
			path = LEVEL_SCENE
			label = "MP DEMO LEVEL"
		"roll":
			path = ROLL_SCENE
			label = "MP ROLL RUN"
		"chat":
			path = CHAT_SCENE
			label = "MP ROBOT CHAT"
	if key == "level" and not LevelHost.has_level():
		_status.text = "DOWNLOADING THE LEVEL PACK FOR BOTH PLAYERS..."
		LevelHost.ensure(func() -> void: _begin_scene(path, label))
		return
	_begin_scene(path, label)


func _on_exit() -> void:
	if OS.has_feature("web"):
		# Browsers only let a page close a tab it opened itself, so try, and if
		# the tab still exists drop a full screen "close me" card over the game.
		var js: String = """
(function(){
  try { window.open('', '_self'); window.close(); } catch (e) {}
  setTimeout(function(){
    if (window.closed) { return; }
    var d = document.createElement('div');
    d.style.cssText = 'position:fixed;inset:0;z-index:9999;background:#05070c;color:#eef2ff;' +
      'font-family:system-ui,-apple-system,sans-serif;display:flex;flex-direction:column;' +
      'align-items:center;justify-content:center;gap:18px;text-align:center;padding:24px';
    d.innerHTML = '<div style="font-size:15px;letter-spacing:2px;opacity:.6">SESSION ENDED</div>' +
      '<div style="font-size:26px;font-weight:600">Close this tab to finish</div>' +
      '<div style="font-size:15px;opacity:.7;max-width:320px;line-height:1.5">' +
      'This browser does not let the page close itself. Swipe or tap the tab close button above.</div>';
    document.body.appendChild(d);
  }, 500);
})();
"""
		if JavaScriptBridge.get_interface("window") != null:
			JavaScriptBridge.eval(js, true)
		else:
			_status.text = "SESSION ENDED - close this tab"
	else:
		quit.emit()
		get_tree().quit()
