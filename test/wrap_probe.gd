extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 10:
		await get_tree().process_frame
	var shelf: Node3D = scene.get("_shelf_root")
	var items: Array = scene.get("_round_items")
	for dir in [-1, 1]:
		print("--- press ", dir)
		scene.call("_cycle_step", dir)
		for f in 18:
			await get_tree().process_frame
			var line: String = "f%d" % f
			for k in items:
				var h: Node3D = shelf.get_node_or_null(str(k)) as Node3D
				if h == null or not h.visible:
					continue
				line += "  %s[%.2f a%.2f w%.2f]" % [str(k).substr(0, 3), h.scale.x, float(h.get_meta(&"appear", 1.0)), float(h.get_meta(&"wrap_t", -1.0))]
			print(line)
		for i in 20:
			await get_tree().process_frame
	get_tree().quit()
