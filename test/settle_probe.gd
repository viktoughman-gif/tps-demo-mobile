extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 6:
		await get_tree().process_frame
	var items: Array = scene.get("_round_items")
	for name in ["cargo", "sphere"]:
		print("=== ", name, " idx=", items.find(name))
		scene.set("_armed", items.find(name))
		await get_tree().process_frame
		scene.call("_launch")
		var body: RigidBody3D = scene.get("_cue_body")
		var toe: float = scene.get("SLOPE_END_Z")
		var flat_frames: int = 0
		var prev: float = 0.0
		for i in 900:
			await get_tree().process_frame
			if not is_instance_valid(body):
				break
			var p: Vector3 = body.global_position
			var vy: float = body.linear_velocity.y
			if p.z > toe + 1.0:
				flat_frames += 1
				if flat_frames % 6 == 0:
					print("  t=%.2f z=%6.1f y=%5.2f vy=%5.2f v=%5.1f" % [flat_frames / 60.0, p.z, p.y, vy, body.linear_velocity.length()])
			if flat_frames > 240:
				break
		scene.set("_state", "reset")
		await get_tree().process_frame
	get_tree().quit()
