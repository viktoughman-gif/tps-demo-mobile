extends CanvasLayer

# Sandbox object editor: tap a prop to select it, drag the axis gizmo handles to
# move / rotate / scale it, and switch manipulation mode with the bottom bar.

const PROP_GROUP: String = "editor_prop"
# Layer 1 = primitive props, layer 8 = grab boxes of spawned demo models.
const PROP_MASK: int = 9
const TAP_MAX_TIME: float = 0.45
const TAP_MAX_DISTANCE: float = 14.0
const MODE_MOVE: int = 0
const MODE_ROTATE: int = 1
const MODE_SCALE: int = 2

var _selected: Node3D = null
var _outline: MeshInstance3D = null
var _gizmo: Node3D = null
var _mode: int = MODE_MOVE

var _draw_node: Control = null
var _buttons: Array = []
var _menu_rect: Rect2 = Rect2()
var _panel_rect: Rect2 = Rect2()

var _panel_touch: int = -2
var _down_pos: Dictionary = {}
var _down_time: Dictionary = {}
var _down_max_move: Dictionary = {}
var _drag: Dictionary = {}

const BUTTON_IDS: Array[String] = ["move", "rotate", "scale", "delete"]
const BUTTON_LABELS: Dictionary = {
	"move": "MOVE",
	"rotate": "ROTATE",
	"scale": "SCALE",
	"delete": "DEL",
}


func _ready() -> void:
	layer = 30
	process_mode = Node.PROCESS_MODE_ALWAYS
	_draw_node = Control.new()
	_draw_node.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_draw_node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_draw_node.draw.connect(_on_draw)
	add_child(_draw_node)
	get_viewport().size_changed.connect(_layout)
	_layout()
	set_process(true)


func owns_point(pos: Vector2) -> bool:
	# True when this point belongs to the editor's own chrome (mode bar / menu).
	# Other overlays (the ADD catalog) use it to avoid stealing taps aimed here.
	if not _active():
		return false
	if _menu_rect.grow(10.0).has_point(pos):
		return true
	if _panel_rect.has_point(pos):
		return true
	for button in _buttons:
		if (button["rect"] as Rect2).grow(12.0).has_point(pos):
			return true
	return false


func _active() -> bool:
	return not get_tree().get_nodes_in_group(&"editor_scene").is_empty()


func _layout() -> void:
	var size: Vector2 = get_viewport().get_visible_rect().size
	var radius: float = size.y * 0.082
	var gap: float = radius * 0.42
	var step: float = radius * 2.0 + gap

	_menu_rect = Rect2(Vector2(18, 16), Vector2(radius * 2.3, radius * 1.05))

	_buttons.clear()
	var row_y: float = size.y - 30.0 - radius
	var center_x: float = size.x * 0.5
	var count: int = BUTTON_IDS.size()
	var start_x: float = center_x - (count * step) * 0.5 + radius
	for i in count:
		var key: String = BUTTON_IDS[i]
		_buttons.append({
			"id": key,
			"rect": Rect2(Vector2(start_x + i * step - radius, row_y - radius), Vector2(radius * 2.0, radius * 2.0)),
		})

	var left_at: float = start_x - radius - 16.0
	var right_at: float = start_x + (count - 1) * step + radius + 16.0
	var panel_top: float = row_y - radius - radius * 1.15
	_panel_rect = Rect2(Vector2(left_at, panel_top), Vector2(right_at - left_at, size.y - panel_top - 8.0))

	if _draw_node:
		_draw_node.queue_redraw()


func _process(_delta: float) -> void:
	if not _active():
		# Leaving the sandbox (or switching scenes) used to keep stale handles
		# around: the gizmo of the previous scene stayed alive, taps died and the
		# bottom bar stayed painted on the menu screen because nothing redrew it.
		_reset()
		if _draw_node:
			_draw_node.queue_redraw()
		return
	if _selected != null and not is_instance_valid(_selected):
		_select(null)
	if _draw_node:
		_draw_node.queue_redraw()


