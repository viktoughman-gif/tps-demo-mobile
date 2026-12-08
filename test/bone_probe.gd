extends Node

func _ready() -> void:
	var p: Node3D = load("res://player/player.tscn").instantiate()
	add_child(p)
	await get_tree().process_frame
	var sk: Skeleton3D = p.find_children("*", "Skeleton3D", true, false)[0]
	for nm in ["forearm.L", "hand.L", "neck", "head.001", "chest", "hips", "upper_arm.L"]:
		var i: int = sk.find_bone(nm)
		if i < 0:
			print(nm, " missing")
			continue
		var g: Transform3D = sk.get_bone_global_rest(i)
		print(nm, " ", g.origin)
	var a: Vector3 = sk.get_bone_global_rest(sk.find_bone("forearm.L")).origin
	var b: Vector3 = sk.get_bone_global_rest(sk.find_bone("hand.L")).origin
	print("wrist gap ", a.distance_to(b))
	get_tree().quit()
