extends Control

# Two-player lobby: the only place a WebRTC room code is built or pasted.
#
# Deliberately a wizard instead of a signalling server: browsers cannot accept
# inbound UDP, so the offer/answer pair has to travel through whatever chat app
# the two players already share. Three taps on each side, no account, no relay.

signal closed

var _panel: PanelContainer = null
var _col: VBoxContainer = null
var _title: Label = null
var _status: Label = null
var _out: TextEdit = null
var _in: TextEdit = null
var _out_row: HBoxContainer = null
var _in_row: HBoxContainer = null
var _btn_connect: Button = null
var _btn_answer: Button = null
var _btn_copy: Button = null
var _step: String = ""
var _mode_id: String = ""
var _mode_label: String = ""


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg: ColorRect = ColorRect.new()
	bg.color = Color(0.02, 0.03, 0.05, 0.94)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var center: CenterContainer = CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", _style())
	center.add_child(_panel)

	var col: VBoxContainer = VBoxContainer.new()
	_col = col
	col.add_theme_constant_override("separation", 14)
	_panel.add_child(col)

	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 40)
	_title.add_theme_color_override("font_color", Color(0.96, 0.96, 0.98))
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(_title)

	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 24)
	_status.add_theme_color_override("font_color", Color(0.62, 0.68, 0.8))
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_status)

	var pick: HBoxContainer = HBoxContainer.new()
	pick.add_theme_constant_override("separation", 12)
	col.add_child(pick)
	pick.add_child(_pill("HOST A ROOM", _on_host))
	pick.add_child(_pill("JOIN A ROOM", _on_join))
	pick.name = "Pick"

	_out = _code_box(true)
	_out_row = HBoxContainer.new()
	_out_row.add_theme_constant_override("separation", 10)
	_out.custom_minimum_size = Vector2(620, 120)
	_out_row.add_child(_out)
	_btn_copy = _pill("COPY", _on_copy)
	_btn_copy.custom_minimum_size = Vector2(130, 76)
	_out_row.add_child(_btn_copy)
	col.add_child(_out_row)
	_out_row.visible = false

	_in = _code_box(false)
	_in.custom_minimum_size = Vector2(620, 120)
	_in_row = HBoxContainer.new()
	_in_row.add_theme_constant_override("separation", 10)
	_in_row.add_child(_in)
	var paste_btn: Button = _pill("PASTE", _on_paste)
	paste_btn.custom_minimum_size = Vector2(130, 76)
	_in_row.add_child(paste_btn)
	col.add_child(_in_row)
	_in_row.visible = false

	var actions: HBoxContainer = HBoxContainer.new()
	actions.add_theme_constant_override("separation", 12)
	col.add_child(actions)
	_btn_answer = _pill("BUILD ANSWER", _on_build_answer)
	_btn_answer.visible = false
	actions.add_child(_btn_answer)
	_btn_connect = _pill("CONNECT", _on_connect)
	_btn_connect.visible = false
	actions.add_child(_btn_connect)
	var back: Button = _pill("BACK", _on_back)
	actions.add_child(back)

	Net.status.connect(_on_status)
	Net.code_ready.connect(_on_code)
	Net.failed.connect(_on_failed)

	set_process(false)


func open(mode_id: String, mode_label: String) -> void:
	# Portrait phones are the target: the card keeps a readable column instead
	# of a fixed desktop width.
	var w: float = clampf(get_viewport_rect().size.x * 0.9, 320.0, 760.0)
	_col.custom_minimum_size = Vector2(w, 0)
	_out.custom_minimum_size = Vector2(w - 150.0, 150)
	_in.custom_minimum_size = Vector2(w - 150.0, 150)
	_mode_id = mode_id
	_mode_label = mode_label
	_title.text = "2P  ·  " + mode_label
	_status.text = "Same WiFi or different networks, both work."
	_step = "pick"
	_show_rows(false, false)
	visible = true
	set_process(true)
	Net.reset()


