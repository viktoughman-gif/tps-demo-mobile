extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 4:
		await get_tree().process_frame
	var shelf: Node3D = scene.get("_shelf_root")
	var items: Array = scene.get("_round_items")
	scene.call("_cycle_step", 1)
	var h: Node3D = shelf.get_node(str(items[int(scene.get("_armed"))]))
	print("new armed=", items[int(scene.get("_armed"))], " start scale=%.3f pos=%s" % [h.scale.x, h.position])
	print("  base=", h.get_meta("base_pos", Vector3.ZERO), " want=", h.get_meta("want_pos", Vector3.ZERO), " armed=", scene.get("_armed"), " idx=", int(scene.get("_armed")))
	for i in 12:
		await get_tree().process_frame
		if i % 3 == 2:
			print("  frame %d scale=%.3f pos_z=%.3f" % [i, h.scale.x, h.position.z])
	get_tree().quit()
