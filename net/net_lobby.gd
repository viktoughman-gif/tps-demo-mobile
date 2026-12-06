extends Control

# Multiplayer lobby for 1-4 players, CS-style: create a room and you are already
# in the game, or tap a room that is listed and you are in. No code is typed
# anywhere in the default flow, because the board already knows every open room.

signal closed

var _panel: PanelContainer = null
var _col: VBoxContainer = null
var _diag: Label = null
var _title: Label = null
var _status: Label = null
var _rooms_head: Label = null
var _rooms_box: VBoxContainer = null
var _buttons: HBoxContainer = null
var _lock: Button = null
var _lock_on: bool = false
var _back: Button = null
var _pad_view: VBoxContainer = null
var _pad_head: Label = null
var _pad_slots: Label = null
var _pad_text: String = ""
var _pad_code: String = ""
var _pad_mode: String = ""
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
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 16)
	margin.add_theme_constant_override("margin_bottom", 16)
	add_child(margin)

	var center: CenterContainer = CenterContainer.new()
	margin.add_child(center)

	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", _card())
	center.add_child(_panel)

	_col = VBoxContainer.new()
	_col.add_theme_constant_override("separation", 16)
	_panel.add_child(_col)

	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 38)
	_title.add_theme_color_override("font_color", Color(0.96, 0.96, 0.98))
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_col.add_child(_title)

	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 22)
	_status.add_theme_color_override("font_color", Color(0.60, 0.67, 0.80))
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_col.add_child(_status)
	_diag = Label.new()
	_diag.add_theme_font_size_override("font_size", 14)
	_diag.add_theme_color_override("font_color", Color(0.45, 0.52, 0.62))
	_diag.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_diag.visible = false
	_col.add_child(_diag)

	_rooms_head = Label.new()
	_rooms_head.text = "OPEN ROOMS  ·  TAP ONE TO JOIN"
	_rooms_head.add_theme_font_size_override("font_size", 20)
	_rooms_head.add_theme_color_override("font_color", Color(0.72, 0.78, 0.9))
	_rooms_head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_col.add_child(_rooms_head)

	_rooms_box = VBoxContainer.new()
	_rooms_box.add_theme_constant_override("separation", 10)
	_col.add_child(_rooms_box)

	_buttons = HBoxContainer.new()
	_buttons.add_theme_constant_override("separation", 12)
	_col.add_child(_buttons)
	_buttons.add_child(_pill("CREATE ROOM", _on_host))
	_buttons.add_child(_pill("REFRESH", _on_refresh))
	_lock = _pill("ROOM CODE  ·  OFF", _toggle_lock)
	_lock.custom_minimum_size = Vector2(0, 64)
	_lock.add_theme_font_size_override("font_size", 24)
	_col.add_child(_lock)
	_back = _pill("BACK", _on_back)
	_col.add_child(_back)

	# Four digit entry view, only ever shown for a room that is actually locked.
	_pad_view = VBoxContainer.new()
	_pad_view.add_theme_constant_override("separation", 8)
	_pad_view.visible = false
	_col.add_child(_pad_view)
	_pad_head = Label.new()
	_pad_head.add_theme_font_size_override("font_size", 23)
	_pad_head.add_theme_color_override("font_color", Color(0.72, 0.78, 0.9))
	_pad_head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pad_view.add_child(_pad_head)
	_pad_slots = Label.new()
	_pad_slots.add_theme_font_size_override("font_size", 54)
	_pad_slots.add_theme_color_override("font_color", Color(0.98, 0.96, 0.9))
	_pad_slots.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pad_view.add_child(_pad_slots)
	var grid: GridContainer = GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	_pad_view.add_child(grid)
	for d in ["1", "2", "3", "4", "5", "6", "7", "8", "9", "DEL", "0", "<"]:
		var k: Button = _pill(d, func() -> void: _pad_press(d))
		k.custom_minimum_size = Vector2(0, 74)
		k.add_theme_font_size_override("font_size", 30)
		k.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(k)
	_pad_slots.text = "_ _ _ _"

	Net.status.connect(_on_status)
	Net.failed.connect(_on_failed)
	Net.diag.connect(func(_l): _refresh_diag())
	Net.rooms_found.connect(_on_rooms)
	visible = false


func open(mode_id: String, mode_label: String) -> void:
	_mode_id = mode_id
	_mode_label = mode_label
	_title.text = _mode_label + "  ·  UP TO 4 PLAYERS"
	var vp: Vector2 = get_viewport_rect().size
	_col.custom_minimum_size = Vector2(clampf(vp.x * 0.96, 360.0, 660.0), 0)
	_status.text = "Tap a room to drop in, or create one."
	_show_main()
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
	b.custom_minimum_size = Vector2(0, 76)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 30)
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
	# A second look shortly after the first catches a room whose advert was already
	# on its way; one scan alone showed a board that was a beat too old.
	await get_tree().create_timer(1.5).timeout
	Net.scan_rooms(true)