func _on_back() -> void:
	Net.reset()
	visible = false
	close_emit()


func close_emit() -> void:
	closed.emit()


func _style() -> StyleBoxFlat:
	var s: StyleBoxFlat = StyleBoxFlat.new()
	s.bg_color = Color(0.07, 0.09, 0.13, 0.98)
	s.border_color = Color(0.30, 0.35, 0.45, 0.9)
	s.set_border_width_all(2)
	s.set_corner_radius_all(18)
	s.content_margin_left = 28
	s.content_margin_right = 28
	s.content_margin_top = 24
	s.content_margin_bottom = 24
	return s


func _pill(text: String, cb: Callable) -> Button:
	var b: Button = Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 84)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 28)
	b.add_theme_color_override("font_color", Color(0.86, 0.90, 0.98))
	b.add_theme_stylebox_override("normal", _box(Color(0.12, 0.14, 0.20, 1.0), Color(0.32, 0.37, 0.48, 0.95)))
	b.add_theme_stylebox_override("hover", _box(Color(0.17, 0.20, 0.27, 1.0), Color(0.95, 0.55, 0.24, 0.95)))
	b.add_theme_stylebox_override("pressed", _box(Color(0.95, 0.55, 0.24, 0.95), Color(1, 1, 1, 0.95)))
	b.add_theme_stylebox_override("focus", _box(Color(0.17, 0.20, 0.27, 1.0), Color(0.95, 0.55, 0.24, 0.95)))
	b.pressed.connect(cb)
	return b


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


func _code_box(read_only: bool) -> TextEdit:
	var t: TextEdit = TextEdit.new()
	t.editable = not read_only
	t.add_theme_font_size_override("font_size", 19)
	t.add_theme_color_override("font_color", Color(0.80, 0.86, 0.96))
	t.add_theme_stylebox_override("normal", _box(Color(0.05, 0.06, 0.09, 1.0), Color(0.26, 0.30, 0.40, 0.9)))
	t.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	t.placeholder_text = "PASTE THE CODE HERE" if not read_only else ""
	return t


func _show_rows(with_output: bool, with_input: bool) -> void:
	_out_row.visible = with_output
	_btn_copy.visible = with_output
	_in_row.visible = with_input
	_btn_answer.visible = _step == "client_start"
	_btn_connect.visible = _step == "host_answer"


func _on_host() -> void:
	_step = "host_code"
	_show_rows(true, false)
	_status.text = "Building the room code, one second..."
	Net.start_host(_mode_id)


func _on_join() -> void:
	_step = "client_start"
	_show_rows(false, true)
	_status.text = "Paste the host's room code, then build your answer."
	Net.start_join()


func _on_build_answer() -> void:
	if _step != "client_start":
		return
	Net.submit_offer(_in.text)
	_step = "client_answer"
	_out.text = ""
	_show_rows(true, false)
	_status.text = "Working out the answer code..."


func _on_connect() -> void:
	if _step != "host_answer":
		return
	Net.submit_answer(_in.text)
	_status.text = "Connecting..."


func _on_code(code: String) -> void:
	_out.text = code
	if _step == "host_code":
		_step = "host_answer"
		_show_rows(true, true)
		_status.text = "Send this code to your friend, then paste their ANSWER below."
		_btn_connect.visible = true
	else:
		_show_rows(true, false)
		_status.text = "Send this ANSWER back to the host and keep this window open."


func _on_status(text: String) -> void:
	_status.text = text


func _on_failed(reason: String) -> void:
	_status.add_theme_color_override("font_color", Color(0.95, 0.55, 0.4))
	_status.text = reason


func _on_copy() -> void:
	DisplayServer.clipboard_set(_out.text)
	_status.text = "Copied. Paste it in your chat app."


func _on_paste() -> void:
	_in.text = DisplayServer.clipboard_get().strip_edges()
	_status.text = "Pasted from clipboard."
