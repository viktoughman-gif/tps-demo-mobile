extends Node3D

# Editable stage: the third-person character plus a pile of primitive props the
# player can select and transform. Kept all-procedural so it costs no bandwidth.

signal quit

const PlayerScene: PackedScene = preload("res://player/player.tscn")
const PropCatalog: GDScript = preload("res://sandbox/prop_catalog.gd")

var props_root: Node3D = null
var _prop_counter: int = 0


func _ready() -> void:
	add_to_group(&"editor_scene")
	add_to_group(&"sandbox_scene")
	Settings.apply_graphics_settings(get_window(), _build_environment(), self)
	_build_floor()
	_build_lights()
	spawn_player()
	Net.register_stage(self)
	build_props()
	_assign_net_ids()
	_build_shooting_zone()
	_build_cannon_zone()


func _build_environment() -> Environment:
	var world_env: WorldEnvironment = WorldEnvironment.new()
	world_env.name = "WorldEnvironment"

	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_SKY

	var sky: Sky = Sky.new()
	var sky_material: ProceduralSkyMaterial = ProceduralSkyMaterial.new()
	sky_material.sky_top_color = Color(0.22, 0.30, 0.44)
	sky_material.sky_horizon_color = Color(0.58, 0.62, 0.68)
	sky_material.ground_bottom_color = Color(0.10, 0.11, 0.13)
	sky_material.ground_horizon_color = Color(0.30, 0.32, 0.36)
	sky.sky_material = sky_material
	env.sky = sky

	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.9
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.glow_enabled = false
	env.ssao_enabled = false
	env.fog_enabled = false

	world_env.environment = env
	add_child(world_env)
	return env


func _build_floor() -> void:
	var floor_body: StaticBody3D = StaticBody3D.new()
	floor_body.name = "Floor"
	floor_body.collision_layer = 1
	floor_body.collision_mask = 0

	var visual: MeshInstance3D = MeshInstance3D.new()
	var plane: PlaneMesh = PlaneMesh.new()
	plane.size = Vector2(200, 200)
	visual.mesh = plane
	visual.material_override = _grid_material()
	floor_body.add_child(visual)

	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = Vector3(200, 1, 200)
	shape.shape = box
	shape.position = Vector3(0, -0.5, 0)
	floor_body.add_child(shape)

	add_child(floor_body)


func _grid_material() -> ShaderMaterial:
	var shader: Shader = Shader.new()
	shader.code = """
shader_type spatial;
uniform vec4 base_color : source_color = vec4(0.17, 0.18, 0.21, 1.0);
uniform vec4 line_color : source_color = vec4(0.34, 0.37, 0.44, 1.0);

void fragment() {
	vec2 grid = UV * 200.0;
	vec2 cell = abs(fract(grid) - 0.5);
	float dist = min(cell.x, cell.y);
	float edge = fwidth(grid.x) * 1.5;
	float mask = 1.0 - smoothstep(0.0, edge, dist);
	// Fade the grid once a cell is smaller than a pixel, which kills the sparkle.
	mask *= 1.0 - smoothstep(0.25, 0.6, edge);
	ALBEDO = mix(base_color.rgb, line_color.rgb, mask);
	ROUGHNESS = 0.92;
	METALLIC = 0.0;
}
"""
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = shader
	return material


func _build_lights() -> void:
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_energy = 1.15
	sun.light_color = Color(1.0, 0.96, 0.90)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 120.0
	sun.rotation_degrees = Vector3(-48, -130, 0)
	add_child(sun)

	var fill: DirectionalLight3D = DirectionalLight3D.new()
	fill.name = "Fill"
	fill.light_energy = 0.35
	fill.light_color = Color(0.62, 0.72, 0.95)
	fill.shadow_enabled = false
	fill.rotation_degrees = Vector3(-20, 40, 0)
	add_child(fill)


func _build_shooting_zone() -> void:
	# The gun is a module bolted onto the stage: it only arms inside this pad.
	var zone: Node3D = (load("res://shooting/shooting_module.gd") as GDScript).new() as Node3D
	zone.name = "ShootingZone"
	zone.position = Vector3(-7.0, 0.0, 18.0)
	add_child(zone)


