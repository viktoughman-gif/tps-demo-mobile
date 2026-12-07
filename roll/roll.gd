extends Node3D

# "Roll Run": the ramp-derby mode. Everybody picks one object out of the basket,
# carries it to the lip of a short slope, lets it go, and waits to see whose object
# ends up furthest down the hill. Nothing is ever pushed: the objects only move
# because gravity pulls them down the slope, which is the whole point of the game.
#
# The player keeps full control the entire time (walk, look, jump); there is no
# scripted camera and no chase-cam. Hold FIRE to lift the object and aim it, drag to
# slide the drop spot left or right, release FIRE to let go.

signal quit

const PlayerScene: PackedScene = preload("res://player/player.tscn")
const PropCatalog: GDScript = preload("res://sandbox/prop_catalog.gd")
const Skins = preload("res://player/character_skins.gd")
const PLAYER_MODEL_SCENE: PackedScene = preload("res://player/model/player.glb")

# A quarter-pipe: the hill is the arc of a circle whose centre sits R = 6.5 m above the
# run-out, so the lip is vertical and the bottom meets the flat exactly. Nothing is
# straight any more: an object dropped at the lip falls, then the surface rotates it
# through 90 degrees of curvature and hands it to the run-out already spinning.
# The whole race fits in one view from the starting platform.
# The player stands on a bank that is one step above the ramp lip, so looking
# forward you actually see the hill instead of a flat horizon.
const TOP_Y: float = 12.5
# Everyone lines up on the flat top; the hill falls away from z = 0, so from just
# behind the edge you look straight down the whole course.
const SLOPE_START_Z: float = 0.0
# The table at the lip is tilted a hair, so a prop that lands dead flat still rolls on
# to the edge under nothing but gravity.
const TABLE_DROP: float = 0.0
# The tilt starts behind the release point, so a prop that bounces *backwards* still
# lands on a slope and rolls forward again instead of settling on a flat shelf.
const TABLE_BACK_Z: float = 0.0
# Release speed. "Drag to aim, release to drop" means the release is a throw, not a
# still drop: without a push, a prop released dead centre on a flat deck stays there
# forever, because gravity alone has no horizontal component to start it moving.
const THROW_SPEED: float = 4.2
const SLOPE_END_Z: float = 9.2
const SLOPE_DROP: float = 12.5
const RUN_END_Z: float = 62.0
const HALF_W: float = 5.4
const PLATFORM_Z: float = -18.0

const ROUNDS: int = 5
const AI_COUNT: int = 3
const DROP_HEIGHT: float = 14.0

const ITEMS: Array = ["sphere", "torus", "barrel", "gastank", "cargo", "crate", "container", "trolley"]

# mass, friction, bounce, damping. Damping is the "how far does it go" dial now that
# gravity is the only engine; friction decides whether a boxy thing gets going at all.
const TUNING: Dictionary = {
	"sphere": {"mass": 1.5, "friction": 0.42, "bounce": 0.72, "damping": 0.0},
	"torus": {"mass": 1.1, "friction": 0.22, "bounce": 0.66, "damping": 0.03},
	"barrel": {"mass": 2.4, "friction": 0.28, "bounce": 0.72, "damping": 0.02},
	"gastank": {"mass": 1.9, "friction": 0.20, "bounce": 0.68, "damping": 0.04},
	"cargo": {"mass": 2.2, "friction": 0.16, "bounce": 0.66, "damping": 0.02},
	"crate": {"mass": 1.6, "friction": 0.16, "bounce": 0.66, "damping": 0.02},
	"container": {"mass": 3.0, "friction": 0.13, "bounce": 0.62, "damping": 0.02},
	"trolley": {"mass": 2.4, "friction": 0.18, "bounce": 0.66, "damping": 0.03}
}

var player: CharacterBody3D = null
var input_sync: Node = null
var _rollers_root: Node3D = null
var _pov_cam: Camera3D = null
var _pip_layer: CanvasLayer = null
var _pov_rec: Dictionary = {}
var _shake: float = 0.0
var _remote: Dictionary = {}
var _roll_send_t: float = 0.0
var _shelf_root: Node3D = null
var _marker: Node3D = null
var _ghost: Node3D = null
var _ghost_kind: String = ""
var _drop_point: Vector3 = Vector3.ZERO
var _track_physics: PhysicsMaterial = null

var _round: int = 0
var _wins: int = 0
var _state: String = "select"
var _armed: int = 0
var _carousel: float = 0.0
var _swipe: float = 0.0
var _arrow_l: Button = null
var _arrow_r: Button = null
var _round_items: Array = []
const SET_SIZE: int = 5
var _ring_cache: Dictionary = {}
var _hud_t: float = 0.0
var _racers: Array = []
var _ai_picks: Array = []
var _end_delay: float = 0.0
var _restart_lock: float = 0.0
var _lift_held: bool = false
var _lift_body: StaticBody3D = null
var _lift_holder: Node3D = null
var _lift_paint: StandardMaterial3D = null
var _lift_label: Label3D = null

var _hud: CanvasLayer = null
var _round_label: Label = null
var _hint_label: Label = null
var _armed_label: Label = null
var _board_rows: Array = []
var _banner: Label = null


func _ready() -> void:

	add_to_group(&"roll_scene")
	var touch: Node = get_node_or_null("/root/TouchControls")
	if touch != null:
		touch.set(&"roll_ui", true)
		tree_exiting.connect(func(): touch.set(&"roll_ui", false))
	Settings.apply_graphics_settings(get_window(), _build_environment(), self)
	_build_lights()
	_build_track()
	_build_shelf()
	_build_racers()
	if not OS.has_environment("ROLL_NOHUD"):
		_build_hud()
	spawn_player()
	Net.register_stage(self)
	if Net.has_signal("roll_state"):
		Net.roll_state.connect(_on_remote_roll)
	_build_lift()
	_start_round()


# --- scene ---------------------------------------------------------------

func _build_environment() -> Environment:
	var world_env: WorldEnvironment = WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky: Sky = Sky.new()
	var sky_material: ProceduralSkyMaterial = ProceduralSkyMaterial.new()
	sky_material.sky_top_color = Color(0.20, 0.30, 0.46)
	sky_material.sky_horizon_color = Color(0.62, 0.66, 0.72)
	sky_material.ground_bottom_color = Color(0.10, 0.11, 0.13)
	sky_material.ground_horizon_color = Color(0.30, 0.32, 0.36)
	sky.sky_material = sky_material
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.95
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.glow_enabled = false
	env.ssao_enabled = false
	env.fog_enabled = false
	world_env.environment = env
	add_child(world_env)
	return env


func _build_lights() -> void:
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_energy = 1.15
	sun.light_color = Color(1.0, 0.96, 0.90)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 90.0
	sun.rotation_degrees = Vector3(-52, 8, 0)
	add_child(sun)

	var fill: DirectionalLight3D = DirectionalLight3D.new()
	fill.name = "Fill"
	fill.light_energy = 0.55
	fill.light_color = Color(0.62, 0.72, 0.95)
	fill.shadow_enabled = false
	fill.rotation_degrees = Vector3(-14, 176, 0)
	add_child(fill)


func _track_material(color: Color, rough: float) -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = rough
	material.metallic = 0.05
	return material


func _make_slab(size: Vector3, at: Vector3, rot: Vector3, color: Color) -> StaticBody3D:
	var body: StaticBody3D = StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	# Godot's default surface friction is 1.0, which brakes anything that lands on it;
	# the track is ice on purpose, only the props' own tuning decides the distance.
	if _track_physics == null:
		_track_physics = PhysicsMaterial.new()
		# A 0.08 deck is ice: a sphere slid down the ramp without ever turning, which
	# reads as a fake roll. Real rolling needs grip; the slope's height is now the
	# thing that decides distance, not the lack of friction.
	_track_physics.friction = 0.48
	# Dead surfaces were the other half of "why doesn't it bounce": the deck had bounce
	# 0, so every landing was a flat slap no matter what the prop's own elasticity was.
	_track_physics.bounce = 0.88
	_track_physics.bounce = 0.0
	body.physics_material_override = _track_physics
	body.position = at
	body.rotation = rot

	var visual: MeshInstance3D = MeshInstance3D.new()
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	visual.mesh = mesh
	visual.material_override = _track_material(color, 0.85)
	# 22 arc chords + rails = 66 new casters; on the phone shadow atlas that turned the
	# whole course into one black sheet, so the track is lit only.
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(visual)

	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	add_child(body)
	return body


func _surface_y(z: float) -> float:
	# Height of the running surface: plateau, then a short flat table, then the arc,
	# then the run. The table matters: a prop dropped straight onto a 70-degree arc
	# just skids down it, whatever its bounce, because the contact normal points
	# downhill. On flat ground the same prop clears the surface and the bounce reads.
	if z <= TABLE_BACK_Z:
		return TOP_Y
	var r: float = SLOPE_END_Z - SLOPE_START_Z
	if z >= SLOPE_END_Z:
		return 0.0
	var t: float = 1.0 - (z - SLOPE_START_Z) / r
	var start: float = TOP_Y - TABLE_DROP
	# Dropping start over SLOPE_END_Z of horizontal means an ellipse, not a circle:
	# steep where it matters (the lip) and still curving out at the bottom.
	return start - start * sqrt(maxf(0.0, 1.0 - t * t))


