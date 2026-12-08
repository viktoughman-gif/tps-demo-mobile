extends Node

var _scene: Node3D
var _cam: Camera3D

func _ready() -> void:
	var world: Node3D = Node3D.new()
	add_child(world)
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.09, 0.10, 0.13)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.66, 0.76)
	env.ambient_light_energy = 1.1
	var we: WorldEnvironment = WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42.0, 28.0, 0.0)
	sun.light_energy = 1.6
	world.add_child(sun)
	var floor_mi: MeshInstance3D = MeshInstance3D.new()
	var plane: PlaneMesh = PlaneMesh.new()
	plane.size = Vector2(14.0, 14.0)
	floor_mi.mesh = plane
	var fmat: StandardMaterial3D = StandardMaterial3D.new()
	fmat.albedo_color = Color(0.34, 0.36, 0.42)
	floor_mi.material_override = fmat
	world.add_child(floor_mi)
	var body: StaticBody3D = StaticBody3D.new()
	var col: CollisionShape3D = CollisionShape3D.new()
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = Vector3(14.0, 0.4, 14.0)
	col.shape = shape
	body.add_child(col)
	body.position = Vector3(0.0, -0.2, 0.0)
	world.add_child(body)
	var ids: Array = ["dummy", "blocky", "chunky"]
	var x: float = -1.15
	for id in ids:
		var p: Node3D = load("res://player/player.tscn").instantiate()
		world.add_child(p)
		await get_tree().process_frame
		p.set_physics_process(false)
		p.set_process(false)
		p.global_position = Vector3(x, 0.0, 0.0)
		p.rotation_degrees = Vector3(0.0, 180.0, 0.0)
		CharacterSkins.apply(p, str(id), false)
		x += 1.15
	_cam = Camera3D.new()
	_cam.fov = 32.0
	world.add_child(_cam)
	_cam.current = true
	for i in 20:
		await get_tree().process_frame
	for p2 in world.get_children():
		if p2 is CharacterBody3D:
			print("body ", p2.name, " at ", (p2 as Node3D).global_position)
			for c in p2.find_children("*", "Camera3D", true, false):
				(c as Camera3D).queue_free()
			print("  skel children ", (p2 as Node3D).find_children("*", "MeshInstance3D", true, false).size())
			print("  aabb ", (p2 as Node3D).find_children("*", "MeshInstance3D", true, false).size())
	_cam.current = true
	_cam.position = Vector3(0.0, 1.05, 4.2)
	_cam.look_at(Vector3(0.0, 1.0, 0.0))
	print("cam ", _cam.global_position, " current ", get_viewport().get_camera_3d())
	for i in 6:
		await get_tree().process_frame
	_save("skin_front.png")
	# One body at a time for the profile: three lined up along x just hide each other.
	var bodies: Array = []
	for p3 in world.get_children():
		if p3 is CharacterBody3D:
			bodies.append(p3)
	var idx: int = 0
	for b in bodies:
		for other in bodies:
			(other as Node3D).visible = other == b
		_cam.position = Vector3(4.2, 1.0, 0.0)
		_cam.look_at(Vector3((b as Node3D).global_position.x, 1.0, 0.0))
		for i in 8:
			await get_tree().process_frame
		_save("skin_side_%d.png" % idx)
		idx += 1
	for other in bodies:
		(other as Node3D).visible = true
	get_tree().quit()


func _save(nm: String) -> void:
	var img: Image = get_viewport().get_texture().get_image()
	img.save_png("/home/user/Doubao/chats/38456799418854146/godot-work/shots/%s" % nm)
	print("SHOT ", nm)
