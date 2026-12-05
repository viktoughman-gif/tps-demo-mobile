extends Control

# Multiplayer lobby, 1-4 players.
#
# Rooms advertise themselves on a public board, so the usual flow is: tap an
# room that is already listed and you are in. The six digit pad stays as a
# fallback for when the board is slow or the room is outside the window.

signal closed

var _panel: PanelContainer = null
var _col: VBoxContainer = null
var _title: Label = null
var _status: Label = null
var _pick: HBoxContainer = null
var _rooms_head: Label = null
var _rooms_box: VBoxContainer = null
var _host_row: VBoxContainer = null
var _join_row: VBoxContainer = null
var _code_label: Label = null
var _slots: HBoxContainer = null
var _slot_labels: Array[Label] = []
var _keypad: GridContainer = null
var _mode_id: String = ""
var _mode_label: String = ""
var _step: String = ""
var _typed: String = ""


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

	# ---- the one tap path: rooms that already exist
	_rooms_head = Label.new()
	_rooms_head.text = "OPEN ROOMS  ·  TAP ONE TO JOIN"
	_rooms_head.add_theme_font_size_override("font_size", 17)
	_rooms_head.add_theme_color_override("font_color", Color(0.72, 0.78, 0.9))
	_rooms_head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_col.add_child(_rooms_head)

	_rooms_box = VBoxContainer.new()
	_rooms_box.add_theme_constant_override("separation", 6)
	_col.add_child(_rooms_box)

	_pick = HBoxContainer.new()
	_pick.add_theme_constant_override("separation", 8)
	_col.add_child(_pick)
	_pick.add_child(_pill("CREATE ROOM", _on_host))
	_pick.add_child(_pill("ENTER CODE", _on_join))

	# ---- host: show the code and wait
	_host_row = VBoxContainer.new()
	_host_row.add_theme_constant_override("separation", 8)
	_col.add_child(_host_row)
	_host_row.add_child(_head("YOUR ROOM CODE  ·  IT IS ALSO LISTED ABOVE"))
	_code_label = Label.new()
	_code_label.text = "------"
	_code_label.add_theme_font_size_override("font_size", 54)
	_code_label.add_theme_color_override("font_color", Color(0.98, 0.72, 0.35))
	_code_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_host_row.add_child(_code_label)
	_host_row.add_child(_pill("COPY CODE", _on_copy_code))

	# ---- guest: tap the digits
	_join_row = VBoxContainer.new()
	_join_row.add_theme_constant_override("separation", 8)
	_col.add_child(_join_row)
	_join_row.add_child(_head("TAP THE 6 DIGITS OF THE ROOM CODE"))
	_slots = HBoxContainer.new()
	_slots.add_theme_constant_override("separation", 6)
	_slots.alignment = BoxContainer.ALIGNMENT_CENTER
	_join_row.add_child(_slots)
	for i in 6:
		var slot: Label = Label.new()
		slot.text = "_"
		slot.add_theme_font_size_override("font_size", 34)
		slot.add_theme_color_override("font_color", Color(0.45, 0.50, 0.60))
		slot.custom_minimum_size = Vector2(68, 58)
		slot.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		slot.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		slot.add_theme_stylebox_override("normal", _box(Color(0.05, 0.06, 0.09, 1.0), Color(0.26, 0.30, 0.40, 0.9)))
		_slot_labels.append(slot)
		_slots.add_child(slot)

	_keypad = GridContainer.new()
	_keypad.columns = 3
	_keypad.add_theme_constant_override("h_separation", 6)
	_keypad.add_theme_constant_override("v_separation", 6)
	_join_row.add_child(_keypad)
	for d in ["1", "2", "3", "4", "5", "6", "7", "8", "9", "DEL", "0", "GO"]:
		_keypad.add_child(_key(d))

	_col.add_child(_pill("BACK", _on_back))

	Net.status.connect(_on_status)
	Net.failed.connect(_on_failed)
	Net.rooms_found.connect(_on_rooms)
	visible = false


func _head(text: String) -> Label:
	var l: Label = Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 17)
	l.add_theme_color_override("font_color", Color(0.88, 0.90, 0.96))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func open(mode_id: String, mode_label: String) -> void:
	_mode_id = mode_id
	_mode_label = mode_label
	_title.text = _mode_label + "  ·  UP TO 4 PLAYERS"
	var vp: Vector2 = get_viewport_rect().size
	_col.custom_minimum_size = Vector2(clampf(vp.x * 0.92, 340.0, 500.0), 0)
	_step = "pick"
	_typed = ""
	_status.text = "Look for a listed room, or open one yourself."
	_refresh_slots()
	_clear_rooms()
	_show()
	visible = true
	Net.reset()
	Net.scan_rooms(true)


func _show() -> void:
	_pick.visible = _step == "pick"
	_rooms_head.visible = _step == "pick" or _step == "join"
	_rooms_box.visible = _step == "pick" or _step == "join"
	_host_row.visible = _step == "host"
	_join_row.visible = _step == "join"
	if _step == "joining":
		_join_row.visible = true
	if _step != "host":
		_code_label.text = "------"


func _on_back() -> void:
	if _step == "join" or _step == "joining":
		_typed = ""
		_step = "pick"
		_refresh_slots()
		_show()
		_status.text = "Look for a listed room, or open one yourself."
		Net.scan_rooms(true)
		return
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


