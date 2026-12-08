extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 12:
		await get_tree().process_frame
	var cam: Camera3D = get_viewport().get_camera_3d()
	var items: Array = scene.get("_round_items")
	var shelf: Node3D = scene.get("_shelf_root")
	var armed0: int = int(scene.get("_armed"))
	print("size ", get_viewport().get_visible_rect().size, " armed ", armed0, " items ", items)

	# A) grab the prop two to the right of the armed one, pull left 3x20 -> picks left neighbour
	var left_kind: int = (armed0 + items.size() - 2) % items.size()
	var h: Node3D = shelf.get_node_or_null(str(items[left_kind]))
	var sp: Vector2 = cam.unproject_position(h.global_position)
	print("grab at ", sp, " slot ", left_kind)
	print("direct hit -> ", scene.call("_item_screen_hit", sp))
	for kind in items:
		var hh: Node3D = shelf.get_node_or_null(str(kind))
		if hh == null:
			print("  ", kind, " missing")
		else:
			print("  ", kind, " vis ", hh.visible, " p ", cam.unproject_position(hh.global_position), " behind ", cam.is_position_behind(hh.global_position), " sc ", hh.scale.x)
	var t := InputEventScreenTouch.new()
	t.index = 0
	t.pressed = true
	t.position = sp
	scene.call("_input", t)
	await get_tree().process_frame
	print("grab_slot=", scene.get("_grab_slot"), " state=", scene.get("_state"), " hold=", scene.get("_cycle_hold"))
	for i in 3:
		var d := InputEventScreenDrag.new()
		d.index = 0
		d.position = sp + Vector2(-20.0 * (i + 1), 0)
		d.relative = Vector2(-20, 0)
		scene.call("_input", d)
		await get_tree().process_frame
		print("  drag -> swipe ", scene.get("_swipe"), " grab ", scene.get("_grab_slot"), " locked ", scene.get("input_sync").look_locked if scene.get("input_sync") else "?")
	var rel := InputEventScreenTouch.new()
	rel.index = 0
	rel.pressed = false
	rel.position = sp + Vector2(-60, 0)
	scene.call("_input", rel)
	print("after swiping left from a grabbed card: armed ", scene.get("_armed"), " (want ", (armed0 + 1) % items.size(), ")")

	# B) empty space drag must not move the row
	var armed1: int = int(scene.get("_armed"))
	var empty := Vector2(1800, 300)
	var t2 := InputEventScreenTouch.new()
	t2.index = 0
	t2.pressed = true
	t2.position = empty
	scene.call("_input", t2)
	await get_tree().process_frame
	for i in 6:
		var d := InputEventScreenDrag.new()
		d.index = 0
		d.position = empty + Vector2(-40.0 * (i + 1), 0)
		d.relative = Vector2(-40, 0)
		scene.call("_input", d)
		await get_tree().process_frame
	var rel2 := InputEventScreenTouch.new()
	rel2.index = 0
	rel2.pressed = false
	rel2.position = empty + Vector2(-240, 0)
	scene.call("_input", rel2)
	print("empty-space drag: armed ", scene.get("_armed"), " (want unchanged ", armed1, ") locked ", scene.get("input_sync").look_locked)

	# C) one hard flick of 300 px must step exactly once
	var armed2: int = int(scene.get("_armed"))
	var h2: Node3D = shelf.get_node_or_null(str(items[armed2]))
	var sp2: Vector2 = cam.unproject_position(h2.global_position)
	var t3 := InputEventScreenTouch.new()
	t3.index = 0
	t3.pressed = true
	t3.position = sp2
	scene.call("_input", t3)
	await get_tree().process_frame
	var d3 := InputEventScreenDrag.new()
	d3.index = 0
	d3.position = sp2 + Vector2(-300, 0)
	d3.relative = Vector2(-300, 0)
	scene.call("_input", d3)
	await get_tree().process_frame
	var d4 := InputEventScreenDrag.new()
	d4.index = 0
	d4.position = sp2 + Vector2(-600, 0)
	d4.relative = Vector2(-300, 0)
	scene.call("_input", d4)
	for i in 3:
		await get_tree().process_frame
	var rel3 := InputEventScreenTouch.new()
	rel3.index = 0
	rel3.pressed = false
	rel3.position = sp2 + Vector2(-600, 0)
	scene.call("_input", rel3)
	print("hard flick: armed ", scene.get("_armed"), " (want exactly one step ", (armed2 + 1) % items.size(), ")")
	for i in 10:
		await get_tree().process_frame
	# D) tap on a card still selects / aims
	var h3: Node3D = shelf.get_node_or_null(str(items[(armed2 + 1) % items.size()]))
	var sp3: Vector2 = cam.unproject_position(h3.global_position)
	var t4 := InputEventScreenTouch.new()
	t4.index = 0
	t4.pressed = true
	t4.position = sp3
	scene.call("_input", t4)
	await get_tree().process_frame
	var r4 := InputEventScreenTouch.new()
	r4.index = 0
	r4.pressed = false
	r4.position = sp3
	Input.parse_input_event(r4)
	for i in 4:
		await get_tree().process_frame
	print("tap on armed card -> state ", scene.get("_state"))
	get_tree().quit()