func _build_cannon_zone() -> void:
	# The second pad hands over the red robots' charged laser instead of the gun.
	var node: Node3D = (load("res://shooting/cannon_zone.gd") as GDScript).new() as Node3D
	node.name = "CannonZone"
	node.position = Vector3(7.0, 0.0, 18.0)
	add_child(node)


func _assign_net_ids() -> void:
	# Stable ids shared by both peers: the prop set is built from the same table,
	# so index order is identical on every machine and transforms can be matched.
	var i: int = 0
	for node in get_tree().get_nodes_in_group(&"editor_prop"):
		if not is_ancestor_of(node):
			continue
		if not node.has_meta(&"net_id"):
			node.set_meta(&"net_id", i)
		i += 1


func spawn_player() -> void:
	var player: CharacterBody3D = PlayerScene.instantiate()
	player.name = "player"
	player.player_id = Net.local_id
	player.transform = Transform3D(Basis.IDENTITY, Vector3(0, 2.0, 11))
	add_child(player)
	# Offsetting before add_child() reads a global transform on a node outside
	# the tree, which Godot refuses and leaves both players stacked.
	if Net.joined_flag and Net.my_slot > 0:
		# One lane per guest: stacking everyone on the same spot made the bodies
		# push each other and the losers were flung upward.
		player.global_position = player.global_position + Vector3(2.6 * float(Net.my_slot), 0.3, 0.0)
	Net.register_player(player)


func build_props() -> void:
	props_root = Node3D.new()
	props_root.name = "Props"
	add_child(props_root)

	# The demo camera looks along +Z, so every prop sits in front of the player.
	var specs: Array = [
		["box", Vector3(-3.2, 0, 17.0), Color(0.86, 0.38, 0.26), "BOX A"],
		["box", Vector3(0.2, 0, 16.4), Color(0.30, 0.62, 0.86), "BOX B"],
		["tall", Vector3(3.6, 0, 16.6), Color(0.92, 0.72, 0.26), "PILLAR"],
		["sphere", Vector3(-4.6, 0, 14.6), Color(0.55, 0.80, 0.42), "ORB"],
		["cylinder", Vector3(-1.4, 0, 14.2), Color(0.80, 0.50, 0.85), "DRUM"],
		["cone", Vector3(1.8, 0, 14.0), Color(0.95, 0.55, 0.24), "CONE"],
		["torus", Vector3(4.8, 0, 14.4), Color(0.36, 0.85, 0.78), "RING"],
		["prism", Vector3(-3.0, 0, 21.4), Color(0.72, 0.74, 0.80), "RAMP"],
		["box", Vector3(1.0, 0, 21.8), Color(0.90, 0.30, 0.45), "CRATE"],
		["tall", Vector3(4.2, 0, 21.2), Color(0.36, 0.44, 0.72), "TOWER"]
	]

	for i in specs.size():
		var spec: Array = specs[i]
		var kind: String = str(spec[0])
		var at: Vector3 = spec[1]
		var color: Color = spec[2]
		var label: String = str(spec[3])
		_make_prop(kind, at, color, label, i)


func _make_prop(kind: String, at: Vector3, color: Color, label: String, index: int) -> Node3D:
	var visual: Node3D = PropCatalog.visual(kind)
	if visual == null or not (visual is MeshInstance3D):
		return null
	visual.name = "Mesh"
	var mesh: Mesh = (visual as MeshInstance3D).mesh

	var body: StaticBody3D = StaticBody3D.new()
	body.name = "%s_%d" % [kind.capitalize(), index]
	body.collision_layer = 1
	body.collision_mask = 0
	body.add_to_group(&"editor_prop")
	body.set_meta(&"editor_label", label)
	body.add_child(visual)

	var aabb: AABB = (visual as MeshInstance3D).transform * mesh.get_aabb()
	var box_shape: BoxShape3D = BoxShape3D.new()
	box_shape.size = aabb.size
	var collider: CollisionShape3D = CollisionShape3D.new()
	collider.name = "Collider"
	collider.shape = box_shape
	collider.position = aabb.position + aabb.size * 0.5
	body.add_child(collider)

	# Drop the prop so its lowest point sits on the floor, and remember the gap
	# between the node origin and the mesh bottom: dragging sets only the origin,
	# so without this every primitive ended up half buried on release.
	var floor_offset: float = -aabb.position.y
	body.set_meta(&"floor_offset", floor_offset)
	body.position = Vector3(at.x, at.y + floor_offset, at.z)
	props_root.add_child(body)
	return body