func _build_track() -> void:
	var r: float = SLOPE_END_Z - SLOPE_START_Z
	# One continuous surface built from the same arc. Twenty-two separate slabs used
	# to leave a small step at every joint, and each step took a bite out of the
	# rolling energy - the object slowed on the hill like it was ploughing sand,
	# which is exactly what reads as "no weight".
	_build_arc_deck(r)

	# The arc deck runs 0.8 m past the lip; the flat slab starts where it ends, or two
	# coplanar surfaces fight over every pixel and the seam flickers.
	var deck_end: float = r + 0.8
	var run_len: float = RUN_END_Z - deck_end
	_make_slab(Vector3(HALF_W * 2.0, 0.8, run_len), Vector3(0.0, -0.4, deck_end + run_len * 0.5), Vector3.ZERO, Color(0.29, 0.31, 0.37))
	_build_side_wall(1.0)
	_build_side_wall(-1.0)
	_build_end_barrier()
	_build_bumpers()

	# Ground below and around the track, so the sides never read as empty void.
	var ground: StaticBody3D = StaticBody3D.new()
	ground.collision_layer = 1
	ground.collision_mask = 0
	ground.position = Vector3(0.0, -1.4, r + 30.0)
	var ground_visual: MeshInstance3D = MeshInstance3D.new()
	var ground_mesh: PlaneMesh = PlaneMesh.new()
	ground_mesh.size = Vector2(600.0, 500.0)
	ground_visual.mesh = ground_mesh
	ground_visual.material_override = _track_material(Color(0.13, 0.15, 0.18), 0.95)
	ground.add_child(ground_visual)
	# Scenery only, deliberately without collision: as a solid floor 1.4 m *below* the
	# deck it caught anything that left the track and left the player stranded underneath
	# with no way back up. Anything that falls now drops through it and is recovered.
	add_child(ground)

	# The flat bank at the very top, behind where everyone lines up.
	var plat_len: float = -PLATFORM_Z
	_make_slab(Vector3(HALF_W * 2.0, 0.8, plat_len), Vector3(0.0, TOP_Y - 0.4, PLATFORM_Z + plat_len * 0.5), Vector3.ZERO, Color(0.30, 0.32, 0.38))


	_build_marks()


func _build_arc_deck(r: float) -> void:
	var steps: int = 64
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var prev_l: Vector3 = Vector3.ZERO
	var prev_r: Vector3 = Vector3.ZERO
	var z_end: float = r + 0.8
	# Starts at the back of the tilted table, not at 0: the platform slab now ends at
	# TABLE_BACK_Z and everything from there down is this mesh, so there is no crack
	# between the bank and the hill for the player to drop through.
	var z_start: float = TABLE_BACK_Z
	for i in steps + 1:
		var z: float = z_start + (z_end - z_start) * float(i) / float(steps)
		var y: float = _surface_y(z)
		var left: Vector3 = Vector3(-HALF_W, y, z)
		var right: Vector3 = Vector3(HALF_W, y, z)
		if i > 0:
			st.add_vertex(prev_l)
			st.add_vertex(prev_r)
			st.add_vertex(left)
			st.add_vertex(prev_r)
			st.add_vertex(right)
			st.add_vertex(left)
		prev_l = left
		prev_r = right
	st.generate_normals()
	var mesh: ArrayMesh = st.commit()
	var visual: MeshInstance3D = MeshInstance3D.new()
	visual.mesh = mesh
	var mat: StandardMaterial3D = _track_material(Color(0.42, 0.45, 0.52), 0.85)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	visual.material_override = mat
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(visual)

	var body: StaticBody3D = StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	body.physics_material_override = _track_physics if _track_physics != null else PhysicsMaterial.new()
	# Solid wedges, not one two-sided surface. A concave triangle surface has no
	# thickness: a prop arriving at 25 m/s crossed it between two frames and kept going
	# through the floor. Twenty closed wedges are cheap and cannot be tunnelled.
	var wedges: int = 20
	var from_z: float = TABLE_BACK_Z
	var to_z: float = r + 0.8
	for i in wedges:
		var za: float = from_z + (to_z - from_z) * float(i) / float(wedges)
		var zb: float = from_z + (to_z - from_z) * float(i + 1) / float(wedges)
		var ya: float = _surface_y(za)
		var yb: float = _surface_y(zb)
		var pts: PackedVector3Array = PackedVector3Array([
			Vector3(-HALF_W, ya, za), Vector3(HALF_W, ya, za),
			Vector3(-HALF_W, yb, zb), Vector3(HALF_W, yb, zb),
			Vector3(-HALF_W, ya - 1.5, za), Vector3(HALF_W, ya - 1.5, za),
			Vector3(-HALF_W, yb - 1.5, zb), Vector3(HALF_W, yb - 1.5, zb)
		])
		var shape: CollisionShape3D = CollisionShape3D.new()
		var convex: ConvexPolygonShape3D = ConvexPolygonShape3D.new()
		convex.set_points(pts)
		shape.shape = convex
		body.add_child(shape)
	add_child(body)


func _build_side_wall(side: float) -> void:
	# The coping used to be 24 thin boxes per side, each overlapping the deck and the
	# next box. Standing next to that stack cost 38 ms of physics per frame - the
	# solver spent it all pushing the capsule out of two coplanar colliders at once.
	# One continuous triangle strip per side does the same job with one body, and the
	# contact is a single, well-defined plane.
	# A wall only 0 m thick sat exactly on the deck's edge plane, so the slab's side face
	# and the wall quad were the same pixels and flickered at the bottom half. Giving it
	# real thickness puts the deck edge *inside* the wall, hidden by the near face.
	var x_in: float = side * (HALF_W - 0.12)
	var x_out: float = side * (HALF_W + 0.12)
	var zs: Array = []
	var z: float = PLATFORM_Z
	while z <= RUN_END_Z + 0.5:
		zs.append(z)
		z += 0.6
	var n: int = zs.size()
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in n - 1:
		var z0: float = float(zs[i])
		var z1: float = float(zs[i + 1])
		# Inner face (towards the track), then the cap, then the outer face.
		var i0: float = _surface_y(z0) - 1.45
		var i1: float = _surface_y(z1) - 1.45
		var t0: float = _surface_y(z0) + 3.40
		var t1: float = _surface_y(z1) + 3.40
		for pair in [[x_in, x_in], [x_in, x_out], [x_out, x_out]]:
			var xa: float = float(pair[0])
			var xb: float = float(pair[1])
			if xa == xb:
				# vertical face: bottom to top on one plane
				st.add_vertex(Vector3(xa, i0, z0))
				st.add_vertex(Vector3(xa, i1, z1))
				st.add_vertex(Vector3(xa, t0, z0))
				st.add_vertex(Vector3(xa, i1, z1))
				st.add_vertex(Vector3(xa, t1, z1))
				st.add_vertex(Vector3(xa, t0, z0))
			else:
				# horizontal cap between the two faces
				st.add_vertex(Vector3(xa, t0, z0))
				st.add_vertex(Vector3(xb, t1, z1))
				st.add_vertex(Vector3(xa, t1, z1))
				st.add_vertex(Vector3(xa, t0, z0))
				st.add_vertex(Vector3(xb, t0, z0))
				st.add_vertex(Vector3(xb, t1, z1))
	st.generate_normals()
	var mesh: ArrayMesh = st.commit()
	var visual: MeshInstance3D = MeshInstance3D.new()
	visual.mesh = mesh
	var wall_mat: StandardMaterial3D = _track_material(Color(0.62, 0.65, 0.72), 0.8)
	# One strip, two faces: even with the winding fixed, a grazing view must not be
	# able to look straight through it into the sky.
	wall_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	visual.material_override = wall_mat
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(visual)

	var body: StaticBody3D = StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	body.physics_material_override = _track_physics
	# One closed box for the whole side, straight and taller than any bounce. A concave
	# triangle strip is a zero-volume surface: at 20 m/s a prop passed through it and
	# ended up off the course, and the solver has to guess which side it is on.
	var shape: CollisionShape3D = CollisionShape3D.new()
	var slab: BoxShape3D = BoxShape3D.new()
	slab.size = Vector3(0.30, TOP_Y + 5.0, RUN_END_Z + 0.6 - PLATFORM_Z)
	shape.shape = slab
	shape.position = Vector3(side * (HALF_W + 0.03), TOP_Y * 0.5 - 1.5, (RUN_END_Z + 0.6 + PLATFORM_Z) * 0.5)
	body.add_child(shape)
	add_child(body)


func _build_end_barrier() -> void:
	# A back stop at the finish. Without one the flat run simply ends and the prop
	# rolls off the edge into the field below, so the race finished with the thing
	# falling out of view. Bouncy, so a fast prop slaps it and comes back into frame.
	var body: StaticBody3D = StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	body.position = Vector3(0.0, 0.55, RUN_END_Z + 0.15)
	var physics: PhysicsMaterial = PhysicsMaterial.new()
	physics.friction = 0.35
	physics.bounce = 0.55
	body.physics_material_override = physics
	var visual: MeshInstance3D = MeshInstance3D.new()
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = Vector3(HALF_W * 2.0 + 0.24, 4.0, 0.3)
	visual.mesh = mesh
	visual.material_override = _track_material(Color(0.72, 0.74, 0.80), 0.8)
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(visual)
	# A hazard stripe at the base so the stop reads as a stop from a distance.
	var stripe: MeshInstance3D = MeshInstance3D.new()
	var stripe_mesh: BoxMesh = BoxMesh.new()
	stripe_mesh.size = Vector3(HALF_W * 2.0 + 0.26, 0.3, 0.32)
	stripe.mesh = stripe_mesh
	stripe.material_override = _track_material(Color(0.95, 0.52, 0.16), 0.7)
	stripe.position = Vector3(0.0, -1.6, 0.0)
	stripe.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(stripe)
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = Vector3(HALF_W * 2.0 + 0.24, 4.0, 0.3)
	shape.shape = box
	body.add_child(shape)
	add_child(body)


