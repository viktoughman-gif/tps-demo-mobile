extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 10:
		await get_tree().process_frame
	var shelf: Node3D = scene.get("_shelf_root")
	var cam: Camera3D = get_viewport().get_camera_3d()
	# arrow direction: press RIGHT, expect the left-hand neighbour to arrive at centre
	var before: int = int(scene.get("_armed"))
	scene.call("_cycle_step", 1)
	await get_tree().process_frame
	await get_tree().process_frame
	var items: Array = scene.get("_round_items")
	var newx: float = 0.0
	for k in items:
		var h: Node3D = shelf.get_node_or_null(str(k)) as Node3D
		if h != null and h.visible and int(items.find(k)) == int(scene.get("_armed")):
			newx = cam.unproject_position(h.global_position).x
	print("arrow right: before=", before, " after=", scene.get("_armed"), " centre_x=", newx)
	var hid: Node3D = get_node_or_null("x") as Node3D
	var bot: Node3D = scene.get_node_or_null("Opponent2") as Node3D
	var pm: Node3D = bot.get_node_or_null("PickModel") as Node3D
	print("revealed=", scene.get("_picks_revealed"), " model_visible=", pm.visible)
	scene.call("_enter_aim")
	print("in aim unlocked: model_visible=", pm.visible, " revealed=", scene.get("_picks_revealed"))
	scene.call("_button_hit", (scene.get("_btn_lock") as Panel).get_global_rect().get_center())
	print("after lock: revealed=", scene.get("_picks_revealed"), " model_visible=", pm.visible)
	# random sets across rounds
	var sets: Array = []
	sets.append(scene.get("_round_items").duplicate())
	for r in 3:
		scene.call("_start_round")
		sets.append(scene.get("_round_items").duplicate())
	for st in sets:
		print("SET ", st)
	get_tree().quit()
