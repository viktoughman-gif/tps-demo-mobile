extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 10:
		await get_tree().process_frame
	scene.set("_armed", 0)
	scene.call("_launch")
	for i in 8:
		await get_tree().process_frame
	var racers: Array = scene.get("_racers")
	print("racers ", racers.size())
	scene.call("_spawn_cpus")
	for i in 4:
		await get_tree().process_frame
	var own: RigidBody3D = scene.call("_my_roller_body")
	print("own body ", own != null)
	var rr: RigidBody3D = null
	for rec in racers:
		var b: RigidBody3D = rec.get("body")
		if b != null and b != own:
			rr = b
			break
	if rr == null:
		rr = RigidBody3D.new()
		rr.free()
		rr = null
	scene.set("_haptic_at", 0)
	if own != null:
		own.linear_velocity = Vector3(0, 0, 12.0)
		scene.call("_on_roll_hit", null, own)
	print("own hit sets timer: ", scene.get("_haptic_at") != 0, " shake ", scene.get("_shake"))
	scene.set("_haptic_at", 0)
	scene.set("_shake", 0.0)
	if rr != null:
		rr.linear_velocity = Vector3(0, 0, 14.0)
		scene.call("_on_roll_hit", null, rr)
		print("rival hit sets timer: ", scene.get("_haptic_at") != 0, " shake ", scene.get("_shake"))
	else:
			print("no rival body")
	get_tree().quit()
