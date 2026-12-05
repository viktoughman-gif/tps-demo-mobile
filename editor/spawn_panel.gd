extends CanvasLayer

# Sandbox spawn catalog. Every entry shows a small rendered 3D thumbnail (the
# ViewportFrame look) so the player can see what the object is before dragging
# it into the stage. Thumbnails render once into a SubViewport and are reused as
# plain textures afterwards, so the panel costs nothing while it sits idle.
#
# One panel holds two sections: the built-in props (local .res meshes) and an
# ONLINE section. The online list is read live from the Khronos glTF sample
# index, so whatever the upstream collection contains shows up here after a
# reload instead of a hard-coded list of a handful of models.

const PropCatalog: GDScript = preload("res://sandbox/prop_catalog.gd")
const StoreCatalog: GDScript = preload("res://sandbox/store_catalog.gd")
const THUMB_RES: int = 128

# Ordered mirrors. raw.githubusercontent.com is unreachable from mainland China
# without a proxy, so the China mirror of jsDelivr goes first and GitHub last.
const WEB_BASES: Array = [
	"https://cdn.jsdmirror.com/gh/KhronosGroup/glTF-Sample-Assets@main/Models/",
	"https://fastly.jsdelivr.net/gh/KhronosGroup/glTF-Sample-Assets@main/Models/",
	"https://gcore.jsdelivr.net/gh/KhronosGroup/glTF-Sample-Assets@main/Models/",
	"https://cdn.jsdelivr.net/gh/KhronosGroup/glTF-Sample-Assets@main/Models/",
	"https://gh-proxy.com/https://raw.githubusercontent.com/KhronosGroup/glTF-Sample-Assets/main/Models/",
]

var _draw_node: Control = null
var _thumb_host: Node = null
var _thumbs: Dictionary = {}
var _thumb_queue: Array = []
var _thumb_tries: Dictionary = {}
var _had_pack: bool = false

var _add_rect: Rect2 = Rect2()
var _skin_rect: Rect2 = Rect2()
const _skins = preload("res://player/character_skins.gd")
var _skin_open: bool = false
var _skin_pending: String = ""
var _panel_rect: Rect2 = Rect2()
var _cards: Array = []
var _thumb_size: float = 92.0
var _card_h: float = 120.0
var _gap: float = 10.0
var _header_h: float = 40.0
var _cols: int = 3
var _cols_choice: int = 3
var _toolbar_h: float = 46.0  # scaled in _layout()
var _toolbar_rect: Rect2 = Rect2()
var _minus_rect: Rect2 = Rect2()
var _plus_rect: Rect2 = Rect2()

# Placement: the object just dropped follows the finger until release.
var _place_prop: Node3D = null   # object being dragged out of the catalog
var _place_touch: int = -1
var _place_card: Dictionary = {}  # which card is currently in hand
var _place_inside: bool = false   # finger back over the list -> release cancels
var _hold_t: float = 0.0
var _pick: bool = false
var _drag_card: Dictionary = {}  # card currently held, drawn as a floating preview
var _drag_finger: Vector2 = Vector2.ZERO
var _press_card: Dictionary = {}  # card held down, may turn into a drag-out
var _press_touch: int = -1
var _press_pos: Vector2 = Vector2.ZERO

var _index_try: int = 0
var _remote_try: Dictionary = {}
var _content_h: float = 0.0
var _scroll: float = 0.0
var _max_scroll: float = 0.0
var _open: bool = false

var _add_touch: int = -1
var _scroll_drag: int = -1
var _bar_touch: int = -1
var _bar_grab_y: float = 0.0
var _bar_offset_start: float = 0.0
var _bar_rect: Rect2 = Rect2()
var _bar_thumb_h: float = 0.0
var _scroll_last_y: float = 0.0
var _scroll_moved: float = 0.0
var _finger_at: Vector2 = Vector2.ZERO
var _list_forward: Vector3 = Vector3(0, 0, 1)

# Online section state.
var _web_items: Array = []
var _index_state: String = "idle"      # idle / loading / ready / error
var _remote_templates: Dictionary = {} # "web:<name>" -> Node3D template
var _remote_state: Dictionary = {}     # "web:<name>" -> idle/loading/ready/error
var _pending: Dictionary = {}          # "web:<name>" -> {"task": int, "label": String}


func _ready() -> void:
	StorePack.state_changed.connect(_on_store_state)

	layer = 31
	process_mode = Node.PROCESS_MODE_ALWAYS
	_thumb_host = Node.new()
	_thumb_host.name = "ThumbHost"
	add_child(_thumb_host)

	_draw_node = Control.new()
	_draw_node.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_draw_node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_draw_node.draw.connect(_on_draw)
	add_child(_draw_node)

	get_viewport().size_changed.connect(_layout)
	_layout()
	set_process(true)

	if OS.has_environment("ADD_BOTTOM"):
		_open = true
		_scroll = -_max_scroll
		_queue_thumbnails()
	if OS.has_environment("ADD_MID"):
		# Screenshot hook: park the list where the ASSET STORE header sits right
		# against the scrollbar, which is exactly the overlap being checked.
		_open = true
		_scroll = -_max_scroll * 0.55
		_queue_thumbnails()
	if OS.has_environment("ADD_OPEN"):
		# Screenshot hook: show the catalog without a tap on a phone-sized view.
		_open = true
		_queue_thumbnails()
	if OS.has_environment("STORE_TEST"):
		_store_probe.call_deferred()


func _store_probe() -> void:
	# Screenshot hook: drop one animal and two props in front of the player so
	# the imported packs can be judged in the real stage lighting.
	_open = false
	var player: Node3D = _player()
	var base: Vector3 = Vector3(0, 0, 4)
	if player != null:
		base = player.global_position + _list_forward.normalized() * 4.6
	# Two animals and four props, so both packs can be judged: rig, textures and
	# whether the shared atlas lands on every surface.
	var offsets: Array = [Vector3(-1.9, 0, 0), Vector3(0.1, 0, 0.1), Vector3(-1.6, 0, 2.6), Vector3(0.5, 0, 2.5), Vector3(-4.8, 0, 0), Vector3(3.0, 0, 0)]
	var rows: Array = _store_rows()
	var wanted: Array = [6, 7, 9, 15, 3, 15]
	for i in range(mini(wanted.size(), rows.size())):
		var card: Dictionary = rows[int(wanted[i])]
		if bool(card.get("web", false)):
			continue
		_spawn_store(card, base + (offsets[i] as Vector3))


func _active() -> bool:
	# Only the free-building sandbox owns the catalog; the demo level keeps its
	# own HUD and must not show the ADD pill.
	return not get_tree().get_nodes_in_group(&"sandbox_scene").is_empty()


func _ui_scale() -> float:
	var size: Vector2 = get_viewport().get_visible_rect().size
	return clampf(minf(size.x, size.y) / 540.0, 0.8, 1.6)


