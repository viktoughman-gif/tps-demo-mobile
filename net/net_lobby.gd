extends Control

# Multiplayer lobby for 1-4 players, CS-style: create a room and you are already
# in the game, or tap a room that is listed and you are in. No code is typed
# anywhere in the default flow, because the board already knows every open room.

signal closed

var _panel: PanelContainer = null
var _col: VBoxContainer = null
var _title: Label = null
var _status: Label = null
var _rooms_head: Label = null
var _rooms_box: VBoxContainer = null
var _buttons: HBoxContainer = null
var _mode_id: String = ""
var _mode_label: String = ""


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg: ColorRect = ColorRect.new()
	bg.color = Color(0.02, 0.03, 0.05, 0.95)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var margin: MarginContainer = MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 16)
	margin.add_theme_constant_override("margin_bottom", 16)
	add_child(margin)

	var center: CenterContainer = CenterContainer.new()
	margin.add_child(center)

	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", _card())
	center.add_child(_panel)

	_col = VBoxContainer.new()
	_col.add_theme_constant_override("separation", 10)
	_panel.add_child(_col)

	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 30)
	_title.add_theme_color_override("font_color", Color(0.96, 0.96, 0.98))
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_col.add_child(_title)

	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 18)
	_status.add_theme_color_override("font_color", Color(0.60, 0.67, 0.80))
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_col.add_child(_status)

	_rooms_head = Label.new()
	_rooms_head.text = "OPEN ROOMS  ·  TAP ONE TO JOIN"
	_rooms_head.add_theme_font_size_override("font_size", 17)
	_rooms_head.add_theme_color_override("font_color", Color(0.72, 0.78, 0.9))
	_rooms_head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_col.add_child(_rooms_head)

	_rooms_box = VBoxContainer.new()
	_rooms_box.add_theme_constant_override("separation", 6)
	_col.add_child(_rooms_box)

	_buttons = HBoxContainer.new()
	_buttons.add_theme_constant_override("separation", 8)
	_col.add_child(_buttons)
	_buttons.add_child(_pill("CREATE ROOM", _on_host))
	_buttons.add_child(_pill("REFRESH", _on_refresh))
	_col.add_child(_pill("BACK", _on_back))

	Net.status.connect(_on_status)
	Net.failed.connect(_on_failed)
	Net.rooms_found.connect(_on_rooms)
	visible = false


func open(mode_id: String, mode_label: String) -> void:
	_mode_id = mode_id
	_mode_label = mode_label
	_title.text = _mode_label + "  ·  UP TO 4 PLAYERS"
	var vp: Vector2 = get_viewport_rect().size
	_col.custom_minimum_size = Vector2(clampf(vp.x * 0.92, 340.0, 500.0), 0)
	_status.text = "Tap a room to drop in, or create one."
	_clear_rooms()
	visible = true
	Net.reset()
	Net.scan_rooms(true)


func _on_back() -> void:
	Net.scan_rooms(false)
	Net.reset()
	visible = false
	closed.emit()


func _card() -> StyleBoxFlat:
	var s: StyleBoxFlat = StyleBoxFlat.new()
	s.bg_color = Color(0.07, 0.09, 0.13, 0.99)
	s.border_color = Color(0.30, 0.35, 0.45, 0.9)
	s.set_border_width_all(2)
	s.set_corner_radius_all(18)
	s.content_margin_left = 18
	s.content_margin_right = 18
	s.content_margin_top = 14
	s.content_margin_bottom = 14
	return s


func _box(bg: Color, border: Color) -> StyleBoxFlat:
	var s: StyleBoxFlat = StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(2)
	s.set_corner_radius_all(10)
	s.content_margin_left = 8
	s.content_margin_right = 8
	s.content_margin_top = 4
	s.content_margin_bottom = 4
	return s


func _pill(text: String, cb: Callable) -> Button:
	var b: Button = Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 60)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 24)
	b.add_theme_color_override("font_color", Color(0.86, 0.90, 0.98))
	b.add_theme_stylebox_override("normal", _box(Color(0.12, 0.14, 0.20, 1.0), Color(0.32, 0.37, 0.48, 0.95)))
	b.add_theme_stylebox_override("hover", _box(Color(0.17, 0.20, 0.27, 1.0), Color(0.95, 0.55, 0.24, 0.95)))
	b.add_theme_stylebox_override("pressed", _box(Color(0.95, 0.55, 0.24, 0.95), Color(1, 1, 1, 0.95)))
	b.add_theme_stylebox_override("focus", _box(Color(0.17, 0.20, 0.27, 1.0), Color(0.95, 0.55, 0.24, 0.95)))
	b.pressed.connect(cb)
	return b


func _clear_rooms() -> void:
	for c in _rooms_box.get_children():
		c.queue_free()


func _on_refresh() -> void:
	_clear_rooms()
	Net.scan_rooms(true)
	_status.text = "REFRESHING ROOM LIST..."


func _on_rooms(rooms: Array) -> void:
	_clear_rooms()
	for r in rooms:
		var code: String = str(r.get("code", ""))
		var mode: String = str(r.get("mode", "")).to_upper()
		var count: int = int(r.get("count", 2))
		var b: Button = Button.new()
		b.text = "%s  ·  %d/4  ·  TAP TO JOIN" % [mode if mode != "" else "ROOM", count]
		b.custom_minimum_size = Vector2(0, 54)
		b.add_theme_font_size_override("font_size", 20)
		b.add_theme_color_override("font_color", Color(0.88, 0.92, 0.99))
		b.add_theme_stylebox_override("normal", _box(Color(0.10, 0.13, 0.18, 1.0), Color(0.85, 0.62, 0.28, 0.75)))
		b.add_theme_stylebox_override("hover", _box(Color(0.20, 0.22, 0.28, 1.0), Color(0.95, 0.55, 0.24, 0.95)))
		b.add_theme_stylebox_override("pressed", _box(Color(0.95, 0.55, 0.24, 0.95), Color(1, 1, 1, 0.95)))
		b.add_theme_stylebox_override("focus", _box(Color(0.10, 0.13, 0.18, 1.0), Color(0.85, 0.62, 0.28, 0.75)))
		b.pressed.connect(func() -> void: _start_join(code))
		_rooms_box.add_child(b)
	if rooms.is_empty():
		var hint: Label = Label.new()
		hint.text = "NO ROOMS YET - CREATE ONE"
		hint.add_theme_font_size_override("font_size", 18)
		hint.add_theme_color_override("font_color", Color(0.55, 0.60, 0.70))
		hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_rooms_box.add_child(hint)


func _on_host() -> void:
	# Creation is the whole action: the host enters right away and the room keeps
	# advertising itself from inside the level.
	if OS.has_environment("NET_DEBUG"):
		print("[net] create pressed mode=%s" % _mode_id)
	Net.scan_rooms(false)
	_status.text = "OPENING ROOM..."
	Net.start_host(_mode_id)


func _start_join(code: String) -> void:
	Net.scan_rooms(false)
	_status.text = "JOINING..."
	Net.start_join(code)


func _on_status(text: String) -> void:
	_status.add_theme_color_override("font_color", Color(0.60, 0.67, 0.80))
	_status.text = text


func _on_failed(reason: String) -> void:
	_status.add_theme_color_override("font_color", Color(0.95, 0.55, 0.4))
	_status.text = reason
	# Nothing is running any more, so give the player the list back.
	Net.scan_rooms(true)
