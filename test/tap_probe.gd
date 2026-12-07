extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 4:
		await get_tree().process_frame
	print("state=", scene.get("_state"), " armed=", scene.get("_armed"))
	var r: Rect2 = (scene.get("_arrow_l") as Control).get_global_rect()
	print("arrowL rect=", r)
	scene.call("_arrow_hit", r.get_center())
	print("after left tap armed=", scene.get("_armed"))
	scene.call("_arrow_hit", r.get_center())
	print("after second left tap armed=", scene.get("_armed"))
	var r2: Rect2 = (scene.get("_arrow_r") as Control).get_global_rect()
	scene.call("_arrow_hit", r2.get_center())
	print("after right tap armed=", scene.get("_armed"))
	# tap a side model: should only select, not launch
	var cam: Camera3D = get_viewport().get_camera_3d()
	var holder: Node3D = (scene.get("_shelf_root") as Node3D).get_node(str((scene.get("_round_items") as Array)[0]))
	var scr: Vector2 = cam.unproject_position(holder.global_position)
	print("tap side model at ", scr, " -> armed currently ", scene.get("_armed"))
	scene.call("_pick_item_at", scr)
	print("state=", scene.get("_state"), " armed=", scene.get("_armed"))
	# tap the armed one again: must launch
	holder = (scene.get("_shelf_root") as Node3D).get_node(str((scene.get("_round_items") as Array)[int(scene.get("_armed"))]))
	scr = cam.unproject_position(holder.global_position)
	scene.call("_pick_item_at", scr)
	print("state=", scene.get("_state"), " racers=", (scene.get("_racers") as Array).size())
	get_tree().quit()
