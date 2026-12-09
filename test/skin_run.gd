extends Node

func _ready() -> void:
	var world: Node3D = Node3D.new()
	add_child(world)
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.10, 0.11, 0.14)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.68, 0.72, 0.82)
	env.ambient_light_energy = 1.15
	var we: WorldEnvironment = WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40.0, 34.0, 0.0)
	sun.light_energy = 1.5
	world.add_child(sun)
	var b: Node3D = load("res://player/player.tscn").instantiate()
	world.add_child(b)
	await get_tree().process_frame
	b.set_physics_process(false)
	b.set_process(false)
	b.global_position = Vector3.ZERO
	b.rotation_degrees = Vector3(0.0, 180.0, 0.0)
	for c in b.find_children("*", "Camera3D", true, false):
		(c as Camera3D).queue_free()
	CharacterSkins.apply(b, "dummy", false)
	var ap: AnimationPlayer = null
	for a in b.find_children("*", "AnimationPlayer", true, false):
		if (a as AnimationPlayer).has_animation("running_nogun"):
			ap = a
			break
	if ap != null:
		ap.play("running_nogun")
		ap.seek(0.28)
	var cam: Camera3D = Camera3D.new()
	cam.fov = 34.0
	world.add_child(cam)
	cam.current = true
	for i in 12:
		await get_tree().process_frame
	for pair in [[Vector3(1.5, 0.95, 1.5), "run_side"], [Vector3(0.0, 1.0, 1.7), "run_front"], [Vector3(0.8, 1.55, 2.35), "run_back"]]:
		cam.position = pair[0]
		cam.look_at(Vector3(0.0, 0.92, 0.0))
		for i in 8:
			await get_tree().process_frame
		_save("%s.png" % pair[1])
	get_tree().quit()


func _save(nm: String) -> void:
	var img: Image = get_viewport().get_texture().get_image()
	img.save_png("/home/user/Doubao/chats/38456799418854146/godot-work/shots/%s" % nm)
	print("SHOT ", nm)
