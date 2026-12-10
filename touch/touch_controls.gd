extends CanvasLayer

# On-screen touch controls for the web/mobile build of the TPS demo.
# Left side: dynamic virtual stick (drives the demo's move_* actions).
# Right side: drag to rotate the camera, plus fire / jump / aim buttons.

const LOOK_SENSITIVITY: float = 0.0026
const STICK_DEADZONE: float = 0.12

var _draw_node: Control
var _stick_touch: int = -1
var _look_touch: int = -1
var _button_touches: Dictionary = {}
var _finger_pos: Dictionary = {}
var _stick_center: Vector2 = Vector2.ZERO
# The pad fades in where the thumb landed and fades out where it was lifted. Popping
# an opaque ring onto the finger read as a glitch, not as a control appearing.
var _stick_vis: float = 0.0
# A press that belongs to the level's own UI (props, arrows, angle buttons) never
# becomes movement: nothing worse than a joystick materialising under a tap that was
# aimed at a card.
var ui_claim: Callable = Callable()
var _stick_vec: Vector2 = Vector2.ZERO
var _hint_time: float = 4.0

var _menu: Rect2 = Rect2()
var _menu_touch: int = -1
var _view_touch: int = -1
var _view: Rect2 = Rect2()

# Pinch on the look side drives the camera distance: spread the fingers to pull
# in (all the way to the eye), pinch them together to push back out. This is the
# Roblox gesture - the view is a distance, not a button. While it runs the look
# drag is muted, otherwise the same fingers would swing the view sideways.
const PINCH_GAIN: float = 2.8
var _pinch_ids: Array = []
var _pinch_dist: float = 0.0

var _fire: Dictionary = {}
var _jump: Dictionary = {}
var _aim: Dictionary = {}
# The trigger is not a button any more: while AIM is held, the whole right half of
# the screen fires. This finger may drag at the same time, so it also drives the look.
var _fire_touch: int = -1
# AIM is a toggle, not a hold: one thumb taps it once and the gun stays raised, so
# the same thumb can tap anywhere on the right half to shoot.
var _aim_on: bool = false

# The slope game drives its own throw button, so the shoot and aim buttons are
# hidden there: one button must not both fire the gun and launch a roller.
var roll_ui: bool = false

var _pc_button: Button = null


func _ready() -> void:
	add_to_group(&"touch_ui")
	# A desktop browser has no thumbs: the pads and the aim/jump discs were drawn on
	# a MacBook identical to the phone layout, sitting on top of the mouse controls.
	if not OS.has_feature("mobile") and not DisplayServer.is_touchscreen_available():
		# Desktop: the pads and discs make no sense there, but the view switch does,
		# so one small chip stays in the corner instead of the whole touch layer.
		_pc_view_button()
		set_process_input(false)
		return
	if OS.has_feature("web"):
		get_tree().node_added.connect(_on_node_added)
	layer = 20
	if OS.has_feature("web"):
		# The Compatibility renderer used by the web export can't do FSR2, TAA,
		# volumetric fog or SSIL, and the phone GPU needs a lower render scale.
		Settings.config_file.set_value("video", "display_mode", Window.MODE_WINDOWED)
		Settings.config_file.set_value("video", "scale_filter", Viewport.SCALING_3D_MODE_BILINEAR)
		Settings.config_file.set_value("video", "resolution_scale", 0.6)
		Settings.config_file.set_value("rendering", "ssao_quality", -1)
		Settings.config_file.set_value("video", "vsync", DisplayServer.VSYNC_ENABLED)
		Settings.config_file.set_value("rendering", "taa", false)
		Settings.config_file.set_value("rendering", "volumetric_fog", false)
		Settings.config_file.set_value("rendering", "ssil_quality", -1)
	_draw_node = Control.new()
	_draw_node.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_draw_node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_draw_node.draw.connect(_on_draw)
	add_child(_draw_node)
	_layout()
	get_viewport().size_changed.connect(_layout)
	set_process(true)


