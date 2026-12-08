extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 14:
		await get_tree().process_frame
	var cam: Camera3D = get_viewport().get_camera_3d()
	for step in 3:
		var rot: float = float(step) * 55.0
		# Walk the camera round the row by rotating its own basis through a pivot.
		var t: Transform3D = cam.global_transform
		var pivot: Vector3 = Vector3(0.0, 21.0, 0.0)
		var b: Basis = Basis(Vector3.UP, deg_to_rad(rot))
		cam.global_transform = Transform3D(b * t.basis, pivot + b * (t.origin - pivot))
		await get_tree().process_frame
		await get_tree().process_frame
		var cam2: Camera3D = cam
		var sa: Vector2 = cam2.unproject_position(scene.call("_row_point", 1.5))
		var sb: Vector2 = cam2.unproject_position(scene.call("_row_point", 2.5))
		print("  sa ", sa, " sb ", sb, " dv ", sb - sa, " cam ", cam2.global_position)
		var spr: Sprite3D = scene.get("_arrow_r")
		var xax: Vector3 = spr.global_transform.basis.x.normalized()
		print("rot ", rot, " sprite x ", xax, " screen ", Vector2(xax.dot(cam.global_transform.basis.x), xax.dot(cam.global_transform.basis.y)))
	get_tree().quit()
