extends Node

const KINDS: Array = ["sphere", "barrel", "crate", "container", "trolley"]


func _ready() -> void:
	for kind in KINDS:
		var scene: Node = load("res://roll/roll.tscn").instantiate()
		add_child(scene)
		await get_tree().process_frame
		await get_tree().process_frame
		var rec: Dictionary = scene.call("_add_racer", "P", kind, Vector3(0.0, 12.5 + 14.0, 0.35))
		var body: RigidBody3D = rec["body"]
		var t: float = 0.0
		var tick: float = 0.0
		var line: String = "%s:" % kind
		while t < 6.0:
			await get_tree().physics_frame
			var d: float = get_physics_process_delta_time()
			t += d
			tick += d
			if tick >= 0.25:
				tick = 0.0
				line += " z%.1f/y%.2f/x%.2f/vy%.1f" % [
					body.global_position.z, body.global_position.y,
					body.global_position.x, body.linear_velocity.y]
		print(line)
		scene.queue_free()
		await get_tree().process_frame
	get_tree().quit()