func _layout() -> void:
	var size: Vector2 = get_viewport().get_visible_rect().size
	var s: float = minf(size.x, size.y) / 720.0
	var pad: float = 40.0 * s
	var fire_r: float = 78.0 * s
	var small_r: float = 54.0 * s
	_menu = Rect2(Vector2(16.0 * s, 14.0 * s), Vector2(132.0 * s, 52.0 * s))
	_view = Rect2(Vector2(size.x - 16.0 * s - 104.0 * s, 14.0 * s), Vector2(104.0 * s, 52.0 * s))
	# JUMP takes the corner slot the fire button used to own: it is the one button
	# that has to be reachable without looking, like the jump on Roblox. AIM sits
	# directly above it and doubles as the trigger state for the whole right half.
	_fire = {}
	var jump_pos: Vector2 = Vector2(size.x - pad - fire_r, size.y - pad - fire_r)
	_jump = {"pos": jump_pos, "r": fire_r, "label": "JUMP"}
	_aim = {"pos": jump_pos - Vector2(0.0, fire_r + small_r + 22.0 * s), "r": small_r, "label": "AIM"}
	if _draw_node:
		_draw_node.queue_redraw()


func _row_scene() -> bool:
	# The row scene raises a flag on entry and lowers it on exit; if that lowering is
	# missed the stick and the fire button stay suppressed everywhere. Reading the
	# group instead is self-healing: no flag can be left behind.
	return get_tree().get_nodes_in_group(&"roll_scene").size() > 0


func _process(delta: float) -> void:
	roll_ui = _row_scene()
	if _aim_on and (not _key_active("aim") or roll_ui):
		_aim_on = false
		Input.action_release(&"aim")
	# 0.11 s in, 0.16 s out: fast enough to feel like it is already there, slow enough
	# that the eye registers a fade instead of a jump cut.
	# The stick is shown everywhere, the roller scene included: that level instantiates
	# its own player and is walkable, so hiding the pad there left the robot stuck in
	# place with no control on screen. Suppression here was the wrong lever - the row's
	# own controls already claim their taps through ui_claim.
	var want_vis: float = 1.0 if _stick_touch != -1 else 0.0
	var vis_k: float = 9.0 if want_vis > _stick_vis else 6.0
	_stick_vis = move_toward(_stick_vis, want_vis, vis_k * delta)
	if _hint_time > 0.0:
		_hint_time -= delta
	if _draw_node:
		_draw_node.queue_redraw()


# --- input -------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if _sync() == null:
		return
	# While a freshly spawned object is following the finger, the stick and the
	# look area must stay out of the way or they steal the drag.
	if SpawnPanel.is_placing():
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			_touch_down(event.index, event.position)
		else:
			_touch_up(event.index)
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		_touch_drag(event.index, event.position)
		get_viewport().set_input_as_handled()


func _key_active(key: String) -> bool:
	if roll_ui and (key == "fire" or key == "aim"):
		return false
	# There is no fire button left: firing is the right half of the screen while
	# the aim button is held.
	if key == "fire":
		return false
	if key == "aim":
		var sync := _sync()
		return sync != null and sync.get(&"shoot_unlocked") != false
	return true


func blocks_world(pos: Vector2) -> bool:
	# True when the point sits over one of the round buttons (or the top bar) this
	# layer draws. The sandbox uses this to stop its "grab the prop" raycast from
	# reaching through the button and yanking whatever happens to be behind it.
	if not _menu.size.is_equal_approx(Vector2.ZERO) and _menu.grow(10.0).has_point(pos):
		return true
	if not _view.size.is_equal_approx(Vector2.ZERO) and _view.grow(10.0).has_point(pos):
		return true
	for key in ["fire", "jump", "aim"]:
		if not _key_active(key):
			continue
		var data: Dictionary = get("_" + key)
		if data.is_empty():
			continue
		if pos.distance_to(data["pos"]) <= float(data["r"]) * 1.2:
			return true
	return false