func spawn_item(kind: String, at: Vector3) -> Node3D:
	var made: Node3D = _spawn_item_local(kind, at)
	if made != null:
		Net.note_prop_added(made, kind)
	return made


func _spawn_item_local(kind: String, at: Vector3) -> Node3D:
	if props_root == null:
		props_root = Node3D.new()
		props_root.name = "Props"
		add_child(props_root)

	_prop_counter += 1
	var label: String = PropCatalog.label_for(kind)

	# Models pulled straight out of the demo level get a holder plus a dedicated
	# grab collider on the editor layer, so picking them never disturbs their own
	# gameplay collision.
	if PropCatalog.is_model(kind):
		var bounds: Dictionary = PropCatalog.bounds(kind)
		var center: Vector3 = bounds["center"]
		var radius: float = float(bounds["radius"])
		var path: String = ""
		for item in PropCatalog.ITEMS:
			if str(item["kind"]) == kind and item.has("model"):
				path = str(item["model"])
		return _spawn_model(path, label, at, Vector3(radius * 1.5, center.y * 2.0, radius * 1.5), center.y)

	if PropCatalog.is_mesh(kind):
		return _make_prop(kind, at, Color(0.8, 0.8, 0.84), label, _prop_counter)

	var color: Color = PropCatalog.COLORS.get(kind, Color(0.8, 0.8, 0.84))
	return _make_prop(kind, at, color, label, _prop_counter)


func _spawn_model(path: String, label: String, at: Vector3, size: Vector3, center_y: float) -> Node3D:
	var holder: Node3D = Node3D.new()
	holder.name = "Spawned_%d" % _prop_counter
	holder.position = Vector3(at.x, at.y, at.z)
	holder.add_to_group(&"editor_prop")
	holder.set_meta(&"editor_label", label)
	# The gizmo sits on the props origin, which is the floor for a spawned model.
	# Lift it to the middle of the model so the handles are not buried.
	holder.set_meta(&"editor_gizmo_offset", Vector3(0.0, center_y, 0.0))
	props_root.add_child(holder)

	var model: Node3D = load(path).instantiate()
	holder.add_child(model)

	var grab: StaticBody3D = StaticBody3D.new()
	grab.name = "Grab"
	grab.collision_layer = 8
	grab.collision_mask = 0
	grab.set_meta(&"editor_prop_root", holder)
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.position = Vector3(0, center_y, 0)
	grab.add_child(shape)
	# A spawned robot walks around inside the holder, so the pick collider has to
	# follow the model itself; otherwise it stays behind where the robot spawned
	# and the robot becomes unselectable as soon as it moves.
	if model is CollisionObject3D:
		model.add_child(grab)
		grab.position = Vector3(0, center_y, 0)
	else:
		holder.add_child(grab)
	return holder

func spawn_custom_model(model: Node3D, label: String, at: Vector3) -> Node3D:
	# Anything downloaded from the web arrives in its own units, so normalise it
	# to a couple of metres and sit it on the floor before wrapping it in the
	# same holder + grab collider the built-in props use.
	_prop_counter += 1
	var box: AABB = _model_aabb(model, Transform3D.IDENTITY)
	var extent: Vector3 = box.size
	var max_dim: float = maxf(extent.x, maxf(extent.y, extent.z))
	var target: float = 2.4
	var k: float = target / max_dim if max_dim > 0.001 else 1.0

	var holder: Node3D = Node3D.new()
	holder.name = "Spawned_%d" % _prop_counter
	holder.position = Vector3(at.x, 0.0, at.z)
	holder.add_to_group(&"editor_prop")
	holder.set_meta(&"editor_label", label)
	props_root.add_child(holder)

	model.scale = Vector3(k, k, k)
	var center: Vector3 = box.position + extent * 0.5
	model.position = Vector3(-center.x * k, -box.position.y * k, -center.z * k)
	holder.add_child(model)
	holder.set_meta(&"editor_gizmo_offset", Vector3(0.0, extent.y * k * 0.5, 0.0))

	var grab: StaticBody3D = StaticBody3D.new()
	grab.name = "Grab"
	grab.collision_layer = 8
	grab.collision_mask = 0
	grab.set_meta(&"editor_prop_root", holder)
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box_shape: BoxShape3D = BoxShape3D.new()
	box_shape.size = extent * k
	shape.shape = box_shape
	grab.add_child(shape)
	grab.position = Vector3(0.0, extent.y * k * 0.5, 0.0)
	holder.add_child(grab)

	# Downloaded GLBs frequently carry no collision at all, or only a stub on one
	# inner node. Rescan the assembled model and build real collision out of its
	# own meshes so the player and props actually hit it.
	_build_mesh_collision(model, holder, extent * k, extent.y * k * 0.5)
	return holder