func _build_bumpers() -> void:
	# Traffic cones down the run. A wide empty lane rolls the prop in a straight line
	# and nothing ever happens; these give it something to ricochet off, and the
	# staggered spacing keeps it from being a slalom you can learn once.
	var spots: Array = [
		[15.0, -2.9], [19.5, 2.7], [24.0, 3.1], [28.5, -3.0],
		[33.0, 2.8], [37.5, -2.6], [41.0, 3.2], [45.5, -2.4],
		[50.0, 2.9], [54.5, -3.1], [59.0, 2.2]
	]
	var cone_mat: StandardMaterial3D = _track_material(Color(0.95, 0.42, 0.12), 0.7)
	for spot in spots:
		var z: float = float(spot[0])
		var x: float = float(spot[1])
		var body: StaticBody3D = StaticBody3D.new()
		body.collision_layer = 1
		body.collision_mask = 0
		body.position = Vector3(x, 0.40, z)
		var physics: PhysicsMaterial = PhysicsMaterial.new()
		physics.friction = 0.05
		physics.bounce = 0.45
		body.physics_material_override = physics
		var visual: MeshInstance3D = MeshInstance3D.new()
		var mesh: CylinderMesh = CylinderMesh.new()
		mesh.top_radius = 0.07
		mesh.bottom_radius = 0.34
		mesh.height = 0.9
		visual.mesh = mesh
		visual.material_override = cone_mat
		visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		body.add_child(visual)
		var shape: CollisionShape3D = CollisionShape3D.new()
		# A round bumper, not a box: a cylinder edge catches the prop head-on and eats
		# every m/s it arrived with, which reads as "it hit a wall and died". A sphere
		# deflects it sideways and keeps the run going.
		var dome: SphereShape3D = SphereShape3D.new()
		dome.radius = 0.32
		shape.shape = dome
		body.add_child(shape)
		add_child(body)


func _build_marks() -> void:
	var z: float = 8.0
	while z <= RUN_END_Z - 8.0:
		var stripe: MeshInstance3D = MeshInstance3D.new()
		var mesh: BoxMesh = BoxMesh.new()
		mesh.size = Vector3(HALF_W * 2.0, 0.02, 0.26)
		stripe.mesh = mesh
		stripe.material_override = _track_material(Color(0.92, 0.93, 0.96), 0.7)
		stripe.position = Vector3(0.0, 0.02, z)
		add_child(stripe)

		var label: Label3D = Label3D.new()
		label.text = "%d m" % int(z)
		label.font_size = 56
		label.pixel_size = 0.0045
		label.modulate = Color(0.96, 0.96, 1.0)
		label.outline_size = 8
		label.position = Vector3(-HALF_W + 1.8, 1.4, z)
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		add_child(label)
		z += 10.0


# --- basket --------------------------------------------------------------

func _item_label(kind: String) -> String:
	var text: String = PropCatalog.label_for(kind)
	return text if text != "" else kind.to_upper()


func _make_item_visual(kind: String) -> Node3D:
	# One normalised instance of a catalog prop, recentred so the body origin sits
	# inside the object and every item reads at the same size.
	var node: Node3D = PropCatalog.visual(kind)
	var bounds: Dictionary = PropCatalog.bounds(kind)
	var center: Vector3 = bounds["center"]
	var radius: float = float(bounds["radius"])
	# Every prop normalised to the same 0.95 m radius. At 0.55 they were knee-high next
	# to a 12.5 m hill: a marble rolling down a mountain reads as weightless however
	# correct the maths is, and four of them never touched each other on a 10.8 m deck.
	var k: float = 0.95 / radius if radius > 0.001 else 1.0
	var holder: Node3D = Node3D.new()
	holder.scale = Vector3(k, k, k)
	if node != null:
		holder.add_child(node)
		node.position = -center
		_strip_physics(node)
		_strip_extras(node)
		_no_shadow(node)
	return holder


func _strip_extras(node: Node) -> void:
	# A display copy is lit and shaded, never simulated. The robot model alone ships an
	# OmniLight3D and nine particle systems: the light re-shades every pixel within its
	# radius (so the framerate collapses exactly when a prop fills the screen) and the
	# particles keep emitting for nothing. Drop all of it from the visual copy.
	for child in node.get_children():
		if child is Light3D or child is GPUParticles3D or child is CPUParticles3D \
				or child is AudioStreamPlayer3D or child is AnimationPlayer:
			child.queue_free()
			continue
		_strip_extras(child)


