class_name CannonWeapon
extends Node3D

# The heavy cannon of the red robots, rebuilt as a weapon the player can carry.
#
# The beam is not an imitation any more: it is the robots' own raymesh with their
# own LaserShader, driven by hand instead of by their AnimationPlayer. That shader
# clips the 80 m mesh to `clip` and stretches its radius with `traversal_scale`,
# which is exactly what the enemy animation does, so the player shot looks like
# the enemy shot down to the noise and the falloff.

const CHARGE_FULL: float = 1.10
const CHARGE_MIN: float = 0.32
const BEAM_LIFE: float = 0.34
const COOLDOWN: float = 0.85
const RANGE: float = 400.0

const BEAM_MESH: String = "res://enemies/red_robot/laser/raymesh.mesh"
const BEAM_MATERIAL: String = "res://enemies/red_robot/laser/LaserMaterial.tres"
const IMPACT_SCENE: String = "res://enemies/red_robot/laser/impact_effect/impact_effect.tscn"

var player_input: Node = null

var _pivot: Node3D = null
var _beam: MeshInstance3D = null
var _mat: ShaderMaterial = null
var _muzzle: MeshInstance3D = null
var _charge_sound: AudioStreamPlayer3D = null
var _shot_sound: AudioStreamPlayer3D = null

var _charge: float = 0.0
var _beam_life: float = 0.0
var _cool: float = 0.0
var _holding: bool = false
var _flash: float = 0.0
var _blasts: Array = []
var _spark: CPUParticles3D = null


func _ready() -> void:
	_build()


func _build() -> void:
	_pivot = Node3D.new()
	_pivot.name = "CannonPivot"
	add_child(_pivot)

	var mesh: Mesh = load(BEAM_MESH)
	_mat = (load(BEAM_MATERIAL) as ShaderMaterial).duplicate() as ShaderMaterial
	# The enemy AnimationPlayer normally writes these; nobody writes them here, so
	# they are set once and only `clip` changes per shot.
	_mat.set_shader_parameter("cutoff_value", 0.45)
	_mat.set_shader_parameter("energy", 1.7)
	_mat.set_shader_parameter("traversal_scale", 2.40)
	_mat.set_shader_parameter("color1", Color(1.0, 0.12, 0.06, 1.0))
	_mat.set_shader_parameter("uv_scale", Vector2(15.0, 0.5))
	_mat.set_shader_parameter("offset_uv_x", 0.0)
	_mat.set_shader_parameter("clip", 0.0)

	_beam = MeshInstance3D.new()
	_beam.name = "Beam"
	_beam.mesh = mesh
	_beam.material_override = _mat
	_beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_beam.visible = false
	_pivot.add_child(_beam)

	# Muzzle: a small hot dot at the origin of the beam (circle.mesh is the 80 m
	# tube the enemy uses, far too long to sit on a hand).
	_muzzle = MeshInstance3D.new()
	_muzzle.name = "Muzzle"
	var dot: SphereMesh = SphereMesh.new()
	dot.radius = 0.14
	dot.height = 0.28
	dot.radial_segments = 12
	dot.rings = 6
	_muzzle.mesh = dot
	var dot_mat: StandardMaterial3D = StandardMaterial3D.new()
	dot_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dot_mat.albedo_color = Color(1.0, 0.55, 0.30, 1.0)
	dot_mat.emission_enabled = true
	dot_mat.emission = Color(1.0, 0.42, 0.18)
	dot_mat.emission_energy_multiplier = 8.0
	dot_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dot_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_muzzle.material_override = dot_mat
	_muzzle.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_muzzle.visible = false
	_pivot.add_child(_muzzle)

	# Muzzle sparks and smoke: a short CPU burst at the barrel, which is the only
	# thing the eye can catch when the beam itself runs away from the camera.
	_spark = CPUParticles3D.new()
	_spark.name = "MuzzleSpark"
	_spark.emitting = false
	_spark.one_shot = true
	_spark.explosiveness = 0.95
	_spark.amount = 34
	_spark.lifetime = 0.45
	_spark.local_coords = true
	_spark.direction = Vector3(0, 0, -1)
	_spark.spread = 26.0
	_spark.initial_velocity_min = 4.0
	_spark.initial_velocity_max = 11.0
	_spark.gravity = Vector3(0, -1.4, 0)
	_spark.scale_amount_min = 0.05
	_spark.scale_amount_max = 0.13
	_spark.color = Color(1.0, 0.72, 0.30, 1.0)
	_spark.mesh = _spark_mesh(Color(1.0, 0.55, 0.18, 1.0))
	_pivot.add_child(_spark)

	_charge_sound = AudioStreamPlayer3D.new()
	_charge_sound.stream = load("res://enemies/red_robot/audio/charge.ogg")
	_charge_sound.unit_size = 12.0
	add_child(_charge_sound)

	_shot_sound = AudioStreamPlayer3D.new()
	_shot_sound.stream = load("res://enemies/red_robot/audio/shoot.ogg")
	_shot_sound.unit_size = 18.0
	add_child(_shot_sound)


