class_name CharacterSkins
extends RefCounted

# Character skins: a small registry so the body can be swapped without touching
# the controller, the rig or the animation tree. Every skin writes into the same
# `PlayerModel/Robot_Skeleton/Skeleton3D`, so movement, animation and the cannon's
# muzzle marker keep working no matter which body is drawn.

const SKIN_ROBOT: String = "robot"
const SKIN_DUMMY: String = "dummy"

static var current: String = SKIN_DUMMY
static var available: Array = [SKIN_ROBOT, SKIN_DUMMY]

# Joint pairs turned into rounded white limbs, measured from the rig's own rest
# pose so any humanoid body reads correctly without hand-tuning numbers.
const LIMBS: Array = [
	["neck", "head.001", 0.052],
	["upper_arm.L", "forearm.L", 0.055],
	["forearm.L", "hand.L", 0.045],
	["upper_arm.R", "forearm.R", 0.055],
	["forearm.R", "hand.R", 0.045],
	["thigh.L", "shin.L", 0.072],
	["shin.L", "foot.L", 0.058],
	["thigh.R", "shin.R", 0.072],
	["shin.R", "foot.R", 0.058],
	["foot.L", "toe.L", 0.050],
	["foot.R", "toe.R", 0.050],
]


static func apply(player: Node3D, id: String = "") -> void:
	if player == null:
		return
	var want: String = id if id != "" else current
	var model: Node3D = player.get_node_or_null("PlayerModel") as Node3D
	if model == null:
		return
	var skel: Skeleton3D = _find_skeleton(model)
	if skel == null:
		return
	_clear_dummy(skel)
	_set_original_visible(model, want == SKIN_ROBOT)
	if want == SKIN_DUMMY:
		_build_dummy(skel)
	current = want


static func apply_to_model(model_root: Node3D) -> void:
	# Same treatment for bodies that are not a full player node (the CPU line in
	# ROLL RUN instantiates the model alone, with its script stripped).
	if model_root == null:
		return
	var skel: Skeleton3D = _find_skeleton(model_root)
	if skel == null:
		return
	_clear_dummy(skel)
	_set_original_visible(model_root, current == SKIN_ROBOT)
	if current == SKIN_DUMMY:
		_build_dummy(skel)


static func cycle(player: Node3D) -> String:
	var idx: int = available.find(current)
	idx = (idx + 1) % available.size()
	apply(player, str(available[idx]))
	return current


static func _find_skeleton(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n as Skeleton3D
	for c in n.get_children():
		var s: Skeleton3D = _find_skeleton(c)
		if s != null:
			return s
	return null


static func _set_original_visible(model: Node3D, on: bool) -> void:
	for mi in _meshes(model):
		if mi.has_meta(&"skin_dummy"):
			continue
		mi.visible = on


static func _meshes(n: Node) -> Array:
	var out: Array = []
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		out.append_array(_meshes(c))
	return out


static func _clear_dummy(skel: Skeleton3D) -> void:
	for c in skel.get_children():
		if c.has_meta(&"skin_dummy"):
			skel.remove_child(c)
			c.queue_free()


static func _material() -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	# Plain matte white, the same look as a blank humanoid: no texture, no specular
	# highlights, so the silhouette reads on its own.
	mat.albedo_color = Color(0.94, 0.94, 0.95)
	mat.roughness = 0.85
	mat.metallic = 0.0
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	return mat


static func _build_dummy(skel: Skeleton3D) -> void:

	for entry in LIMBS:
		var a_name: String = str(entry[0])
		var b_name: String = str(entry[1])
		var radius: float = float(entry[2])
		var ia: int = skel.find_bone(a_name)
		var ib: int = skel.find_bone(b_name)
		if ia < 0 or ib < 0:
			continue
		var ga: Transform3D = skel.get_bone_global_rest(ia)
		var gb: Transform3D = skel.get_bone_global_rest(ib)
		# Direction and length in the parent bone's own space, so the mesh lines up
		# with the joint it hangs from.
		var delta: Vector3 = ga.basis.inverse() * (gb.origin - ga.origin)
		var seg_len: float = delta.length()
		if seg_len < 0.02:
			continue
		var cap: CapsuleMesh = CapsuleMesh.new()
		cap.radius = radius
		cap.height = maxf(seg_len, radius * 2.0)
		cap.radial_segments = 14
		cap.rings = 6
		var mi: MeshInstance3D = MeshInstance3D.new()
		mi.mesh = cap
		mi.material_override = _material()
		mi.set_meta(&"skin_dummy", true)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		var dir: Vector3 = delta.normalized()
		var basis: Basis = Basis.IDENTITY
		if absf(dir.dot(Vector3.UP)) < 0.999:
			basis = Basis(Quaternion(Vector3.UP, dir))
		mi.transform = Transform3D(basis, delta * 0.5)
		_attach(skel, a_name, mi)

	# One box for the whole trunk: stacking capsules up the spine read as a
	# snowman, a single slab reads as a body.
	_torso(skel)

	# Head and hands: spheres read as a blank mannequin head without any face.
	_sphere(skel, "head.001", Vector3(0.0, 0.105, 0.0), 0.118)
	_sphere(skel, "hand.L", Vector3.ZERO, 0.052)
	_sphere(skel, "hand.R", Vector3.ZERO, 0.052)


static func _torso(skel: Skeleton3D) -> void:
	var ih: int = skel.find_bone("hips")
	var ic: int = skel.find_bone("chest")
	if ih < 0 or ic < 0:
		return
	var gh: Transform3D = skel.get_bone_global_rest(ih)
	var gc: Transform3D = skel.get_bone_global_rest(ic)
	var span: Vector3 = gc.origin - gh.origin
	if span.length() < 0.05:
		return
	var mid: Vector3 = gh.basis.inverse() * (span * 0.5)
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3(0.34, span.length() + 0.10, 0.21)
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = box
	mi.material_override = _material()
	mi.set_meta(&"skin_dummy", true)
	var dir: Vector3 = span.normalized()
	var basis: Basis = Basis.IDENTITY
	if absf(dir.dot(Vector3.UP)) < 0.999:
		basis = Basis(Quaternion(Vector3.UP, dir))
	mi.transform = Transform3D(basis, mid)
	_attach(skel, "hips", mi)


static func _attach(skel: Skeleton3D, bone: String, item: Node3D) -> void:
	var att: BoneAttachment3D = BoneAttachment3D.new()
	att.name = "SkinBone_%s" % bone
	att.set_meta(&"skin_dummy", true)
	att.bone_name = bone
	skel.add_child(att)
	att.add_child(item)


static func _sphere(skel: Skeleton3D, bone: String, at: Vector3, radius: float) -> void:
	if skel.find_bone(bone) < 0:
		return
	var ball: SphereMesh = SphereMesh.new()
	ball.radius = radius
	ball.height = radius * 2.0
	ball.radial_segments = 18
	ball.rings = 10
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = ball
	mi.material_override = _material()
	mi.set_meta(&"skin_dummy", true)
	mi.position = at
	_attach(skel, bone, mi)