func _layout() -> void:
	var size: Vector2 = get_viewport().get_visible_rect().size
	var s: float = _ui_scale()
	_add_rect = Rect2(Vector2(160.0 * s, 14.0 * s), Vector2(112.0 * s, 52.0 * s))
	# Body swap lives next to the panel pills: one tap cycles the character skins.
	_skin_rect = Rect2(Vector2(284.0 * s, 14.0 * s), Vector2(104.0 * s, 52.0 * s))

	_gap = 10.0 * s
	_header_h = 40.0 * s
	_cols = clampi(_cols_choice, 2, 6)

	var panel_w: float = clampf(size.x * 0.56, 300.0 * s, 460.0 * s)
	var panel_top: float = 78.0 * s
	# Leave a strip of ground visible under the list: dragging a card *down*
	# out of the panel is the natural gesture, and it must land somewhere.
	var panel_h: float = size.y - panel_top - size.y * 0.16
	_panel_rect = Rect2(Vector2(16.0 * s, panel_top), Vector2(panel_w, panel_h))
	_toolbar_h = 46.0 * s
	_toolbar_rect = Rect2(_panel_rect.position, Vector2(panel_w, _toolbar_h))
	var step_h: float = 32.0 * s
	var step_y: float = _panel_rect.position.y + (_toolbar_h - step_h) * 0.5
	_minus_rect = Rect2(Vector2(_panel_rect.end.x - 84.0 * s, step_y), Vector2(34.0 * s, step_h))
	_plus_rect = Rect2(Vector2(_panel_rect.end.x - 44.0 * s, step_y), Vector2(34.0 * s, step_h))

	# Card size follows the column count, so the grid can be 2 wide or 6 wide
	# without changing the panel footprint.
	# Leave room on the right edge for the scrollbar so no card sits under it.
	_thumb_size = maxf((_panel_rect.size.x - (_cols + 1) * _gap - 18.0 * s) / float(_cols), 36.0 * s)
	_card_h = _thumb_size + 22.0 * s


	_cards.clear()
	var y: float = _toolbar_h + _gap
	var local_items: Array = []
	for item in PropCatalog.ITEMS:
		local_items.append({"key": str(item["kind"]), "label": str(item["label"]), "web": false})
	y = _pack_rows(local_items, y, "SANDBOX PROPS")
	y = _pack_header("ONLINE MODELS", y, true)
	y = _pack_rows(_web_items, y, "")
	var store_rows: Array = _store_rows()
	if not store_rows.is_empty():
		y = _pack_header("ASSET STORE", y, not StorePack.has_pack())
		# 567 models in one flat list is a wall of cards; the kit is bucketed so
			# the room shells, the kitchen clutter and the electronics stay apart.
		var last_group: String = ""
		var bucket: Array = []
		for row in store_rows:
			var group: String = str(row.get("group", "80S PROPS"))
			if group != last_group:
				if bucket.size() > 0:
					y = _pack_rows(bucket, y, "")
					bucket = []
				if last_group != "":
					y = _pack_header(group, y, false)
				elif group != "ANIMALS":
					y = _pack_header(group, y, false)
				last_group = group
			bucket.append(row)
		if bucket.size() > 0:
			y = _pack_rows(bucket, y, "")

	_content_h = y
	_max_scroll = maxf(0.0, _content_h - _panel_rect.size.y)
	_scroll = clampf(_scroll, -_max_scroll, 0.0)
	if OS.has_environment("ADD_SCROLL"):
		# Screenshot hook (dev only): park the list at a given offset so sections
		# deep in the catalog can be captured without a touch drag.
		_scroll = -clampf(float(OS.get_environment("ADD_SCROLL")), 0.0, _max_scroll)

	# Draggable scrollbar: the list is dense, and a thumb is far easier to hit
	# than fighting for pixels between two cards.
	var bar_w: float = 16.0 * s
	_bar_rect = Rect2(Vector2(_panel_rect.end.x - bar_w - 5.0 * s, _panel_rect.position.y + _toolbar_h + 6.0 * s), Vector2(bar_w, _panel_rect.size.y - _toolbar_h - 12.0 * s))
	var visible_h: float = _panel_rect.size.y - _toolbar_h
	_bar_thumb_h = clampf(_bar_rect.size.y * visible_h / maxf(1.0, _content_h), 44.0 * s, _bar_rect.size.y)

	if _draw_node:
		_draw_node.queue_redraw()


func _pack_header(text: String, y: float, tappable: bool) -> float:
	# Leave room for the scrollbar: the section titles right-align their status
	# text, and it used to sit underneath the thumb.
	var bar_reserve: float = 21.0 * _ui_scale()
	var width: float = _panel_rect.size.x - _gap * 2.0 - bar_reserve
	_cards.append({
		"key": "header:" + text,
		"label": text,
		"web": false,
		"header": true,
		"tappable": tappable,
		"offset": Vector2(_gap, y),
		"size": Vector2(width, _header_h),
	})
	return y + _header_h + _gap


func _pack_rows(items: Array, y: float, _title: String) -> float:
	var col: int = 0
	var row_y: float = y
	for item in items:
		_cards.append({
			"key": str(item["key"]),
			"label": str(item["label"]),
			"web": bool(item.get("web", false)),
			"path": str(item.get("path", "")),
			"res": str(item.get("res", "")),
			"anim": str(item.get("anim", "")),
			"header": false,
			"offset": Vector2(_gap + col * (_thumb_size + _gap), row_y),
			"size": Vector2(_thumb_size, _card_h),
		})
		col += 1
		if col >= _cols:
			col = 0
			row_y += _card_h + _gap
	if col > 0:
		row_y += _card_h + _gap
	return row_y


func _process(_delta: float) -> void:
	# No press-and-hold-to-lift: resting a finger on a card for a third of a second
	# used to yank the card into the world and kill the scroll, which is exactly
	# what made the list feel unscrollable. Dragging a card out now needs a real
	# drag past the panel edge.
	if OS.has_environment("ADD_OPEN") and _active():
		# Screenshot hook (dev only): hold the catalog open once the sandbox owns
		# the screen, so it can be captured without a synthetic tap.
		_open = true
	if not _active():
		_open = false
		_scroll_drag = -1
		_add_touch = -1
	# Redraw every frame: leaving the canvas dirty was what kept the ADD pill
	# visible after the sandbox was left and drawing stopped.
	if _draw_node:
		_draw_node.queue_redraw()
	_poll_web_tasks()
	if _open:
		_build_thumbnails_step()


func _build_thumbnails_step() -> void:
	if _thumb_queue.is_empty():
		# Only build what is actually on screen: the store now carries 567
		# models and rendering every one of them up front would freeze the panel
		# for minutes. Scrolling fills the rest in as they come into view.
		_refill_visible_thumbs()
		if _thumb_queue.is_empty():
			return
	var key: String = str(_thumb_queue.pop_front())
	if _thumbs.has(key):
		return
	if key.begins_with("web:"):
		if not _remote_templates.has(key):
			return
		var template: Node3D = _remote_templates[key]
		var bounds: Dictionary = _node_bounds(template)
		var texture: Texture2D = _render_thumbnail_node(template, bounds["center"], float(bounds["radius"]), Vector3(0.75, 0.35, 1.0))
		if texture != null:
			_thumbs[key] = texture
		return
	if key.begins_with("store:"):
		_render_store_thumb(key)
		return
	var local_texture: Texture2D = _render_thumbnail(str(key))
	if local_texture != null:
		_thumbs[key] = local_texture





