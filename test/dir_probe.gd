extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 4:
		await get_tree().process_frame
	var cam: Camera3D = get_viewport().get_camera_3d()
	var items: Array = scene.get("_round_items")
	var shelf: Node3D = scene.get("_shelf_root")
	print("items=", items)
	for slot in items.size():
		var h: Node3D = shelf.get_node(str(items[slot]))
		print("  slot %d %s screen_x=%.0f" % [slot, items[slot], cam.unproject_position(h.global_position).x])
	print("armed=", scene.get("_armed"))
	scene.call("_cycle_step", 1)
	print("press > -> armed=", scene.get("_armed"), " kind=", items[int(scene.get("_armed"))])
	scene.call("_cycle_step", 1)
	print("press > -> armed=", scene.get("_armed"), " kind=", items[int(scene.get("_armed"))])
	scene.call("_cycle_step", -1)
	print("press < -> armed=", scene.get("_armed"), " kind=", items[int(scene.get("_armed"))])
	get_tree().quit()
