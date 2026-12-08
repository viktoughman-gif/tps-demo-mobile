extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 6:
		await get_tree().process_frame
	scene.call("_launch")
	var body: RigidBody3D = scene.get("_cue_body")
	var arc_end: float = scene.get("SLOPE_END_Z")
	var last_v: float = 0.0
	for i in 460:
		await get_tree().process_frame
		if not is_instance_valid(body):
			break
		var p: Vector3 = body.global_position
		var v: float = body.linear_velocity.length()
		if i % 10 == 9:
			print("f%03d z=%6.2f y=%6.2f gap=%5.2f v=%5.1f" % [i + 1, p.z, p.y, p.y - float(scene.call("_surface_y", p.z)), v])
		if p.z >= arc_end and last_v == 0.0:
			print("  >>> tangent point z=%.1f v=%.1f m/s vy=%.1f" % [p.z, v, body.linear_velocity.y])
			last_v = v
	get_tree().quit()
