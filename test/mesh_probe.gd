extends Node

func _ready() -> void:
	var p: Node3D = load("res://player/player.tscn").instantiate()
	add_child(p)
	await get_tree().process_frame
	CharacterSkins.apply(p, "dummy", false)
	for i in 3:
		await get_tree().process_frame
	var stack: Array = [p]
	while stack.size() > 0:
		var n: Node = stack.pop_back()
		if n is MeshInstance3D and (n as MeshInstance3D).visible:
			var par: Node = n.get_parent()
			var extra: String = ""
			if par is BoneAttachment3D:
				extra = " bone=" + (par as BoneAttachment3D).bone_name
			var aabb: AABB = (n as MeshInstance3D).get_aabb()
			print("VIS ", n.get_path(), extra, " size=", aabb.size, " global=", (n as Node3D).global_position)
		for c in n.get_children():
			stack.append(c)
	get_tree().quit()
