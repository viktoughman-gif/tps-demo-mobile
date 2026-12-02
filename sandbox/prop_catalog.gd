extends RefCounted

# Shared catalog for the sandbox: every spawnable object is described here once
# so the 3D thumbnails and the actual spawned bodies are guaranteed to match.

const ITEMS: Array = [
	{"kind": "box", "label": "BOX"},
	{"kind": "crate", "label": "CRATE"},
	{"kind": "tall", "label": "COLUMN"},
	{"kind": "sphere", "label": "ORB"},
	{"kind": "cylinder", "label": "DRUM"},
	{"kind": "cone", "label": "CONE"},
	{"kind": "torus", "label": "RING"},
	{"kind": "prism", "label": "RAMP"},
	{"kind": "girder", "label": "BEAM"},
	{"kind": "pipe", "label": "PIPE"},
	{"kind": "panel", "label": "PANEL"},
	{"kind": "container", "label": "CONTAINER", "mesh": "res://sandbox/models/prop_container2.res"},
	{"kind": "cargo", "label": "CARGO BOX", "mesh": "res://sandbox/models/prop_cargobox1_a.res"},
	{"kind": "cargo_b", "label": "CARGO B", "mesh": "res://sandbox/models/prop_cargobox5b.res"},
	{"kind": "barrel", "label": "BARREL", "mesh": "res://sandbox/models/prop_barrel3.res"},
	{"kind": "gastank", "label": "GAS TANK", "mesh": "res://sandbox/models/prop_gastriple.res"},
	{"kind": "gastank_s", "label": "TANK B", "mesh": "res://sandbox/models/prop_gastank3.res"},
	{"kind": "barrel_b", "label": "BARREL B", "mesh": "res://sandbox/models/prop_barrel2.res"},
	{"kind": "barrier", "label": "BARRIER", "mesh": "res://sandbox/models/prop_barrier.res"},
	{"kind": "lightstick", "label": "LIGHT STICK", "mesh": "res://sandbox/models/prop_lightstick.res"},
	{"kind": "trolley", "label": "TROLLEY", "mesh": "res://sandbox/models/prop_barrelcart.res"},
	{"kind": "robot", "label": "ROBOT", "model": "res://enemies/red_robot/red_robot.tscn"},
	{"kind": "door", "label": "DOOR", "model": "res://door/door.tscn"},
]

const COLORS: Dictionary = {
	"box": Color(0.86, 0.38, 0.26),
	"crate": Color(0.78, 0.56, 0.30),
	"tall": Color(0.92, 0.72, 0.26),
	"sphere": Color(0.55, 0.80, 0.42),
	"cylinder": Color(0.80, 0.50, 0.85),
	"cone": Color(0.95, 0.55, 0.24),
	"torus": Color(0.36, 0.85, 0.78),
	"prism": Color(0.72, 0.74, 0.80),
	"girder": Color(0.42, 0.50, 0.66),
	"pipe": Color(0.58, 0.62, 0.66),
	"panel": Color(0.62, 0.68, 0.72),
}

# Framing helpers for models whose own AABB is unreliable (the robot ships with
# helper meshes that blow the bounds up to 80 metres).
const MODEL_BOUNDS: Dictionary = {
	"robot": {"center": Vector3(0, 1.3, 0), "radius": 1.9},
	"door": {"center": Vector3(0, 1.5, 0), "radius": 1.9},
}


static func label_for(kind: String) -> String:
	for item in ITEMS:
		if str(item["kind"]) == kind:
			return str(item["label"])
	return kind.to_upper()


static func is_mesh(kind: String) -> bool:
	return _item_mesh(kind) != ""


static func is_model(kind: String) -> bool:
	return MODEL_BOUNDS.has(kind)


