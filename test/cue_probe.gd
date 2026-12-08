extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 6:
		await get_tree().process_frame
	print("state=", scene.get("_state"), " armed=", scene.get("_armed"))
	scene.call("_launch")
	var body: RigidBody3D = scene.get("_cue_body")
	print("after launch state=", scene.get("_state"), " body=", body, " freeze=", body.freeze if body else "n/a")
	var to: Vector3 = scene.get("_cue_to")
	print("target=", to)
	for i in 160:
		await get_tree().process_frame
		if i % 10 == 9:
			var p: Vector3 = body.global_position if is_instance_valid(body) else Vector3.ONE * 9999
			print("  f%02d state=%s pos=(%.2f %.2f %.2f) freeze=%s" % [i, str(scene.get("_state")), p.x, p.y, p.z, str(body.freeze) if is_instance_valid(body) else "gone"])
	get_tree().quit()
