extends Node

# Renders a streamed body (character_skins.gd REMOTE) inside the real player so the
# retarget, the toon pass and the facing can be checked without going through the
# store panel. Run:
#   xvfb-run -a ... --path . --rendering-driver opengl3 test/skin_remote_shot.tscn

const ID := "alicia"
var _cam: Camera3D
var _body: Node3D
var _world: Node3D


func _ready() -> void:
	_seed_cache()
	_world = Node3D.new()
	add_child(_world)
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.87, 0.89, 0.94)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.66, 0.72, 0.86)
	env.ambient_light_energy = 1.0
	var we: WorldEnvironment = WorldEnvironment.new()
	we.environment = env
	_world.add_child(we)
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40.0, 25.0, 0.0)
	sun.light_energy = 1.4
	_world.add_child(sun)
	var floor_mi: MeshInstance3D = MeshInstance3D.new()
	var plane: PlaneMesh = PlaneMesh.new()
	plane.size = Vector2(20.0, 20.0)
	floor_mi.mesh = plane
	var fmat: StandardMaterial3D = StandardMaterial3D.new()
	fmat.albedo_color = Color(0.72, 0.75, 0.82)
	fmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	floor_mi.material_override = fmat
	_world.add_child(floor_mi)
	var body_col: StaticBody3D = StaticBody3D.new()
	var col: CollisionShape3D = CollisionShape3D.new()
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = Vector3(20.0, 0.4, 20.0)
	col.shape = shape
	body_col.add_child(col)
	body_col.position = Vector3(0.0, -0.2, 0.0)
	_world.add_child(body_col)

	_body = load("res://player/player.tscn").instantiate()
	_world.add_child(_body)
	await get_tree().process_frame
	_body.global_position = Vector3.ZERO
	_body.rotation_degrees = Vector3(0.0, 180.0, 0.0)
	for c in _body.find_children("*", "Camera3D", true, false):
		(c as Camera3D).queue_free()
	print("RESTORE current=", CharacterSkins.current)

	var root: Node3D = await _load_remote()
	if root == null:
		print("REMOTE_FAILED no body")
		get_tree().quit()
		return
	var ok: bool = CharacterSkins.apply_remote(_body, ID, root)
	print("APPLY ", ok, " meshes ", root.find_children("*", "MeshInstance3D", true, false).size())
	var driver: Node = null
	for c in _body.find_children("*", "Node", true, false):
		if "setup" in c and c.has_method("setup"):
			driver = c
	if driver != null:
		print("DRIVER pairs ", (driver.get("pairs") as Array).size())
		for p in (driver.get("pairs") as Array):
			var dsk: Skeleton3D = driver.get("dst")
			var ssk: Skeleton3D = driver.get("src")
			print("  ", dsk.get_bone_name(int(p[0])), " <- ", ssk.get_bone_name(int(p[1])))

	_cam = Camera3D.new()
	_cam.fov = 30.0
	_world.add_child(_cam)
	_cam.current = true
	_cam.position = Vector3(0.0, 1.05, 3.4)
	_cam.look_at(Vector3(0.0, 0.95, 0.0))
	for i in 8:
		await get_tree().process_frame
	_save("10_skin_front.png")
	# A second frame a moment later: if the retarget driver is alive the pose moves.
	_body.set_physics_process(false)
	for i in 40:
		await get_tree().process_frame
	_save("11_skin_front_late.png")
	_cam.position = Vector3(2.8, 1.05, 1.6)
	_cam.look_at(Vector3(0.0, 0.95, 0.0))
	for i in 6:
		await get_tree().process_frame
	_save("12_skin_side.png")
	# Walk cycle: the retarget has to follow the rig's locomotion, not just idle.
	_cam.position = Vector3(0.0, 1.05, 3.4)
	_cam.look_at(Vector3(0.0, 0.95, 0.0))
	CharacterSkins.update_remote(_body, 1.8, true, 0.0)
	for i in 30:
		await get_tree().process_frame
	_save("13_skin_walk.png")
	get_tree().quit()


func _seed_cache() -> void:
	# The download path is the same file a tap would stream; preseed it so the test
	# does not need the network.
	var cache: String = "user://skins/%s.glb" % ID
	if FileAccess.file_exists(cache):
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://skins"))
	var f: FileAccess = FileAccess.open("res://assets/toon/alicia.glb", FileAccess.READ)
	var buf: PackedByteArray = f.get_buffer(f.get_length())
	f.close()
	var out: FileAccess = FileAccess.open(cache, FileAccess.WRITE)
	out.store_buffer(buf)
	out.close()
	print("SEED ", buf.size(), " bytes -> ", ProjectSettings.globalize_path(cache))


func _load_remote() -> Node3D:
	# GDScript closures copy captured locals, so the result has to land in a
	# container instead of a plain `var root`.
	var box: Array = []
	CharacterSkins.request_remote(self, ID, func(r: Node3D) -> void: box.append(r))
	for i in 300:
		if not box.is_empty():
			return box[0] as Node3D
		await get_tree().process_frame
	return null


func _save(nm: String) -> void:
	var img: Image = get_viewport().get_texture().get_image()
	img.save_png("/home/user/tps-demo/screenshots/toon/%s" % nm)
	print("SHOT ", nm, " ", img.get_size())
