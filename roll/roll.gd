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
const TOP_Y: float = 21.0
# Everyone lines up on the flat top; the hill falls away from z = 0, so from just
# behind the edge you look straight down the whole course.
const SLOPE_START_Z: float = 0.0
# The table at the lip is tilted a hair, so a prop that lands dead flat still rolls on
# to the edge under nothing but gravity.
const TABLE_DROP: float = 0.0
# The tilt starts behind the release point, so a prop that bounces *backwards* still
# lands on a slope and rolls forward again instead of settling on a flat shelf.
const TABLE_BACK_Z: float = 0.0
# No push at all: the prop is set down on the top of the chute and gravity walks it
# down the ramp. Anything else is a force the player did not apply.
const THROW_SPEED: float = 0.0
# The descent is a real chute now: a straight 45-degree slide off the bank, then a
# short radius that flattens it onto the run. A quarter-ellipse starting at a vertical
# face meant every prop had to be dropped out of the sky onto a cliff - which is what
# read as "it got smashed onto the floor" instead of "it came down the ramp".
const SLOPE_END_Z: float = 41.359
# The chute is TWO arcs, not one, and that is the whole fix for the hopping.
# A single circle steep enough to read as a quarter pipe (78 deg) has a 26.5 m toe.
# A prop arrives at 28 m/s, so v^2/R at the toe is 30 m/s^2 against a 28 m/s^2 world:
# the floor can no longer pull it round, it is thrown off the toe in a straight line and
# then spends four seconds bouncing across the flat - which is what "it hops for ages"
# actually was. Shallow enough to pin it (55.9 deg) and the top reads as a slide again.
# So: a tight 8 m lip that is all but vertical (84 deg), then a 55 m flare that lands
# horizontal. Curvature is tight where the prop is slow and wide where it is fast, which
# is what a real quarter pipe's clothoid does. At the toe v^2/R is 14 m/s^2, a fifth of
# what gravity can supply, so the prop stays welded to the floor and just runs.
const CHUTE_TOP_DEG: float = 84.0
const CHUTE_MID_DEG: float = 45.0
const CHUTE_LIP_R: float = 8.0
const CHUTE_TOE_R: float = 55.2355
const CHUTE_MID_Z: float = 2.2993
const CHUTE_MID_Y: float = 16.1794
const ARC_R: float = 55.2355
const CHUTE_JOIN_Y: float = 0.0
# Where a prop is set down: on the ramp itself, a hand's width below the bank edge.
# The line-up sits on the top of the arc, just under the lip. A shove off the flat bank
# was tried and it does not work: leaving a 55 degree surface at 3 m/s throws the prop
# clear of the ramp and it lands metres lower, which is the fall this chute exists to
# avoid. Held just above the surface with no speed, it slides the whole curve instead.
const START_Z: float = 0.09
const START_CLEAR: float = 0.72
const SLOPE_DROP: float = 12.5
const RUN_END_Z: float = 86.0
const HALF_W: float = 5.4
const PLATFORM_Z: float = -18.0

const ROUNDS: int = 5
const AI_COUNT: int = 3

const ITEMS: Array = ["sphere", "torus", "barrel", "gastank", "cargo", "crate", "container", "trolley"]
# Every picking model is laid out at this height, whatever its authored size.
const MODEL_SPAN: float = 1.05