func _no_shadow(node: Node) -> void:
	# Every prop here is a shadow caster that slides across the shadow atlas while it
	# rolls, which forces the whole atlas to be rebuilt frame after frame. On a phone
	# that alone eats the frame budget the moment something starts moving, so the
	# slope's props are lit only, never shadow casting.
	if node is GeometryInstance3D:
		(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for child in node.get_children():
		_no_shadow(child)


func _strip_physics(node: Node) -> void:
	# The robot scene ships its own physics: three free debris RigidBody3D parts under
	# Death, an Area3D sensor and a collision shape. They come along with the model and
	# keep solving contacts next to the player every frame, which is exactly the stutter
	# felt while standing near the CPU racers. Only the meshes are needed here.
	for child in node.get_children():
		if child is RigidBody3D:
			var rb: RigidBody3D = child as RigidBody3D
			rb.freeze = true
			rb.collision_layer = 0
			rb.collision_mask = 0
		elif child is CollisionObject3D:
			var co: CollisionObject3D = child as CollisionObject3D
			co.collision_layer = 0
			co.collision_mask = 0
		if child is CollisionShape3D:
			(child as CollisionShape3D).disabled = true
		_strip_physics(child)


func _true_shapes(kind: String) -> Array:
	# Collision taken from the object itself instead of a guessed box or cylinder:
	# every mesh of the prop is turned into a convex shape in its own place on the
	# model, so a barrel collides like a barrel and a trolley like a trolley.
	if kind == "torus":
		# A convex hull of a ring closes the hole and turns it into a disc, so the one
		# prop that is supposed to wobble like a tyre would glide like a plate. A ring
		# of overlapping spheres keeps the hole and the tube, so it rocks on its rim.
		var ring_vis: Node3D = _make_item_visual(kind)
		var ring_bb: AABB = _walk_aabb(ring_vis, Transform3D.IDENTITY)
		var outer: float = maxf(ring_bb.size.x, ring_bb.size.z) * 0.5
		var tube: float = maxf(ring_bb.size.y * 0.5, 0.05)
		var ring_r: float = maxf(outer - tube, tube * 0.85)
		var ring_out: Array = []
		var ring_n: int = 14
		for i in ring_n:
			var ang: float = TAU * float(i) / float(ring_n)
			var ball_shape: SphereShape3D = SphereShape3D.new()
			ball_shape.radius = tube * 0.98
			var at: Vector3 = Vector3(cos(ang) * ring_r, 0.0, sin(ang) * ring_r)
			ring_out.append([Transform3D(Basis.IDENTITY, at), ball_shape])
		return ring_out
	if kind == "sphere":
		# The ball keeps a real spherical surface: its mesh hull rests on a facet and
		# dies 13 m down. Radius is the authored one, in metres of the normalised
		# model - measuring it back out of the scaled visual gave a marble.
		var sp: SphereShape3D = SphereShape3D.new()
		sp.radius = 0.95
		return [[Transform3D(), sp]]
	var visual: Node3D = _make_item_visual(kind)
	var out: Array = []
	_walk_shapes(visual, Transform3D(), out)
	if out.is_empty():
		out.append([Transform3D(), _make_shape(kind)])
	return out


func _walk_shapes(node: Node3D, xf: Transform3D, out: Array) -> void:
	var here: Transform3D = xf * node.transform
	for child in node.get_children():
		if child is MeshInstance3D:
			var mi: MeshInstance3D = child as MeshInstance3D
			if mi.mesh == null:
				continue
			var shape: Shape3D = null
			if mi.mesh is ArrayMesh:
				shape = (mi.mesh as ArrayMesh).create_convex_shape(false, true)
			elif mi.mesh is PrimitiveMesh:
				shape = (mi.mesh as PrimitiveMesh).create_convex_shape()
			if shape != null:
				out.append([here * mi.transform, shape])
		elif child is Node3D:
			_walk_shapes(child as Node3D, here, out)


func _make_shape(kind: String) -> Shape3D:
	if kind == "sphere" or kind == "torus":
		var sphere: SphereShape3D = SphereShape3D.new()
		sphere.radius = 0.47
		return sphere
	if kind == "barrel" or kind == "gastank":
		var tube: CylinderShape3D = CylinderShape3D.new()
		tube.radius = 0.38
		tube.height = 0.92
		return tube
	var box: BoxShape3D = BoxShape3D.new()
	box.size = Vector3(0.92, 0.80, 0.92)
	return box

func _shape_rotation(kind: String) -> Vector3:
	# Tubes lie down so they roll instead of standing on their end.
	if kind == "barrel" or kind == "gastank":
		return Vector3(0, 0, 90)
	return Vector3.ZERO


func _build_shelf() -> void:
	_shelf_root = Node3D.new()
	_shelf_root.name = "Basket"
	add_child(_shelf_root)

	var x: float = -4.55
	var card_tex: ImageTexture = _card_texture()
	for kind in ITEMS:
		var id: String = str(kind)
		var holder: Node3D = Node3D.new()
		holder.name = id
		holder.position = Vector3(x, TOP_Y + 1.55, -2.1)
		_shelf_root.add_child(holder)

		# Cards floating over the deck, not props standing on it. Five barrels in a row
		# were a wall you had to walk around, and the thing you were choosing sat behind
		# the lip where nobody could read it. Now it is a plate in the air with the prop
		# floating over it, at eye height.
		var card: MeshInstance3D = MeshInstance3D.new()
		var quad: QuadMesh = QuadMesh.new()
		quad.size = Vector2(1.52, 1.90)
		card.mesh = quad
		var card_mat: StandardMaterial3D = StandardMaterial3D.new()
		card_mat.albedo_texture = card_tex
		card_mat.albedo_color = Color(1, 1, 1, 1)
		card_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		card_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		card_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		card.material_override = card_mat
		holder.add_child(card)
		holder.set_meta(&"card_mat", card_mat)

		var visual: Node3D = _make_item_visual(id)
		visual.scale = Vector3(0.50, 0.50, 0.50)
		visual.position = Vector3(0.0, 0.34, 0.10)
		holder.add_child(visual)
		var vb: AABB = _walk_aabb(visual, Transform3D.IDENTITY)
		_ring_cache[id] = clampf(maxf(vb.size.x, vb.size.z) * 0.5 + 0.06, 0.18, 0.50)

		var name_tag: Label3D = Label3D.new()
		name_tag.name = "Name"
		name_tag.text = _item_label(id)
		name_tag.font_size = 40
		name_tag.pixel_size = 0.0036
		name_tag.modulate = Color(1, 1, 1, 1)
		name_tag.outline_size = 18
		name_tag.outline_modulate = Color(0.02, 0.03, 0.06, 1.0)
		name_tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		name_tag.no_depth_test = true
		name_tag.position = Vector3(0, -0.62, 0.09)
		holder.add_child(name_tag)
		x += 1.3

	_marker = MeshInstance3D.new()
	_marker.name = "Armed"
	var ring_mesh: TorusMesh = TorusMesh.new()
	# Unit ring; _place_marker() scales it to the selected prop so it circles the
	# object instead of slicing through it.
	ring_mesh.inner_radius = 1.00
	ring_mesh.outer_radius = 1.16
	ring_mesh.rings = 32
	ring_mesh.ring_segments = 8
	_marker.mesh = ring_mesh
	var marker_mat: StandardMaterial3D = StandardMaterial3D.new()
	marker_mat.albedo_color = Color(0.98, 0.62, 0.20)
	marker_mat.emission_enabled = true
	marker_mat.emission = Color(0.98, 0.62, 0.20)
	marker_mat.emission_energy_multiplier = 2.0
	marker_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_marker.material_override = marker_mat
	_shelf_root.add_child(_marker)
	_round_items = ITEMS.duplicate()
	_apply_item_set()
	_place_marker()


func _apply_item_set() -> void:
	# Only SET_SIZE props stand on the deck, re-spaced around the middle; the rest keep
	# their holders but are switched off, collision included, so a hidden prop is not
	# an invisible wall.
	var n: int = _round_items.size()
	for kind in ITEMS:
		var holder: Node3D = _shelf_root.get_node_or_null(str(kind)) as Node3D
		if holder == null:
			continue
		var slot: int = _round_items.find(str(kind))
		holder.visible = slot >= 0
	if _armed >= n:
		_armed = 0
	_update_cards()


func _update_cards() -> void:
	# A gallery strip, not five panels nailed in the air: the current card sits in the
	# middle and its neighbours peek in from either side. Moving between cards is a
	# slide, so browsing reads as scrolling a shelf instead of teleporting.
	if _shelf_root == null:
		return
	# Cards sit on a shallow arc in front of the player, and the one at the centre is
	# magnified while its neighbours shrink away - the dock behaviour, not a row of
	# panels standing in the air.
	var radius: float = 4.6
	var spread: float = 0.34
	var centre: Vector3 = Vector3(0.0, TOP_Y + 1.95, -3.2)
	for kind in ITEMS:
		var holder: Node3D = _shelf_root.get_node_or_null(str(kind)) as Node3D
		if holder == null or not holder.visible:
			continue
		var slot: int = _round_items.find(str(kind))
		var d: float = float(slot) - _carousel
		var ang: float = d * spread
		holder.position = centre + Vector3(radius * sin(ang), 0.0, radius * cos(ang))
		# Magnification follows distance from the centre, so the card grows as it slides
		# in rather than switching size at the end of the slide.
		var sc: float = 1.0 / (1.0 + 0.52 * absf(d))
		holder.scale = Vector3(sc, sc, sc)
		# The whole card turns to face the camera, plate, model and label together. With
		# only the plate billboarded, the plate rotated on its own and covered the prop
		# standing in front of it - which is why models disappeared mid-slide.
		var cam: Camera3D = get_viewport().get_camera_3d()
		if cam != null:
			var to_cam: Vector3 = cam.global_position - holder.position
			holder.rotation = Vector3(0.0, atan2(to_cam.x, to_cam.z), 0.0)
		holder.visible = absf(d) <= 2.35
		var mat: StandardMaterial3D = holder.get_meta(&"card_mat", null) as StandardMaterial3D
		if mat != null:
			mat.albedo_color = Color(1, 1, 1, clampf(1.0 - 0.38 * absf(d), 0.12, 1.0))


func _rotate_items() -> void:
	# A different set every round: the basket used to hold the same eight props from
	# round one to round five, so every round was the same question with the same answer.
	_round_items = []
	var shift: int = maxi(0, _round - 1) * 3
	for k in SET_SIZE:
		_round_items.append(str(ITEMS[(shift + k) % ITEMS.size()]))
	_apply_item_set()


func _place_marker() -> void:
	if _marker == null:
		return
	var kind: String = _armed_kind()
	# Fit the hoop to the prop's own footprint: a fixed size either slices through
	# a wide prop or floats way outside a thin one.
	var radius: float = _ring_radius(kind)
	var k: float = radius / 1.08
	_marker.scale = Vector3(k, k, k)
	# Waist height of the prop, not the deck: a hoop around it, not a puddle under it.
	var holder: Node3D = _shelf_root.get_node_or_null(kind) as Node3D if _shelf_root != null else null
	var at: Vector3 = holder.position if holder != null else Vector3(0.0, TOP_Y + 1.55, -2.1)
	_marker.position = at


func _ring_radius(kind: String) -> float:
	if _ring_cache.has(kind):
		return float(_ring_cache[kind])
	var bounds: Dictionary = PropCatalog.bounds(kind)
	return clampf(float(bounds.get("radius", 0.8)) * 0.72 + 0.06, 0.34, 0.95)


func _walk_aabb(node: Node, xf: Transform3D) -> AABB:
	var here: Transform3D = xf
	if node is Node3D:
		here = xf * (node as Node3D).transform
	var box: AABB = AABB()
	var first: bool = true
	if node is MeshInstance3D:
		var mesh: Mesh = (node as MeshInstance3D).mesh
		if mesh != null:
			box = here * mesh.get_aabb()
			first = false
	for child in node.get_children():
		var sub: AABB = _walk_aabb(child, here)
		if sub.size.length() < 0.001:
			continue
		box = sub if first else box.merge(sub)
		first = false
	return box


func _build_racers() -> void:
	# Three opponents stand on the platform behind the basket: the demo's own little
	# robot, frozen in its bind pose, no controller and no animation.
	# Evenly spaced on the back of the platform, all facing the ramp: three
	# opponents in a line read as a field, not as a couple of stragglers.
	# The platform behind the lip is *behind* the chase camera (it sits at z≈-5.7
	# while these stood at -6.2), so the field was invisible. They now line the left
	# coping along the run, facing down the slope, where the player can actually see
	# them and where they never sit in the ball's way.
	for i in AI_COUNT:
		var holder: Node3D = Node3D.new()
		holder.name = "Opponent%d" % (i + 1)
		holder.position = Vector3((float(i) - 1.0) * 3.9, TOP_Y, -0.7)
		# Back on the platform where they read as the field, in one even row on the
		# lip, all facing down the ramp.
		holder.rotation_degrees = Vector3.ZERO
		holder.set_meta(&"base_y", TOP_Y)
		add_child(holder)
		var robot: Node3D = PLAYER_MODEL_SCENE.instantiate() as Node3D
		if robot != null:
			robot.set_script(null)
			robot.process_mode = Node.PROCESS_MODE_DISABLED
			holder.add_child(robot)
			# Same body as the player: the field should read as one species.
			Skins.apply_to_model(robot)
		var tag: Label3D = Label3D.new()
		tag.text = "CPU %d" % (i + 1)
		tag.font_size = 48
		tag.pixel_size = 0.0052
		tag.modulate = Color(1.0, 0.72, 0.35)
		tag.outline_size = 14
		tag.outline_modulate = Color(0.05, 0.04, 0.04, 0.95)
		# Without billboard the tag shows its back to the chase camera and reads
		# mirrored, which is why CRATE/CPU came out backwards in the last pass.
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.no_depth_test = true
		tag.position = Vector3(0, 2.45, 0)
		holder.add_child(tag)

	_rollers_root = Node3D.new()
	_rollers_root.name = "Rollers"
	add_child(_rollers_root)


func spawn_player() -> void:
	player = PlayerScene.instantiate()
	player.name = "player"
	player.player_id = Net.local_id
	player.transform = Transform3D(Basis.IDENTITY, Vector3(0.0, TOP_Y + 0.4, -3.4))
	add_child(player)
	Net.register_player(player)
	input_sync = player.get_node_or_null("InputSynchronizer")
	if input_sync != null:
		input_sync.roll_mode = true


# --- hud -----------------------------------------------------------------

var _pip_on: bool = false


func _make_arrow(text: String, dir: int, root: Control) -> Button:
	var button: Button = Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	button.offset_left = -150.0 + (300.0 if dir > 0 else 0.0)
	button.offset_right = button.offset_left + 84.0
	button.offset_top = -300.0
	button.offset_bottom = -216.0
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.07, 0.11, 0.9)
	style.border_color = Color(0.98, 0.62, 0.22, 0.95)
	style.set_border_width_all(3)
	style.set_corner_radius_all(26)
	button.add_theme_stylebox_override("normal", style)
	var style_hover: StyleBoxFlat = style.duplicate()
	style_hover.bg_color = Color(0.12, 0.16, 0.24, 0.95)
	button.add_theme_stylebox_override("hover", style_hover)
	button.add_theme_stylebox_override("pressed", style_hover)
	button.add_theme_font_size_override("font_size", 44)
	button.add_theme_color_override("font_color", Color(1, 1, 1))
	button.pressed.connect(_cycle_step.bind(dir))
	root.add_child(button)
	return button