func _key(text: String) -> Button:
	var b: Button = Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(140, 58)
	b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	b.add_theme_font_size_override("font_size", 28)
	b.add_theme_color_override("font_color", Color(0.88, 0.92, 0.99))
	if text == "DEL" or text == "GO":
		b.add_theme_font_size_override("font_size", 22)
	b.add_theme_stylebox_override("normal", _box(Color(0.11, 0.13, 0.18, 1.0), Color(0.30, 0.35, 0.46, 0.95)))
	b.add_theme_stylebox_override("hover", _box(Color(0.18, 0.21, 0.28, 1.0), Color(0.95, 0.55, 0.24, 0.95)))
	b.add_theme_stylebox_override("pressed", _box(Color(0.95, 0.55, 0.24, 0.95), Color(1, 1, 1, 0.95)))
	b.add_theme_stylebox_override("focus", _box(Color(0.11, 0.13, 0.18, 1.0), Color(0.30, 0.35, 0.46, 0.95)))
	b.pressed.connect(_on_key.bind(text))
	return b


func _on_key(text: String) -> void:
	if _step != "join":
		return
	if text == "DEL":
		if _typed.length() > 0:
			_typed = _typed.substr(0, _typed.length() - 1)
		_refresh_slots()
		return
	if text == "GO":
		if _typed.length() < 6:
			_status.add_theme_color_override("font_color", Color(0.95, 0.55, 0.4))
			_status.text = "NEED 6 DIGITS - " + str(_typed.length()) + "/6"
			return
		_start_join(_typed)
		return
	if _typed.length() >= 6:
		return
	_typed += text
	_refresh_slots()
	if _typed.length() == 6:
		# Like a messaging app code: the sixth digit is the trigger.
		_start_join(_typed)


func _refresh_slots() -> void:
	for i in 6:
		if i < _typed.length():
			_slot_labels[i].text = _typed[i]
			_slot_labels[i].add_theme_color_override("font_color", Color(0.98, 0.72, 0.35))
		else:
			_slot_labels[i].text = "_"
			_slot_labels[i].add_theme_color_override("font_color", Color(0.45, 0.50, 0.60))


func _format_code(code: String) -> String:
	if code.length() >= 6:
		return code.substr(0, 3) + " " + code.substr(3, 3)
	return code


func _clear_rooms() -> void:
	for c in _rooms_box.get_children():
		c.queue_free()


func _on_rooms(rooms: Array) -> void:
	if _step == "host" or _step == "joining":
		return
	_clear_rooms()
	for r in rooms:
		var code: String = str(r.get("code", ""))
		var mode: String = str(r.get("mode", "")).to_upper()
		var count: int = int(r.get("count", 2))
		var b: Button = Button.new()
		b.text = "%s  ·  %s  ·  %d/4" % [code, mode if mode != "" else "ROOM", count]
		b.custom_minimum_size = Vector2(0, 52)
		b.add_theme_font_size_override("font_size", 20)
		b.add_theme_color_override("font_color", Color(0.88, 0.92, 0.99))
		b.add_theme_stylebox_override("normal", _box(Color(0.10, 0.13, 0.18, 1.0), Color(0.85, 0.62, 0.28, 0.75)))
		b.add_theme_stylebox_override("hover", _box(Color(0.20, 0.22, 0.28, 1.0), Color(0.95, 0.55, 0.24, 0.95)))
		b.add_theme_stylebox_override("pressed", _box(Color(0.95, 0.55, 0.24, 0.95), Color(1, 1, 1, 0.95)))
		b.add_theme_stylebox_override("focus", _box(Color(0.10, 0.13, 0.18, 1.0), Color(0.85, 0.62, 0.28, 0.75)))
		b.pressed.connect(func() -> void: _start_join(code))
		_rooms_box.add_child(b)


func _on_host() -> void:
	_step = "host"
	_show()
	_status.text = "OPENING ROOM..."
	Net.start_host(_mode_id)
	_code_label.text = _format_code(Net.room_code) if Net.room_code != "" else "------"


func _on_join() -> void:
	_step = "join"
	_typed = ""
	_refresh_slots()
	_show()
	_status.text = "ASK FOR THE 6 DIGITS, OR TAP A LISTED ROOM"


func _start_join(code: String) -> void:
	# Lock the pad so a second tap cannot restart the handshake mid flight.
	_step = "joining"
	_show()
	_status.add_theme_color_override("font_color", Color(0.60, 0.67, 0.80))
	_status.text = "CONNECTING TO ROOM " + code + "..."
	Net.start_join(code)


func _on_copy_code() -> void:
	if Net.room_code == "":
		return
	DisplayServer.clipboard_set(Net.room_code)
	_status.text = "CODE COPIED  ·  " + Net.room_code


func _on_status(text: String) -> void:
	_status.add_theme_color_override("font_color", Color(0.60, 0.67, 0.80))
	_status.text = text
	if Net.room_code != "":
		_code_label.text = _format_code(Net.room_code)


func _on_failed(reason: String) -> void:
	_status.add_theme_color_override("font_color", Color(0.95, 0.55, 0.4))
	_status.text = reason
