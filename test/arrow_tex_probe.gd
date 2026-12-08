extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 6:
		await get_tree().process_frame
	var spr: Sprite3D = scene.get("_arrow_r")
	var img: Image = spr.texture.get_image()
	img.resize(384, 384, Image.INTERPOLATE_NEAREST)
	img.save_png("/home/user/Doubao/chats/38456799418854146/godot-work/shots/arrow_tex.png")
	print("tex saved ", img.get_size())
	get_tree().quit()
