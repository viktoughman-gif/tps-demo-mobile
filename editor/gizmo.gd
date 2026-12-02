extends Node3D

# Godot-editor style manipulation gizmo: axis arrows for moving and scaling,
# rings for rotating. Handles live on collision layer 2 so the prop picker
# (layer 1) never sees them.

enum Mode { MOVE, ROTATE, SCALE }

const AXES: Array[Vector3] = [Vector3.RIGHT, Vector3.UP, Vector3.BACK]
const AXIS_COLORS: Array[Color] = [Color(0.95, 0.32, 0.34), Color(0.45, 0.88, 0.36), Color(0.38, 0.62, 0.98)]

var mode: int = Mode.MOVE
var target: Node3D = null
var arm_length: float = 1.0

var _handles: Array = []


func _ready() -> void:
	top_level = true
	visible = false


func _process(_delta: float) -> void:
	if target == null or not is_instance_valid(target):
		visible = false
		return
	var offset: Vector3 = Vector3.ZERO
	if target.has_meta(&"editor_gizmo_offset"):
		offset = target.get_meta(&"editor_gizmo_offset") as Vector3
	global_position = target.global_position + offset


func show_for(prop: Node3D) -> void:
	target = prop
	if prop == null:
		visible = false
		_clear()
		return
	visible = true
	_measure()
	_rebuild()


func hide_for() -> void:
	target = null
	visible = false
	_clear()


func set_mode(new_mode: int) -> void:
	mode = new_mode
	if target != null and is_instance_valid(target):
		_measure()
		_rebuild()


func _clear() -> void:
	for child in get_children():
		child.queue_free()
	_handles.clear()


func _measure() -> void:
	arm_length = 1.0
	var visual: MeshInstance3D = null
	for child in target.get_children():
		if child is MeshInstance3D and (child as Node).name != "EditorOutline":
			visual = child
			break
	if visual == null or visual.mesh == null:
		return
	var aabb: AABB = visual.get_aabb()
	var extent: float = maxf(maxf(aabb.size.x, aabb.size.y), aabb.size.z)
	var scale_extent: float = maxf(maxf(target.scale.x, target.scale.y), target.scale.z)
	arm_length = clampf(extent * scale_extent * 0.95 + 0.5, 0.6, 6.5)


func _rebuild() -> void:
	_clear()
	for i in AXES.size():
		if mode == Mode.ROTATE:
			_add_ring(i)
		else:
			_add_arrow(i, mode == Mode.SCALE)


func _axis_basis(axis: Vector3) -> Basis:
	if axis == Vector3.UP:
		return Basis.IDENTITY
	if axis == Vector3.RIGHT:
		return Basis(Vector3.BACK, -PI * 0.5)
	return Basis(Vector3.RIGHT, PI * 0.5)


func _material(color: Color) -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	material.no_depth_test = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return material


func _add_handle_body(axis: Vector3, index: int, kind: String, shape: Shape3D, at: Vector3, basis: Basis) -> StaticBody3D:
	var body: StaticBody3D = StaticBody3D.new()
	body.name = "%s_%d" % [kind, index]
	body.collision_layer = 2
	body.collision_mask = 0
	body.set_meta(&"gizmo_kind", kind)
	body.set_meta(&"gizmo_axis", axis)
	body.set_meta(&"gizmo_index", index)
	var collider: CollisionShape3D = CollisionShape3D.new()
	collider.shape = shape
	collider.transform = Transform3D(basis, at)
	body.add_child(collider)
	add_child(body)
	return body


func _add_arrow(index: int, square_tip: bool) -> void:
	var axis: Vector3 = AXES[index]
	var basis: Basis = _axis_basis(axis)
	var color: Color = AXIS_COLORS[index]
	var material: StandardMaterial3D = _material(color)
	var meshes: Array = []

	var shaft: MeshInstance3D = MeshInstance3D.new()
	var cylinder: CylinderMesh = CylinderMesh.new()
	cylinder.top_radius = arm_length * 0.017
	cylinder.bottom_radius = arm_length * 0.017
	cylinder.height = arm_length * 0.84
	shaft.mesh = cylinder
	shaft.material_override = material
	shaft.transform = Transform3D(basis, axis * arm_length * 0.42)
	add_child(shaft)
	meshes.append(shaft)

	var tip: MeshInstance3D = MeshInstance3D.new()
	if square_tip:
		var box: BoxMesh = BoxMesh.new()
		box.size = Vector3(arm_length * 0.1, arm_length * 0.1, arm_length * 0.1)
		tip.mesh = box
		tip.transform = Transform3D(basis, axis * arm_length * 0.93)
	else:
		var cone: CylinderMesh = CylinderMesh.new()
		cone.top_radius = 0.0
		cone.bottom_radius = arm_length * 0.05
		cone.height = arm_length * 0.15
		tip.mesh = cone
		tip.transform = Transform3D(basis, axis * arm_length * 0.9)
	tip.material_override = material
	add_child(tip)
	meshes.append(tip)

	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = Vector3(arm_length * 0.16, arm_length * 0.92, arm_length * 0.16)
	var kind: String = "scale" if square_tip else "move"
	var body: StaticBody3D = _add_handle_body(axis, index, kind, shape, axis * arm_length * 0.48, basis)
	_handles.append({"body": body, "meshes": meshes, "material": material, "index": index})


func _add_ring(index: int) -> void:
	var axis: Vector3 = AXES[index]
	var basis: Basis = _axis_basis(axis)
	var color: Color = AXIS_COLORS[index]
	var material: StandardMaterial3D = _material(Color(color.r, color.g, color.b, 0.55))

	var ring: MeshInstance3D = MeshInstance3D.new()
	var torus: TorusMesh = TorusMesh.new()
	torus.inner_radius = arm_length * 0.7
	torus.outer_radius = arm_length * 0.74
	ring.mesh = torus
	ring.material_override = material
	ring.transform = Transform3D(basis, Vector3.ZERO)
	add_child(ring)

	# A thin disc picks up touches anywhere along the ring band.
	var disc: CylinderShape3D = CylinderShape3D.new()
	disc.radius = arm_length * 0.76
	disc.height = arm_length * 0.02
	var body: StaticBody3D = _add_handle_body(axis, index, "rotate", disc, Vector3.ZERO, basis)
	_handles.append({"body": body, "meshes": [ring], "material": material, "index": index})


func highlight(index: int) -> void:
	for entry in _handles:
		var material: StandardMaterial3D = entry["material"]
		if entry["index"] == index:
			material.albedo_color = Color(1.0, 0.95, 0.55)
		else:
			material.albedo_color = Color(AXIS_COLORS[entry["index"]].r, AXIS_COLORS[entry["index"]].g, AXIS_COLORS[entry["index"]].b, 0.55 if AXIS_COLORS[entry["index"]].a < 0.6 else 1.0)


func clear_highlight() -> void:
	for entry in _handles:
		var base: Color = AXIS_COLORS[entry["index"]]
		var alpha: float = 0.55 if mode == Mode.ROTATE else 1.0
		entry["material"].albedo_color = Color(base.r, base.g, base.b, alpha)