func _build_pip() -> void:
	# A second camera in the corner: the race stays on the main view, the small view
	# is what the object itself sees on the way down.
	_pip_layer = CanvasLayer.new()
	_pip_layer.layer = 40
	add_child(_pip_layer)

	var vp: SubViewport = SubViewport.new()
	vp.size = Vector2i(352, 216)
	vp.own_world_3d = false
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	var cam: Camera3D = Camera3D.new()
	cam.fov = 82.0
	cam.near = 0.05
	cam.far = 260.0
	vp.add_child(cam)
	_pov_cam = cam

	var box: SubViewportContainer = SubViewportContainer.new()
	box.stretch = true
	box.anchor_left = 1.0
	box.anchor_right = 1.0
	box.anchor_top = 0.0
	box.anchor_bottom = 0.0
	box.offset_left = -372.0
	box.offset_right = -20.0
	box.offset_top = 96.0
	box.offset_bottom = 236.0
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(vp)
	_pip_layer.add_child(box)


var _pov_pos: Vector3 = Vector3.ZERO
var _pov_dir: Vector3 = Vector3(0.0, 0.0, 1.0)
var _pov_seeded: bool = false


func _update_pov(delta: float) -> void:
	if _pov_cam == null or _pov_rec.is_empty():
		return
	var body: RigidBody3D = _pov_rec.get("body", null) as RigidBody3D
	if body == null or not is_instance_valid(body):
		return
	var v: Vector3 = body.linear_velocity
	var dir: Vector3 = v.normalized() if v.length() > 1.2 else Vector3(0.0, -0.35, 1.0).normalized()
	# Camera sits just above the prop's centre and looks where it is going: rigging the
	# lens to the rigid body itself would spin the picture a full turn per metre.
	var eye: Vector3 = body.global_position + Vector3.UP * 0.42 - dir * 0.7
	if not _pov_seeded:
		_pov_seeded = true
		_pov_pos = eye
		_pov_dir = dir
	# A rigid body's centre twitches every time it crosses a facet, and a lens welded
	# to it inherits the whole of that. Both the eye and the aim are low-passed,
	# the aim more slowly than the eye, which is what keeps the picture readable.
	_pov_pos = _pov_pos.lerp(eye, 1.0 - exp(-14.0 * delta))
	_pov_dir = _pov_dir.lerp(dir, 1.0 - exp(-7.0 * delta))
	if _pov_dir.length() < 0.01:
		_pov_dir = dir
	_pov_dir = _pov_dir.normalized()
	# Impact shake on the picture the player is watching the prop through. Decays in
	# about a fifth of a second so a fast bounce does not leave the lens wobbling.
	var shake: Vector3 = Vector3.ZERO
	if _shake > 0.0005:
		shake = Vector3(
			randf_range(-_shake, _shake),
			randf_range(-_shake, _shake),
			randf_range(-_shake, _shake))
		_shake *= exp(-11.0 * delta)
	_pov_cam.global_position = _pov_pos + shake
	_pov_cam.look_at(_pov_pos + shake + _pov_dir * 6.0, Vector3.UP)


func _build_hud() -> void:
	_hud = CanvasLayer.new()
	_hud.layer = 30
	add_child(_hud)
	var root: Control = Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(root)

	_round_label = Label.new()
	_round_label.add_theme_font_size_override("font_size", 34)
	_round_label.add_theme_color_override("font_color", Color(1, 1, 1))
	_round_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	_round_label.add_theme_constant_override("shadow_offset_x", 2)
	_round_label.add_theme_constant_override("shadow_offset_y", 2)
	_round_label.add_theme_constant_override("outline_size", 7)
	_round_label.add_theme_color_override("font_outline_color", Color(0.02, 0.03, 0.05, 0.85))
	# Frame budget readout, top left. Small and dim until something goes wrong in the
	# field, then it is the only number worth having: it separates "the phone is
	# drawing too much" from "a script is burning the frame".
	_round_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_round_label.offset_top = 20
	_round_label.offset_bottom = 70
	_round_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(_round_label)

	_board_rows = []
	for i in AI_COUNT + 1:
		var label: Label = Label.new()
		label.add_theme_font_size_override("font_size", 26)
		label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
		label.add_theme_constant_override("shadow_offset_x", 2)
		label.add_theme_constant_override("shadow_offset_y", 2)
		label.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
		label.offset_left = 28
		label.offset_top = 96 + 34 * i
		label.offset_right = 560
		label.offset_bottom = 132 + 34 * i
		root.add_child(label)
		_board_rows.append(label)

	_armed_label = Label.new()
	_armed_label.add_theme_font_size_override("font_size", 30)
	_armed_label.add_theme_color_override("font_color", Color(0.98, 0.66, 0.24))
	_armed_label.add_theme_constant_override("outline_size", 7)
	_armed_label.add_theme_color_override("font_outline_color", Color(0.02, 0.03, 0.05, 0.85))
	_armed_label.add_theme_constant_override("shadow_offset_x", 2)
	_armed_label.add_theme_constant_override("shadow_offset_y", 2)
	_armed_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_armed_label.offset_bottom = -132
	_armed_label.offset_top = -186
	_armed_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(_armed_label)

	_hint_label = Label.new()
	_hint_label.add_theme_font_size_override("font_size", 28)
	_hint_label.add_theme_color_override("font_color", Color(0.82, 0.86, 0.92))
	_hint_label.add_theme_constant_override("outline_size", 5)
	_hint_label.add_theme_color_override("font_outline_color", Color(0.02, 0.03, 0.05, 0.8))
	_hint_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_hint_label.offset_bottom = -76
	_hint_label.offset_top = -128
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(_hint_label)

	_banner = Label.new()
	_banner.add_theme_font_size_override("font_size", 60)
	_banner.add_theme_color_override("font_color", Color(1, 1, 1))
	_banner.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	_banner.add_theme_constant_override("shadow_offset_x", 3)
	_banner.add_theme_constant_override("shadow_offset_y", 3)
	_banner.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_banner.offset_top = 120
	_banner.offset_bottom = 210
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.text = ""
	root.add_child(_banner)

	# Two arrows on top of the card strip: swipe or tap, whichever the player prefers.
	_arrow_l = _make_arrow("<", -1, root)
	_arrow_r = _make_arrow(">", 1, root)


# --- round flow ----------------------------------------------------------

func _start_round() -> void:
	_round += 1
	_state = "select"
	_rotate_items()
	_armed = 0
	_carousel = 0.0
	_swipe = 0.0
	_lift_held = false
	_end_delay = 0.0
	_racers.clear()
	_pov_rec = {}
	_pov_seeded = false
	if _banner != null:
		_banner.text = ""
	for child in _rollers_root.get_children():
		child.queue_free()
	_remote.clear()
	_clear_ghost()
	# Opponents pick before the drop, so the player can read the field and answer it.
	_ai_picks = []
	for i in AI_COUNT:
		_ai_picks.append(_ai_pick(_ai_picks))
	for i in _ai_picks.size():
		_tag_opponent(i, str(_ai_picks[i]))
	_place_marker()
	if _hint_label != null:
		_hint_label.text = "1  TAP A PROP    ·    2  HOLD THE PLATE ON IT    ·    3  DRAG TO AIM    ·    4  RELEASE TO DROP"
	_update_hud()


func _armed_kind() -> String:
	if _round_items.is_empty():
		return str(ITEMS[0])
	return str(_round_items[clampi(_armed, 0, _round_items.size() - 1)])


func _ui_swallows(pos: Vector2) -> bool:
	if _lift_hit(pos):
		return true
	# The touch HUD (MOVE pad, FIRE / AIM / JUMP / MENU) sits on top of the world; a
	# tap there must not pick a prop that happens to be behind the button.
	for node in get_tree().get_nodes_in_group("touch_ui"):
		if node.has_method("blocks_world") and bool(node.call("blocks_world", pos)):
			return true
	return false


func _pick_item_at(pos: Vector2) -> void:
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null or _shelf_root == null:
		return
	var best: int = -1
	var best_dist: float = 1.0e9
	var index: int = 0
	for kind in _round_items:
		var holder: Node3D = _shelf_root.get_node_or_null(str(kind)) as Node3D
		if holder != null:
			var screen: Vector2 = cam.unproject_position(holder.global_position)
			var d: float = screen.distance_to(pos)
			if d < best_dist:
				best_dist = d
				best = index
		index += 1
	if best < 0 or best_dist > 105.0:
		return
	_armed = best
	_attach_lift()
	_place_marker()
	if _state == "prepare":
		_ghost_kind = ""
		_update_ghost()
	_update_hud()


func _input(event: InputEvent) -> void:
	var at: Vector2 = Vector2.ZERO
	var tapped: bool = false
	var released: bool = false
	if event is InputEventScreenTouch:
		at = event.position
		tapped = event.pressed
		released = not event.pressed
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		at = event.position
		tapped = event.pressed
		released = not event.pressed
	# Horizontal swipe moves the card strip by one. Only while choosing, and only
	# with the finger down anywhere but the launcher plate, so it cannot fight the
	# aim-drag that happens after a card has been lifted.
	if not tapped and not released:
		if event is InputEventScreenDrag or (event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)):
			if (_state == "select" or _state == "prepare") and not _lift_held:
				_swipe += event.relative.x
		return
	if released:
		# Letting go anywhere ends the lift; the pointer often slides off the button
		# while aiming.
		if _lift_held:
			_set_lift(false)
		if (_state == "select" or _state == "prepare") and absf(_swipe) > 55.0:
			_cycle_step(-1 if _swipe > 0.0 else 1)
		_swipe = 0.0
		if _state != "select" and _state != "prepare":
			return
		return
	var hit_lift: bool = _lift_hit(at)
	if hit_lift:
		_set_lift(true)
		return
	if _state != "select" and _state != "prepare":
		return
	if not _ui_swallows(at):
		_pick_item_at(at)


func _cycle_step(dir: int) -> void:
	if _state != "select" and _state != "prepare":
		return
	var n: int = maxi(1, _round_items.size())
	_armed = (_armed + dir + n) % n
	_attach_lift()
	_place_marker()
	if _state == "prepare":
		_ghost_kind = ""
		_update_ghost()
	_update_hud()