func _spark_mesh(tint: Color) -> Mesh:
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(0.16, 0.16)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.albedo_color = tint
	mat.emission_enabled = true
	mat.emission = tint
	mat.emission_energy_multiplier = 5.0
	mat.no_depth_test = true
	quad.material = mat
	return quad


func _set_beam(length: float) -> void:
	if _mat == null:
		return
	# `clip` is the enemy's own length control; uv_scale keeps the noise density
	# constant no matter how far the shot reaches.
	_mat.set_shader_parameter("clip", maxf(0.0, length))
	# The shader squashes UV.x by clip/80 as it stretches the 80 m mesh, so the
	# scale has to grow inversely to keep the noise density the same as the enemy's
	# 15 repeats — otherwise a long shot turns into a handful of blotches.
	_mat.set_shader_parameter("uv_scale", Vector2(clampf(15.0 * 80.0 / maxf(1.0, length), 6.0, 900.0), 0.5))
	if _beam != null:
		_beam.visible = length > 0.02


func _player() -> Node3D:
	if player_input == null:
		return null
	return player_input.get_parent() as Node3D


func _muzzle_point() -> Vector3:
	var player: Node3D = _player()
	if player == null:
		return global_position
	if player_input != null and player_input.has_method(&"is_first_person") and player_input.is_first_person():
		return player_input.get_fp_muzzle()
	var marker: Node3D = player.get_node_or_null(^"PlayerModel/Robot_Skeleton/Skeleton3D/GunBone/ShootFrom") as Node3D
	return marker.global_position if marker != null else player.global_position + Vector3(0, 1.6, 0)


func _aim_dir() -> Vector3:
	# Fire along the camera's real view axis. The camera base quaternion is the rig
	# the boom hangs off, and its -Z points at the player from behind, which is why
	# the beam kept coming out backwards.
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam != null:
		return -cam.global_transform.basis.z.normalized()
	if player_input != null and player_input.has_method(&"get_camera_base_quaternion"):
		var b: Basis = Basis(player_input.get_camera_base_quaternion())
		return -b.z.normalized()
	return -global_transform.basis.z


func _basis_z_along(dir: Vector3) -> Basis:
	# The raymesh is 80 m long along -Z, so the beam's -Z has to point where the
	# shot goes.
	var d: Vector3 = dir.normalized()
	var up: Vector3 = Vector3.UP
	if absf(d.dot(up)) > 0.985:
		up = Vector3.RIGHT
	# Right-handed basis whose Z column is -dir: the raymesh runs along its own -Z.
	# Building X from up×dir instead of up×(-dir) produced a mirrored (negative
	# determinant) transform, which also made the beam behave strangely.
	var z: Vector3 = -d
	var x: Vector3 = up.cross(z).normalized()
	var y: Vector3 = z.cross(x).normalized()
	return Basis(x, y, z)