func _pc_view_button() -> void:
	var b: Button = Button.new()
	b.name = "ViewToggle"
	b.focus_mode = Control.FOCUS_NONE
	b.anchor_left = 1.0
	b.anchor_right = 1.0
	b.offset_left = -100.0
	b.offset_right = -18.0
	b.offset_top = 16.0
	b.offset_bottom = 62.0
	b.add_theme_font_size_override("font_size", 19)
	b.pressed.connect(func() -> void:
		var s: Node = _sync()
		if s != null and s.has_method(&"toggle_first_person"):
			s.toggle_first_person()
		b.text = "1P" if (s != null and s.has_method(&"is_first_person") and s.is_first_person()) else "3P"
	)
	add_child(b)
	b.text = "1P" if _is_fp() else "3P"
	_pc_button = b
	get_tree().process_frame.connect(_pc_button_refresh)
	# Desktop never auto-captures the pointer any more, so hand the cursor over on
	# purpose from here; otherwise the look controls have nothing to drive.
	var c: Button = Button.new()
	c.name = "CaptureChip"
	c.focus_mode = Control.FOCUS_NONE
	c.anchor_left = 1.0
	c.anchor_right = 1.0
	c.offset_left = -328.0
	c.offset_right = -216.0
	c.offset_top = 16.0
	c.offset_bottom = 62.0
	c.add_theme_font_size_override("font_size", 19)
	c.text = "CAPTURE"
	c.pressed.connect(func() -> void:
		var s: Node = _sync()
		if s != null and s.has_method(&"request_capture"):
			s.call(&"request_capture", true)
		else:
			Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	)
	add_child(c)
	# A desktop has no hardware back button and the pads that used to carry one are
	# gone on this branch, so the menu needs its own chip - otherwise the only way out
	# of a level is killing the window.
	var m: Button = Button.new()
	m.name = "MenuChip"
	m.focus_mode = Control.FOCUS_NONE
	m.anchor_left = 1.0
	m.anchor_right = 1.0
	m.offset_left = -208.0
	m.offset_right = -112.0
	m.offset_top = 16.0
	m.offset_bottom = 62.0
	m.add_theme_font_size_override("font_size", 19)
	m.text = "MENU"
	m.pressed.connect(func() -> void:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		get_tree().change_scene_to_file("res://main/main.tscn")
	)
	add_child(m)


func _is_fp() -> bool:
	var s: Node = _sync()
	return s != null and s.has_method(&"is_first_person") and bool(s.is_first_person())


func _pc_button_refresh() -> void:
	# The key and the chip drive the same flag, so the label follows whatever was
	# used last instead of only updating when the chip is clicked.
	if _pc_button == null or not is_instance_valid(_pc_button):
		return
	_pc_button.text = "1P" if _is_fp() else "3P"


func _sync() -> Node:
	var me: int = multiplayer.get_unique_id()
	for player in get_tree().get_nodes_in_group(&"player_input_sync"):
		if player.get_multiplayer_authority() == me:
			return player
	# A guest body can still carry the host's authority for the first frames after
	# it is added. The body itself knows whose it is, so the pad keeps working
	# instead of going dead on a number that has not caught up.
	var net: Node = get_node_or_null("/root/Net")
	if net != null and net.has_method("is_local_body"):
		for player in get_tree().get_nodes_in_group(&"player_input_sync"):
			var body: Node = player.get_parent()
			if body != null and bool(net.call("is_local_body", body)):
				return player
	return null


func _touch_down(index: int, pos: Vector2) -> void:
	_finger_pos[index] = pos
	var size: Vector2 = get_viewport().get_visible_rect().size
	if pos.distance_to(_menu.get_center()) < _menu.size.length() * 0.62:
		_menu_touch = index
		_go_menu()
		return
	if _view.grow(6.0 * minf(size.x, size.y) / 720.0).has_point(pos):
		_view_touch = index
		var sync := _sync()
		if sync != null and sync.has_method(&"toggle_first_person"):
			sync.toggle_first_person()
		return
	for key in ["fire", "jump", "aim"]:
		if not _key_active(key):
			continue
		var data: Dictionary = get("_" + key)
		if pos.distance_to(data["pos"]) <= data["r"] * 1.05:
			_button_touches[index] = key
			_press_button(key)
			return

	if _right_is_trigger(pos, size):
		if _fire_touch == -1:
			_fire_touch = index
			Input.action_press(&"shoot", 1.0)
			_hint_time = 0.0
			if _look_touch == -1:
				_look_touch = index
			return

	if _claims(pos):
		return

	if _in_move_zone(pos, size):
		if _stick_touch == -1:
			_stick_touch = index
			_stick_center = pos
			_stick_vec = Vector2.ZERO
			_apply_stick()
	elif _look_touch == -1:
		_look_touch = index
		_hint_time = 0.0
	elif _can_pinch(pos, size):
		# Second finger on the look side: that is a pinch, not a look drag.
		_begin_pinch(_look_touch, index)


