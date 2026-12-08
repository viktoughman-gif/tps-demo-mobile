extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 70:
		await get_tree().process_frame
	scene.call("_enter_aim")
	scene.set("_aim_yaw", 35.0)
	scene.set("_aim_pitch", 20.0)
	for i in 40:
		await get_tree().process_frame
	var img: Image = get_viewport().get_texture().get_image()
	img.save_png("/home/user/Doubao/chats/38456799418854146/godot-work/shots/aim.png")
	print("SHOT aim")
	scene.call("_button_hit", (scene.get("_btn_lock") as Panel).get_global_rect().get_center())
	for i in 6:
		await get_tree().process_frame
	var img2: Image = get_viewport().get_texture().get_image()
	img2.save_png("/home/user/Doubao/chats/38456799418854146/godot-work/shots/aim_locked.png")
	print("SHOT aim_locked")
	get_tree().quit()