func _gizmo_alive() -> bool:
	return _gizmo != null and is_instance_valid(_gizmo)


func _reset() -> void:
	_drag = {}
	_panel_touch = -2
	_down_pos.clear()
	_down_time.clear()
	_down_max_move.clear()
	_selected = null
	_clear_outline()
	if _gizmo_alive():
		_gizmo.hide_for()
		_gizmo.queue_free()
	_gizmo = null


# --- input -------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if not _active():
		return
	if SpawnPanel.is_placing():
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			_pointer_down(event.index, event.position)
		else:
			_pointer_up(event.index)
	elif event is InputEventScreenDrag:
		_pointer_drag(event.index, event.position)
	elif event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				_pointer_down(-1, event.position)
			else:
				_pointer_up(-1)
	elif event is InputEventMouseMotion:
		if _down_pos.has(-1) or _drag.has("index"):
			_pointer_drag(-1, event.position)


func _pointer_down(index: int, pos: Vector2) -> void:
	# 0) on-screen buttons own their pixels: a tap on FIRE / AIM / JUMP / MENU must
	#    run the button, never raycast through it and grab the prop behind the thumb.
	var ui: Node = get_tree().get_first_node_in_group(&"touch_ui")
	if ui != null and ui.has_method(&"blocks_world") and bool(ui.blocks_world(pos)):
		return

	# 1) gizmo handle first, so dragging never gets confused with the camera.
	if _selected != null and is_instance_valid(_selected) and _gizmo_alive() and _gizmo.visible:
		var handle: Node3D = _raycast_handle(pos)
		if handle != null and _begin_drag(index, pos, handle):
			get_viewport().set_input_as_handled()
			return

	# 2) mode bar
	if _selected != null and is_instance_valid(_selected):
		for button in _buttons:
			if (button["rect"] as Rect2).grow(6.0).has_point(pos):
				_panel_touch = index
				_on_button(button["id"])
				get_viewport().set_input_as_handled()
				return

	# 3) grab an object: touching it selects it and starts a floor drag, so the
	#    prop follows the finger like in a sandbox game. Because we consume the
	#    press, the camera does not rotate at the same time.
	#    EXCEPT on the left side, which is the movement stick: touching there must
	#    walk the character, never yank whatever happens to be behind the finger.
	var size: Vector2 = get_viewport().get_visible_rect().size
	if pos.x < size.x * 0.42 and pos.y > size.y * 0.18:
		_down_pos[index] = pos
		_down_time[index] = Time.get_ticks_msec()
		_down_max_move[index] = 0.0
		return

	var hit: Dictionary = _raycast(PROP_MASK, pos)
	if not hit.is_empty():
		var prop: Node3D = _resolve_prop(hit["collider"])
		if prop != null:
			_select(prop)
			var grabbed: Vector3 = _ground_point(pos, prop.global_position.y)
			if grabbed != Vector3.INF:
				_drag = {
					"index": index,
					"kind": "carry",
					"offset": prop.global_position - grabbed,
					"carry": _carry_height(),
					"start_y": prop.global_position.y,
					"grab": pos,
				}
			get_viewport().set_input_as_handled()
			return

	_down_pos[index] = pos
	_down_time[index] = Time.get_ticks_msec()
	_down_max_move[index] = 0.0
	# Not consumed on purpose: the touch layer still needs this drag for the
	# camera. We only watch it to tell a tap apart from a look-drag.


func _pointer_drag(index: int, pos: Vector2) -> void:
	if index == _panel_touch:
		get_viewport().set_input_as_handled()
		return
	if _drag.has("index") and int(_drag["index"]) == index:
		_apply_drag(pos)
		get_viewport().set_input_as_handled()
		return
	if not _down_pos.has(index):
		return
	var start: Vector2 = _down_pos[index]
	_down_max_move[index] = maxf(float(_down_max_move[index]), pos.distance_to(start))