func _can_pinch(pos: Vector2, size: Vector2) -> bool:
	# Only on the right half, only outside a claimed UI. The roller scene keeps the
	# look pad muted, but the pinched view is wanted there too: it refuses only while
	# a prop drag already owns a finger.
	if pos.x < size.x * 0.42:
		return false
	if _claims(pos):
		return false
	var sync: Node = _sync()
	if sync == null or not sync.has_method(&"zoom_view"):
		return false
	if roll_ui:
		var roll: Node = get_tree().get_first_node_in_group(&"roll_scene")
		if roll != null and roll.has_method(&"pinch_allowed") and not bool(roll.call(&"pinch_allowed")):
			return false
		return true
	if bool(sync.get(&"look_locked")):
		return false
	return true


func _begin_pinch(a: int, b: int) -> void:
	_pinch_ids = [a, b]
	_pinch_dist = _pinch_distance()
	# The finger that was turning the view is half of the pinch now; handing the
	# look back happens on release, not here.
	_look_touch = -1


func _pinch_distance() -> float:
	if _pinch_ids.size() < 2:
		return 0.0
	var a: Vector2 = _finger_pos.get(_pinch_ids[0], Vector2.ZERO)
	var b: Vector2 = _finger_pos.get(_pinch_ids[1], Vector2.ZERO)
	return a.distance_to(b)


func _pinch_drag(index: int, size: Vector2) -> void:
	var dist: float = _pinch_distance()
	if dist <= 1.0:
		return
	# Normalised by the short side of the screen so the same gesture covers the
	# same fraction of the travel on a phone and on a tablet.
	var travel: float = (dist - _pinch_dist) / maxf(minf(size.x, size.y), 1.0)
	_pinch_dist = dist
	var sync: Node = _sync()
	if sync != null and sync.has_method(&"zoom_view"):
		sync.call(&"zoom_view", travel * PINCH_GAIN)


func _end_pinch(index: int) -> bool:
	if not _pinch_ids.has(index):
		return false
	_pinch_ids.erase(index)
	_pinch_dist = 0.0
	if _pinch_ids.size() == 1:
		# One finger left: it takes the look back, so the thumb keeps turning the
		# view after a pinch instead of going dead until it is lifted.
		_look_touch = int(_pinch_ids[0])
		_pinch_ids.clear()
		_pinch_dist = 0.0
		return true
	_pinch_ids.clear()
	_look_touch = -1
	return true


func _claims(pos: Vector2) -> bool:
	if not ui_claim.is_valid():
		return false
	return bool(ui_claim.call(pos))


func _aim_down() -> bool:
	return _aim_on


func _can_fire() -> bool:
	var sync := _sync()
	if sync == null:
		return false
	if roll_ui or sync.get(&"shoot_unlocked") == false:
		return false
	return _aim_down()


func _right_is_trigger(pos: Vector2, size: Vector2) -> bool:
	# The whole right half turns into the trigger once aim is held; everything on
	# the left stays movement, so the two thumbs never fight over the same finger.
	if not _can_fire():
		return false
	if pos.x < size.x * 0.42:
		return false
	if _button_touches.values().has("aim") or _button_touches.values().has("jump"):
		return false
	return true


func _in_move_zone(pos: Vector2, size: Vector2) -> bool:
	return pos.x < size.x * 0.42 and pos.y > size.y * 0.18


func _touch_drag(index: int, pos: Vector2) -> void:
	# Track each finger ourselves instead of trusting the engine's per-event
	# delta: with several fingers down at once the delta can be attributed to
	# the wrong finger, which is what made the camera jump.
	var prev: Vector2 = _finger_pos.get(index, pos)
	_finger_pos[index] = pos
	if _button_touches.has(index):
		return
	var size: Vector2 = get_viewport().get_visible_rect().size
	if _pinch_ids.has(index):
		_pinch_drag(index, size)
		return
	if index == _stick_touch:
		# The stick only follows the finger that started it, and only inside
		# the left half of the screen.
		if _in_move_zone(pos, size):
			_stick_vec = (pos - _stick_center).limit_length(_stick_radius()) / _stick_radius()
			_apply_stick()
		return
	if index == _look_touch:
		# Never rotate from a finger that has wandered into the move zone.
		if _in_move_zone(pos, size):
			return
		var delta: Vector2 = pos - prev
		# A delta far bigger than one frame of finger travel means the event
		# belongs to a different finger; drop it instead of snapping the view.
		if delta.length() > minf(size.x, size.y) * 0.18:
			return
		var sync := _sync()
		if sync:
			sync.touch_camera_rotation += delta * LOOK_SENSITIVITY