static func mesh(kind: String) -> PrimitiveMesh:
	match kind:
		"box":
			var box_mesh: BoxMesh = BoxMesh.new()
			box_mesh.size = Vector3(1.4, 1.4, 1.4)
			return box_mesh
		"crate":
			var crate_mesh: BoxMesh = BoxMesh.new()
			crate_mesh.size = Vector3(1.1, 1.1, 1.1)
			return crate_mesh
		"tall":
			var tall_mesh: BoxMesh = BoxMesh.new()
			tall_mesh.size = Vector3(1.0, 3.0, 1.0)
			return tall_mesh
		"girder":
			var girder_mesh: BoxMesh = BoxMesh.new()
			girder_mesh.size = Vector3(0.55, 0.55, 4.2)
			return girder_mesh
		"panel":
			var panel_mesh: BoxMesh = BoxMesh.new()
			panel_mesh.size = Vector3(2.6, 1.8, 0.14)
			return panel_mesh
		"sphere":
			var sphere_mesh: SphereMesh = SphereMesh.new()
			sphere_mesh.radius = 0.8
			sphere_mesh.height = 1.6
			return sphere_mesh
		"cylinder":
			var cyl_mesh: CylinderMesh = CylinderMesh.new()
			cyl_mesh.top_radius = 0.72
			cyl_mesh.bottom_radius = 0.72
			cyl_mesh.height = 1.6
			return cyl_mesh
		"cone":
			var cone_mesh: CylinderMesh = CylinderMesh.new()
			cone_mesh.top_radius = 0.06
			cone_mesh.bottom_radius = 0.9
			cone_mesh.height = 1.9
			return cone_mesh
		"torus":
			var torus_mesh: TorusMesh = TorusMesh.new()
			torus_mesh.inner_radius = 0.5
			torus_mesh.outer_radius = 0.95
			return torus_mesh
		"prism":
			var prism_mesh: PrismMesh = PrismMesh.new()
			prism_mesh.size = Vector3(1.6, 1.2, 1.6)
			return prism_mesh
		"pipe":
			var pipe_mesh: CylinderMesh = CylinderMesh.new()
			pipe_mesh.top_radius = 0.34
			pipe_mesh.bottom_radius = 0.34
			pipe_mesh.height = 3.6
			return pipe_mesh
	return null


static func visual(kind: String) -> Node3D:
	if is_mesh(kind):
		var packed: Mesh = load(_item_mesh(kind))
		if packed == null:
			return null
		var node: MeshInstance3D = MeshInstance3D.new()
		node.mesh = packed
		return node
	if is_model(kind):
		var model: Node3D = load(str(_item_model(kind))).instantiate()
		# A frozen pose is plenty for a thumbnail: drop the gameplay script so
		# neither the robot AI nor the door's animation player runs in the preview.
		model.set_script(null)
		model.process_mode = Node.PROCESS_MODE_DISABLED
		return model

	var mesh: PrimitiveMesh = mesh(kind)
	if mesh == null:
		return null

	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.mesh = mesh
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = COLORS.get(kind, Color(0.8, 0.8, 0.84))
	material.roughness = 0.62
	material.metallic = 0.08
	instance.material_override = material

	# A pipe lies on the floor, everything else stands up.
	if kind == "pipe":
		instance.rotation_degrees = Vector3(90, 0, 0)
	return instance


static func bounds(kind: String) -> Dictionary:
	if is_mesh(kind):
		var packed: Mesh = load(_item_mesh(kind))
		var mbox: AABB = packed.get_aabb() if packed != null else AABB(Vector3(1, 1, 1), Vector3.ZERO)
		var mcenter: Vector3 = mbox.position + mbox.size * 0.5
		return {"center": mcenter, "radius": maxf(mbox.size.x, maxf(mbox.size.y, mbox.size.z)) * 0.75}
	if MODEL_BOUNDS.has(kind):
		return MODEL_BOUNDS[kind]
	var mesh: PrimitiveMesh = mesh(kind)
	if mesh == null:
		return {"center": Vector3(0, 0.7, 0), "radius": 1.2}
	var aabb: AABB = mesh.get_aabb()
	if kind == "pipe":
		aabb = Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3.ZERO) * aabb
	return {"center": aabb.position + aabb.size * 0.5, "radius": maxf(aabb.size.x, maxf(aabb.size.y, aabb.size.z)) * 0.75}


static func _item_mesh(kind: String) -> String:
	for item in ITEMS:
		if str(item["kind"]) == kind and item.has("mesh"):
			return str(item["mesh"])
	return ""


static func _item_model(kind: String) -> String:
	for item in ITEMS:
		if str(item["kind"]) == kind and item.has("model"):
			return str(item["model"])
	return ""