func _pointer_up(index: int) -> void:
	if index == _panel_touch:
		_panel_touch = -2
		return
	if _drag.has("index") and int(_drag["index"]) == index:
		_end_drag()
		get_viewport().set_input_as_handled()
		return
	if not _down_pos.has(index):
		return
	var duration: float = (Time.get_ticks_msec() - int(_down_time[index])) / 1000.0
	var moved: float = float(_down_max_move[index])
	var start: Vector2 = _down_pos[index]
	_down_pos.erase(index)
	_down_time.erase(index)
	_down_max_move.erase(index)
	if duration <= TAP_MAX_TIME and moved <= TAP_MAX_DISTANCE:
		_pick_prop(start)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_end_drag()
		_down_pos.clear()
		_down_time.clear()
		_down_max_move.clear()


# --- picking -------------------------------------------------------------

func _player_rids() -> Array:
	var rids: Array = []
	for node in get_tree().get_nodes_in_group(&"player_input_sync"):
		var body: Node = node.get_parent()
		if body is CollisionObject3D:
			rids.append((body as CollisionObject3D).get_rid())
	return rids


func _raycast(mask: int, screen_pos: Vector2, distance: float = 80.0) -> Dictionary:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		return {}
	var origin: Vector3 = camera.project_ray_origin(screen_pos)
	var target: Vector3 = origin + camera.project_ray_normal(screen_pos) * distance
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(origin, target, mask)
	for rid in _player_rids():
		query.exclude.append(rid)
	return get_viewport().world_3d.direct_space_state.intersect_ray(query)


func _raycast_handle(screen_pos: Vector2) -> Node3D:
	var hit: Dictionary = _raycast(2, screen_pos)
	if hit.is_empty():
		return null
	var collider: Object = hit["collider"]
	if collider is Node3D and (collider as Node3D).has_meta(&"gizmo_axis"):
		return collider as Node3D
	return null


func _resolve_prop(collider: Object) -> Node3D:
	if not (collider is Node3D):
		return null
	var node: Node3D = collider as Node3D
	# Spawned models (robot, door) live under a holder that owns the group, so
	# dragging the grab collider has to move the whole holder instead.
	if node.has_meta(&"editor_prop_root"):
		var root_owner: Node = node.get_meta(&"editor_prop_root") as Node
		if root_owner is Node3D and is_instance_valid(root_owner):
			node = root_owner as Node3D
	if node.is_in_group(PROP_GROUP):
		return node
	return null


func _pick_prop(screen_pos: Vector2) -> void:
	var hit: Dictionary = _raycast(PROP_MASK, screen_pos)
	if hit.is_empty():
		_select(null)
		return
	var prop: Node3D = _resolve_prop(hit["collider"])
	_select(prop)


func _excluded_rids(root: Node) -> Array:
	# The carried prop sits on layer 1, so a downward probe would land on its own
	# head and push it up another few centimetres every frame.
	var out: Array = []
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is CollisionObject3D:
			out.append((n as CollisionObject3D).get_rid())
		for c in n.get_children():
			stack.append(c)
	return out


func _surface_under(screen_pos: Vector2, exclude: Node) -> Vector3:
	# Aim through the finger at the real world so the prop can rest on the actual
	# surface instead of a fixed horizontal plane at hand height.
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		return Vector3.INF
	var origin: Vector3 = camera.project_ray_origin(screen_pos)
	var dir: Vector3 = camera.project_ray_normal(screen_pos)
	var params: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(origin, origin + dir * 400.0)
	params.collision_mask = 1
	if exclude != null:
		params.exclude = _excluded_rids(exclude)
	var space: PhysicsDirectSpaceState3D = get_viewport().world_3d.direct_space_state
	var hit: Dictionary = space.intersect_ray(params)
	if hit.is_empty():
		return Vector3.INF
	return hit["position"]


func _carry_height() -> float:
	# Chest height of the character, so a carried prop reads as held in the hand.
	for node in get_tree().get_nodes_in_group(&"player_input_sync"):
		var body: Node = node.get_parent()
		if body is Node3D and is_instance_valid(body):
			return (body as Node3D).global_position.y + 1.35
	return 1.35


