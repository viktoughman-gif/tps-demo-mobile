extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	await get_tree().process_frame
	for r in 4:
		scene.call("_start_round")
		print("ROUND %d items=%s" % [r + 1, str(scene.get("_round_items"))])
	get_tree().quit()
