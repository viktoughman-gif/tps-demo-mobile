class_name ShootingModule
extends Node3D

# The gun is its own module: it is dead until the player stands inside the marked
# pad, which keeps every shot away from the rest of the stage and gives the firing
# code a single owner.
const PAD_RADIUS: float = 3.4

var _player_input: Node = null
var _unlocked: bool = false


func _ready() -> void:
	_build_pad()
	_build_sign()
	_build_area()
	_set_unlocked(false)


func _build_pad() -> void:
	var disc: MeshInstance3D = MeshInstance3D.new()
	var mesh: CylinderMesh = CylinderMesh.new()
	mesh.top_radius = PAD_RADIUS
	mesh.bottom_radius = PAD_RADIUS
	mesh.height = 0.06
	mesh.radial_segments = 40
	disc.mesh = mesh
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.16, 0.46, 0.62, 1.0)
	mat.emission_enabled = true
	mat.emission = Color(0.18, 0.62, 0.85)
	mat.emission_energy_multiplier = 0.55
	disc.material_override = mat
	disc.position = Vector3(0, 0.04, 0)
	add_child(disc)

	var ring: MeshInstance3D = MeshInstance3D.new()
	var torus: TorusMesh = TorusMesh.new()
	torus.inner_radius = PAD_RADIUS - 0.16
	torus.outer_radius = PAD_RADIUS
	torus.rings = 48
	torus.ring_segments = 6
	ring.mesh = torus
	var ring_mat: StandardMaterial3D = StandardMaterial3D.new()
	ring_mat.albedo_color = Color(0.95, 0.72, 0.28)
	ring_mat.emission_enabled = true
	ring_mat.emission = Color(1.0, 0.72, 0.24)
	ring_mat.emission_energy_multiplier = 0.9
	ring.material_override = ring_mat
	ring.position = Vector3(0, 0.08, 0)
	add_child(ring)


func _build_sign() -> void:
	var label: Label3D = Label3D.new()
	label.text = "SHOOTING ZONE"
	label.font_size = 44
	label.outline_size = 10
	label.pixel_size = 0.006
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = false
	label.position = Vector3(0, 2.2, 0)
	add_child(label)


func _build_area() -> void:
	var area: Area3D = Area3D.new()
	area.collision_layer = 0
	area.collision_mask = 1
	area.monitorable = false
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = Vector3(PAD_RADIUS * 2.0, 6.0, PAD_RADIUS * 2.0)
	shape.shape = box
	shape.position = Vector3(0, 3.0, 0)
	area.add_child(shape)
	add_child(area)
	area.body_entered.connect(_on_body_entered)
	area.body_exited.connect(_on_body_exited)


func _physics_process(_delta: float) -> void:
	# The area is the intended way in, but a straight distance check backs it up so
	# the pad can never leave the player unable to shoot because of a missed signal.
	var player: Node3D = _player_body()
	if player == null:
		return
	var inside: bool = player.global_position.distance_to(global_position) <= PAD_RADIUS + 1.2
	if inside != _unlocked:
		_set_unlocked(inside)


func _player_body() -> Node3D:
	for node in get_tree().get_nodes_in_group(&"player_input_sync"):
		var owner3d: Node3D = node.get_parent() as Node3D
		if owner3d != null and owner3d.is_inside_tree():
			return owner3d
	return null


func _on_body_entered(_body: Node3D) -> void:
	_set_unlocked(true)


func _on_body_exited(_body: Node3D) -> void:
	_set_unlocked(false)


func _set_unlocked(value: bool) -> void:
	_unlocked = value
	if _player_input == null:
		_player_input = get_tree().get_first_node_in_group(&"player_input_sync")
	if _player_input != null:
		_player_input.set(&"shoot_unlocked", value)