func _ground_point(screen_pos: Vector2, plane_y: float) -> Vector3:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		return Vector3.INF
	var origin: Vector3 = camera.project_ray_origin(screen_pos)
	var dir: Vector3 = camera.project_ray_normal(screen_pos)
	if absf(dir.y) < 0.0005:
		return Vector3.INF
	var t: float = (plane_y - origin.y) / dir.y
	if t <= 0.0 or t > 400.0:
		return Vector3.INF
	return origin + dir * t


# --- selection ------------------------------------------------------------

func _select(prop: Node3D) -> void:
	if _selected == prop:
		return
	_clear_outline()
	_selected = prop
	if prop != null:
		_build_outline(prop)
		_ensure_gizmo()
		if _gizmo != null:
			_gizmo.show_for(prop)
			_gizmo.set_mode(_mode)
	else:
		if _gizmo_alive():
			_gizmo.visible = false
		_end_drag()
	if _draw_node:
		_draw_node.queue_redraw()


func _ensure_gizmo() -> void:
	if _gizmo_alive():
		return
	var scene: Node = get_tree().get_first_node_in_group(&"editor_scene")
	if scene == null:
		return
	_gizmo = load("res://editor/gizmo.gd").new()
	_gizmo.name = "EditorGizmo"
	scene.add_child(_gizmo)


func _clear_outline() -> void:
	if _outline != null and is_instance_valid(_outline):
		_outline.queue_free()
	_outline = null


func _build_outline(prop: Node3D) -> void:
	var visual: MeshInstance3D = null
	for child in prop.get_children():
		if child is MeshInstance3D and (child as Node).name != "EditorOutline":
			visual = child
			break
	if visual == null or visual.mesh == null:
		return

	var aabb: AABB = visual.get_aabb()
	var corners: Array = []
	for i in 8:
		corners.append(Vector3(
			aabb.end.x if (i & 1) != 0 else aabb.position.x,
			aabb.end.y if (i & 2) != 0 else aabb.position.y,
			aabb.end.z if (i & 4) != 0 else aabb.position.z
		))
	var edges: Array = [[0, 1], [1, 3], [3, 2], [2, 0], [4, 5], [5, 7], [7, 6], [6, 4], [0, 4], [1, 5], [2, 6], [3, 7]]

	var mesh: ImmediateMesh = ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for edge in edges:
		mesh.surface_add_vertex(corners[edge[0]])
		mesh.surface_add_vertex(corners[edge[1]])
	mesh.surface_end()

	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color(0.35, 1.0, 0.78)
	material.cull_mode = BaseMaterial3D.CULL_DISABLED

	_outline = MeshInstance3D.new()
	_outline.name = "EditorOutline"
	_outline.mesh = mesh
	_outline.material_override = material
	_outline.transform = visual.transform
	_outline.scale = Vector3.ONE * 1.04
	prop.add_child(_outline)


# --- dragging ---------------------------------------------------------