func _cycle_item() -> void:
	if _state != "select" and _state != "prepare":
		return
	_armed = (_armed + 1) % maxi(1, _round_items.size())
	_attach_lift()
	_place_marker()
	if _state == "prepare":
		_ghost_kind = ""
		_update_ghost()
	_update_hud()


func _fire_held() -> bool:
	# The throw is driven by the slope's own button, never by the shoot key: on the
	# web build the shoot key runs the gun and that is exactly what must not happen
	# here.
	return _lift_held


func _begin_aim() -> void:
	if _state != "select":
		return
	_state = "prepare"
	if _hint_label != null:
		_hint_label.text = "KEEP HOLDING AND DRAG: THE RING ON THE HILL IS YOUR DROP SPOT    ·    RELEASE TO DROP"
	_update_ghost()
	_update_hud()


func _clear_ghost() -> void:
	if _ghost != null and is_instance_valid(_ghost):
		_ghost.queue_free()
	_ghost = null
	_ghost_kind = ""


func _update_ghost() -> void:
	if _state != "prepare":
		_clear_ghost()
		return
	_drop_point = _aim_point()
	var kind: String = _armed_kind()
	if _ghost == null or _ghost_kind != kind:
		_clear_ghost()
		_ghost = Node3D.new()
		_ghost.name = "Ghost"
		var ghost_visual: Node3D = _make_item_visual(kind)
		ghost_visual.scale = Vector3(1.5, 1.5, 1.5)
		_ghost.add_child(ghost_visual)
		# A plumb line and a ring on the surface, so it is obvious where the object
		# will land rather than floating in mid air on its own.
		var line: MeshInstance3D = MeshInstance3D.new()
		var line_mesh: BoxMesh = BoxMesh.new()
		line_mesh.size = Vector3(0.09, DROP_HEIGHT, 0.09)
		line.mesh = line_mesh
		line.material_override = _aim_material()
		line.position = Vector3(0.0, -DROP_HEIGHT * 0.5, 0.0)
		_ghost.add_child(line)
		var ring: MeshInstance3D = MeshInstance3D.new()
		var ring_mesh: TorusMesh = TorusMesh.new()
		ring_mesh.inner_radius = 0.60
		ring_mesh.outer_radius = 0.86
		ring.mesh = ring_mesh
		ring.material_override = _aim_material()
		ring.rotation_degrees = Vector3(90, 0, 0)
		ring.position = Vector3(0.0, -DROP_HEIGHT + 0.03, 0.0)
		_ghost.add_child(ring)
		add_child(_ghost)
		_ghost_kind = kind
	_ghost.global_position = _drop_point


func _aim_material() -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = Color(0.30, 0.95, 0.80, 0.85)
	material.emission_enabled = true
	material.emission = Color(0.30, 0.95, 0.80)
	material.emission_energy_multiplier = 2.0
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return material


func _aim_point() -> Vector3:
	# Where the object gets let go of: the spot on the hill the player is looking at,
	# lifted a little so it falls before it starts rolling. Depth is clamped to the
	# top of the slope; the lateral position is free, and that is the aim.
	var focus: Vector3 = Vector3(player.global_position.x if player != null else 0.0, 0.0, 4.2)
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam != null:
		var origin: Vector3 = cam.global_position
		var dir: Vector3 = -cam.global_transform.basis.z
		var t: float = 0.5
		var found: bool = false
		while t < 70.0:
			var p: Vector3 = origin + dir * t
			if p.z > -0.5 and p.y <= _surface_y(p.z) + 0.05:
				focus = Vector3(p.x, 0.0, p.z)
				found = true
				break
			t += 0.5
		if not found:
			focus = Vector3(origin.x + dir.x * 12.0, 0.0, origin.z + dir.z * 12.0)
	focus.x = clampf(focus.x, -HALF_W + 1.0, HALF_W - 1.0)
	# Released a few metres down the hill instead of at the lip: at the lip the prop is
	# already on a near-vertical face and vanishes behind the edge, so nobody could see
	# where the run actually starts.
	focus.z = clampf(focus.z, 2.8, 7.0)
	return Vector3(focus.x, _surface_y(focus.z) + DROP_HEIGHT, focus.z)


func _drop_all() -> void:
	if _state != "prepare":
		return
	_state = "run"
	if _hint_label != null:
		_hint_label.text = ""
	_clear_ghost()

	# Nothing is pushed: the object is released in mid-air above the slope and
	# gravity does the rest.
	var drop: Vector3 = _drop_point
	var lead: Dictionary = _add_racer("YOU", _armed_kind(), drop)
	_racers.append(lead)
	# The picture-in-picture rides the *player's own* prop, never an opponent's:
	# in a session that is this machine's racer and nothing else.
	_pov_rec = lead
	_pov_seeded = false
	if not _pip_on:
		_pip_on = true
		_build_pip()

	# A human who joins takes a CPU's place on the line-up instead of racing beside an
	# extra bot: the field stays four wide.
	for i in AI_COUNT - _remote_count():
		var pick: String = str(_ai_picks[i]) if i < _ai_picks.size() else _ai_pick([])
		var lane: float = -3.0 + 2.0 * float(i)
		var at: Vector3 = Vector3(lane, _surface_y(0.35) + DROP_HEIGHT, 0.35)
		var rec: Dictionary = _add_racer("CPU %d" % (i + 1), pick, at)
		_racers.append(rec)
	_update_hud()


func _tag_opponent(index: int, kind: String) -> void:
	var holder: Node3D = get_node_or_null("Opponent%d" % (index + 1)) as Node3D
	if holder == null:
		return
	var tag: Label3D = holder.get_node_or_null("Pick") as Label3D
	if tag == null:
		tag = Label3D.new()
		tag.name = "Pick"
		tag.font_size = 56
		tag.pixel_size = 0.0032
		tag.modulate = Color(0.55, 0.95, 0.85)
		tag.position = Vector3(0, 2.2, 0)
		holder.add_child(tag)
	tag.text = _item_label(kind)


func _ai_pick(taken: Array) -> String:
	# A naive but not silly opponent: it leans towards round things (they roll), with
	# enough noise that the field does not all grab the same object.
	var pool: Array = []
	for kind in _round_items:
		var id: String = str(kind)
		if taken.has(id):
			continue
		var weight: int = 1
		if id == "sphere" or id == "torus" or id == "barrel":
			weight = 4
		elif id == "gastank":
			weight = 2
		for w in weight:
			pool.append(id)
	if pool.is_empty():
		return _armed_kind()
	return str(pool[randi() % pool.size()])


func _add_racer(racer_name: String, id: String, at: Vector3) -> Dictionary:
	var tuning: Dictionary = TUNING.get(id, TUNING["sphere"])
	var body: RigidBody3D = RigidBody3D.new()
	body.name = "%s_%s" % [racer_name.replace(" ", ""), id]
	# Mass follows the size: a prop twice as wide should hit twice as hard.
	body.mass = float(tuning["mass"]) * 2.4
	body.linear_damp = float(tuning["damping"])
	body.angular_damp = 0.02
	# Pure gravity, just a heavier planet. 9.8 m/s^2 is correct for Earth and wrong for
	# a game; Roblox's default 196.2 studs/s^2 converts to roughly 5x real gravity, and
	# that is the feel being matched here. Still only gravity, no impulse at release.
	body.gravity_scale = 2.0
	# At 20-25 m/s a prop moves 0.4 m per physics step: thicker moves straight through
	# a 0.24 m wall between two frames and ends up off the side of the course.
	body.continuous_cd = true
	body.collision_layer = 1
	body.collision_mask = 1
	body.position = at
	# Released tumbling and off-axis. Dropped perfectly upright, every prop lands flat,
	# sticks, and stops in the same place - a crate never shows its edges, a barrel
	# never shows its side, so all five "feel" identical no matter what shape they are.
	body.rotation_degrees = Vector3(randf_range(-22.0, 22.0), randf_range(-180.0, 180.0), randf_range(-22.0, 22.0))
	body.linear_velocity = Vector3(randf_range(-0.4, 0.4), 0.0, THROW_SPEED)

	var visual: Node3D = _make_item_visual(id)
	body.add_child(visual)
	var box: AABB = _walk_aabb(visual, Transform3D.IDENTITY)
	var tag_lift: float = maxf(box.size.y * 0.5, 0.5) + 0.95

	for entry in _true_shapes(id):
		var shape: CollisionShape3D = CollisionShape3D.new()
		shape.shape = entry[1]
		shape.transform = entry[0]
		body.add_child(shape)

	var material: PhysicsMaterial = PhysicsMaterial.new()
	material.friction = float(tuning["friction"])
	material.bounce = float(tuning["bounce"])
	body.physics_material_override = material

	_rollers_root.add_child(body)
	# Impact feedback: the phone buzzes when the prop slams into the deck or a wall,
	# harder the faster it is going. Silent on a machine without a haptic motor.
	body.contact_monitor = true
	body.max_contacts_reported = 2
	body.body_entered.connect(_on_roll_hit.bind(body))

	# Who is rolling what: a billboard tag rides the prop and shows the owner and
	# the live distance, so a field of anonymous crates still reads as a race.
	var tag: Label3D = Label3D.new()
	tag.name = "Tag"
	# Parked in world space above the prop instead of parented to the tumbling
	# rigid body: as a child it swung around the object every revolution, so it
	# never sat "over its head" the way a studio billboard does.
	_rollers_root.add_child(tag)
	tag.set_meta(&"owner_body", body.get_instance_id())
	# The board has to be readable at a glance while things are moving: big type,
	# heavy dark outline, bright owner colour.
	tag.font_size = 96
	tag.pixel_size = 0.0062
	tag.outline_size = 22
	tag.outline_modulate = Color(0.02, 0.03, 0.05, 0.92)
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	tag.no_depth_test = true
	tag.modulate = Color(1.0, 0.88, 0.30) if racer_name == "YOU" else Color(0.55, 0.92, 1.0)
	tag.text = racer_name
	tag.position = at + Vector3(0.0, tag_lift, 0.0)

	var rec: Dictionary = {
		"name": racer_name,
		"tag": tag,
		"id": id,
		"body": body,
		"dist": 0.0,
		"max_z": 0.0,
		"done": false,
		"age": 0.0,
		"still": 0.0,
		"player": racer_name == "YOU",
		"tag_lift": tag_lift
	}
	return rec