func _touch_up(index: int) -> void:
	_finger_pos.erase(index)
	if _end_pinch(index):
		return
	if index == _menu_touch:
		_menu_touch = -1
		return
	if index == _view_touch:
		_view_touch = -1
		return
	if index == _fire_touch:
		_fire_touch = -1
		if not _button_touches.values().has("aim"):
			Input.action_release(&"shoot")
	if _button_touches.has(index):
		_release_button(_button_touches[index])
		_button_touches.erase(index)
	elif index == _stick_touch:
		_stick_touch = -1
		_stick_vec = Vector2.ZERO
		_apply_stick()
	elif index == _look_touch:
		_look_touch = -1


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		release_all()


func release_all() -> void:
	_menu_touch = -1
	_view_touch = -1
	_stick_touch = -1
	_look_touch = -1
	_button_touches.clear()
	_finger_pos.clear()
	_stick_vec = Vector2.ZERO
	_fire_touch = -1
	_aim_on = false
	_pinch_ids.clear()
	_pinch_dist = 0.0
	_apply_stick()
	for action in [&"aim", &"shoot", &"jump"]:
		if Input.is_action_pressed(action):
			Input.action_release(action)


func _toggle_aim() -> void:
	_aim_on = not _aim_on
	if _aim_on:
		Input.action_press(&"aim", 1.0)
	else:
		Input.action_release(&"aim")


func _press_button(key: String) -> void:
	match key:
		"aim":
			_toggle_aim()
		"fire":
			Input.action_press(&"shoot", 1.0)
		"jump":
			Input.action_press(&"jump", 1.0)


func _release_button(key: String) -> void:
	match key:
		# AIM is a toggle: lifting the finger must not lower the gun.
		"aim":
			pass
		"fire":
			Input.action_release(&"shoot")
		"jump":
			Input.action_release(&"jump")


func _stick_radius() -> float:
	var size: Vector2 = get_viewport().get_visible_rect().size
	return minf(size.x, size.y) * 0.16


func _apply_stick() -> void:
	var length: float = _stick_vec.length()
	var strength: float = clampf((length - STICK_DEADZONE) / (1.0 - STICK_DEADZONE), 0.0, 1.0)
	var dir: Vector2 = _stick_vec.normalized() if length > 0.0001 else Vector2.ZERO
	Input.action_press(&"move_right", maxf(dir.x, 0.0) * strength)
	Input.action_press(&"move_left", maxf(-dir.x, 0.0) * strength)
	Input.action_press(&"move_back", maxf(dir.y, 0.0) * strength)
	Input.action_press(&"move_forward", maxf(-dir.y, 0.0) * strength)


func _go_menu() -> void:
	release_all()
	for node in get_tree().get_nodes_in_group(&"editor_scene"):
		if node.has_signal(&"quit"):
			node.quit.emit()
			return
	var app_root: Node = get_tree().current_scene
	if app_root != null and app_root.has_method(&"go_to_main_menu"):
		app_root.go_to_main_menu()


# --- drawing -----------------------------------------------------------------

