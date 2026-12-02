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
var _stick_vec: Vector2 = Vector2.ZERO
var _hint_time: float = 4.0

var _menu: Rect2 = Rect2()
var _menu_touch: int = -1
var _view_touch: int = -1
var _view: Rect2 = Rect2()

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


func _ready() -> void:
	add_to_group(&"touch_ui")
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


func _process(delta: float) -> void:
	if _aim_on and (not _key_active("aim") or roll_ui):
		_aim_on = false
		Input.action_release(&"aim")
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


func _sync() -> Node:
	for player in get_tree().get_nodes_in_group(&"player_input_sync"):
		if player.get_multiplayer_authority() == multiplayer.get_unique_id():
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

	if _in_move_zone(pos, size):
		if _stick_touch == -1:
			_stick_touch = index
			_stick_center = pos
			_stick_vec = Vector2.ZERO
			_apply_stick()
	elif _look_touch == -1:
		_look_touch = index
		_hint_time = 0.0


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

	if size.y > size.x:
		_draw_node.draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.72))
		var portrait_text: String = "PLEASE ROTATE TO LANDSCAPE"
		var portrait_size: int = int(40.0 * s)
		var portrait_width: float = font.get_string_size(portrait_text, HORIZONTAL_ALIGNMENT_LEFT, -1, portrait_size).x
		_draw_node.draw_string(font, Vector2((size.x - portrait_width) * 0.5, size.y * 0.5), portrait_text, HORIZONTAL_ALIGNMENT_LEFT, -1, portrait_size, Color(1, 1, 1, 0.9))
		return

	# Always-on back button so the demo level is not a dead end either.
	_draw_node.draw_rect(_menu, Color(0.06, 0.07, 0.10, 0.82))
	_draw_node.draw_rect(_menu, Color(1, 1, 1, 0.32), false, 2.0 * s)
	var menu_label: String = "MENU"
	var menu_font: int = int(30.0 * s)
	var menu_w: float = font.get_string_size(menu_label, HORIZONTAL_ALIGNMENT_LEFT, -1, menu_font).x
	var menu_at: Vector2 = _menu.position + Vector2((_menu.size.x - menu_w) * 0.5, _menu.size.y * 0.5 + menu_font * 0.36)
	_draw_node.draw_string_outline(font, menu_at, menu_label, HORIZONTAL_ALIGNMENT_LEFT, -1, menu_font, int(4.0 * s), Color(0.02, 0.03, 0.05, 0.6))
	_draw_node.draw_string(font, menu_at, menu_label, HORIZONTAL_ALIGNMENT_LEFT, -1, menu_font, Color(1, 1, 1, 0.92))

	var sync: Node = _sync()
	var fp: bool = sync != null and sync.has_method(&"is_first_person") and sync.is_first_person()
	_draw_node.draw_rect(_view, Color(0.06, 0.07, 0.10, 0.82))
	_draw_node.draw_rect(_view, Color(1.0, 0.62, 0.25, 0.85) if fp else Color(1, 1, 1, 0.32), false, 2.0 * s)
	var view_label: String = "1P" if fp else "3P"
	var view_font: int = int(30.0 * s)
	var view_w: float = font.get_string_size(view_label, HORIZONTAL_ALIGNMENT_LEFT, -1, view_font).x
	var view_at: Vector2 = _view.position + Vector2((_view.size.x - view_w) * 0.5, _view.size.y * 0.5 + view_font * 0.36)
	_draw_node.draw_string_outline(font, view_at, view_label, HORIZONTAL_ALIGNMENT_LEFT, -1, view_font, int(4.0 * s), Color(0.02, 0.03, 0.05, 0.6))
	_draw_node.draw_string(font, view_at, view_label, HORIZONTAL_ALIGNMENT_LEFT, -1, view_font, Color(1, 1, 1, 0.92))

	if _stick_touch != -1:
		_draw_node.draw_circle(_stick_center, 150.0 * s, Color(1, 1, 1, 0.10))
		_draw_node.draw_arc(_stick_center, 150.0 * s, 0.0, TAU, 64, Color(1, 1, 1, 0.45), 3.0 * s, true)
		_draw_node.draw_circle(_stick_center + _stick_vec * 150.0 * s, 62.0 * s, Color(1, 1, 1, 0.55))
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
		# Inner highlight turns the flat disc into something that reads as a button.
		_draw_node.draw_circle(data["pos"] - Vector2(0.0, data["r"] * 0.28), data["r"] * 0.62, Color(1, 1, 1, 0.10 if not is_pressed else 0.16))
		_draw_node.draw_arc(data["pos"], data["r"], 0.0, TAU, 56, Color(1, 1, 1, 0.62 if is_pressed else 0.48), 3.0 * s, true)
		var label: String = data["label"]
		var label_size: int = int(26.0 * s)
		var label_width: float = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, label_size).x
		var at: Vector2 = data["pos"] + Vector2(-label_width * 0.5, label_size * 0.36)
		_draw_node.draw_string_outline(font, at, label, HORIZONTAL_ALIGNMENT_LEFT, -1, label_size, int(5.0 * s), Color(0.03, 0.04, 0.06, 0.75))
		_draw_node.draw_string(font, at, label, HORIZONTAL_ALIGNMENT_LEFT, -1, label_size, Color(1, 1, 1, 0.94))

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