var _haptic_at: int = 0


func _on_roll_hit(_other: Node, body: RigidBody3D) -> void:
	if body == null or not is_instance_valid(body):
		return
	var speed: float = body.linear_velocity.length()
	if speed < 3.2:
		return
	var now: int = Time.get_ticks_msec()
	if now - _haptic_at < 110:
		return
	_haptic_at = now
	if not (OS.has_feature("web") or OS.has_feature("mobile") or DisplayServer.is_touchscreen_available()):
		return
	var ms: int = clampi(int(remap(speed, 3.2, 24.0, 10.0, 60.0)), 10, 60)
	var amp: float = clampf(remap(speed, 3.2, 24.0, 0.35, 1.0), 0.3, 1.0)
	# A picture-shake as well: the web build cannot vibrate on an iPhone at all, and a
	# silent hit on a 5x-gravity slam felt like nothing had happened.
	_shake = maxf(_shake, clampf(remap(speed, 3.2, 30.0, 0.02, 0.09), 0.02, 0.09))
	_haptic(ms, amp)


func _haptic(ms: int, amp: float) -> void:
	# Input.vibrate_handheld is a no-op in the web export, so the browser goes straight
	# to navigator.vibrate. Two facts of life about it: it takes milliseconds only
	# (amplitude is ignored) and it needs the page to have been touched at least once;
	# iOS Safari does not implement the Vibration API at all, so an iPhone can never
	# buzz no matter what a site does.
	if OS.has_feature("web"):
		JavaScriptBridge.eval("(function(){try{if(navigator.vibrate){navigator.vibrate(%d);}}catch(e){}})()" % ms)
		return
	Input.vibrate_handheld(ms, amp)


func _on_remote_roll(id: int, pos: Vector3, quat: Quaternion, vel: Vector3, kind: String) -> void:
	# Somebody else's prop: a visual copy that follows the packets, no physics, no
	# contacts, so it cannot fight the local simulation.
	if id == Net.local_id or _state != "run":
		return
	var entry: Dictionary = _remote.get(id, {})
	if entry.is_empty() or str(entry.get("kind", "")) != kind:
		if not entry.is_empty():
			(entry["node"] as Node).queue_free()
		var node: Node3D = Node3D.new()
		node.name = "Remote%d" % id
		var visual: Node3D = _make_item_visual(kind)
		node.add_child(visual)
		var tag: Label3D = Label3D.new()
		tag.text = "P%d" % id
		tag.font_size = 64
		tag.pixel_size = 0.0058
		tag.modulate = Color(0.55, 0.92, 1.0)
		tag.outline_size = 18
		tag.outline_modulate = Color(0.02, 0.03, 0.05, 0.95)
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.no_depth_test = true
		tag.position = Vector3(0, 1.2, 0)
		node.add_child(tag)
		_rollers_root.add_child(node)
		entry = {"node": node, "kind": kind, "pos": pos, "quat": quat, "dist": 0.0}
		_remote[id] = entry
	entry["pos"] = pos
	entry["quat"] = quat
	entry["dist"] = maxf(float(entry.get("dist", 0.0)), pos.z)


func _tick_remote(delta: float) -> void:
	for id in _remote.keys():
		var e: Dictionary = _remote[id]
		var node: Node3D = e.get("node", null)
		if node == null or not is_instance_valid(node):
			_remote.erase(id)
			continue
		# Interpolated, not snapped: packets arrive at 12 Hz and a rigid body at 60.
		node.global_position = node.global_position.lerp(e["pos"], 1.0 - exp(-9.0 * delta))
		node.quaternion = node.quaternion.slerp(e["quat"], 1.0 - exp(-9.0 * delta))


func _send_roll(delta: float) -> void:
	if _state != "run" or _pov_rec.is_empty():
		return
	_roll_send_t += delta
	if _roll_send_t < 0.08:
		return
	_roll_send_t = 0.0
	var body: RigidBody3D = _pov_rec.get("body", null) as RigidBody3D
	if body == null or not is_instance_valid(body):
		return
	Net.send_roll(body.global_position, body.quaternion, body.linear_velocity, str(_pov_rec.get("id", "sphere")))


func _remote_count() -> int:
	# Counted from the room, not from received packets: the line-up has to be decided
	# before anyone drops, or the first round still runs with a full set of bots.
	var humans: int = maxi(0, int(Net.player_count()) - 1)
	return mini(humans, AI_COUNT)


func _track_rollers(delta: float) -> void:
	for rec in _racers:
		if rec["done"]:
			continue
		var body: RigidBody3D = rec["body"]
		if body == null or not is_instance_valid(body):
			rec["done"] = true
			continue
		var tag_now: Label3D = rec.get("tag", null)
		if tag_now != null and is_instance_valid(tag_now):
			var lift: float = float(rec.get("tag_lift", 1.4))
			tag_now.global_position = body.global_position + Vector3(0.0, lift, 0.0)
		var z: float = body.global_position.z
		if z > float(rec["max_z"]):
			rec["max_z"] = z
		if z > float(rec["dist"]):
			rec["dist"] = z
		# Label3D re-rasterises its glyphs every time the text changes, so a per-frame
		# update costs four font passes per frame while everything is moving.
		rec["tag_t"] = float(rec.get("tag_t", 0.0)) + delta
		if float(rec["tag_t"]) > 0.5:
			rec["tag_t"] = 0.0
			var tag: Label3D = rec.get("tag", null)
			var shown: float = float(rec.get("tag_dist", -1.0))
			# Whole metres only: every tenth of a metre forced another outline pass
			# over 96 px glyphs, which is exactly the hitch felt while rolling.
			var metres: float = floorf(float(rec["dist"]))
			if tag != null and is_instance_valid(tag) and absf(shown - metres) > 0.01:
				rec["tag_dist"] = metres
				tag.text = "%s  %d m" % [str(rec["name"]), int(metres)]
		rec["age"] = float(rec["age"]) + delta
		if body.global_position.y < -6.0:
			rec["done"] = true
			continue
		# Sitting still counts as finished, but only once it has actually reached the
		# track: something that was just let go has zero speed for a frame or two.
		if body.linear_velocity.length() < 0.7:
			rec["still"] = float(rec["still"]) + delta
		else:
			rec["still"] = 0.0
		if float(rec["age"]) > 1.4 and z > 2.0 and float(rec["still"]) > 1.2:
			rec["done"] = true
		elif float(rec["age"]) > 9.0:
			rec["done"] = true


func _all_settled() -> bool:
	if _racers.is_empty():
		return false
	for rec in _racers:
		if not rec["done"]:
			return false
	return true


func _finish_round() -> void:
	for rec in _racers:
		rec["done"] = true
	_state = "done"
	_end_delay = 3.6

	var order: Array = _racers.duplicate()
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["dist"]) > float(b["dist"]))
	var best: Dictionary = order[0]
	if best["player"]:
		_wins += 1
	if _banner != null:
		if best["player"]:
			_banner.text = "YOU WIN  %.1f m" % float(best["dist"])
			_banner.add_theme_color_override("font_color", Color(1.0, 0.80, 0.30))
		else:
			_banner.text = "%s WINS  %.1f m" % [str(best["name"]), float(best["dist"])]
			_banner.add_theme_color_override("font_color", Color(0.75, 0.85, 1.0))
	if _hint_label != null:
		_hint_label.text = "NEXT ROUND IN A MOMENT"
	_celebrate(best)
	_update_hud()


func _celebrate(best: Dictionary) -> void:
	# The winner hops: the prop itself for a player win, and the owning CPU robot
	# bounces in place when the field takes it.
	var body: RigidBody3D = best.get("body", null)
	if body != null and is_instance_valid(body):
		body.apply_impulse(Vector3(randf_range(-1.5, 1.5), body.mass * 9.0, 0.0))
	var nm: String = str(best["name"])
	if nm.begins_with("CPU "):
		var idx: int = int(nm.substr(4)) - 1
		var holder: Node3D = get_node_or_null("Opponent%d" % (idx + 1)) as Node3D
		if holder != null:
			var base_y: float = float(holder.get_meta(&"base_y", TOP_Y))
			var t: Tween = create_tween()
			t.set_trans(Tween.TRANS_SINE)
			for hop in 3:
				t.tween_property(holder, "position:y", base_y + 0.9, 0.20).set_ease(Tween.EASE_OUT)
				t.tween_property(holder, "position:y", base_y, 0.24).set_ease(Tween.EASE_IN)
			var spin: Tween = create_tween()
			# Start from 0 and land on 360: ending on 540 used to snap everyone
			# round to face away from the ramp again.
			spin.tween_property(holder, "rotation_degrees:y", 360.0, 1.3).set_ease(Tween.EASE_IN_OUT)


func _show_final() -> void:
	_state = "over"
	_restart_lock = 1.2
	if _banner != null:
		_banner.text = "MATCH   YOU %d  -  FIELD %d" % [_wins, ROUNDS - _wins]
		_banner.add_theme_color_override("font_color", Color(1.0, 0.80, 0.30) if _wins > ROUNDS / 2 else Color(0.80, 0.86, 1.0))
	if _hint_label != null:
		_hint_label.text = "LIFT: new match"
	_update_hud()


func _restart_match() -> void:
	_round = 0
	_wins = 0
	if _banner != null:
		_banner.text = ""
	_start_round()


