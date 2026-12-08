extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 12:
		await get_tree().process_frame
	var cam: Camera3D = get_viewport().get_camera_3d()
	var items: Array = scene.get("_round_items")
	var shelf: Node3D = scene.get("_shelf_root")
	var armed: int = int(scene.get("_armed"))
	var card: Vector2 = cam.unproject_position((shelf.get_node(str(items[armed])) as Node3D).global_position)
	var arw: Vector2 = cam.unproject_position((scene.get("_arrow_l") as Node3D).global_position)
	print("card ", card, " claim ", scene.call("_ui_claim", card))
	print("arrow ", arw, " claim ", scene.call("_ui_claim", arw))
	print("empty left ", scene.call("_ui_claim", Vector2(190, 900)))
	print("empty mid ", scene.call("_ui_claim", Vector2(960, 300)))
	# tap the card to enter aim, then check the buttons
	var t := InputEventScreenTouch.new()
	t.pressed = true
	t.position = card
	scene.call("_input", t)
	var rt := InputEventScreenTouch.new()
	rt.pressed = false
	rt.position = card
	scene.call("_input", rt)
	for i in 6:
		await get_tree().process_frame
	print("state after card tap ", scene.get("_state"))
	var btn: Panel = scene.get("_btn_lock")
	if btn != null and btn.visible:
		var b: Vector2 = btn.get_global_rect().get_center()
		print("lock button ", b, " claim ", scene.call("_ui_claim", b))
	else:
		print("lock button not visible")
	print("aim empty ", scene.call("_ui_claim", Vector2(300, 700)))
	get_tree().quit()
