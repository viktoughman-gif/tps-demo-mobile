extends Control

# Two-player lobby: the only place a WebRTC room code is built or pasted.
#
# Browsers cannot accept inbound UDP, so the offer/answer pair has to travel
# through whatever chat app the two players already share. The codes are gzipped
# SDP (a few hundred characters instead of a screenful), and the panel walks the
# two steps in plain words rather than dumping six controls at once.

signal closed

var _panel: PanelContainer = null
var _col: VBoxContainer = null
var _title: Label = null
var _status: Label = null
var _pick: HBoxContainer = null
var _host_row: VBoxContainer = null
var _join_row: VBoxContainer = null
var _host_out: TextEdit = null
var _host_in: TextEdit = null
var _client_in: TextEdit = null
var _client_out: TextEdit = null
var _host_copy: Button = null
var _client_copy: Button = null
var _host_connect: Button = null
var _step: String = ""
var _mode_id: String = ""
var _mode_label: String = ""


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg: ColorRect = ColorRect.new()
	bg.color = Color(0.02, 0.03, 0.05, 0.95)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var center: CenterContainer = CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", _card())
	center.add_child(_panel)

	_col = VBoxContainer.new()
	_col.add_theme_constant_override("separation", 12)
	_panel.add_child(_col)

	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 36)
	_title.add_theme_color_override("font_color", Color(0.96, 0.96, 0.98))
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_col.add_child(_title)

	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 22)
	_status.add_theme_color_override("font_color", Color(0.60, 0.67, 0.80))
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_col.add_child(_status)

	_pick = HBoxContainer.new()
	_pick.add_theme_constant_override("separation", 10)
	_col.add_child(_pick)
	_pick.add_child(_pill("HOST A ROOM", _on_host))
	_pick.add_child(_pill("JOIN A ROOM", _on_join))

	# ---- host side: hand out a code, then take the answer back
	_host_row = VBoxContainer.new()
	_host_row.add_theme_constant_override("separation", 8)
	_col.add_child(_host_row)
	_host_row.add_child(_head("1  Send this code to your friend"))
	var ho: HBoxContainer = HBoxContainer.new()
	ho.add_theme_constant_override("separation", 8)
	_host_row.add_child(ho)
	_host_out = _code_box(true)
	ho.add_child(_host_out)
	_host_copy = _small("COPY", func() -> void: _copy(_host_out, "Copied. Send it to your friend."))
	ho.add_child(_host_copy)
	_host_row.add_child(_head("2  Paste the code your friend sends back"))
	var hi: HBoxContainer = HBoxContainer.new()
	hi.add_theme_constant_override("separation", 8)
	_host_row.add_child(hi)
	_host_in = _code_box(false)
	hi.add_child(_host_in)
	hi.add_child(_small("PASTE", func() -> void: _paste(_host_in)))
	_host_connect = _pill("CONNECT", _on_connect)
	_host_row.add_child(_host_connect)

	# ---- client side: paste the host code, send the answer back
	_join_row = VBoxContainer.new()
	_join_row.add_theme_constant_override("separation", 8)
	_col.add_child(_join_row)
	_join_row.add_child(_head("1  Paste the code the host sent you"))
	var ji: HBoxContainer = HBoxContainer.new()
	ji.add_theme_constant_override("separation", 8)
	_join_row.add_child(ji)
	_client_in = _code_box(false)
	ji.add_child(_client_in)
	ji.add_child(_small("PASTE", func() -> void: _paste(_client_in)))
	var build_btn: Button = _pill("GEN ANSWER", _on_build_answer)
	_join_row.add_child(build_btn)
	_join_row.add_child(_head("2  Send this code back to the host"))
	var jo: HBoxContainer = HBoxContainer.new()
	jo.add_theme_constant_override("separation", 8)
	_join_row.add_child(jo)
	_client_out = _code_box(true)
	jo.add_child(_client_out)
	_client_copy = _small("COPY", func() -> void: _copy(_client_out, "Copied. Send it back to the host."))
	jo.add_child(_client_copy)

	_col.add_child(_pill("BACK", _on_back))

	Net.status.connect(_on_status)
	Net.code_ready.connect(_on_code)
	Net.failed.connect(_on_failed)
	visible = false


func _head(text: String) -> Label:
	var l: Label = Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 22)
	l.add_theme_color_override("font_color", Color(0.88, 0.90, 0.96))
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func open(mode_id: String, mode_label: String) -> void:
	_mode_id = mode_id
	_mode_label = mode_label
	_title.text = "2P ROOM  ·  " + mode_label
	# Portrait phones are the target: one readable column, boxes sized to screen.
	var w: float = clampf(get_viewport_rect().size.x * 0.92, 320.0, 700.0)
	_col.custom_minimum_size = Vector2(w, 0)
	var box_w: float = w - 104.0
	for box in [_host_out, _host_in, _client_in, _client_out]:
		box.custom_minimum_size = Vector2(box_w, 104)
	_step = "pick"
	_status.text = "Same WiFi or different networks. No server needed."
	_show()
	visible = true
	Net.reset()