func _process(delta: float) -> void:
	_update_pov(delta)
	_tick_remote(delta)
	_send_roll(delta)
	_tick_lift()
	_keep_on_map()
	_carousel = lerpf(_carousel, float(_armed), 1.0 - exp(-9.0 * delta))
	_update_cards()
	if _state == "select" or _state == "prepare":
		# The hoop has to ride the card while it slides, or it hangs over empty air.
		_place_marker()
	var picking: bool = _state == "select" or _state == "prepare"
	if _arrow_l != null:
		_arrow_l.visible = picking
	if _arrow_r != null:
		_arrow_r.visible = picking
	if input_sync != null:
		input_sync.aiming = false

	if _state == "select":
		if _fire_held():
			_begin_aim()
	elif _state == "prepare":
		_update_ghost()
		if not _fire_held():
			_drop_all()
	elif _state == "run":
		_track_rollers(delta)
		# Rebuilding five labels sixty times a second is what made four rollers feel
		# heavy on a phone; the numbers only need to move a few times a second.
		_hud_t += delta
		if _hud_t > 0.4:
			_hud_t = 0.0
			_update_hud()
		if _all_settled():
			_finish_round()
	elif _state == "done":
		_end_delay -= delta
		if _end_delay <= 0.0:
			if _round >= ROUNDS:
				_show_final()
			else:
				_start_round()
	elif _state == "over":
		_restart_lock -= delta
		if _restart_lock <= 0.0 and _fire_held():
			_restart_match()



func _build_lift() -> void:
	# The launcher lives in the world as a billboard plate the player taps with the
	# same finger that steers: no HUD widget, no GUI event path.
	var holder: Node3D = Node3D.new()
	holder.name = "LiftPlate"
	holder.position = Vector3(2.05, TOP_Y + 1.42, -1.05)
	holder.rotation_degrees = Vector3(-6, 12, 0)
	holder.visible = false
	_lift_holder = holder
	add_child(holder)

	var quad: MeshInstance3D = MeshInstance3D.new()
	var quad_mesh: QuadMesh = QuadMesh.new()
	quad_mesh.size = Vector2(1.72, 0.58)
	quad.mesh = quad_mesh
	_lift_paint = StandardMaterial3D.new()
	# White type on a bright emissive orange plate was the reason the prompt was
	# invisible: the glow lifted the plate right up to the same value as the text.
	# A dark slate plate with a thin amber rim keeps the accent and makes it read.
	_lift_paint.albedo_texture = _plate_texture()
	_lift_paint.albedo_color = Color(1, 1, 1, 1)
	_lift_paint.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_lift_paint.emission_enabled = false
	_lift_paint.emission_energy_multiplier = 0.0
	_lift_paint.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_lift_paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_lift_paint.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	# Read from any side, not just the one the plate happens to point at.
	_lift_paint.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material_override = _lift_paint
	holder.add_child(quad)

	_lift_label = Label3D.new()
	_lift_label.text = "HOLD"
	_lift_label.font_size = 36
	_lift_label.pixel_size = 0.0042
	_lift_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_lift_label.modulate = Color(1, 1, 1, 1)
	_lift_label.outline_size = 16
	_lift_label.outline_modulate = Color(0.02, 0.02, 0.03, 1.0)
	_lift_label.position = Vector3(0, 0, 0.06)
	holder.add_child(_lift_label)

	var body: StaticBody3D = StaticBody3D.new()
	body.collision_layer = 0
	body.collision_mask = 0
	var cs: CollisionShape3D = CollisionShape3D.new()
	var bs: BoxShape3D = BoxShape3D.new()
	bs.size = Vector3(1.7, 0.56, 0.16)
	cs.shape = bs
	body.add_child(cs)
	holder.add_child(body)
	_lift_body = body


func _card_texture() -> ImageTexture:
	# Rounded slate card with an amber rim, the same language as the launcher plate so
	# the picker and the button look like one interface.
	var w: int = 232
	var h: int = 288
	var img: Image = Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	var r: float = 26.0
	for y in h:
		for x in w:
			var dx: float = 0.0
			if x < r:
				dx = r - float(x)
			elif x > w - 1 - int(r):
				dx = float(x) - float(w - 1 - int(r))
			var dy: float = 0.0
			if y < r:
				dy = r - float(y)
			elif y > h - 1 - int(r):
				dy = float(y) - float(h - 1 - int(r))
			var d: float = sqrt(dx * dx + dy * dy)
			if d > r:
				continue
			var edge: float = r - d
			if edge < 3.0:
				img.set_pixel(x, y, Color(0.98, 0.62, 0.22, 0.95))
			else:
				img.set_pixel(x, y, Color(0.05, 0.07, 0.11, 0.90))
	return ImageTexture.create_from_image(img)


func _plate_texture() -> ImageTexture:
	# Rounded plate drawn once, offline: a dark fill with an amber rim baked into the
	# same texture. The previous version stacked a second, brighter quad behind the
	# plate and the text ended up behind a solid orange rectangle.
	var w: int = 192
	var h: int = 64
	var radius: float = 14.0
	var img: Image = Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var dx: float = absf(float(x) - w * 0.5) - (w * 0.5 - radius)
			var dy: float = absf(float(y) - h * 0.5) - (h * 0.5 - radius)
			var dist: float = Vector2(maxf(dx, 0.0), maxf(dy, 0.0)).length() + minf(maxf(dx, dy), 0.0) - radius
			if dist > 0.0:
				continue
			if dist > -3.0:
				img.set_pixel(x, y, Color(0.98, 0.62, 0.22, 1.0))
			else:
				img.set_pixel(x, y, Color(0.03, 0.04, 0.07, 0.93))
	return ImageTexture.create_from_image(img)


func _keep_on_map() -> void:
	# The big plate below is scenery, not a floor: leaving the deck is a fall, and a
	# fall with no way back up is a dead end. Put them back on the bank instead.
	if player == null or not is_instance_valid(player):
		return
	if player.global_position.y < -1.5:
		player.global_position = Vector3(0.0, TOP_Y + 0.5, -3.4)
		player.velocity = Vector3.ZERO


func _tick_lift() -> void:
	# The words sit on their own Label3D stacked over a billboard quad, and both get
	# turned towards the lens independently: from one side the text ended up on the far
	# side of the plate and was hidden by it, so the sign was only readable looking back
	# over your shoulder. Pinning the label 7 cm towards the camera always puts it in
	# front of the plate, from every angle.
	if _lift_holder == null or _lift_label == null or not _lift_holder.visible:
		return
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null:
		return
	var to_cam: Vector3 = cam.global_position - _lift_holder.global_position
	if to_cam.length() < 0.01:
		return
	_lift_label.global_position = _lift_holder.global_position + to_cam.normalized() * 0.07


func _attach_lift() -> void:
	# The button belongs to the prop the player tapped: it is dropped right above it,
	# so the thing you touch and the thing that lifts are the same object.
	if _lift_holder == null or _shelf_root == null or _armed < 0:
		return
	var kind: String = _armed_kind()
	var holder: Node3D = _shelf_root.get_node_or_null(kind) as Node3D
	if holder == null:
		return
	_lift_holder.visible = true
	_lift_holder.global_position = holder.global_position + Vector3(0.0, 1.02, 0.0)
	if _lift_body != null:
		_lift_body.collision_layer = 2


func _near_armed_lift(at: Vector2) -> bool:
	if _lift_holder == null or not _lift_holder.visible or _armed < 0:
		return false
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null or _shelf_root == null:
		return false
	var holder: Node3D = _shelf_root.get_node_or_null(_armed_kind()) as Node3D
	if holder == null:
		return false
	var screen: Vector2 = cam.unproject_position(_lift_holder.global_position)
	return screen.distance_to(at) <= 150.0


func _lift_hit(at: Vector2) -> bool:
	# A tap on the plate is a ray through the lens, exactly like picking a prop.
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null or _lift_body == null:
		return false
	var from: Vector3 = cam.project_ray_origin(at)
	var dir: Vector3 = cam.project_ray_normal(at)
	var params: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, from + dir * 60.0)
	params.collision_mask = 2
	params.collide_with_areas = false
	params.exclude = [player.get_rid()] if player != null else []
	if _near_armed_lift(at):
		return true
	var res: Dictionary = get_world_3d().direct_space_state.intersect_ray(params)
	if res.is_empty():
		return false
	return res.get("collider") == _lift_body


func _set_lift(held: bool) -> void:
	_lift_held = held
	if _lift_paint != null:
		_lift_paint.albedo_color = Color(1.0, 0.78, 0.30, 0.95) if held else Color(0.96, 0.55, 0.20, 0.88)
	if _lift_label != null:
		_lift_label.text = "RELEASE TO DROP" if held else "HOLD TO LIFT"


func _update_hud() -> void:
	if _round_label == null:
		return
	if _state == "over":
		_round_label.text = "MATCH OVER   YOU %d / %d" % [_wins, ROUNDS]
		_armed_label.text = ""
		for i in _board_rows.size():
			_board_rows[i].text = ""
		return
	_round_label.text = "ROUND %d / %d      WINS %d" % [min(_round, ROUNDS), ROUNDS, _wins]

	var kind: String = _armed_kind()
	if _state == "select" or _state == "prepare":
		_armed_label.text = "ARMED:  %s" % _item_label(kind)
	else:
		_armed_label.text = ""

	var rows: Array = []
	if _state == "select":
		rows.append("> YOU   %s   --" % _item_label(kind))
		for i in _ai_picks.size():
			rows.append("  CPU %d   %s   --" % [i + 1, _item_label(str(_ai_picks[i]))])
	else:
		for rec in _racers:
			var label: String = _item_label(str(rec["id"]))
			var mark: String = ">" if rec["player"] else " "
			rows.append("%s %s   %s   %.1f m" % [mark, str(rec["name"]), label, float(rec["dist"])])
	while rows.size() < _board_rows.size():
		rows.append("")
	for i in _board_rows.size():
		var text: String = rows[i] if i < rows.size() else ""
		if _board_rows[i].text == text:
			continue
		_board_rows[i].text = text
		_board_rows[i].add_theme_color_override("font_color", Color(0.98, 0.78, 0.40) if i == 0 else Color(0.86, 0.89, 0.94))
