extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 10:
		await get_tree().process_frame
	# wrap check: cycle four times, the last one brings a prop round the far end
	var shelf: Node3D = scene.get("_shelf_root")
	for s in 4:
		scene.call("_cycle_step", 1)
		await get_tree().process_frame
	var n: int = int(scene.get("_armed"))
	print("armed after 4 = ", n)
	for k in ["sphere", "torus", "barrel", "gastank", "cargo"]:
		var h: Node3D = shelf.get_node_or_null(k) as Node3D
		if h != null and h.visible:
			print("  %s appear=%.2f scale=%.2f" % [k, float(h.get_meta(&"appear", 1.0)), h.scale.x])
	for i in 24:
		await get_tree().process_frame
	for k in ["sphere", "torus", "barrel", "gastank", "cargo"]:
		var h: Node3D = shelf.get_node_or_null(k) as Node3D
		if h != null and h.visible:
			print("  settled %s appear=%.2f scale=%.2f" % [k, float(h.get_meta(&"appear", 1.0)), h.scale.x])
	# button flow
	scene.call("_enter_aim")
	print("aim: lock=", (scene.get("_btn_lock") as Panel).visible, " roll=", (scene.get("_btn_roll") as Panel).visible)
	var lock: Panel = scene.get("_btn_lock")
	scene.call("_button_hit", lock.get_global_rect().get_center())
	print("locked=", scene.get("_angle_locked"), " lock=", lock.visible, " roll=", (scene.get("_btn_roll") as Panel).visible)
	var roll: Panel = scene.get("_btn_roll")
	scene.call("_button_hit", roll.get_global_rect().get_center())
	print("state after roll = ", scene.get("_state"), " buttons hidden=", not roll.visible)
	get_tree().quit()