func _store_entry(label: String) -> Dictionary:
	for e in StoreCatalog.items():
		if str(e["label"]) == label:
			return e
	return {}


func _render_store_thumb(key: String) -> void:
	var card: Dictionary = {}
	for c in _cards:
		if str(c.get("key", "")) == key:
			card = c
			break
	if card.is_empty():
		return
	var node: Node3D = StoreCatalog.build(str(card.get("res", "")), str(card.get("anim", "")), str(card.get("mat", "")), card.get("tint", Color(1, 1, 1)))
	if node == null:
		return
	var bounds: Dictionary = _node_bounds(node)
	var texture: Texture2D = _render_thumbnail_node(node, bounds["center"], float(bounds["radius"]), Vector3(0.75, 0.35, 1.0))
	if texture != null:
		_thumbs[key] = texture


func _render_thumbnail(kind: String) -> Texture2D:
	var visual: Node3D = PropCatalog.visual(kind)
	if visual == null:
		return null
	var bounds: Dictionary = PropCatalog.bounds(kind)
	return _render_thumbnail_node(visual, bounds["center"], float(bounds["radius"]), Vector3(0.72, 0.46, 1.0))


func _render_thumbnail_node(visual: Node3D, center: Vector3, radius: float, dir: Vector3) -> Texture2D:
	var viewport: SubViewport = SubViewport.new()
	viewport.size = Vector2i(THUMB_RES, THUMB_RES)
	viewport.transparent_bg = true
	viewport.own_world_3d = true
	viewport.msaa_3d = Viewport.MSAA_DISABLED
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_thumb_host.add_child(viewport)

	var stage: Node3D = Node3D.new()
	viewport.add_child(stage)

	# Ambient fill, not just two directional lights: the store props carry their
	# colour in a texture atlas, and without ambient their shadow side went flat
	# grey and the cards read as "no texture at all".
	var env: WorldEnvironment = WorldEnvironment.new()
	var environment: Environment = Environment.new()
	environment.background_mode = Environment.BG_CLEAR_COLOR
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.90, 0.93, 1.0)
	environment.ambient_light_energy = 0.55
	env.environment = environment
	stage.add_child(env)

	var key_light: DirectionalLight3D = DirectionalLight3D.new()
	key_light.rotation_degrees = Vector3(-42, -40, 0)
	key_light.light_energy = 1.15
	key_light.shadow_enabled = false
	stage.add_child(key_light)

	var fill_light: DirectionalLight3D = DirectionalLight3D.new()
	fill_light.rotation_degrees = Vector3(-12, 150, 0)
	fill_light.light_energy = 0.5
	fill_light.light_color = Color(0.70, 0.80, 1.0)
	fill_light.shadow_enabled = false
	stage.add_child(fill_light)

	visual.process_mode = Node.PROCESS_MODE_DISABLED
	stage.add_child(visual)

	var camera: Camera3D = Camera3D.new()
	camera.fov = 42.0
	var dist: float = radius / tan(deg_to_rad(21.0)) * 1.18
	camera.position = center + dir.normalized() * dist
	stage.add_child(camera)
	camera.look_at(center)
	camera.current = true

	# Models (skinned robot, door) are not drawable in the very first frame, so
	# ask for one more render pass a frame later and then let the viewport rest.
	_second_pass(viewport)
	return viewport.get_texture()


func _second_pass(viewport: SubViewport) -> void:
	await get_tree().process_frame
	if is_instance_valid(viewport):
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