func _on_rooms(rooms: Array) -> void:
	_clear_rooms()
	for r in rooms:
		var code: String = str(r.get("code", ""))
		var mode: String = str(r.get("mode", "")).to_upper()
		var count: int = int(r.get("count", 2))
		var locked: bool = bool(r.get("locked", false))
		var b: Button = Button.new()
		b.text = "%s  ·  %d/4  ·  %s" % [mode if mode != "" else "ROOM", count, "CODE NEEDED" if locked else "TAP TO JOIN"]
		b.custom_minimum_size = Vector2(0, 70)
		b.add_theme_font_size_override("font_size", 26)
		b.add_theme_color_override("font_color", Color(0.88, 0.92, 0.99))
		b.add_theme_stylebox_override("normal", _box(Color(0.10, 0.13, 0.18, 1.0), Color(0.85, 0.62, 0.28, 0.75)))
		b.add_theme_stylebox_override("hover", _box(Color(0.20, 0.22, 0.28, 1.0), Color(0.95, 0.55, 0.24, 0.95)))
		b.add_theme_stylebox_override("pressed", _box(Color(0.95, 0.55, 0.24, 0.95), Color(1, 1, 1, 0.95)))
		b.add_theme_stylebox_override("focus", _box(Color(0.10, 0.13, 0.18, 1.0), Color(0.85, 0.62, 0.28, 0.75)))
		b.pressed.connect(func() -> void: _on_room_tap(code, locked, mode))
		_rooms_box.add_child(b)
	if rooms.is_empty():
		var hint: Label = Label.new()
		hint.text = "NO ROOMS YET  ·  CREATE ONE, OR TAP REFRESH"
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
	var pw: String = ""
	if _lock_on:
		for i in 4:
			pw += str(randi() % 10)
		_status.text = "ROOM CODE  %s   ·   TELL YOUR FRIENDS" % pw
	else:
		_status.text = "OPENING ROOM..."
	Net.start_host(_mode_id, pw)


func _start_join(code: String, pw: String = "", mode: String = "") -> void:
	Net.scan_rooms(false)
	_status.text = "JOINING..."
	Net.start_join(code, pw, mode)


func _toggle_lock() -> void:
	_lock_on = not _lock_on
	_lock.text = "ROOM CODE  ·  ON" if _lock_on else "ROOM CODE  ·  OFF"
	_lock.add_theme_color_override("font_color", Color(0.98, 0.76, 0.42) if _lock_on else Color(0.86, 0.90, 0.98))


func _on_room_tap(code: String, locked: bool, mode: String = "") -> void:
	if not locked:
		_start_join(code, "", mode)
		return
	_pad_code = code
	_pad_mode = mode
	_pad_text = ""
	_pad_head.text = "THIS ROOM NEEDS ITS 4-DIGIT CODE"
	_pad_slots.text = "_ _ _ _"
	_pad_view.visible = true
	_rooms_box.visible = false
	_rooms_head.visible = false
	_buttons.visible = false
	_lock.visible = false
	_back.visible = false


func _show_main() -> void:
	_pad_view.visible = false
	_rooms_box.visible = true
	_rooms_head.visible = true
	_buttons.visible = true
	_lock.visible = true
	_back.visible = true
	_pad_text = ""


func _pad_press(d: String) -> void:
	if d == "DEL":
		_pad_text = _pad_text.substr(0, maxi(0, _pad_text.length() - 1))
	elif d == "<":
		_show_main()
		return
	elif _pad_text.length() < 4:
		_pad_text += d
	var slots: String = ""
	for i in 4:
		slots += (_pad_text[i] if i < _pad_text.length() else "_") + (" " if i < 3 else "")
	_pad_slots.text = slots
	if _pad_text.length() == 4:
		# Same feel as a phone verification code: the fourth digit submits itself.
		_start_join(_pad_code, _pad_text, _pad_mode)


func _on_status(text: String) -> void:
	_status.add_theme_color_override("font_color", Color(0.60, 0.67, 0.80))
	_status.text = text


func _refresh_diag() -> void:
	if _diag == null:
		return
	var tail: String = str(Net.call("diag_tail"))
	_diag.text = tail
	_diag.visible = tail != ""


func _on_failed(reason: String) -> void:
	_show_main()
	_status.add_theme_color_override("font_color", Color(0.95, 0.55, 0.4))
	_status.text = reason
	# Nothing is running any more, so give the player the list back.
	Net.scan_rooms(true)