# mass, friction, bounce, damping. Damping is the "how far does it go" dial now that
# gravity is the only engine; friction decides whether a boxy thing gets going at all.
const TUNING: Dictionary = {
	"sphere": {"mass": 1.5, "friction": 0.34, "bounce": 0.55, "damping": 0.0},
	"torus": {"mass": 1.1, "friction": 0.20, "bounce": 0.50, "damping": 0.03},
	"barrel": {"mass": 2.4, "friction": 0.24, "bounce": 0.48, "damping": 0.02},
	"gastank": {"mass": 1.9, "friction": 0.18, "bounce": 0.48, "damping": 0.04},
	"cargo": {"mass": 2.2, "friction": 0.16, "bounce": 0.46, "damping": 0.02},
	"crate": {"mass": 1.6, "friction": 0.16, "bounce": 0.46, "damping": 0.02},
	"container": {"mass": 3.0, "friction": 0.13, "bounce": 0.42, "damping": 0.02},
	"trolley": {"mass": 2.4, "friction": 0.17, "bounce": 0.46, "damping": 0.03}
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
var _arrow_l: Control = null
var _arrow_r: Control = null
var _arrow_root: CanvasLayer = null
# Which of the two chevrons currently sits on the left of the screen. Held as state so
# a near-overlap cannot make the pair flip between 几 and 》 dozens of times a second.
var _arrow_left_is_l: bool = true
var _arrow_pend: bool = true
var _arrow_pen_t: float = 0.0
const ARROW_FLIP_PX: float = 78.0
const ARROW_FLIP_HOLD: float = 0.22
# Tap feedback lives in the world too: the chevron itself kicks back instead of a
# screen button flashing.
var _pop_l: float = 0.0
var _pop_r: float = 0.0
var _btn_lock: Panel = null
var _btn_roll: Panel = null
var _btn_edit: Panel = null
var _angle_locked: bool = false
var _marker: Node3D = null
var _drop_point: Vector3 = Vector3.ZERO
var _track_physics: PhysicsMaterial = null

var _round: int = 0
var _wins: int = 0
var _state: String = "select"
var _armed: int = 0
# Hand-off from the picker to the track: the real prop, not a ghost copy, travels from
# the row to the top of the chute before the physics takes over.
const CUE_TIME: float = 0.62
# A wrapped prop shrinks away at the end it leaves before it reappears at the other.
const WRAP_OUT: float = 0.13
# Finger travel that counts as one step of the circular row.
const SWIPE_STEP: float = 46.0
# On-screen width of the row arrows, in pixels: the same number at every distance,
# which is what makes them behave like a billboard button and not like a prop.
const ARROW_PX: float = 104.0
# Big action key width, and the gap between it and the arrow keys.
const CENTER_KEY_W: float = 400.0
const ARROW_GAP: float = 18.0
var _cue_t: float = 0.0
var _cue_body: RigidBody3D = null
var _cue_vis: Node3D = null
var _cue_vis_base: Vector3 = Vector3.ONE
var _cue_vis_from: Vector3 = Vector3.ONE
var _cue_from: Vector3 = Vector3.ZERO
var _cue_to: Vector3 = Vector3.ZERO
var _cue_from_q: Quaternion = Quaternion.IDENTITY
var _cue_to_q: Quaternion = Quaternion.IDENTITY
var _cue_rec: Dictionary = {}
var _swipe: float = 0.0
# Only a finger that lands on a prop moves the props. Dragging empty space still turns
# the camera, so the row never steals the look pad.
var _grab_slot: int = -1
# Which finger owns that grab. Without it any finger dragged across the screen moved
# the row - the movement stick included, which is what made walking cycle the picks.
var _grab_touch: int = -1
var _drag_total: float = 0.0
var _press_at: Vector2 = Vector2.ZERO
# One step needs its shrink to finish before the next one starts; a hard flick used to
# queue three steps and teleport the row mid-animation.
var _cycle_hold: float = 0.0
# A key press that changes state hides the key it came from, which killed the
# bounce mid-tween and read as a dead snap. Hold the action briefly so the button
# finishes its animation first.

# Holding the prop before the drop: yaw spins it on the spot, pitch tips it forward, so
# a box can start on an edge and a drum can start on its rim. The angle is what the body
# is released with, not a decoration.
var _aim_yaw: float = 0.0
var _aim_pitch: float = 0.0
# Track detector: the prop only turns while a finger that *started on it* is moving.
# -1 means no finger is on the prop, so every other drag in the scene - the look pad,
# the movement stick - leaves the angle alone.
var _aim_grab: int = -1
const MOUSE_GRAB: int = -2
# Degrees of spin per pixel of finger travel. The first numbers (0.55 / 0.42) turned a
# 100 px drag 55 degrees and read as the prop flying out of the hand; graded down so a
# drag across half the screen is a full turn, not three.
const AIM_SENS_X: float = 0.30
const AIM_SENS_Y: float = 0.22
var _aim_touch: bool = false
var _aim_move: float = 0.0
var _ai_angles: Array = []
var _picks_revealed: bool = false
var _round_items: Array = []
const SET_SIZE: int = 5
var _ring_cache: Dictionary = {}
var _model_scale: Dictionary = {}
var _holder_radius: Dictionary = {}
var _hud_t: float = 0.0
var _racers: Array = []
var _ai_picks: Array = []
var _end_delay: float = 0.0
var _restart_lock: float = 0.0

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
		touch.set(&"ui_claim", Callable(self, "_ui_claim"))
		tree_exiting.connect(func():
			touch.set(&"roll_ui", false)
			touch.set(&"ui_claim", Callable()))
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


func _track_mat() -> PhysicsMaterial:
	# One material, shared by every slab, the arc deck and the walls, built on first use.
	# It used to be rebuilt per slab and then zeroed, and the arc deck - the one surface
	# everything actually rolls on - was built before any slab existed, so it fell back
	# to a default material with no bounce at all. A dead deck is the other half of
	# "why doesn't it bounce": however elastic the prop was, the floor answered with
	# nothing and it stuck exactly where it landed. Godot multiplies both restitutions,
	# so 0.55 against 0.55-0.62 props lands at an effective 0.30-0.34: one visible hop
	# and then it is down. 0.59-0.68 still hopped along the run-out; 0.84-0.90 never
	# stopped.
	if _track_physics == null:
		_track_physics = PhysicsMaterial.new()
		# 0.08 deck friction is ice: a sphere slid down the ramp without ever turning,
		# which reads as a fake roll. Grip is what makes the slope's height, not the
		# lack of friction, decide how far a prop travels.
		_track_physics.friction = 0.58
		_track_physics.bounce = 0.42
	return _track_physics


func _make_slab(size: Vector3, at: Vector3, rot: Vector3, color: Color) -> StaticBody3D:
	var body: StaticBody3D = StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	body.physics_material_override = _track_mat()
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
	# Height of the running surface: flat bank, a tight lip arc, a wide toe flare, flat
	# run. Still one smooth curve with no straight part above the floor - the tangent
	# simply runs from 84 degrees at the lip to 0 at the toe.
	if z <= SLOPE_START_Z:
		return TOP_Y
	if z >= SLOPE_END_Z:
		return CHUTE_JOIN_Y
	var deg: float = PI / 180.0
	if z <= CHUTE_MID_Z:
		var s1: float = sin(CHUTE_TOP_DEG * deg) - z / CHUTE_LIP_R
		var c1: float = sqrt(maxf(0.0, 1.0 - s1 * s1))
		return TOP_Y - CHUTE_LIP_R * (c1 - cos(CHUTE_TOP_DEG * deg))
	var s2: float = sin(CHUTE_MID_DEG * deg) - (z - CHUTE_MID_Z) / CHUTE_TOE_R
	var c2: float = sqrt(maxf(0.0, 1.0 - s2 * s2))
	return CHUTE_MID_Y + CHUTE_TOE_R * (cos(CHUTE_MID_DEG * deg) - c2)


func _arc_z_samples(count: int) -> Array:
	# Spacing along the arc, not along z: sampled by z the top of the chute is nearly
	# vertical and consecutive slices are metres apart, so the mesh came out as a
	# staircase. Equal steps of the angle are equal steps along the curve.
	var out: Array = []
	var deg: float = PI / 180.0
	var th1: float = CHUTE_TOP_DEG * deg
	var th2: float = CHUTE_MID_DEG * deg
	var na: int = maxi(3, int(round(float(count) * (CHUTE_TOP_DEG - CHUTE_MID_DEG) / CHUTE_TOP_DEG)))
	for i in na + 1:
		var th: float = th1 + (th2 - th1) * float(i) / float(na)
		out.append(CHUTE_LIP_R * (sin(th1) - sin(th)))
	var nb: int = maxi(3, count - na)
	for i in range(1, nb + 1):
		var th: float = th2 * (1.0 - float(i) / float(nb))
		out.append(SLOPE_END_Z - CHUTE_TOE_R * sin(th))
	return out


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
	var zs: Array = _arc_z_samples(steps)
	zs.append(z_end)
	for i in zs.size():
		var z: float = float(zs[i])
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
	body.physics_material_override = _track_mat()
	# Solid wedges, not one two-sided surface. A concave triangle surface has no
	# thickness: a prop arriving at 25 m/s crossed it between two frames and kept going
	# through the floor. Twenty closed wedges are cheap and cannot be tunnelled.
	var wedges: int = 64
	var za_list: Array = _arc_z_samples(wedges)
	za_list.append(r + 0.8)
	for i in wedges:
		var za: float = float(za_list[i])
		var zb: float = float(za_list[i + 1])
		var ya: float = _surface_y(za)
		var yb: float = _surface_y(zb)
		# The slab is thickened along the surface normal, not straight down. Down is fine
		# on the flat run-out, but the top of the chute is close to vertical, and 1.5 m
		# "down" there is only a 0.3 m wall for a prop travelling at 20 m/s to get through.
		var m: float = (yb - ya) / maxf(0.0001, zb - za)
		var oa: Vector3 = Vector3(0.0, -1.5, 1.5 * m) / sqrt(1.0 + m * m)
		var ob: Vector3 = oa
		var pts: PackedVector3Array = PackedVector3Array([
			Vector3(-HALF_W, ya, za), Vector3(HALF_W, ya, za),
			Vector3(-HALF_W, yb, zb), Vector3(HALF_W, yb, zb),
			Vector3(-HALF_W, ya, za) + oa, Vector3(HALF_W, ya, za) + oa,
			Vector3(-HALF_W, yb, zb) + ob, Vector3(HALF_W, yb, zb) + ob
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
	while z < SLOPE_START_Z - 0.01:
		zs.append(z)
		z += 1.2
	for zz in _arc_z_samples(26):
		zs.append(float(zz))
	z = SLOPE_END_Z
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
	body.physics_material_override = _track_mat()
	# One closed box for the whole side, straight and taller than any bounce. A concave
	# triangle strip is a zero-volume surface: at 20 m/s a prop passed through it and
	# ended up off the course, and the solver has to guess which side it is on.
	var shape: CollisionShape3D = CollisionShape3D.new()
	var slab: BoxShape3D = BoxShape3D.new()
	# Tall enough that nothing leaving the chute at 35 m/s clears the top of the wall.
	var wall_h: float = TOP_Y + 14.0
	slab.size = Vector3(0.30, wall_h, RUN_END_Z + 0.6 - PLATFORM_Z)
	shape.shape = slab
	shape.position = Vector3(side * (HALF_W + 0.03), wall_h * 0.5 - 5.0, (RUN_END_Z + 0.6 + PLATFORM_Z) * 0.5)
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

	# Nothing but the models themselves. The plate behind each prop was a card in a
	# carousel; without it the row reads as five objects floating in front of you.
	for kind in ITEMS:
		var id: String = str(kind)
		var holder: Node3D = Node3D.new()
		holder.name = id
		holder.position = Vector3(0.0, TOP_Y + 2.65, -2.4)
		_shelf_root.add_child(holder)

		var visual: Node3D = _make_item_visual(id)
		var vb: AABB = _walk_aabb(visual, Transform3D.IDENTITY)
		# Every prop is scaled to the same footprint. Left at their authored sizes a
		# container was twice the height of a sphere and the row read as broken, not as
		# a line-up; the picking row is a menu, so they are all the same size.
		var span: float = maxf(vb.size.x, maxf(vb.size.y, vb.size.z))
		var sc: float = clampf(MODEL_SPAN / maxf(span, 0.01), 0.20, 1.6)
		_model_scale[id] = sc
		# Scale on a wrapper, not on the visual itself: the visual already carries its
		# own normalising transform, and overwriting it doubled these back up to 2.7 m.
		var wrap: Node3D = Node3D.new()
		wrap.scale = Vector3(sc, sc, sc)
		wrap.position = -vb.get_center() * sc
		wrap.add_child(visual)
		holder.add_child(wrap)
		var radius: float = clampf(maxf(vb.size.x, vb.size.z) * 0.5 * sc + 0.06, 0.18, 0.95)
		_ring_cache[id] = radius
		_holder_radius[id] = span * 0.5 * sc

		holder.set_meta(&"hl", _apply_highlight(wrap))

		var name_tag: Label3D = Label3D.new()
		name_tag.name = "Name"
		name_tag.text = _item_label(id)
		name_tag.font_size = 34
		name_tag.pixel_size = 0.0034
		name_tag.modulate = Color(1, 1, 1, 1)
		name_tag.outline_size = 18
		name_tag.outline_modulate = Color(0.02, 0.03, 0.06, 1.0)
		name_tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		name_tag.no_depth_test = true
		name_tag.position = Vector3(0, -(span * 0.5 * sc + 0.40), 0.0)
		holder.add_child(name_tag)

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
		holder.set_meta(&"appear", 1.0)
	if _armed >= n:
		_armed = 0
	_update_cards()


func _collect_meshes(node: Node, out: Array) -> void:
	if node is MeshInstance3D:
		out.append(node)
	for child in node.get_children():
		_collect_meshes(child, out)


func _apply_highlight(root: Node3D) -> Array:
	# material_overlay is a second pass over the same geometry, so one fresnel shader
	# gives every prop - whatever materials it shipped with - the same outline.
	var mats: Array = []
	var meshes: Array = []
	_collect_meshes(root, meshes)
	var shader: Shader = load("res://roll/highlight.gdshader")
	for mi in meshes:
		var mat: ShaderMaterial = ShaderMaterial.new()
		mat.shader = shader
		mat.set_shader_parameter("amount", 0.0)
		(mi as MeshInstance3D).material_overlay = mat
		mats.append(mat)
	return mats


func _set_highlight(holder: Node3D, amount: float) -> void:
	var mats: Array = holder.get_meta(&"hl", [])
	for m in mats:
		if m is ShaderMaterial:
			(m as ShaderMaterial).set_shader_parameter("amount", amount)


func _update_cards() -> void:
	# Lays out the arc once per selection. The one that is armed is not snapped bigger
	# here - _tick_cards() eases every model towards its size every frame, so the pick
	# glides from one model to the next instead of jumping.
	if _shelf_root == null:
		return
	var picking: bool = _state == "select" or _state == "aim"
	var n: int = maxi(1, _round_items.size())
	# The row is bent into a U whose two arms reach *forward*, into the course, the way
	# the player is looking - not up into the sky. The pick sits in the valley, nearest
	# and lowest; each step out runs further down the course and a little higher, so the
	# arms frame the hill instead of hanging above the deck.
	var radius: float = 4.2
	var spread: float = 0.40
	var rise: float = 0.06
	var depth: float = 0.92
	var centre: Vector3 = Vector3(0.0, TOP_Y + 1.35, 0.35)
	# Each prop is placed by its distance from the armed one, not by its index. The
	# armed prop is therefore always in the same slot - dead centre - and it is the row
	# that slides when the pick changes, like a loop of objects running past a fixed
	# window. That reads as a carousel instead of a cursor hopping along a shelf.
	var half: float = float(n) * 0.5
	for kind in ITEMS:
		var holder: Node3D = _shelf_root.get_node_or_null(str(kind)) as Node3D
		if holder == null:
			continue
		var slot: int = _round_items.find(str(kind))
		holder.visible = picking and slot >= 0 and (_state != "aim" or slot == _armed)
		if not holder.visible:
			continue
		var d: float = 0.0
		if slot >= 0:
			d = float(slot - _armed)
			if d > half:
				d -= float(n)
			elif d < -half:
				d += float(n)
		var ang: float = d * spread
		# World +x reads as screen left from this camera, so the sine is negated: a
		# positive d lands on the right of the screen, which is what the arrow means.
		var base: Vector3 = centre + Vector3(-radius * sin(ang), rise * d * d, depth * d * d)
		if _state == "aim" and slot == _armed:
			# Held up in front of the face, not parked on the shelf: this is the thing
			# you are about to let go of, and it has to be the biggest object on screen.
			base = Vector3(0.62, TOP_Y + 2.28, -0.95)
		holder.set_meta(&"base_pos", base)
		# One eased scalar drives everything: size, the step forward out of the row and
		# the label colour. So the pick reads as a single gesture travelling along the row.
		var want: float = 1.0 if d == 0.0 else 0.0
		holder.set_meta(&"want_lift", want)
		if not holder.has_meta(&"lift"):
			holder.set_meta(&"lift", want)
		# An item that wrapped from one end of the loop to the other must not be seen
		# travelling across the whole row: it reappears at the far end instead.
		var d_prev: float = float(holder.get_meta(&"d_prev", d))
		if absf(d_prev - d) > half:
			# Wrapped from one end of the loop to the other. It used to teleport; now it
			# shrinks away at the end it is leaving, then reappears small at the far end
			# and grows in - both ends animated, or the departure still reads as a cut.
			holder.set_meta(&"wrap_t", 0.0)
		holder.set_meta(&"d_prev", d)
	_tick_cards(0.0)
	if _marker != null:
		# The hoop lay in the horizontal plane, so from eye level it read as an orange
		# bar skewered through the model. Emphasis on the model itself marks the pick.
		_marker.visible = false


func _tick_cards(delta: float) -> void:
	if _shelf_root == null or not (_state == "select" or _state == "aim"):
		return
	# Exponential ease towards the target: fast enough to answer the press, slow enough
	# to watch. Everything is driven by the same constant so the movement reads as one
	# gesture - position, size and label colour arrive together.
	var k: float = 0.0 if delta <= 0.0 else (1.0 - exp(-11.0 * delta))
	var cam: Camera3D = get_viewport().get_camera_3d()
	for kind in ITEMS:
		var holder: Node3D = _shelf_root.get_node_or_null(str(kind)) as Node3D
		if holder == null or not holder.visible:
			continue
		var base: Vector3 = holder.get_meta(&"base_pos", holder.position)
		var want: float = float(holder.get_meta(&"want_lift", 0.0))
		var lift: float = lerpf(float(holder.get_meta(&"lift", want)), want, k)
		holder.set_meta(&"lift", lift)
		var wt: float = float(holder.get_meta(&"wrap_t", -1.0))
		if wt >= 0.0:
			wt += delta
			holder.set_meta(&"wrap_t", wt)
			var out_u: float = clampf(wt / WRAP_OUT, 0.0, 1.0)
			if out_u < 1.0:
				holder.scale = Vector3.ONE * (1.0 + 0.34 * lift) * lerpf(1.0, 0.16, out_u)
				var tag_out: Label3D = holder.get_node_or_null("Name") as Label3D
				if tag_out != null:
					tag_out.modulate.a = 1.0 - out_u
				_set_highlight(holder, lift * (1.0 - out_u))
				continue
			holder.set_meta(&"wrap_t", -1.0)
			holder.position = base
			holder.set_meta(&"appear", 0.0)
		var k2: float = 0.0 if delta <= 0.0 else (1.0 - exp(-9.5 * delta))
		var grow: float = lerpf(float(holder.get_meta(&"appear", 1.0)), 1.0, k2)
		holder.set_meta(&"appear", grow)
		# Position is eased too: the row slides past, it does not snap slot to slot. The
		# small pull towards the viewer belongs to the grow-in, so a prop that has just
		# come round the far side expands into its slot instead of appearing at full size.
		var reach: Vector3 = Vector3(0.0, 0.10, 0.42) * lift + Vector3(0.0, 0.0, -0.45) * (1.0 - grow)
		holder.position = holder.position.lerp(base + reach, k)
		var sc: float = 1.0 + 0.34 * lift
		holder.scale = Vector3.ONE * sc * lerpf(0.20, 1.0, grow)
		var held: bool = _state == "aim" and str(kind) == _armed_kind()
		if held:
			# WYSIWYG: the model in the hand stands at exactly the angle the body will
			# be released with, so nothing changes at the moment of release.
			holder.rotation = Vector3(deg_to_rad(_aim_pitch), deg_to_rad(_aim_yaw), 0.0)
		elif cam != null:
			var to_cam: Vector3 = cam.global_position - holder.position
			holder.rotation = Vector3(0.0, atan2(to_cam.x, to_cam.z), 0.0)
		_set_highlight(holder, lift)
		var tag: Label3D = holder.get_node_or_null("Name") as Label3D
		if tag != null:
			var lit: Color = Color(1.0, 0.86, 0.42)
			var dim: Color = Color(0.78, 0.84, 0.92)
			tag.modulate = dim.lerp(lit, lift)
			tag.modulate.a = clampf(grow * 1.6, 0.0, 1.0)


func _rotate_items() -> void:
	# A different set every round: the basket used to hold the same eight props from
	# round one to round five, so every round was the same question with the same answer.
	# Five random props, not a sliding window over a fixed list: the old shift walked
	# three places along the same eight items, so round two was round one plus two
	# strangers, and by round four the player had memorised the answer.
	var pool: Array = ITEMS.duplicate()
	var tries: int = 0
	var fresh: Array = []
	while true:
		pool.shuffle()
		fresh = pool.slice(0, SET_SIZE)
		tries += 1
		var a: Array = fresh.duplicate()
		var b: Array = _round_items.duplicate()
		a.sort()
		b.sort()
		if tries > 8 or a != b:
			break
	_round_items = fresh.duplicate()
	_apply_item_set()


func _place_marker() -> void:
	if _marker == null:
		return
	var kind: String = _armed_kind()
	# Fit the hoop to the prop's own footprint: a fixed size either slices through
	# a wide prop or floats way outside a thin one.
	var radius: float = _ring_radius(kind)
	var k: float = radius * 1.30 / 1.08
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


func _arrow_texture() -> ImageTexture:
	# Drawn once at load: a real arrow - shaft plus a sharp head - instead of two bars
	# butted together. Supersampled 4x4 so the point does not stair-step.
	var n: int = 128
	var img: Image = Image.create(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	var sub: int = 4
	var cx: float = float(n) * 0.5
	for y in n:
		for x in n:
			var hits: int = 0
			for sy in sub:
				for sx in sub:
					var px: float = float(x) + (float(sx) + 0.5) / float(sub)
					var py: float = float(y) + (float(sy) + 0.5) / float(sub)
					if _arrow_inside(px, py, float(n)):
						hits += 1
			if hits > 0:
				var a: float = float(hits) / float(sub * sub)
				img.set_pixel(x, y, Color(0.99, 0.62, 0.16, a))
	return ImageTexture.create_from_image(img)


func _arrow_inside(px: float, py: float, w: float) -> bool:
	var cy: float = w * 0.5
	# Shaft, then the head: a triangle whose half-width shrinks to zero at the tip.
	if px >= 0.08 * w and px <= 0.60 * w and absf(py - cy) <= 0.078 * w:
		return true
	var base_x: float = 0.60 * w
	var tip_x: float = 0.965 * w
	if px >= base_x and px <= tip_x:
		var t: float = (px - base_x) / (tip_x - base_x)
		return absf(py - cy) <= 0.315 * w * (1.0 - t)
	return false


func _arrow_point(dir: int) -> Vector3:
	# Sits on the arm of the row itself: same depth as the outermost prop, pushed
	# sideways past it. Fixed in the world, so walking around the basket keeps them
	# attached to the basket instead of sliding across the glass.
	var half: float = float(maxi(1, _round_items.size())) * 0.5
	var d: float = maxf(1.6, half - 0.5) * float(dir)
	var p: Vector3 = _row_point(d)
	p.x -= float(dir) * 2.05
	p.y -= 0.10
	return p


func _row_point(d: float) -> Vector3:
	var centre: Vector3 = Vector3(0.0, TOP_Y + 1.35, 0.35)
	var ang: float = d * 0.40
	return centre + Vector3(-4.2 * sin(ang), 0.06 * d * d, 0.92 * d * d)


func _row_axis() -> Vector3:
	# The row's own left-to-right direction, read off the curve in its local frame.
	# Fixed to the table, not to the camera: the arrows consult it every frame so they
	# still know which side they are on from any seat in the room, but they never tilt.
	return (_row_point(0.35) - _row_point(-0.35)).normalized()


func _build_world_arrows() -> void:
	# Fixed screen keys beside the action button, on purpose. These used to be 2D
	# sprites pinned to world points on the row's arms: the camera then dragged them
	# across the glass, and past the side view the pair stacked on one spot. A thumb
	# has to find the same place every time, so nothing here is projected.
	if _arrow_root != null:
		return
	_arrow_root = CanvasLayer.new()
	_arrow_root.name = "RowArrows"
	_arrow_root.layer = 30
	add_child(_arrow_root)
	for dir in [-1, 1]:
		var w: float = 118.0
		var h: float = 116.0
		var box: Panel = Panel.new()
		box.name = "ArrowL" if dir < 0 else "ArrowR"
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.anchor_top = 1.0
		box.anchor_bottom = 1.0
		# Flanking the action key, not hugging the screen edges: at the edges the
		# thumbs have to travel past the whole button row to reach them. Anchored to
		# the centre, so the bracket stays welded to the big key at any width.
		box.anchor_left = 0.5
		box.anchor_right = 0.5
		var dx: float = float(dir) * (CENTER_KEY_W * 0.5 + ARROW_GAP + w * 0.5)
		box.offset_left = dx - w * 0.5
		box.offset_right = dx + w * 0.5
		box.offset_top = -236.0 - h
		box.offset_bottom = -236.0
		var sb: StyleBoxFlat = StyleBoxFlat.new()
		sb.bg_color = Color(0.09, 0.07, 0.05, 0.92)
		sb.border_color = Color(0.98, 0.66, 0.24) if dir < 0 else Color(0.58, 0.92, 0.58)
		sb.set_border_width_all(3)
		sb.set_corner_radius_all(24)
		box.add_theme_stylebox_override("panel", sb)
		var label: Label = Label.new()
		label.text = "<" if dir < 0 else ">"
		label.add_theme_font_size_override("font_size", 62)
		label.add_theme_color_override("font_color", Color(0.99, 0.94, 0.82))
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		box.add_child(label)
		box.visible = false
		_arrow_root.add_child(box)
		if dir < 0:
			_arrow_l = box
		else:
			_arrow_r = box



func _tick_world_arrows(delta: float) -> void:
	if _arrow_l == null or _arrow_r == null:
		return
	# No projection and no side-swapping any more: the pair is a fixed bracket, so
	# the only feedback left is a colour kick. Size stays put, which keeps the touch
	# rect exactly under the graphics.
	_pop_l = maxf(0.0, _pop_l - delta * 3.4)
	_pop_r = maxf(0.0, _pop_r - delta * 3.4)
	var live: bool = _state == "select"
	for pair in [[_arrow_l, _pop_l], [_arrow_r, _pop_r]]:
		var box: Control = pair[0]
		var pop: float = float(pair[1])
		box.visible = live
		if live:
			box.modulate = Color(1.0 + 0.3 * pop, 1.0 + 0.3 * pop, 1.0 + 0.3 * pop, 1.0)



func _make_button(root: Control, nm: String, text: String, width: float, height: float, dx: float, bottom: float, accent: Color, font: int) -> Panel:
	var panel: Panel = Panel.new()
	panel.name = nm
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box: StyleBoxFlat = StyleBoxFlat.new()
	box.bg_color = Color(0.05, 0.06, 0.10, 0.88)
	box.border_color = accent
	box.set_border_width_all(3)
	box.set_corner_radius_all(26)
	panel.add_theme_stylebox_override("panel", box)
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 1.0
	panel.anchor_bottom = 1.0
	panel.offset_left = dx - width * 0.5
	panel.offset_right = dx + width * 0.5
	panel.offset_top = -bottom - height
	panel.offset_bottom = -bottom
	var label: Label = Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font)
	label.add_theme_color_override("font_color", accent)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_child(label)
	root.add_child(panel)
	panel.visible = false
	return panel


func _button_at(pos: Vector2) -> String:
	# Pure hit test: the same rects the actions use, without firing anything. The touch
	# layer asks this before it decides a press is movement.
	for pair in [[_btn_lock, "lock"], [_btn_edit, "edit"], [_btn_roll, "roll"]]:
		var panel: Panel = pair[0]
		if panel == null or not panel.visible:
			continue
		if panel.get_global_rect().grow(12.0).has_point(pos):
			return str(pair[1])
	return ""


func _button_hit(pos: Vector2) -> bool:
	# Two explicit steps instead of one guess: lock the angle, then send it. A finger
	# lifted after turning the prop must never be mistaken for "go".
	# One key. Picking the prop was the confirm; the angle is whatever the drag
	# left behind, and this sends it. A separate "set angle" then "roll" pair made
	# every turn three taps.
	for pair in [[_btn_lock, "lock"], [_btn_edit, "edit"], [_btn_roll, "roll"]]:
		var panel: Panel = pair[0]
		if panel == null or not panel.visible:
			continue
		if not panel.get_global_rect().grow(12.0).has_point(pos):
			continue
		var fx: Node = get_node_or_null("/root/UiClickFx")
		var tw: Variant = null
		if fx != null:
			fx.call("tick")
			tw = fx.call("bounce", panel)
		if str(pair[1]) == "lock":
			# Only ever the pick-step confirm: one press and the prop is in hand.
			if _state == "select":
				_act_after(tw, "confirm")
		elif str(pair[1]) == "roll":
			_act_after(tw, "roll")
		return true
	return false


func _act_after(tw: Variant, act: String) -> void:
	# Event-driven, not a stopwatch: the state change waits for the key's own bounce
	# to report finished, so the button can never be hidden mid-animation however
	# long that animation happens to be.
	if tw is Tween and is_instance_valid(tw):
		await (tw as Tween).finished
	if act == "confirm" and _state == "select":
		_enter_aim()
	elif act == "roll" and _state == "aim":
		_launch()


func _show_aim_buttons() -> void:
	var aiming: bool = _state == "aim"
	# CONFIRM doubles as the pick key: choosing with the arrows already says which
	# prop you want, so tapping the model first was a step nobody asked for.
	if _btn_lock != null:
		_btn_lock.visible = _state == "select"
	if _btn_edit != null:
		_btn_edit.visible = false
	if _btn_roll != null:
		_btn_roll.visible = aiming
	if _hint_label != null and aiming:
		_hint_label.text = "DRAG THE PROP TO TURN IT  ·  TAP ROLL TO SEND IT"
	elif _hint_label != null and _state == "select":
		_hint_label.text = "TAP < > TO PICK  ·  CONFIRM TAKES IT IN HAND"


func _cycle_step(dir: int) -> bool:
	# The row is laid out by distance from the armed prop, so "next on the right" is
	# simply the next index: the item one step over comes to the centre and everything
	# else slides one slot the other way.
	if _state != "select":
		return false
	var n: int = maxi(1, _round_items.size())
	if _cycle_hold > 0.0:
		return false
	_cycle_hold = WRAP_OUT + 0.02
	# The arrow is a question, not a scroll: "give me the one on the right". So the
	# index steps the way the arrow points and the row slides the other way to make
	# room, which is what a picked-up object looks like.
	_armed = (_armed + dir + n) % n
	_update_cards()
	_update_hud()
	return true


func _arrow_at(pos: Vector2) -> int:
	# Which arrow the point sits on, without stepping anything.
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null:
		return 0
	for pair in [[_arrow_l, -1], [_arrow_r, 1]]:
		var node: Control = pair[0]
		if node == null or not node.visible:
			continue
		if node.get_global_rect().grow(10.0).has_point(pos):
			return int(pair[1])
	return 0


func _arrow_hit(pos: Vector2) -> bool:
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null:
		return false
	for pair in [[_arrow_l, -1], [_arrow_r, 1]]:
		var node: Control = pair[0]
		if node == null or not node.visible:
			continue
		if node.get_global_rect().grow(10.0).has_point(pos):
			if _cycle_step(int(pair[1])):
				if int(pair[1]) < 0:
					_pop_l = 1.0
				else:
					_pop_r = 1.0
				var fx: Node = get_node_or_null("/root/UiClickFx")
				if fx != null:
					fx.call("tick")
					fx.call("bounce", node, 0.9)
			return true
	return false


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
	var eye: Vector3 = body.global_position + Vector3.UP * 1.30 - dir * 2.10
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

	# The row's arrows are part of the row: two chevrons hanging off the ends of the
	# basket in the world, not a screen overlay.
	_build_world_arrows()
	_btn_lock = _make_button(root, "BtnLock", "CONFIRM", CENTER_KEY_W, 116.0, 0.0, 236.0, Color(0.98, 0.66, 0.24), 50)
	_btn_roll = _make_button(root, "BtnRoll", "ROLL", CENTER_KEY_W, 116.0, 0.0, 236.0, Color(0.58, 0.92, 0.58), 52)
	_btn_edit = _make_button(root, "BtnEdit", "EDIT", 168.0, 96.0, 0.0, 380.0, Color(0.72, 0.76, 0.84), 34)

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



# --- round flow ----------------------------------------------------------

func _refresh_picks() -> void:
	# Nothing about the field is public until the player has committed: otherwise the
	# bots' models are a cheat sheet and the round is decided before it starts.
	var on: bool = _picks_revealed
	if _state == "aim" and not _angle_locked:
		on = false
	for i in AI_COUNT:
		var holder: Node3D = get_node_or_null("Opponent%d" % (i + 1)) as Node3D
		if holder == null:
			continue
		var model: Node3D = holder.get_node_or_null("PickModel") as Node3D
		if model != null:
			model.visible = on
		for c in holder.get_children():
			if c is Label3D:
				(c as Label3D).visible = on and _picks_revealed and not (_state == "aim" and not _angle_locked)


func _reveal_picks() -> void:
	_picks_revealed = true
	_refresh_picks()


func _opponent_tags(on: bool) -> void:
	# While the prop is in your hand it sits right in front of the middle bot, and three
	# floating name plates through your object read as a bug. The bots' picks stay listed
	# on the board and come back the instant the prop is released.
	for i in AI_COUNT:
		var holder: Node3D = get_node_or_null("Opponent%d" % (i + 1)) as Node3D
		if holder == null:
			continue
		for c in holder.get_children():
			if c is Label3D:
				(c as Label3D).visible = on


func _aim_quat() -> Quaternion:
	var b: Basis = Basis.from_euler(Vector3(deg_to_rad(_aim_pitch), deg_to_rad(_aim_yaw), 0.0))
	return b.get_rotation_quaternion()


func _aim_spin(rel: Vector2) -> void:
	# Direct manipulation: the face of the object follows the thumb. Drag right turns
	# its front to the right, drag down tips its front towards you. The signs were the
	# other way round because the old mapping was written from the camera's point of
	# view instead of from the object's; both axes are flipped together so the object
	# stays under the finger on the diagonal too.
	# Both axes wrap instead of stopping: the pitch used to clamp at +-72 degrees, so
	# a prop that needed to start upside down - a drum on its rim, a box on its corner -
	# simply could not be turned past that and the thumb hit an invisible wall.
	_aim_yaw = fposmod(_aim_yaw + rel.x * AIM_SENS_X, 360.0)
	_aim_pitch = wrapf(_aim_pitch + rel.y * AIM_SENS_Y, -180.0, 180.0)
	_aim_move += absf(rel.x) + absf(rel.y)


func _held_screen_hit(pos: Vector2) -> bool:
	# The one prop that is in the hand: in aim the rest of the row is invisible, so the
	# disc here is the whole grab target. Same disc maths as the pick hit test, with a
	# floor so the object is still grabbable when the camera is pulled far out.
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null or _shelf_root == null:
		return false
	var holder: Node3D = _shelf_root.get_node_or_null(_armed_kind()) as Node3D
	if holder == null or not holder.visible:
		return false
	var p: Vector3 = holder.global_position
	if cam.is_position_behind(p):
		return false
	var c: Vector2 = cam.unproject_position(p)
	var r3: Vector2 = cam.unproject_position(p + cam.global_transform.basis.x * (0.55 * holder.scale.x))
	var hit_r: float = maxf(56.0, c.distance_to(r3) + 24.0)
	return c.distance_to(pos) <= hit_r


func pinch_allowed() -> bool:
	# The roller scene used to take the whole screen: one finger anywhere spun the prop,
	# so a two-finger pinch was impossible and the look pad was dead. The view can be
	# pinched here now; it is refused only while a prop drag owns a finger.
	return _aim_grab < 0 and _grab_touch < 0


func _enter_aim() -> void:
	# Second step of the pick: the prop is now in your hand, not on the shelf.
	_state = "aim"
	_aim_touch = false
	_aim_move = 0.0
	_aim_grab = -1
	_grab_touch = -1
	_grab_slot = -1
	# Unlocked on entry: dragging has to spin the prop the moment it comes to hand.
	# Locking happens only when the player confirms the angle.
	_angle_locked = false
	_show_aim_buttons()
	_opponent_tags(false)
	_update_cards()
	_update_hud()


func _start_round() -> void:
	_round += 1
	_state = "select"
	_rotate_items()
	_armed = 0
	_swipe = 0.0
	_aim_yaw = 0.0
	_aim_pitch = 0.0
	_aim_touch = false
	_aim_move = 0.0
	_aim_grab = -1
	_grab_touch = -1
	_grab_slot = -1
	_angle_locked = false
	_show_aim_buttons()
	_end_delay = 0.0
	_racers.clear()
	_pov_rec = {}
	_pov_seeded = false
	if _banner != null:
		_banner.text = ""
	for child in _rollers_root.get_children():
		child.queue_free()
	_remote.clear()
	# Opponents pick before the drop, so the player can read the field and answer it.
	_picks_revealed = false
	_ai_picks = []
	_ai_angles = []
	for i in AI_COUNT:
		_ai_picks.append(_ai_pick(_ai_picks))
		# Each bot commits to an angle too, so the field is readable before the drop:
		# a drum on its side is a very different race from a drum stood on its end.
		_ai_angles.append(Vector2(randf_range(0.0, 360.0), randf_range(-40.0, 40.0)))
	for i in _ai_picks.size():
		_tag_opponent(i, str(_ai_picks[i]))
	_refresh_picks()
	_place_marker()
	_update_cards()
	if _hint_label != null:
		_hint_label.text = "TAP THE PROP YOU WANT  ·  IT ROLLS DOWN THE CHUTE"
	_update_hud()


func _armed_kind() -> String:
	if _round_items.is_empty():
		return str(ITEMS[0])
	return str(_round_items[clampi(_armed, 0, _round_items.size() - 1)])


func _ui_claim(pos: Vector2) -> bool:
	# The row's own controls answer first. A press that lands on an arrow, on a prop or
	# on the angle buttons belongs to them - the movement stick must not appear under
	# that thumb, or the player sees a joystick jump to wherever they tapped.
	if _state == "select":
		if _arrow_at(pos) != 0:
			return true
		if _button_at(pos) != "":
			return true
		if _item_screen_hit(pos) >= 0:
			return true
	elif _state == "aim":
		if _button_at(pos) != "":
			return true
		# The prop in the hand owns its own finger too: a press there must not summon
		# the movement stick underneath the thumb that is turning it.
		if _held_screen_hit(pos):
			return true
	return false


func _ui_swallows(pos: Vector2) -> bool:
	# The touch HUD (MOVE pad, FIRE / AIM / JUMP / MENU) sits on top of the world; a
	# tap there must not pick a prop that happens to be behind the button.
	for node in get_tree().get_nodes_in_group("touch_ui"):
		if node.has_method("blocks_world") and bool(node.call("blocks_world", pos)):
			return true
	return false


func _item_screen_hit(pos: Vector2) -> int:
	# Screen-space disc around each model, sized by its current scale so the lifted and
	# armed ones read as bigger targets.
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null or _shelf_root == null:
		return -1
	var best: int = -1
	var best_d: float = 1.0e9
	var index: int = 0
	for kind in _round_items:
		var holder: Node3D = _shelf_root.get_node_or_null(str(kind)) as Node3D
		if holder != null and holder.visible:
			var p: Vector3 = holder.global_position
			if not cam.is_position_behind(p):
				var c: Vector2 = cam.unproject_position(p)
				var r3: Vector2 = cam.unproject_position(p + cam.global_transform.basis.x * (0.52 * holder.scale.x))
				var hit_r: float = maxf(28.0, c.distance_to(r3) + 18.0)
				var d: float = c.distance_to(pos)
				if d < hit_r and d < best_d:
					best_d = d
					best = index
		index += 1
	return best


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
	if best < 0 or best_dist > 120.0:
		return
	# Tap the armed model to send it down; tapping a different one only moves the
	# selection, so a stray finger never launches something by accident.
	if best == _armed:
		_enter_aim()
		return
	_armed = best
	_update_cards()
	_update_hud()


func _launch() -> void:
	# Tap the armed prop and it *travels* to the chute: the same body the race will use
	# is built where the model stands, held frozen, and eased onto the ramp. Nothing is
	# teleported, and the drop does not begin until the prop has arrived.
	if not (_state == "select" or _state == "aim"):
		return
	_state = "cue"
	_cue_t = 0.0
	_show_aim_buttons()
	_reveal_picks()
	_opponent_tags(true)
	if _hint_label != null:
		_hint_label.text = ""
	var kind: String = _armed_kind()
	var holder: Node3D = _shelf_root.get_node_or_null(kind) as Node3D
	_cue_from_q = Quaternion.IDENTITY
	if holder != null:
		_cue_from = holder.global_position
		_cue_from_q = holder.global_transform.basis.get_rotation_quaternion()
	else:
		_cue_from = _start_point(1)
	_cue_to = _start_point(1)
	# The row goes away in the same frame the prop leaves it, so the audience sees one
	# object moving rather than a model disappearing and another falling.
	_update_cards()

	var rec: Dictionary = _add_racer("YOU", kind, _cue_from)
	var body: RigidBody3D = rec["body"]
	body.global_position = _cue_from
	_cue_to_q = _cue_from_q
	body.quaternion = _cue_from_q
	body.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	body.freeze = true
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	_cue_body = body
	_cue_vis = body.get_node_or_null("Visual") as Node3D
	if _cue_vis != null:
		# It leaves the row at the size it was shown at there, then settles to race size.
		_cue_vis_base = _cue_vis.scale
		_cue_vis_from = _cue_vis_base * 1.34
		_cue_vis.scale = _cue_vis_from
	rec["done"] = true
	var tag0: Label3D = rec.get("tag", null)
	if tag0 != null:
		tag0.visible = false
	_cue_rec = rec
	_racers.append(rec)
	_pov_rec = rec
	_pov_seeded = false
	if not _pip_on:
		_pip_on = true
		_build_pip()
	_update_hud()


func _tick_cue(delta: float) -> void:
	if _state != "cue":
		return
	_cue_t += delta
	var u: float = clampf(_cue_t / CUE_TIME, 0.0, 1.0)
	# Smoothstep: no jerk at either end, so it reads as the prop being carried over.
	var e: float = u * u * (3.0 - 2.0 * u)
	if _cue_body != null and is_instance_valid(_cue_body):
		# A shallow arc above the straight line - a prop sliding through the air on a
		# string looks like a UI element; one that hops looks like an object.
		_cue_body.global_position = _cue_from.lerp(_cue_to, e) + Vector3.UP * (sin(PI * u) * 0.55)
		_cue_body.quaternion = _cue_from_q.slerp(_cue_to_q, e)
	if _cue_vis != null and is_instance_valid(_cue_vis):
		_cue_vis.scale = _cue_vis_from.lerp(_cue_vis_base, e)
	if u >= 1.0:
		_release_cue()


func _release_cue() -> void:
	# Physics resumes exactly where the animation ended: same position, same rotation,
	# zero velocity. Gravity alone takes it from here.
	if _cue_body != null and is_instance_valid(_cue_body):
		# Order matters: a frozen body takes its transform from the animation but the
		# physics server keeps the spawn transform, so unfreezing first and then
		# placing it is what actually puts it on the ramp instead of dropping it back
		# where it was born.
		_cue_body.freeze = false
		_cue_body.global_position = _cue_to
		_cue_body.quaternion = _cue_to_q
		_cue_body.linear_velocity = Vector3(0.0, 0.0, THROW_SPEED)
		_cue_body.angular_velocity = Vector3.ZERO
	if _cue_vis != null and is_instance_valid(_cue_vis):
		_cue_vis.scale = _cue_vis_base
	_cue_body = null
	_cue_vis = null
	var rec: Dictionary = _cue_rec
	_cue_rec = {}
	if not rec.is_empty():
		rec["done"] = false
		rec["age"] = 0.0
		rec["still"] = 0.0
		var tag: Label3D = rec.get("tag", null)
		if tag != null:
			tag.visible = true
	_state = "run"
	_spawn_cpus()
	_update_hud()


func _spawn_cpus() -> void:
	# A human who joins takes a CPU's place on the line-up instead of racing beside an
	# extra bot: the field stays four wide.
	for i in AI_COUNT - _remote_count():
		var pick: String = str(_ai_picks[i]) if i < _ai_picks.size() else _ai_pick([])
		var rec: Dictionary = _add_racer("CPU %d" % (i + 1), pick, _start_point(int([0, 2, 3][mini(i, 2)])))
		var a: Vector2 = _ai_angles[i] if i < _ai_angles.size() else Vector2.ZERO
		var body: RigidBody3D = rec["body"]
		body.quaternion = Basis.from_euler(Vector3(deg_to_rad(a.y), deg_to_rad(a.x), 0.0)).get_rotation_quaternion()
		_racers.append(rec)


func _input(event: InputEvent) -> void:
	# Track detector, not a screen-wide pad: every gesture here is owned by the finger
	# that landed on the thing it moves. A drag turns the prop only when that finger
	# started on the held prop, and slides the row only when it started on a prop in
	# the row. The movement stick carries its own index, so walking can never turn the
	# object or cycle the picks any more.
	if event is InputEventScreenDrag:
		_drag_finger(int(event.index), event.relative)
		return
	if event is InputEventMouseMotion:
		# The mouse reports motion rather than drags: it counts as one finger, and only
		# while its button is held on the object it is turning.
		if _aim_grab == MOUSE_GRAB or _grab_touch == MOUSE_GRAB:
			_drag_finger(MOUSE_GRAB, event.relative)
		return
	var at: Vector2 = Vector2.ZERO
	var down: bool = false
	var finger: int = -1
	if event is InputEventScreenTouch:
		at = event.position
		down = event.pressed
		finger = int(event.index)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		at = event.position
		down = event.pressed
		finger = MOUSE_GRAB
	else:
		return
	if _state == "select":
		if down:
			_swipe = 0.0
			_drag_total = 0.0
			_press_at = at
			# Grab means this finger is on a model, and a grab is decided on release:
			# a tap still picks it, a sideways pull slides the row.
			_grab_slot = -1
			_grab_touch = -1
			if _arrow_hit(at):
				return
			if _button_hit(at):
				return
			var slot: int = _item_screen_hit(at)
			if _ui_swallows(at):
				return
			if slot >= 0:
				_grab_slot = slot
				_grab_touch = finger
			else:
				_pick_item_at(at)
			return
		if finger == _grab_touch:
			var was_grab: int = _grab_slot
			_grab_slot = -1
			_grab_touch = -1
			if was_grab >= 0 and _drag_total < 26.0:
				_pick_item_at(_press_at)
		return
	if _state == "aim":
		if down:
			_aim_move = 0.0
			# The key owns its press, the prop owns a press that landed on it, and
			# anything else - the stick, the look pad - owns nothing here.
			if _button_hit(at):
				_aim_grab = -1
				return
			if _held_screen_hit(at):
				_aim_grab = finger
				_aim_touch = true
			else:
				_aim_grab = -1
				_aim_touch = false
			return
		if finger == _aim_grab:
			_aim_grab = -1
			_aim_touch = false
		return


func _drag_finger(index: int, rel: Vector2) -> void:
	if _state == "aim":
		if index == _aim_grab:
			_aim_spin(rel)
		return
	if _state == "select" and _grab_slot >= 0 and index == _grab_touch:
		_drag_total += absf(rel.x)
		_swipe += rel.x
		if absf(_swipe) > SWIPE_STEP:
			_cycle_step(-1 if _swipe > 0.0 else 1)
			_swipe = 0.0


func _drop_all() -> void:
	if _state != "select":
		return
	_state = "run"
	if _hint_label != null:
		_hint_label.text = ""
	_update_cards()

	# Set down on the ramp itself, not in the air over the floor: the prop starts at
	# the top of the chute and comes down it under its own weight.
	var lead: Dictionary = _add_racer("YOU", _armed_kind(), _start_point(1))
	_racers.append(lead)
	# The picture-in-picture rides the *player's own* prop, never an opponent's:
	# in a session that is this machine's racer and nothing else.
	_pov_rec = lead
	_pov_seeded = false
	if not _pip_on:
		_pip_on = true
		_build_pip()

	_spawn_cpus()
	_update_hud()


func _start_point(lane: int) -> Vector3:
	# Four abreast at the same height on the top of the arc, so nobody starts half a metre
	# lower than the next and every shape gets the same run-up.
	var x: float = -3.6 + 2.4 * float(lane)
	var z: float = START_Z
	return Vector3(x, _surface_y(z) + START_CLEAR, z)


func _tag_opponent(index: int, kind: String) -> void:
	var holder: Node3D = get_node_or_null("Opponent%d" % (index + 1)) as Node3D
	if holder == null:
		return
	var ang: Vector2 = _ai_angles[index] if index < _ai_angles.size() else Vector2.ZERO
	# The pick itself, held above the bot: an opponent's choice is worth reading before
	# the drop, not just its name. Same normalised visual the shelf uses, same angle the
	# body will be released with.
	var pit: Node3D = holder.get_node_or_null("PickModel") as Node3D
	if pit == null:
		pit = Node3D.new()
		pit.name = "PickModel"
		pit.scale = Vector3(0.46, 0.46, 0.46)
		holder.add_child(pit)
	for c in pit.get_children():
		c.queue_free()
	pit.position = Vector3(0, 2.30, 0.10)
	var visual: Node3D = _make_item_visual(kind)
	visual.rotation = Vector3(deg_to_rad(ang.y), deg_to_rad(ang.x), 0.0)
	pit.add_child(visual)

	var tag: Label3D = holder.get_node_or_null("Pick") as Label3D
	if tag == null:
		tag = Label3D.new()
		tag.name = "Pick"
		tag.font_size = 30
		tag.pixel_size = 0.0024
		tag.modulate = Color(0.55, 0.95, 0.85)
		tag.position = Vector3(0, 1.16, 0)
		holder.add_child(tag)
	tag.text = "%s  %d°" % [_item_label(kind), int(round(ang.x))]
	tag.visible = false
	_refresh_picks()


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
	body.angular_damp = 0.30
	# Pure gravity, just a heavier planet. The project now runs at 28 m/s^2 rather than
	# Earth's 9.8, because a real 9.8 makes a 12 m drop hang for a second and a half and
	# every impact lands soft. 1.0 here means props share that world gravity; the extra
	# multiplier this used to carry would now stack to 56.
	body.gravity_scale = 1.3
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
	body.linear_velocity = Vector3(0.0, 0.0, THROW_SPEED)

	var visual: Node3D = _make_item_visual(id)
	visual.name = "Visual"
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
	tag.font_size = 40
	tag.pixel_size = 0.0032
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


func _my_roller_body() -> RigidBody3D:
	# The one prop this machine owns. Everyone else's crate slamming into the deck is
	# not this player's impact: buzzing for it made the whole field feel like it was
	# happening inside the phone.
	var own: Variant = _pov_rec.get("body", null) if not _pov_rec.is_empty() else null
	if own != null and is_instance_valid(own):
		return own as RigidBody3D
	for rec in _racers:
		if bool(rec.get("player", false)):
			var b: Variant = rec.get("body", null)
			if b != null and is_instance_valid(b):
				return b as RigidBody3D
	return null


func _on_roll_hit(_other: Node, body: RigidBody3D) -> void:
	if body == null or not is_instance_valid(body):
		return
	if body != _my_roller_body():
		return
	var speed: float = body.linear_velocity.length()
	if speed < 3.2:
		return
	var now: int = Time.get_ticks_msec()
	if now - _haptic_at < 110:
		return
	_haptic_at = now
	var ms: int = clampi(int(remap(speed, 3.2, 24.0, 10.0, 60.0)), 10, 60)
	var amp: float = clampf(remap(speed, 3.2, 24.0, 0.35, 1.0), 0.3, 1.0)
	# A picture-shake as well: the web build cannot vibrate on an iPhone at all, and a
	# silent hit on a 5x-gravity slam felt like nothing had happened.
	_shake = maxf(_shake, clampf(remap(speed, 3.2, 30.0, 0.02, 0.09), 0.02, 0.09))
	_haptic(ms, amp)


func _haptic(ms: int, amp: float) -> void:
	# Three ways to say "something hit":
	#   1. browser  -> navigator.vibrate. Android Chrome does it, iOS Safari has no
	#      Vibration API at all, so an iPhone page can never buzz.
	#   2. native   -> Input.vibrate_handheld. That covers Android and iOS builds (an
	#      iOS app does have the motor even though the page does not) and the Android
	#      / Windows tablets that expose a touch rumble.
	#   3. pads     -> anybody with a controller connected gets real rumble, on any
	#      desktop platform, because GameInput / XInput are what actually drive it.
	var buzzed: bool = false
	if OS.has_feature("web"):
		# Speed, not strength: the Vibration API takes milliseconds and ignores
		# amplitude. On a page that has not been touched yet this is a quiet no-op.
		JavaScriptBridge.eval("(function(){try{if(navigator.vibrate){navigator.vibrate(%d);}}catch(e){}})()" % ms)
		buzzed = true
	elif OS.has_feature("mobile") or DisplayServer.is_touchscreen_available():
		Input.vibrate_handheld(ms, amp)
		buzzed = true
	# Controller rumble: Windows tablets and hybrids usually have one attached, and
	# start_joy_vibration is the only haptic API that is actually portable.
	for pad in Input.get_connected_joypads():
		Input.start_joy_vibration(int(pad), amp * 0.55, amp, float(ms) / 1000.0)
		buzzed = true
	if not buzzed:
		# Nothing on this machine can shake; the camera shake still fires, so the hit
		# is never silent.
		pass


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
		_hint_label.text = "TAP A PROP TO PLAY THE NEXT MATCH"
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
	_keep_on_map()
	_tick_cards(delta)
	_tick_world_arrows(delta)
	if _cycle_hold > 0.0:
		_cycle_hold = maxf(0.0, _cycle_hold - delta)

	if input_sync != null:
		input_sync.aiming = false
		# Picking and turning are the same gesture as looking around: on a phone the
		# right-hand look pad would eat every drag. The pad is dead until the prop is
		# away, and comes back the moment the race starts.
		input_sync.look_locked = _state == "aim" or (_state == "select" and _grab_slot >= 0)

	if _state == "cue":
		_tick_cue(delta)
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
		if _restart_lock <= 0.0:
			_restart_match()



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
	if _state == "select":
		_armed_label.text = "TAP A PROP TO ROLL"
	elif _state == "aim":
		_armed_label.text = "%s   %d°" % [_item_label(kind), int(round(_aim_yaw))]
	else:
		_armed_label.text = ""

	var rows: Array = []
	if _state == "select" or _state == "aim":
		var ang: String = "%d°" % int(round(_aim_yaw)) if _state == "aim" else "--"
		rows.append("> YOU   %s   %s" % [_item_label(kind), ang])
		for i in _ai_picks.size():
			if not _picks_revealed:
				rows.append("  CPU %d   --" % (i + 1))
				continue
			var a: Vector2 = _ai_angles[i] if i < _ai_angles.size() else Vector2.ZERO
			rows.append("  CPU %d   %s   %d°" % [i + 1, _item_label(str(_ai_picks[i])), int(round(a.x))])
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