# --- input -------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if not _active():
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			_pointer_down(event.index, event.position)
		else:
			_pointer_up(event.index)
	elif event is InputEventScreenDrag:
		_pointer_drag(event.index, event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_pointer_down(-2, event.position)
		else:
			_pointer_up(-2)
	elif event is InputEventMouseMotion and _scroll_drag != -1:
		_pointer_drag(_scroll_drag, event.position)


func is_placing() -> bool:
	return _place_prop != null and is_instance_valid(_place_prop)


func _pointer_down(index: int, pos: Vector2) -> void:
	var s: float = _ui_scale()
	_finger_at = pos

	if _skin_rect.grow(8.0 * s).has_point(pos):
		# Open a picker instead of swapping blindly: four bodies on show, tap one.
		_skin_open = not _skin_open
		if _draw_node:
			_draw_node.queue_redraw()
		get_viewport().set_input_as_handled()
		return
	if _skin_open:
		for i in _skin_chip_count():
			if _skin_chip_rect(i, s).grow(4.0 * s).has_point(pos):
				var sync: Node = get_tree().get_first_node_in_group(&"player_input_sync")
				var body: Node3D = sync.get_parent() as Node3D if sync != null else null
				var chip_id: String = _skin_chip_id(i)
				if body == null:
					return
				if _skins.REMOTE.has(chip_id):
					# Streaming body: download once, then swap it in.
					if _skin_pending == chip_id:
						return
					_skin_pending = chip_id
					_skins.request_remote(get_tree().root, chip_id, func(root: Node3D) -> void:
						_skin_pending = ""
						if root != null:
							_skins.apply_remote(body, chip_id, root)
						if _draw_node:
							_draw_node.queue_redraw()
					)
				elif str(chip_id).begins_with("pet_") and not StorePack.has_pack():
					_skin_pending = chip_id
					StorePack.ensure(func(ok: bool) -> void:
						_skin_pending = ""
						if ok:
							_skins.apply(body, chip_id)
						if _draw_node:
							_draw_node.queue_redraw()
					)
				else:
					_skins.apply(body, chip_id)
				if _draw_node:
					_draw_node.queue_redraw()
				get_viewport().set_input_as_handled()
				return
	if _add_rect.grow(8.0 * s).has_point(pos):
		_open = not _open
		_add_touch = index
		if _open:
			_scroll = 0.0
			if _web_items.is_empty() and _index_state != "loading":
				_load_index()
			_queue_thumbnails()
		get_viewport().set_input_as_handled()
		return

	if not _open:
		return

	if _minus_rect.grow(4.0 * s).has_point(pos):
		_add_touch = index
		_cols_choice = maxi(2, _cols_choice - 1)
		_layout()
		get_viewport().set_input_as_handled()
		return

	if _plus_rect.grow(4.0 * s).has_point(pos):
		_add_touch = index
		_cols_choice = mini(6, _cols_choice + 1)
		_layout()
		get_viewport().set_input_as_handled()
		return

	if _max_scroll > 0.0 and _bar_rect.grow(12.0 * s).has_point(pos):
		# Grab the thumb (or jump to where the finger landed on the track). The
		# drag is a straight 1:1 mapping onto the scroll range, so it never feels
		# like it has a delay.
		_bar_touch = index
		var travel: float = maxf(1.0, _bar_rect.size.y - _bar_thumb_h)
		_bar_grab_y = pos.y
		_bar_offset_start = clampf((pos.y - _bar_rect.position.y - _bar_thumb_h * 0.5) / travel, 0.0, 1.0) * _max_scroll
		_scroll = -_bar_offset_start
		get_viewport().set_input_as_handled()
		return

	if _panel_rect.grow(6.0 * s).has_point(pos):
		_scroll_drag = index
		_scroll_last_y = pos.y
		_scroll_moved = 0.0
		# A press that starts on a card can turn into "drag it out of the list".
		_press_card = _card_at(pos)
		_hold_t = 0.0
		_pick = false
		_drag_card = _press_card.duplicate()
		_drag_finger = pos
		_press_touch = index
		_press_pos = pos
		get_viewport().set_input_as_handled()
		return

	# The editor's mode bar (MOVE/ROTATE/SCALE/DEL) and MENU are not "outside".
	# Nothing here closes the catalog any more: dropping a prop and then tapping
	# it to edit it must not throw away the list and the scroll position. The
	# ADD pill at the top is the only way to close it.


func _pointer_drag(index: int, pos: Vector2) -> void:
	_finger_at = pos
	if index == _bar_touch:
		var travel: float = maxf(1.0, _bar_rect.size.y - _bar_thumb_h)
		var offset: float = clampf(_bar_offset_start + (pos.y - _bar_grab_y) * (_max_scroll / travel), 0.0, _max_scroll)
		_scroll = -offset
		get_viewport().set_input_as_handled()
		return
	if index == _press_touch:
		_drag_finger = pos
	if index == _place_touch:
		_update_placing(pos)
		get_viewport().set_input_as_handled()
		return
	if index == _press_touch and not _press_card.is_empty() and not _panel_rect.has_point(pos):
		# A pressed card only becomes a drag-out once the finger has really left
		# the press point. Scrolling the list with the thumb drifting past the
		# panel edge used to spawn props by accident.
		if pos.distance_to(_press_pos) < 26.0 * _ui_scale():
			return
		_begin_drag_out(pos)
		get_viewport().set_input_as_handled()
		return
	if not _open or index != _scroll_drag:
		return
	var dy: float = pos.y - _scroll_last_y
	_scroll_last_y = pos.y
	_scroll_moved += absf(dy)
	_scroll = clampf(_scroll + dy, -_max_scroll, 0.0)
	get_viewport().set_input_as_handled()


func _pointer_up(index: int) -> void:
	if index == _bar_touch:
		_bar_touch = -1
		return
	if index == _place_touch:
		var carrier: Node3D = _place_prop
		var card: Dictionary = _place_card
		var cancel: bool = _place_inside
		_place_touch = -1
		_place_prop = null
		_place_card = {}
		_place_inside = false
		_finish_place(carrier, card, cancel)
		return
	if index == _press_touch:
		var was: Dictionary = _press_card
		_press_touch = -1
		_drag_card = {}
		_pick = false
		_hold_t = 0.0
		_press_card = {}
		if not was.is_empty() and _scroll_moved < 10.0:
			_tap_card(_press_pos)
			_scroll_drag = -1
			get_viewport().set_input_as_handled()
			return
	if index == _add_touch:
		_add_touch = -1
		return
	if index != _scroll_drag:
		return
	_scroll_drag = -1
	if _scroll_moved < 8.0 and _open:
		_tap_card(_finger_at)


func _place_prop_valid() -> bool:
	return _place_prop != null and is_instance_valid(_place_prop)


func _card_at(pos: Vector2) -> Dictionary:
	for card in _cards:
		if bool(card.get("header", false)):
			continue
		if _card_rect(card).grow(2.0).has_point(pos):
			return card
	return {}


func _begin_drag_out(pos: Vector2) -> void:
	var card: Dictionary = _press_card
	_press_card = {}
	if card.is_empty():
		return
	var ground: Vector3 = _ground_xz(pos)
	var at: Vector3 = ground if ground != Vector3.INF else _drop_point()
	if str(card.get("res", "")) != "":
		if not ResourceLoader.exists(str(card["res"])):
			_ensure_store_then(card, at)
			_press_touch = -1
			_place_touch = -1
			return
		var stored: Node3D = _spawn_store(card, at)
		if stored == null:
			return
		_place_prop = stored
		_place_card = card
		_place_inside = false
		_place_touch = _press_touch
		_press_touch = -1
		return
	if bool(card.get("web", false)):
		var wkey: String = str(card["key"])
		var wlabel: String = str(card["label"])
		if not _remote_templates.has(wkey):
			# Not downloaded yet: the drag only kicks off the download. No
			# placeholder, no phantom object in the scene.
			_request_web(wkey, wlabel, str(card.get("path", "")))
			_press_touch = -1
			_place_touch = -1
			_place_card = {}
			return
		var wstage: Node = get_tree().get_first_node_in_group(&"sandbox_scene")
		if wstage == null or not wstage.has_method(&"spawn_custom_model"):
			return
		var wprop: Node3D = wstage.spawn_custom_model((_remote_templates[wkey] as Node3D).duplicate() as Node3D, wlabel, Vector3(at.x, 0.0, at.z)) as Node3D
		if wprop == null:
			return
		_select_new(wprop)
		_place_prop = wprop
		_place_card = card
		_place_inside = false
		_place_touch = _press_touch
		_press_touch = -1
		return
	var scene: Node = get_tree().get_first_node_in_group(&"sandbox_scene")
	if scene == null or not scene.has_method(&"spawn_item"):
		return
	var prop: Node3D = scene.spawn_item(str(card["key"]), Vector3(at.x, 0.0, at.z))
	_select_new(prop)
	if ground != Vector3.INF and prop != null:
		prop.global_position = Vector3(ground.x, prop.global_position.y, ground.z)
	_place_prop = prop
	_place_card = card
	_place_inside = false
	_place_touch = _press_touch
	_press_touch = -1


func _ghost_kind() -> String:
	if not PropCatalog.ITEMS.is_empty():
		return str(PropCatalog.ITEMS[0]["kind"])
	return "box"


func _move_placed(pos: Vector2) -> void:
	var ground: Vector3 = _ground_xz(pos)
	if ground == Vector3.INF or _place_prop == null or not is_instance_valid(_place_prop):
		return
	# Sit the prop on whatever is under the finger. Keeping the old Y is what made
	# every dragged model hover a hand's height above the floor.
	var surface: Vector3 = EditorTools._surface_under(pos, _place_prop) if EditorTools != null else Vector3.INF
	var offset: float = float(_place_prop.get_meta(&"floor_offset", 0.0))
	var rest_y: float = surface.y + offset if surface != Vector3.INF else _place_prop.global_position.y
	_place_prop.global_position = Vector3(ground.x, rest_y, ground.z)


func _update_placing(pos: Vector2) -> void:
	# Release decides the outcome. While the finger is back over the list the
	# object is hidden, so dragging it back in visibly takes it away again
	# instead of dumping it on the ground behind the panel.
	var inside: bool = _panel_rect.grow(4.0 * _ui_scale()).has_point(pos)
	if inside != _place_inside:
		_place_inside = inside
		if _place_prop_valid():
			_place_prop.visible = not inside
		# The gizmo has to travel with the object. Hiding the prop but leaving
		# the arrows standing in mid-air is exactly the ghost the eye catches.
		if EditorTools != null:
			if inside:
				if EditorTools._selected == _place_prop:
					EditorTools._select(null)
			elif _place_prop_valid():
				EditorTools._select(_place_prop)
				EditorTools._on_button("move")
	elif _place_prop_valid():
		_place_prop.visible = not inside
	if inside:
		return
	_move_placed(pos)


func _finish_place(carrier: Node3D, _card: Dictionary, cancel: bool) -> void:
	if carrier == null or not is_instance_valid(carrier):
		return
	if cancel:
		# The carrier was selected the moment the drag started, so the gizmo is
		# still floating where the object used to be. Clear the selection first,
		# then throw the object away.
		if EditorTools != null and EditorTools._selected == carrier:
			EditorTools._select(null)
		carrier.queue_free()
		return
	_select_new(carrier)


func _ground_xz(pos: Vector2) -> Vector3:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		return Vector3.INF
	var from: Vector3 = camera.project_ray_origin(pos)
	var dir: Vector3 = camera.project_ray_normal(pos)
	if absf(dir.y) < 0.001:
		return Vector3.INF
	var t: float = -from.y / dir.y
	if t <= 0.0:
		return Vector3.INF
	return from + dir * t


func _tap_card(pos: Vector2) -> void:
	for card in _cards:
		var rect: Rect2 = _card_rect(card)
		if not rect.has_point(pos):
			continue
		if bool(card.get("header", false)):
			if bool(card.get("tappable", false)):
				if str(card.get("label", "")) == "ASSET STORE":
					_ensure_store_pack()
				else:
					_load_index()
			return
		if str(card.get("res", "")) != "":
			if not ResourceLoader.exists(str(card["res"])):
				# Same rule as the online models: a tap downloads, and the model
				# lands only after the player taps again on a READY card.
				_ensure_store_pack()
				return
			_spawn_store(card, _drop_point())
			return
		if bool(card.get("web", false)):
			# Online models: a tap only downloads. The model enters the world when
			# it is READY and you tap it again, so a download never drops something
			# into the scene behind your back.
			var wkey: String = str(card["key"])
			if _remote_templates.has(wkey):
				_spawn_web(wkey, str(card["label"]))
			else:
				_request_web(wkey, str(card["label"]), str(card["path"]))
		else:
			_spawn(str(card["key"]))
		return


func _queue_thumbnails() -> void:
	_thumb_queue.clear()
	_refill_visible_thumbs()


func _refill_visible_thumbs() -> void:
	var top: float = _panel_rect.position.y + _toolbar_h
	var bottom: float = _panel_rect.end.y
	for card in _cards:
		var key: String = str(card["key"])
		if _thumbs.has(key) or bool(card.get("header", false)):
			continue
		var offset: Vector2 = card.get("offset", Vector2.ZERO)
		var card_top: float = offset.y + _scroll + _panel_rect.position.y
		var card_bottom: float = card_top + float(card.get("size", Vector2.ZERO).y)
		if card_bottom < top or card_top > bottom:
			continue
		# A card that never resolves (a model missing from the pack) must not be
		# retried forever, or the queue never drains.
		if _thumb_tries.has(key):
			continue
		_thumb_tries[key] = true
		_thumb_queue.append(key)


func _player() -> Node3D:
	for node in get_tree().get_nodes_in_group(&"player_input_sync"):
		return node.get_parent() as Node3D
	return null


func _drop_point() -> Vector3:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera != null:
		_list_forward = -camera.global_transform.basis.z
		_list_forward = Vector3(_list_forward.x, 0.0, _list_forward.z)
		if _list_forward.length() < 0.01:
			_list_forward = Vector3(0, 0, 1)

	var origin: Vector3 = Vector3(0, 0, 14)
	var player: Node3D = _player()
	if player != null:
		origin = player.global_position + _list_forward.normalized() * 7.5
	# Drop onto the real deck under the point, not onto y=0: the sandbox floor sits
	# a little above zero and a hard-coded 0 buried every primitive half-way.
	var drop_y: float = 0.0
	var params: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(origin + Vector3(0, 8, 0), origin + Vector3(0, -8, 0))
	params.collision_mask = 1
	var hit: Dictionary = get_viewport().world_3d.direct_space_state.intersect_ray(params)
	if not hit.is_empty():
		drop_y = (hit["position"] as Vector3).y
	return Vector3(origin.x, drop_y, origin.z)


func _select_new(prop: Node3D) -> void:
	if prop == null:
		return
	EditorTools._select(prop)
	EditorTools._on_button("move")
	# Keep the catalog open so the next tap lands on the same scroll position.
	# No capture of the next touch: the object is just selected and can be moved
	# with the arrows, or grabbed directly in the world.
	_place_prop = null
	_place_touch = -1


func _store_rows() -> Array:
	# The store is its own resource pack (store.pck) mounted at runtime, exactly
	# like the demo level pack. Until it is mounted the models are simply not
	# resolvable, so the card advertises DOWNLOAD; running from the project
	# folder everything is already on disk.
	var rows: Array = []
	var i: int = 0
	for entry in StoreCatalog.items():
		var res: String = str(entry["res"])
		rows.append({
			"key": "store:%d" % i,
			"label": str(entry["label"]),
			"res": res,
			"anim": str(entry["anim"]),
			"mat": str(entry.get("mat", "")),
			"tint": entry.get("tint", Color(1, 1, 1)),
			"group": str(entry.get("group", "ANIMALS")),
			"web": not ResourceLoader.exists(res),
			"pack": true,
		})
		i += 1
	return rows


func _ensure_store_pack() -> void:
	StorePack.ensure(func(ok: bool) -> void:
		if ok:
			_layout()
			_queue_thumbnails()
		elif _draw_node:
			_draw_node.queue_redraw()
	)


func _ensure_store_then(card: Dictionary, at: Vector3) -> void:
	if StorePack.downloading:
		return
	StorePack.ensure(func(ok: bool) -> void:
		if ok:
			_layout()
			_queue_thumbnails()
			_spawn_store(card, at)
		elif _draw_node:
			_draw_node.queue_redraw()
	)


func _spawn_store(card: Dictionary, at: Vector3) -> Node3D:
	var stage: Node = get_tree().get_first_node_in_group(&"sandbox_scene")
	if stage == null or not stage.has_method(&"spawn_custom_model"):
		return null
	var node: Node3D = StoreCatalog.build(str(card.get("res", "")), str(card.get("anim", "")), str(card.get("mat", "")), card.get("tint", Color(1, 1, 1)))
	if node == null:
		return null
	var spawned: Node3D = stage.spawn_custom_model(node, str(card["label"]), Vector3(at.x, 0.0, at.z)) as Node3D
	_select_new(spawned)
	return spawned


func _spawn(kind: String) -> void:
	var scene: Node = get_tree().get_first_node_in_group(&"sandbox_scene")
	if scene == null or not scene.has_method(&"spawn_item"):
		return
	_select_new(scene.spawn_item(kind, _drop_point()))


# --- online section ----------------------------------------------------------

func _load_index() -> void:
	if _index_state == "loading":
		return
	_index_state = "loading"
	_try_index(0)


func _try_index(attempt: int) -> void:
	if attempt >= WEB_BASES.size():
		_index_state = "error"
		return
	_index_try = attempt
	var req: HTTPRequest = HTTPRequest.new()
	req.timeout = 20.0
	add_child(req)
	req.request_completed.connect(func(_r: int, code: int, _h: PackedStringArray, body: PackedByteArray) -> void:
		req.queue_free()
		if code == 200 and body.size() > 2:
			_on_index(code, body)
			return
		_try_index(attempt + 1)
	)
	if req.request(str(WEB_BASES[attempt]) + "model-index.json") != OK:
		req.queue_free()
		_try_index(attempt + 1)


func _on_index(code: int, body: PackedByteArray) -> void:
	if code != 200:
		_index_state = "error"
		return
	var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
	if not (parsed is Array):
		_index_state = "error"
		return
	_web_items.clear()
	for entry in parsed:
		if not (entry is Dictionary):
			continue
		var name: String = str(entry.get("name", ""))
		var variants: Variant = entry.get("variants", {})
		if name == "" or not (variants is Dictionary):
			continue
		if not (variants as Dictionary).has("glTF-Binary"):
			continue
		var label: String = str(entry.get("label", name))
		_web_items.append({
			"key": "web:" + name,
			"label": label.to_upper(),
			"web": true,
			"path": name + "/glTF-Binary/" + str((variants as Dictionary)["glTF-Binary"]),
		})
	_index_state = "ready"
	_layout()
	_queue_thumbnails()


func _request_web(key: String, label: String, path: String) -> void:
	if _remote_templates.has(key):
		_spawn_web(key, label)
		return
	if _pending.has(key) or _remote_state.get(key, "idle") == "loading":
		return
	_remote_state[key] = "loading"
	_try_web(key, label, path, 0)


func _try_web(key: String, label: String, path: String, attempt: int) -> void:
	if attempt >= WEB_BASES.size():
		_remote_state[key] = "error"
		return
	_remote_try[key] = attempt
	var req: HTTPRequest = HTTPRequest.new()
	req.timeout = 25.0
	add_child(req)
	req.request_completed.connect(func(_r: int, code: int, _h: PackedStringArray, body: PackedByteArray) -> void:
		req.queue_free()
		if code != 200 or body.size() < 8:
			_try_web(key, label, path, attempt + 1)
			return
		_on_web_done(key, label, body)
	)
	if req.request(str(WEB_BASES[attempt]) + path) != OK:
		req.queue_free()
		_try_web(key, label, path, attempt + 1)


func _on_web_done(key: String, label: String, body: PackedByteArray) -> void:
	# Parsing and scene building are the expensive part on a phone: run them on a
	# worker thread so the tap does not stall the frame, then finish on the main
	# thread once the task reports done.
	# wait_for_task_completion() reports only the task status in Godot 4, so the
	# parsed scene is handed back through a small holder dictionary instead.
	var holder: Dictionary = {"node": null}
	var task: int = WorkerThreadPool.add_task(func() -> void:
		holder["node"] = _parse_glb(body), false, "gltf " + key)
	_pending[key] = {"task": task, "holder": holder, "label": label}


static func _parse_glb(body: PackedByteArray) -> Node:
	var state: GLTFState = GLTFState.new()
	var doc: GLTFDocument = GLTFDocument.new()
	if doc.append_from_buffer(body, "", state) != OK:
		return null
	return doc.generate_scene(state)


func _poll_web_tasks() -> void:
	if _pending.is_empty():
		return
	var done: Array = []
	for key in _pending.keys():
		var entry: Dictionary = _pending[key]
		if WorkerThreadPool.is_task_completed(int(entry["task"])):
			done.append(key)
	for key in done:
		var entry2: Dictionary = _pending[key]
		_pending.erase(key)
		WorkerThreadPool.wait_for_task_completion(int(entry2["task"]))
		var holder: Dictionary = entry2["holder"]
		var scene: Node = holder.get("node", null)
		if scene is Node3D and scene != null:
			_remote_templates[key] = scene as Node3D
			_remote_state[key] = "ready"
			_thumb_queue.append(key)
			# Deliberately no spawn here: the card flips to READY and the model is
			# placed only when the user asks for it.
		else:
			_remote_state[key] = "error"


func _spawn_web(key: String, label: String) -> void:
	var template: Node3D = _remote_templates.get(key, null)
	if template == null:
		return
	var stage: Node = get_tree().get_first_node_in_group(&"sandbox_scene")
	if stage == null or not stage.has_method(&"spawn_custom_model"):
		return
	_select_new(stage.spawn_custom_model(template.duplicate() as Node3D, label, _drop_point()))


func _node_bounds(node: Node3D) -> Dictionary:
	var box: AABB = _local_aabb(node, Transform3D.IDENTITY)
	if box.size.length() < 0.001:
		return {"center": Vector3(0, 0.7, 0), "radius": 1.2}
	return {
		"center": box.position + box.size * 0.5,
		"radius": maxf(box.size.x, maxf(box.size.y, box.size.z)) * 0.75,
	}


func _local_aabb(node: Node, xform: Transform3D) -> AABB:
	var box: AABB = AABB()
	var first: bool = true
	var here: Transform3D = xform
	if node is Node3D:
		here = xform * (node as Node3D).transform
	if node is MeshInstance3D:
		var mesh: Mesh = (node as MeshInstance3D).mesh
		if mesh != null:
			box = here * mesh.get_aabb()
			first = false
	for child in node.get_children():
		var sub: AABB = _local_aabb(child, here)
		if sub.size.length() < 0.001:
			continue
		box = sub if first else box.merge(sub)
		first = false
	return box


# --- drawing -----------------------------------------------------------------

func _card_rect(card: Dictionary) -> Rect2:
	var offset: Vector2 = card["offset"]
	var size: Vector2 = card["size"]
	return Rect2(_panel_rect.position + offset + Vector2(0, _scroll), size)


func _on_draw() -> void:
	var size: Vector2 = get_viewport().get_visible_rect().size
	if not _active() or size.y > size.x:
		return
	var font: Font = ThemeDB.fallback_font
	var s: float = _ui_scale()

	_pill(_add_rect, "CLOSE" if _open else "ADD", _open, font, s)
	_pill(_skin_rect, "SKIN", _skin_open or OS.has_environment("SKIN_OPEN"), font, s)

	if _skin_open or OS.has_environment("SKIN_OPEN"):
		# One row of bodies: four built in, two streamed on demand.
		for i in _skin_chip_count():
			var chip_id: String = _skin_chip_id(i)
			var chip: Rect2 = _skin_chip_rect(i, s)
			var chosen: bool = str(_skins.current) == chip_id or str(_skins.current) == "remote:" + chip_id
			_draw_node.draw_rect(chip, Color(0.52, 0.27, 0.08, 0.96) if chosen else Color(0.09, 0.11, 0.16, 0.96))
			_draw_node.draw_rect(chip, Color(1.0, 0.72, 0.36, 0.95) if chosen else Color(1, 1, 1, 0.20), false, 2.0)
			var chip_font: int = int(19.0 * s)
			var label: String = _skin_chip_label(i)
			_draw_node.draw_string(font, chip.position + Vector2(14.0 * s, chip.size.y * 0.5 + chip_font * 0.36), label, HORIZONTAL_ALIGNMENT_LEFT, -1, chip_font, Color(1.0, 0.92, 0.80, 0.98) if chosen else Color(0.88, 0.92, 1.0, 0.92))

	if not _open:
		return

	_draw_node.draw_rect(_panel_rect, Color(0.03, 0.04, 0.06, 0.94))
	_draw_node.draw_rect(_panel_rect, Color(1, 1, 1, 0.18), false, 2.0)

	# fixed toolbar: column stepper
	_draw_node.draw_rect(_toolbar_rect, Color(0.09, 0.11, 0.15, 0.96))
	var bar_font: int = int(17.0 * s)
	_draw_node.draw_string(font, _toolbar_rect.position + Vector2(10.0 * s, _toolbar_rect.size.y * 0.5 + bar_font * 0.36), "COLUMNS %d" % _cols, HORIZONTAL_ALIGNMENT_LEFT, -1, bar_font, Color(0.86, 0.90, 0.96, 0.92))
	_draw_node.draw_rect(_minus_rect, Color(0.20, 0.24, 0.32, 0.95))
	_draw_node.draw_rect(_minus_rect, Color(1, 1, 1, 0.30), false, 2.0)
	_draw_node.draw_rect(_plus_rect, Color(0.20, 0.24, 0.32, 0.95))
	_draw_node.draw_rect(_plus_rect, Color(1, 1, 1, 0.30), false, 2.0)
	var step_font: int = int(26.0 * s)
	var mw: float = font.get_string_size("-", HORIZONTAL_ALIGNMENT_LEFT, -1, step_font).x
	var pw: float = font.get_string_size("+", HORIZONTAL_ALIGNMENT_LEFT, -1, step_font).x
	_draw_node.draw_string(font, _minus_rect.position + Vector2((_minus_rect.size.x - mw) * 0.5, _minus_rect.size.y * 0.5 + step_font * 0.36), "-", HORIZONTAL_ALIGNMENT_LEFT, -1, step_font, Color(1, 1, 1, 0.9))
	_draw_node.draw_string(font, _plus_rect.position + Vector2((_plus_rect.size.x - pw) * 0.5, _plus_rect.size.y * 0.5 + step_font * 0.36), "+", HORIZONTAL_ALIGNMENT_LEFT, -1, step_font, Color(1, 1, 1, 0.9))

	var label_font: int = int(20.0 * s)
	var clip: Rect2 = Rect2(Vector2(_panel_rect.position.x + 2.0, _panel_rect.position.y + _toolbar_h), Vector2(_panel_rect.size.x - 4.0, _panel_rect.size.y - _toolbar_h - 2.0))

	if _max_scroll > 0.0:
		_draw_node.draw_rect(_bar_rect, Color(1, 1, 1, 0.10))
		var travel: float = maxf(1.0, _bar_rect.size.y - _bar_thumb_h)
		var offset: float = clampf(-_scroll, 0.0, _max_scroll)
		var thumb_y: float = _bar_rect.position.y + (offset / maxf(0.001, _max_scroll)) * travel
		var thumb: Rect2 = Rect2(Vector2(_bar_rect.position.x, thumb_y), Vector2(_bar_rect.size.x, _bar_thumb_h))
		_draw_node.draw_rect(thumb, Color(0.96, 0.74, 0.28, 0.92 if _bar_touch >= 0 else 0.80))
		_draw_node.draw_rect(thumb, Color(1, 1, 1, 0.5), false, 2.0)

	for card in _cards:
		var rect: Rect2 = _card_rect(card)
		var vis: Rect2 = rect.intersection(clip)
		if vis.size.x <= 2.0 or vis.size.y <= 2.0:
			continue

		if bool(card.get("header", false)):
			var title: String = str(card["label"])
			var title_font: int = int(18.0 * s)
			_draw_node.draw_rect(vis, Color(0.16, 0.18, 0.24, 0.9))
			var hint: String = ""
			if bool(card.get("tappable", false)) and title == "ASSET STORE":
				if StorePack.downloading:
					hint = "LOADING %d%%" % int(StorePack.ratio * 100.0)
				elif not StorePack.has_pack():
					hint = "DOWNLOAD"
				else:
					hint = "READY"
			elif bool(card.get("tappable", false)):
				if _index_state == "loading":
					hint = "LOADING"
				elif _index_state == "error":
					hint = "RELOAD"
				else:
					hint = "%d MODELS" % _web_items.size()
			var hint_w: float = font.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, title_font).x
			_draw_node.draw_string(font, vis.position + Vector2(8.0 * s, vis.size.y * 0.5 + title_font * 0.36), title, HORIZONTAL_ALIGNMENT_LEFT, -1, title_font, Color(1, 1, 1, 0.92))
			_draw_node.draw_string(font, vis.position + Vector2(vis.size.x - hint_w - 8.0 * s, vis.size.y * 0.5 + title_font * 0.36), hint, HORIZONTAL_ALIGNMENT_LEFT, -1, title_font, Color(0.80, 0.86, 0.95, 0.85))
			continue

		_draw_node.draw_rect(vis, Color(0.11, 0.13, 0.18, 0.96))
		if absf(vis.size.x - rect.size.x) < 1.0 and absf(vis.size.y - rect.size.y) < 1.0:
			_draw_node.draw_rect(rect, Color(1, 1, 1, 0.26), false, 2.0)

		var thumb_rect: Rect2 = Rect2(rect.position, Vector2(_thumb_size, _thumb_size))
		var key: String = str(card["key"])
		var texture: Texture2D = _thumbs.get(key, null)
		var thumb_vis: Rect2 = thumb_rect.intersection(clip)
		if texture != null and thumb_vis.size.x > 2.0 and thumb_vis.size.y > 2.0:
			var tex_scale: Vector2 = Vector2(texture.get_width(), texture.get_height()) / thumb_rect.size
			var src: Rect2 = Rect2((thumb_vis.position - thumb_rect.position) * tex_scale, thumb_vis.size * tex_scale)
			_draw_node.draw_texture_rect_region(texture, thumb_vis, src)
		elif thumb_vis.size.x > 2.0:
			_draw_node.draw_rect(thumb_vis.grow(-2.0), Color(0.16, 0.19, 0.26, 0.9))
			if bool(card.get("web", false)):
				var state: String = str(_remote_state.get(key, "idle"))
				var hint2: String = "DOWNLOAD"
				if bool(card.get("pack", false)):
					state = "loading" if StorePack.downloading else ("error" if StorePack.state == "error" else "idle")
				if state == "loading":
					hint2 = "LOADING %d%%" % int(StorePack.ratio * 100.0) if bool(card.get("pack", false)) else "LOADING"
				elif state == "error":
					hint2 = "RETRY"
				elif state == "ready":
					hint2 = "READY"
				var hint_font: int = int(14.0 * s)
				while hint_font > 9 and font.get_string_size(hint2, HORIZONTAL_ALIGNMENT_LEFT, -1, hint_font).x > thumb_vis.size.x - 6.0:
					hint_font -= 1
				var hint_w2: float = font.get_string_size(hint2, HORIZONTAL_ALIGNMENT_LEFT, -1, hint_font).x
				_draw_node.draw_string(font, thumb_vis.position + Vector2((thumb_vis.size.x - hint_w2) * 0.5, thumb_vis.size.y * 0.5), hint2, HORIZONTAL_ALIGNMENT_LEFT, -1, hint_font, Color(0.78, 0.82, 0.90, 0.9))

		var label_rect: Rect2 = Rect2(rect.position + Vector2(0, _thumb_size), Vector2(_thumb_size, _card_h - _thumb_size))
		if label_rect.intersection(clip).size.y > 4.0:
			var label: String = str(card["label"])
			# Long names have to shrink to stay inside the card instead of
			# bleeding over the neighbouring column.
			var fit: int = label_font
			while fit > 11 and font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fit).x > _thumb_size - 6.0:
				fit -= 1
			var w: float = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fit).x
			_draw_node.draw_string(font, label_rect.position + Vector2((label_rect.size.x - w) * 0.5, label_rect.size.y * 0.5 + fit * 0.34), label, HORIZONTAL_ALIGNMENT_LEFT, -1, fit, Color(1, 1, 1, 0.92))

	# A held card is shown as a floating preview under the finger: it is the
	# visual cue that the card can be dragged out of the list.
	if not _drag_card.is_empty() and _press_touch >= 0 and _drag_finger.distance_to(_press_pos) > 10.0:
		var pv: float = _thumb_size * 1.5
		var pr: Rect2 = Rect2(_drag_finger - Vector2(pv, pv) * 0.5, Vector2(pv, pv))
		_draw_node.draw_rect(pr, Color(0.10, 0.12, 0.17, 0.94))
		_draw_node.draw_rect(pr, Color(0.95, 0.55, 0.24, 0.95), false, 3.0)
		var pt: Texture2D = _thumbs.get(str(_drag_card["key"]), null)
		if pt != null:
			_draw_node.draw_texture_rect(pt, pr, false, Color(1.0, 1.0, 1.0, 0.96))
		else:
			_draw_node.draw_rect(pr, Color(0.16, 0.19, 0.26, 0.95))
			var pl: String = str(_drag_card["label"])
			var pf: int = int(16.0 * s)
			var pv_w: float = font.get_string_size(pl, HORIZONTAL_ALIGNMENT_LEFT, -1, pf).x
			while pf > 10 and pv_w > pr.size.x - 8.0:
				pf -= 1
				pv_w = font.get_string_size(pl, HORIZONTAL_ALIGNMENT_LEFT, -1, pf).x
			_draw_node.draw_string(font, pr.position + Vector2((pr.size.x - pv_w) * 0.5, pr.size.y * 0.5 + pf * 0.34), pl, HORIZONTAL_ALIGNMENT_LEFT, -1, pf, Color(1, 1, 1, 0.95))