func _begin_drag(index: int, screen_pos: Vector2, handle: Node3D) -> bool:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		return false
	var axis: Vector3 = handle.get_meta(&"gizmo_axis")
	var kind: String = str(handle.get_meta(&"gizmo_kind"))
	var axis_index: int = int(handle.get_meta(&"gizmo_index"))
	var origin: Vector3 = _selected.global_position

	if kind == "rotate":
		# Rotation is driven by a screen-space tangential drag around the gizmo
		# centre. Ray/plane angle picking degenerates when the ring is nearly
		# edge-on to the camera, which is always the case for the horizontal
		# ring at a fixed third-person pitch.
		var hit: Dictionary = _raycast(2, screen_pos)
		var grab_point: Vector3 = origin
		if not hit.is_empty():
			grab_point = hit["position"]
		if grab_point.distance_to(origin) < _gizmo.arm_length * 0.35:
			return false

		var center2: Vector2 = camera.unproject_position(origin)
		var r2: Vector2 = screen_pos - center2
		if r2.length() < 6.0:
			return false
		var tangent2: Vector2 = Vector2(-r2.y, r2.x).normalized()

		var lever: Vector3 = grab_point - origin
		var world_tangent: Vector3 = axis.cross(lever)
		if world_tangent.length_squared() < 0.0001:
			return false
		world_tangent = world_tangent.normalized()
		var at_screen: Vector2 = camera.unproject_position(grab_point)
		var along_screen: Vector2 = camera.unproject_position(grab_point + world_tangent * 0.25) - at_screen
		var sign: float = 1.0
		if along_screen.normalized().dot(tangent2) < 0.0:
			sign = -1.0

		_drag = {
			"index": index,
			"kind": kind,
			"axis": axis,
			"axis_index": axis_index,
			"start_basis": _selected.global_transform.basis,
			"start_position": origin,
			"start_scale": _selected.scale,
			"tangent2": tangent2,
			"radius2": r2.length(),
			"sign": sign,
			"grab": screen_pos,
		}
	else:
		var s0: Vector2 = camera.unproject_position(origin)
		var s1: Vector2 = camera.unproject_position(origin + axis * _gizmo.arm_length)
		var projected: Vector2 = s1 - s0
		if projected.length() < 6.0:
			# Axis is nearly edge-on, dragging it would be useless.
			return false
		_drag = {
			"index": index,
			"kind": kind,
			"axis": axis,
			"axis_index": axis_index,
			"start_basis": _selected.global_transform.basis,
			"start_position": origin,
			"start_scale": _selected.scale,
			"dir2": projected.normalized(),
			"units_per_pixel": _gizmo.arm_length / projected.length(),
			"grab": screen_pos,
		}

	_gizmo.highlight(axis_index)
	return true


func _apply_drag(screen_pos: Vector2) -> void:
	if _selected == null or not is_instance_valid(_selected) or _drag.is_empty():
		return

	# Floor grab has its own key set, so it must be handled before any gizmo
	# drag fields are read.
	if _drag["kind"] == "carry":
		# Carry the prop at hand height so it sits exactly under the fingertip: the
		# ray is intersected with a horizontal plane at chest level, so the object
		# tracks the finger pixel-for-pixel instead of sliding along the floor.
		var plane_y: float = float(_drag["carry"])
		var surface: Vector3 = _surface_under(screen_pos, _selected)
		var point: Vector3 = surface
		var rest_y: float = 0.0
		if point == Vector3.INF:
			point = _ground_point(screen_pos, plane_y)
			rest_y = plane_y - float(_drag.get("lift", 0.0))
		else:
			# Downloaded models have their origin at the bottom; primitives carry the
			# gap in `floor_offset`, otherwise they sink to their waist.
			rest_y = point.y + float(_selected.get_meta(&"floor_offset", 0.0))
		if point == Vector3.INF:
			return
		var grab_offset: Vector3 = _drag["offset"]
		var basis: Basis = _selected.global_transform.basis
		_selected.global_transform = Transform3D(basis, Vector3(point.x + grab_offset.x, rest_y, point.z + grab_offset.z))
		return

	var axis: Vector3 = _drag["axis"]
	var axis_index: int = int(_drag["axis_index"])
	var start_position: Vector3 = _drag["start_position"]
	var grab: Vector2 = _drag["grab"]

	if _drag["kind"] == "rotate":
		var tangent2: Vector2 = _drag["tangent2"]
		var radius2: float = float(_drag["radius2"])
		var swept: float = (screen_pos - grab).dot(tangent2) / radius2
		var delta: float = float(_drag["sign"]) * swept
		_selected.global_transform = Transform3D(Basis(axis, delta) * (_drag["start_basis"] as Basis), start_position)
		return

	var along: Vector2 = screen_pos - grab
	var units: float = along.dot(_drag["dir2"]) * float(_drag["units_per_pixel"])

	if _drag["kind"] == "move":
		_selected.global_transform = Transform3D(_drag["start_basis"], start_position + axis * units)
		return

	var start_scale: Vector3 = _drag["start_scale"]
	if not _gizmo_alive():
		return
	var factor: float = clampf(1.0 + units / _gizmo.arm_length, 0.2, 6.0)
	var new_scale: Vector3 = start_scale
	match axis_index:
		0:
			new_scale.x = clampf(start_scale.x * factor, 0.2, 6.0)
		1:
			new_scale.y = clampf(start_scale.y * factor, 0.2, 6.0)
		_:
			new_scale.z = clampf(start_scale.z * factor, 0.2, 6.0)
	_selected.scale = new_scale


