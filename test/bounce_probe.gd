extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 6:
		await get_tree().process_frame
	for kind in ["sphere", "crate", "barrel"]:
		var rec: Dictionary = scene.call("_add_racer", "T_" + kind, kind, Vector3(0.0, 4.2, 40.0))
		var body: RigidBody3D = rec["body"]
		var peak: float = 0.0
		var touched: bool = false
		var low: float = 0.0
		for i in 140:
			await get_tree().physics_frame
			var y: float = body.global_position.y
			if y < 1.4:
				touched = true
				low = y
			if touched:
				peak = maxf(peak, y)
		var rest: float = body.global_position.y
		print("%s drop 3.2 m -> rebound peak %.2f m above deck, rest %.2f, bounce=%.2f" % [kind, peak - 0.95, rest, float(scene.get("_track_physics").bounce)])
		body.queue_free()
	get_tree().quit()