func _build_mesh_collision(model: Node3D, holder: Node3D, fallback: Vector3, fallback_y: float) -> void:
	var solid: StaticBody3D = StaticBody3D.new()
	solid.name = "Solid"
	solid.collision_layer = 1
	solid.collision_mask = 0
	solid.set_meta(&"editor_prop_root", holder)
	holder.add_child(solid)
	var made: int = _add_mesh_shapes(model, Transform3D.IDENTITY, solid, 20)
	if made == 0:
		# Nothing usable in the mesh data: keep a box so the model is never
		# the one prop you can walk straight through.
		var cs: CollisionShape3D = CollisionShape3D.new()
		var bs: BoxShape3D = BoxShape3D.new()
		bs.size = fallback
		cs.shape = bs
		cs.position = Vector3(0.0, fallback_y, 0.0)
		solid.add_child(cs)


func _add_mesh_shapes(node: Node, xform: Transform3D, body: StaticBody3D, budget: int) -> int:
	var here: Transform3D = xform
	if node is Node3D:
		here = xform * (node as Node3D).transform
	var used: int = 0
	var mesh_node: MeshInstance3D = node as MeshInstance3D
	if mesh_node != null and budget > 0:
		used += _add_one_mesh_shapes(mesh_node.mesh, here, body, budget)
	for child in node.get_children():
		if used >= budget:
			break
		used += _add_mesh_shapes(child, here, body, budget - used)
	return used


func _add_one_mesh_shapes(mesh: Mesh, xform: Transform3D, body: StaticBody3D, budget: int) -> int:
	if mesh == null or budget <= 0:
		return 0
	var made: int = 0
	for surface in mesh.get_surface_count():
		if made >= budget:
			break
		var arr: Array = mesh.surface_get_arrays(surface)
		if arr.size() <= Mesh.ARRAY_VERTEX:
			continue
		var raw: Variant = arr[Mesh.ARRAY_VERTEX]
		if not (raw is PackedVector3Array):
			continue
		var src: PackedVector3Array = raw
		if src.size() < 4:
			continue
		# A hull only needs the silhouette: sampling keeps phones from choking on
		# a 200k-vertex download.
		var stride: int = maxi(1, ceili(float(src.size()) / 48.0))
		var points: PackedVector3Array = PackedVector3Array()
		var lo: Vector3 = Vector3.INF
		var hi: Vector3 = -Vector3.INF
		for i in range(0, src.size(), stride):
			var p: Vector3 = xform * src[i]
			points.append(p)
			lo = lo.min(p)
			hi = hi.max(p)
		if points.size() < 4:
			continue
		var span: Vector3 = hi - lo
		if span.x < 0.03 and span.y < 0.03 and span.z < 0.03:
			continue
		var hull: ConvexPolygonShape3D = ConvexPolygonShape3D.new()
		hull.points = points
		var cs: CollisionShape3D = CollisionShape3D.new()
		cs.shape = hull
		body.add_child(cs)
		made += 1
	return made


func _model_aabb(node: Node, xform: Transform3D) -> AABB:
	var box: AABB = AABB()
	var first: bool = true
	var here: Transform3D = xform
	if node is Node3D:
		here = xform * (node as Node3D).transform
	if node is MeshInstance3D:
		var mesh: Mesh = (node as MeshInstance3D).mesh
		if mesh != null:
			box = here * mesh.get_aabb()
			first = false
	for child in node.get_children():
		var sub: AABB = _model_aabb(child, here)
		if sub.size.length() < 0.001:
			continue
		box = sub if first else box.merge(sub)
		first = false
	return box


func _input(event: InputEvent) -> void:
	if event.is_action_pressed(&"quit"):
		quit.emit()
