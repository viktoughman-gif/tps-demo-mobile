extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 90:
		await get_tree().process_frame
	print("CAM=", get_viewport().get_camera_3d(), " player=", scene.get("player"), " shelf=", scene.get("_shelf_root"), " arrows=", scene.get("_arrow_l"))
	_save("gd_select.png")
	scene.set("_armed", 4)
	scene.call("_launch")
	for i in 6:
		await get_tree().process_frame
	_save("gd_run1.png")
	for i in 5:
		await get_tree().process_frame
	_save("gd_run2.png")
	for i in 5:
		await get_tree().process_frame
	_save("gd_run3.png")
	get_tree().quit()

func _save(nm: String) -> void:
	var img: Image = get_viewport().get_texture().get_image()
	img.save_png("/home/user/Doubao/chats/38456799418854146/godot-work/shots/%s" % nm)
	print("SHOT ", nm)
