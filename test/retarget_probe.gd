extends Node

# Numeric probe for the streamed-body retarget: for every limb root that has a
# child in the pair list, compare the direction of our rig's bone against the
# direction of the downloaded bone. A dot product near -1 means the joint is
# driven backwards (mirrored side / wrong axis), which is exactly what "arms and
# legs look swapped, body twisted" looks like on screen.

const ID := "alicia"

func _ready() -> void:
	_seed()
	var world: Node3D = Node3D.new()
	add_child(world)
	var body: Node3D = load("res://player/player.tscn").instantiate()
	world.add_child(body)
	await get_tree().process_frame
	body.global_position = Vector3.ZERO
	body.rotation_degrees = Vector3(0.0, 180.0, 0.0)
	for c in body.find_children("*", "Camera3D", true, false):
		(c as Camera3D).queue_free()
	var box: Array = []
	CharacterSkins.request_remote(self, ID, func(r: Node3D) -> void: box.append(r))
	while box.is_empty():
		await get_tree().process_frame
	var root: Node3D = box[0]
	CharacterSkins.apply_remote(body, ID, root)
	for i in 6:
		await get_tree().process_frame
	var driver: Node = null
	for c in body.find_children("*", "Node", true, false):
		if c.has_method("setup") and c.get("pairs") != null:
			driver = c
			break
	if driver == null:
		print("PROBE no driver")
		get_tree().quit()
		return
	var src: Skeleton3D = driver.get("src")
	var dst: Skeleton3D = driver.get("dst")
	var pairs: Array = driver.get("pairs")
	print("PROBE pairs ", pairs.size())
	for p in pairs:
		var dj: int = int(p[0])
		var sj: int = int(p[1])
		# find a child of each side that is also paired
		var dc: int = -1
		var sc: int = -1
		for q in pairs:
			if dst.get_bone_parent(int(q[0])) == dj:
				dc = int(q[0])
			if src.get_bone_parent(int(q[1])) == sj:
				sc = int(q[1])
		if dc < 0 or sc < 0:
			continue
		var ds: Vector3 = (src.get_bone_global_pose(sc).origin - src.get_bone_global_pose(sj).origin).normalized()
		var dd: Vector3 = (dst.get_bone_global_pose(dc).origin - dst.get_bone_global_pose(dj).origin).normalized()
		var ang: float = rad_to_deg(ds.angle_to(dd))
		print("PROBE ", dst.get_bone_name(dj), " <- ", src.get_bone_name(sj),
			" angle=", "%.1f" % ang,
			" src_dir=", ds, " dst_dir=", dd,
			" rest_angle=", "%.1f" % rad_to_deg(
				(src.get_bone_global_rest(sc).origin - src.get_bone_global_rest(sj).origin).normalized().angle_to(
				(dst.get_bone_global_rest(dc).origin - dst.get_bone_global_rest(dj).origin).normalized()))
		)
	# global axis check: are the two rigs' world axes aligned after the yaw?
	print("PROBE src_skel_xf_basis ", src.global_transform.basis.get_rotation_quaternion())
	print("PROBE dst_skel_xf_basis ", dst.global_transform.basis.get_rotation_quaternion())
	get_tree().quit()


func _seed() -> void:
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
