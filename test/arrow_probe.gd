extends Node

func _ready() -> void:
	var scene: Node = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	for i in 12:
		await get_tree().process_frame
	var cam: Camera3D = get_viewport().get_camera_3d()
	var vp: Vector2 = get_viewport().get_visible_rect().size
	for nm in ["ArrowL", "ArrowR"]:
		var node: MeshInstance3D = scene.get("_arrow_l" if nm == "ArrowL" else "_arrow_r")
		var sp: Vector2 = cam.unproject_position(node.global_position)
		print(nm, " pos ", node.global_position, " screen ", sp, " visible ", node.visible, " vp ", vp)
	var armed0: int = int(scene.get("_armed"))
	var r: MeshInstance3D = scene.get("_arrow_r")
	var sp_r: Vector2 = cam.unproject_position(r.global_position)
	var t := InputEventScreenTouch.new()
	t.pressed = true
	t.position = sp_r
	scene.call("_input", t)
	await get_tree().process_frame
	var rel := InputEventScreenTouch.new()
	rel.pressed = false
	rel.position = sp_r
	scene.call("_input", rel)
	print("tap right arrow: armed ", armed0, " -> ", scene.get("_armed"), " pop_r ", scene.get("_pop_r"))
	var l: MeshInstance3D = scene.get("_arrow_l")
	var sp_l: Vector2 = cam.unproject_position(l.global_position)
	for i in 10:
		await get_tree().process_frame
	var t2 := InputEventScreenTouch.new()
	t2.pressed = true
	t2.position = sp_l
	scene.call("_input", t2)
	await get_tree().process_frame
	var armed1: int = int(scene.get("_armed"))
	print("tap left arrow -> armed ", armed1, " pop_l ", scene.get("_pop_l"))
	for i in 3:
		await get_tree().process_frame
	get_tree().quit()