func _on_store_state() -> void:
	# A pack that just mounted changes the catalog itself, not just the badges:
	# the rows have to be rebuilt from the freshly enumerable folder.
	if StorePack.has_pack() != _had_pack:
		# Only when the pack actually appears: progress ticks fire every chunk,
		# and rebuilding 573 cards per chunk would stutter the download.
		_had_pack = StorePack.has_pack()
		if _had_pack:
			StoreCatalog.invalidate()
			_layout()
		if _draw_node:
			_draw_node.queue_redraw()
	if StorePack.has_pack() and str(_skins.current).begins_with("pet_"):
		var body: Node3D = _player_body()
		if body != null and body.get_node_or_null(_skins.PET_NODE) == null:
			_skins.apply(body)


func _player_body() -> Node3D:
	var sync: Node = get_tree().get_first_node_in_group(&"player_input_sync")
	if sync != null:
		return sync.get_parent() as Node3D
	return null


func _skin_chip_count() -> int:
	return _skins.available.size() + _skins.REMOTE.size()


func _skin_chip_id(i: int) -> String:
	if i < _skins.available.size():
		return str(_skins.available[i])
	var keys: Array = _skins.REMOTE.keys()
	var k: int = i - _skins.available.size()
	return str(keys[k]) if k < keys.size() else ""