func hold_charge() -> void:
	if _cool > 0.0:
		return
	if not _holding:
		_holding = true
		if _charge_sound != null:
			_charge_sound.play()
	_charge = minf(_charge + get_process_delta_time(), CHARGE_FULL)


func release_fire() -> void:
	if not _holding:
		return
	_holding = false
	# A tap now fires the minimum shot instead of silently doing nothing: on a
	# phone the press is often shorter than CHARGE_MIN, which read as "the cannon
	# never shoots".
	_charge = maxf(_charge, CHARGE_MIN * 0.6)
	_fire()
	_charge = 0.0
	_cool = COOLDOWN


func _fire() -> void:
	var player: Node3D = _player()
	var origin: Vector3 = _muzzle_point()
	var dir: Vector3 = _aim_dir()
	var params: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(origin, origin + dir * RANGE)
	params.collision_mask = 0xFFFFFFFF
	if player != null:
		params.exclude = [player.get_rid()]
	var col: Dictionary = get_world_3d().direct_space_state.intersect_ray(params)
	var dist: float = RANGE
	if not col.is_empty():
		dist = origin.distance_to(col.position)
		var at: Vector3 = col.position
		var collider: Object = col.get("collider")
		if collider != null and collider.has_method(&"hit"):
			collider.call(&"hit")
			collider.call(&"hit")
		_spawn_impact(at)

	# The hitscan still reaches 400 m, but the drawn beam is capped: a shot into
	# open sky otherwise draws a 400 m column out of the muzzle.
	_set_beam(minf(dist, 90.0))
	_beam_life = BEAM_LIFE
	# The flash is what actually reads as "a shot happened": the beam runs straight
	# down the camera axis, so from the shooter's own view it is nearly end-on.
	_flash = 0.14
	if _spark != null:
		_spark.restart()
	if _shot_sound != null:
		_shot_sound.play()
	if player_input != null and player_input.has_method(&"kick_cannon"):
		player_input.kick_cannon()


func _spawn_impact(at: Vector3) -> void:
	# The impact scene is the robot's own blast: five CPUParticles3D plus an
	# AnimationPlayer that turns them on in `start()`. Instantiating one per shot
	# and forgetting `start()` is why every player shot landed with nothing at all.
	var blast: Node3D = null
	for candidate in _blasts:
		if is_instance_valid(candidate) and not candidate.visible:
			blast = candidate
			break
	if blast == null:
		var scene: PackedScene = load(IMPACT_SCENE)
		if scene == null:
			return
		if _blasts.size() >= 3:
			return
		blast = scene.instantiate() as Node3D
		get_tree().get_root().add_child(blast)
		_blasts.append(blast)
	blast.global_position = at
	if blast.has_method(&"start"):
		blast.call(&"start")


func _process(delta: float) -> void:
	if _cool > 0.0:
		_cool -= delta
	if _beam_life > 0.0:
		_beam_life -= delta
		if _beam_life <= 0.0:
			_set_beam(0.0)
	if _holding:
		# Charging: the same beam, just short. It grows with the gathered energy.
		_set_beam(0.8 + 2.4 * (_charge / CHARGE_FULL))
	if _flash > 0.0:
		_flash -= delta
	if _muzzle != null:
		_muzzle.visible = _holding or _charge > 0.0 or _flash > 0.0
		var s: float = 0.6 + 2.4 * (_charge / CHARGE_FULL)
		if _flash > 0.0:
			s = 5.0 * (_flash / 0.14)
		_muzzle.scale = Vector3(s, s, s)
	if _pivot != null:
		var origin: Vector3 = _muzzle_point()
		_pivot.global_transform = Transform3D(_basis_z_along(_aim_dir()), origin)
