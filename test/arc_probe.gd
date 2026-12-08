extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 6:
		await get_tree().process_frame
	scene.call("_launch")
	var body: RigidBody3D = scene.get("_cue_body")
	for i in 420:
		await get_tree().process_frame
		if i % 10 == 9 and is_instance_valid(body):
			var p: Vector3 = body.global_position
			var surf: float = scene.call("_surface_y", p.z)
			print("f%03d z=%6.2f y=%6.2f surf=%6.2f gap=%5.2f" % [i + 1, p.z, p.y, surf, p.y - surf])
	get_tree().quit()