func _skin_chip_label(i: int) -> String:
	if _skin_pending == _skin_chip_id(i) and str(_skin_chip_id(i)).begins_with("pet_") and not StorePack.has_pack():
		if StorePack.state == "error":
			return "FAILED"
		if StorePack.state == "loading":
			return "%d%%" % int(StorePack.ratio * 100.0)
	return _skin_chip_label_raw(i)


func _skin_chip_label_raw(i: int) -> String:
	var chip_id: String = _skin_chip_id(i)
	if _skin_pending == chip_id and chip_id != "":
		return "..."
	if _skins.REMOTE.has(chip_id):
		return str(_skins.REMOTE[chip_id]["label"])
	for pet in _skins.PETS:
		if str(pet["id"]) == chip_id:
			return str(pet["label"])
	return chip_id.to_upper()


func _skin_chip_rect(i: int, s: float) -> Rect2:
	# Ten bodies now (robot, six animals, three dummies), so the row is laid out
	# across the remaining screen width instead of a fixed 118 px step that ran
	# off the right edge.
	var count: int = maxi(_skin_chip_count(), 1)
	var start: float = 284.0 * s
	var avail: float = get_viewport().get_visible_rect().size.x - start - 18.0 * s
	var gap: float = 6.0 * s
	var w: float = clampf((avail - gap * float(count - 1)) / float(count), 72.0 * s, 112.0 * s)
	return Rect2(Vector2(start + float(i) * (w + gap), 74.0 * s), Vector2(w, 46.0 * s))


func _pill(rect: Rect2, text: String, lit: bool, font: Font, s: float) -> void:
	_draw_node.draw_rect(rect, Color(0.95, 0.55, 0.24, 0.92) if lit else Color(0.06, 0.07, 0.10, 0.82))
	_draw_node.draw_rect(rect, Color(1, 1, 1, 0.38), false, 2.0)
	var fsize: int = int(28.0 * s)
	var w: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x
	_draw_node.draw_string(font, rect.position + Vector2((rect.size.x - w) * 0.5, rect.size.y * 0.5 + fsize * 0.36), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(1, 1, 1, 0.92))