func _on_draw() -> void:
	if _sync() == null:
		return

	var size: Vector2 = get_viewport().get_visible_rect().size
	var font: Font = ThemeDB.fallback_font
	var s: float = minf(size.x, size.y) / 720.0

	# Portrait used to be a black wall with "PLEASE ROTATE TO LANDSCAPE". The
	# controls only get cramped, not unusable, so the game now just plays.
	# Always-on back button so the demo level is not a dead end either.
	_draw_node.draw_rect(_menu, Color(0.06, 0.07, 0.10, 0.82))
	_draw_node.draw_rect(_menu, Color(1, 1, 1, 0.32), false, 2.0 * s)
	var menu_label: String = "MENU"
	var menu_font: int = int(30.0 * s)
	var menu_w: float = font.get_string_size(menu_label, HORIZONTAL_ALIGNMENT_LEFT, -1, menu_font).x
	_draw_node.draw_string(font, _menu.position + Vector2((_menu.size.x - menu_w) * 0.5, _menu.size.y * 0.5 + menu_font * 0.36), menu_label, HORIZONTAL_ALIGNMENT_LEFT, -1, menu_font, Color(1, 1, 1, 0.85))

	var sync: Node = _sync()
	var fp: bool = sync != null and sync.has_method(&"is_first_person") and sync.is_first_person()
	_draw_node.draw_rect(_view, Color(0.06, 0.07, 0.10, 0.82))
	_draw_node.draw_rect(_view, Color(1.0, 0.62, 0.25, 0.85) if fp else Color(1, 1, 1, 0.32), false, 2.0 * s)
	var view_label: String = "1P" if fp else "3P"
	var view_font: int = int(30.0 * s)
	var view_w: float = font.get_string_size(view_label, HORIZONTAL_ALIGNMENT_LEFT, -1, view_font).x
	_draw_node.draw_string(font, _view.position + Vector2((_view.size.x - view_w) * 0.5, _view.size.y * 0.5 + view_font * 0.36), view_label, HORIZONTAL_ALIGNMENT_LEFT, -1, view_font, Color(1, 1, 1, 0.9))

	if _stick_vis > 0.02:
		var grow: float = 0.86 + 0.14 * _stick_vis
		var base_r: float = 150.0 * s * grow
		_draw_node.draw_circle(_stick_center, base_r, Color(1, 1, 1, 0.10 * _stick_vis))
		_draw_node.draw_arc(_stick_center, base_r, 0.0, TAU, 64, Color(1, 1, 1, 0.45 * _stick_vis), 3.0 * s, true)
		_draw_node.draw_circle(_stick_center + _stick_vec * base_r, 62.0 * s * grow, Color(1, 1, 1, 0.55 * _stick_vis))
	else:
		var hint_pos := Vector2(150.0 * s, size.y - 170.0 * s)
		_draw_node.draw_arc(hint_pos, 120.0 * s, 0.0, TAU, 48, Color(1, 1, 1, 0.16), 3.0 * s, true)
		var move_size: int = int(22.0 * s)
		var move_w: float = font.get_string_size("MOVE", HORIZONTAL_ALIGNMENT_LEFT, -1, move_size).x
		_draw_node.draw_string(font, hint_pos + Vector2(-move_w * 0.5, move_size * 0.35), "MOVE", HORIZONTAL_ALIGNMENT_LEFT, -1, move_size, Color(1, 1, 1, 0.3))

	for key in ["fire", "jump", "aim"]:
		if not _key_active(key):
			continue
		var data: Dictionary = get("_" + key)
		var is_pressed: bool = _aim_on if key == "aim" else _button_touches.values().has(key)
		var fill: Color = Color(1.0, 0.45, 0.25, 0.55 if key == "fire" else 0.42)
		if is_pressed:
			fill = Color(1, 1, 1, 0.72)
		_draw_node.draw_circle(data["pos"], data["r"], Color(fill.r, fill.g, fill.b, fill.a * 0.55))
		_draw_node.draw_arc(data["pos"], data["r"], 0.0, TAU, 48, Color(1, 1, 1, 0.55), 3.0 * s, true)
		var label: String = data["label"]
		var label_size: int = int(20.0 * s)
		var label_width: float = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, label_size).x
		_draw_node.draw_string(font, data["pos"] + Vector2(-label_width * 0.5, label_size * 0.35), label, HORIZONTAL_ALIGNMENT_LEFT, -1, label_size, Color(1, 1, 1, 0.9))

	if _hint_time > 0.0:
		var alpha: float = clampf(_hint_time / 1.5, 0.0, 1.0)
		var tip: String = "DRAG LEFT SIDE TO MOVE   ·   RIGHT SIDE TO LOOK"
		var tip_size: int = int(22.0 * s)
		var tip_width: float = font.get_string_size(tip, HORIZONTAL_ALIGNMENT_LEFT, -1, tip_size).x
		_draw_node.draw_string(font, Vector2((size.x - tip_width) * 0.5, size.y * 0.62), tip, HORIZONTAL_ALIGNMENT_LEFT, -1, tip_size, Color(1, 1, 1, 0.75 * alpha))


# Compatibility renderer cannot render omni shadows (it spams a fallback error
# every frame), so switch them off as scenes are loaded.
func _on_node_added(n: Node) -> void:
	var l: Light3D = n as Light3D
	if l != null and l.shadow_enabled:
		l.shadow_enabled = false
