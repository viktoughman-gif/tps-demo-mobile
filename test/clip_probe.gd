extends Node

func _ready() -> void:
	var b: Node3D = load("res://player/player.tscn").instantiate()
	add_child(b)
	await get_tree().process_frame
	for ap in b.find_children("*", "AnimationPlayer", true, false):
		print("AP ", ap.name, " clips=", (ap as AnimationPlayer).get_animation_list())
	for m in b.find_children("*", "Node3D", true, false):
		if m.name.to_lower().find("model") >= 0:
			print("MODEL ", m.name, " ", m.get_class())
	get_tree().quit()
