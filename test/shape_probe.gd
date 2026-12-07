extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	await get_tree().process_frame
	var out: Array = scene.call("_true_shapes", "sphere")
	print("SHAPES for sphere = %d" % out.size())
	for e in out:
		print("  type=%s" % e[1].get_class())
	var tor: Array = scene.call("_true_shapes", "torus")
	print("SHAPES for torus = %d" % tor.size())
	get_tree().quit()