func _end_drag() -> void:
	_drag = {}
	if _gizmo_alive():
		_gizmo.clear_highlight()


# --- buttons ---------------------------------------------------------

func _on_button(id: String) -> void:
	if id == "delete":
		var doomed: Node3D = _selected
		_select(null)
		if doomed != null and is_instance_valid(doomed):
			Net.note_prop_removed(doomed)
			doomed.queue_free()
		return
	if id == "move":
		_mode = MODE_MOVE
	elif id == "rotate":
		_mode = MODE_ROTATE
	else:
		_mode = MODE_SCALE
	if _gizmo_alive() and _selected != null:
		_gizmo.set_mode(_mode)
	if _draw_node:
		_draw_node.queue_redraw()


func _quit_to_menu() -> void:
	var scene: Node = get_tree().get_first_node_in_group(&"editor_scene")
	if scene != null and scene.has_signal(&"quit"):
		scene.quit.emit()


# --- drawing ---------------------------------------------------------

func _mode_id() -> String:
	if _mode == MODE_ROTATE:
		return "rotate"
	if _mode == MODE_SCALE:
		return "scale"
	return "move"


func _on_draw() -> void:
	if not _active():
		return
	var size: Vector2 = get_viewport().get_visible_rect().size
	if size.y > size.x:
		return

	var font: Font = ThemeDB.fallback_font
	var radius: float = size.y * 0.082

	var has_selection: bool = _selected != null and is_instance_valid(_selected)
	if not has_selection:
		var hint: String = "TAP OR DRAG AN OBJECT TO EDIT"
		var hint_size: int = int(radius * 0.58)
		var hint_width: float = font.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, hint_size).x
		_draw_node.draw_string(font, Vector2((size.x - hint_width) * 0.5, size.y - 44.0), hint, HORIZONTAL_ALIGNMENT_LEFT, -1, hint_size, Color(1, 1, 1, 0.72))
		return

	_draw_node.draw_rect(_panel_rect, Color(0.04, 0.05, 0.07, 0.66))
	_draw_node.draw_rect(_panel_rect, Color(1, 1, 1, 0.16), false, 2.0)

	var caption: String = str(_selected.get_meta(&"editor_label", _selected.name))
	var caption_size: int = int(radius * 0.58)
	var caption_width: float = font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, caption_size).x
	_draw_node.draw_string(font, Vector2((size.x - caption_width) * 0.5, _panel_rect.position.y + caption_size * 1.35), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, caption_size, Color(1, 1, 1, 0.92))

	var active_mode: String = _mode_id()
	for button in _buttons:
		var rect: Rect2 = button["rect"]
		var id: String = button["id"]
		var fill: Color = Color(0.12, 0.14, 0.19, 0.90)
		if id == "delete":
			fill = Color(0.46, 0.13, 0.15, 0.92)
		elif id == active_mode:
			fill = Color(0.95, 0.55, 0.24, 0.92)
		_draw_node.draw_rect(rect, fill)
		_draw_node.draw_rect(rect, Color(1, 1, 1, 0.38), false, 2.0)
		var label: String = BUTTON_LABELS[id]
		var label_size: int = int(radius * 0.32)
		var label_width: float = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, label_size).x
		_draw_node.draw_string(font, rect.position + Vector2((rect.size.x - label_width) * 0.5, rect.size.y * 0.5 + label_size * 0.36), label, HORIZONTAL_ALIGNMENT_LEFT, -1, label_size, Color(1, 1, 1, 0.95))
