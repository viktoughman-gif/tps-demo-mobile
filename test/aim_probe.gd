extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 8:
		await get_tree().process_frame
	scene.call("_enter_aim")
	print("state after enter = ", scene.get("_state"), " armed=", scene.get("_armed"), " items=", scene.get("_round_items"), " kind=", scene.call("_armed_kind"))
	scene.set("_aim_yaw", 90.0)
	scene.set("_aim_pitch", 25.0)
	for i in 20:
		await get_tree().process_frame
	var holder: Node3D = (scene.get("_shelf_root") as Node3D).get_node_or_null(str(scene.get("_round_items")[0])) as Node3D
	print("holder rot deg = ", holder.rotation_degrees)
	scene.call("_launch")
	var body: RigidBody3D = scene.get("_cue_body")
	print("cue quat = ", body.quaternion)
	for i in 220:
		await get_tree().process_frame
	if is_instance_valid(body):
		print("released q= ", body.quaternion, " pos=", body.global_position)
		await get_tree().create_timer(0.5).timeout
		print("later q= ", body.quaternion, " pos=", body.global_position, " v=", body.linear_velocity.length())
	get_tree().quit()