func _show() -> void:
	_pick.visible = _step == "pick"
	_host_row.visible = _step.begins_with("host")
	_join_row.visible = _step.begins_with("client")
	_host_connect.visible = _step == "host_answer"
	_host_copy.disabled = _host_out.text == ""
	_client_copy.disabled = _client_out.text == ""


func _on_back() -> void:
	Net.reset()
	visible = false
	closed.emit()


func _card() -> StyleBoxFlat:
	var s: StyleBoxFlat = StyleBoxFlat.new()
	s.bg_color = Color(0.07, 0.09, 0.13, 0.99)
	s.border_color = Color(0.30, 0.35, 0.45, 0.9)
	s.set_border_width_all(2)
	s.set_corner_radius_all(18)
	s.content_margin_left = 24
	s.content_margin_right = 24
	s.content_margin_top = 22
	s.content_margin_bottom = 22
	return s


func _box(bg: Color, border: Color) -> StyleBoxFlat:
	var s: StyleBoxFlat = StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(2)
	s.set_corner_radius_all(12)
	s.content_margin_left = 14
	s.content_margin_right = 14
	s.content_margin_top = 10
	s.content_margin_bottom = 10
	return s


func _pill(text: String, cb: Callable) -> Button:
	var b: Button = Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 80)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 28)
	b.add_theme_color_override("font_color", Color(0.86, 0.90, 0.98))
	b.add_theme_stylebox_override("normal", _box(Color(0.12, 0.14, 0.20, 1.0), Color(0.32, 0.37, 0.48, 0.95)))
	b.add_theme_stylebox_override("hover", _box(Color(0.17, 0.20, 0.27, 1.0), Color(0.95, 0.55, 0.24, 0.95)))
	b.add_theme_stylebox_override("pressed", _box(Color(0.95, 0.55, 0.24, 0.95), Color(1, 1, 1, 0.95)))
	b.add_theme_stylebox_override("focus", _box(Color(0.17, 0.20, 0.27, 1.0), Color(0.95, 0.55, 0.24, 0.95)))
	b.pressed.connect(cb)
	return b


func _small(text: String, cb: Callable) -> Button:
	var b: Button = _pill(text, cb)
	b.custom_minimum_size = Vector2(84, 104)
	b.size_flags_horizontal = Control.SIZE_SHRINK_END
	b.add_theme_font_size_override("font_size", 24)
	return b


func _code_box(read_only: bool) -> TextEdit:
	var t: TextEdit = TextEdit.new()
	t.editable = not read_only
	t.add_theme_font_size_override("font_size", 16)
	t.add_theme_color_override("font_color", Color(0.80, 0.86, 0.96))
	var boxed: StyleBoxFlat = _box(Color(0.05, 0.06, 0.09, 1.0), Color(0.26, 0.30, 0.40, 0.9))
	t.add_theme_stylebox_override("normal", boxed)
	# A read-only TextEdit falls back to the "read_only" style, which is
	# transparent by default - that is why the answer box looked empty.
	t.add_theme_stylebox_override("read_only", boxed)
	t.add_theme_stylebox_override("focus", boxed)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.size_flags_vertical = Control.SIZE_EXPAND_FILL
	t.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	t.placeholder_text = "PASTE HERE" if not read_only else ""
	return t


func _on_host() -> void:
	_step = "host_code"
	_show()
	_status.text = "Building the room code, one second..."
	Net.start_host(_mode_id)


func _on_join() -> void:
	_step = "client_start"
	_show()
	_status.text = "Paste the host code, then tap GEN ANSWER."
	Net.start_join()


func _on_build_answer() -> void:
	if _step != "client_start" or _client_in.text.strip_edges() == "":
		_status.text = "Paste the host code into the box first."
		return
	_step = "client_answer"
	_show()
	_status.text = "Building the answer..."
	Net.submit_offer(_client_in.text)


func _on_connect() -> void:
	if _step != "host_answer":
		return
	Net.submit_answer(_host_in.text)
	_status.text = "Connecting..."


func _on_code(code: String) -> void:
	if _step == "host_code":
		_host_out.text = code
		_step = "host_answer"
		_show()
		_status.text = "Send the code above, then paste your friend's reply below."
		DisplayServer.clipboard_set(code)
	else:
		_client_out.text = code
		_show()
		_status.text = "Answer copied. Send it back to the host."
		DisplayServer.clipboard_set(code)


func _on_status(text: String) -> void:
	_status.text = text


func _on_failed(reason: String) -> void:
	_status.add_theme_color_override("font_color", Color(0.95, 0.55, 0.4))
	_status.text = reason


func _copy(box: TextEdit, note: String) -> void:
	DisplayServer.clipboard_set(box.text)
	_status.text = note


func _paste(box: TextEdit) -> void:
	box.text = DisplayServer.clipboard_get().strip_edges()
	_status.text = "Pasted from clipboard."
