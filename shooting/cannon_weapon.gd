class_name CannonWeapon
extends Node3D

# The heavy cannon of the red robots, rebuilt as a weapon the player can carry.
# It is the same laser as the enemy fires: the beam mesh and its shader come from
# enemies/red_robot/laser, the muzzle ring is their charging circle and the hit is
# their impact_effect scene. What is new is the trigger: hold to gather energy
# (the ring grows and a short pilot beam appears), let go to discharge.

const CHARGE_FULL: float = 1.10
const CHARGE_MIN: float = 0.32
const BEAM_LIFE: float = 0.16
const COOLDOWN: float = 0.85
const RANGE: float = 400.0

var player_input: Node = null

var _pivot: Node3D = null
var _beam_root: Node3D = null
var _beam: MeshInstance3D = null
var _muzzle: MeshInstance3D = null
var _mat: ShaderMaterial = null
var _charge_sound: AudioStreamPlayer3D = null
var _shot_sound: AudioStreamPlayer3D = null

var _charge: float = 0.0
var _beam_life: float = 0.0
var _cool: float = 0.0
var _holding: bool = false


func _ready() -> void:
	_build()


func _build() -> void:
	_pivot = Node3D.new()
	_pivot.name = "CannonPivot"
	add_child(_pivot)

	# The enemy raymesh is driven by their AnimationPlayer (traversal_scale grows the
	# beam, energy the glow); outside that animation it renders as nothing at all.
	# So the player version is built the same way by hand: three nested cylinders -
	# a white-hot core, a red body and a wide additive halo - stretched to the hit
	# distance. That reads as the robots' beam on a phone without any shader state.
	_beam_root = Node3D.new()
	_beam_root.name = "BeamRoot"
	_beam_root.visible = false
	_pivot.add_child(_beam_root)
	_add_beam_layer(0.042, Color(1.0, 0.94, 0.86, 1.0), 14.0, 1.0, false)
	_add_beam_layer(0.115, Color(1.0, 0.24, 0.10, 1.0), 5.0, 1.0, false)
	_add_beam_layer(0.30, Color(1.0, 0.16, 0.06, 0.45), 1.6, 0.45, true)

	_muzzle = MeshInstance3D.new()
	_muzzle.mesh = load("res://enemies/red_robot/laser/circle.mesh")
	_muzzle.material_override = load("res://enemies/red_robot/laser/LaserCenter.material")
	_muzzle.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_muzzle.visible = false
	_pivot.add_child(_muzzle)

	_charge_sound = AudioStreamPlayer3D.new()
	_charge_sound.stream = load("res://enemies/red_robot/audio/charge.ogg")
	_charge_sound.unit_size = 12.0
	add_child(_charge_sound)

	_shot_sound = AudioStreamPlayer3D.new()
	_shot_sound.stream = load("res://enemies/red_robot/audio/shoot.ogg")
	_shot_sound.unit_size = 18.0
	add_child(_shot_sound)

	_thick(0.0)
	_clip(0.0)


func _add_beam_layer(radius: float, color: Color, energy: float, alpha: float, additive: bool) -> void:
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.top_radius = radius * 0.55
	cyl.bottom_radius = radius
	cyl.height = 1.0
	cyl.radial_segments = 10
	cyl.rings = 1
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(color.r, color.g, color.b, alpha)
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = energy
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if additive:
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = cyl
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = Vector3(0.0, 0.5, 0.0)
	_beam_root.add_child(mi)


func _clip(length: float) -> void:
	# 1 m cylinders stretched to the measured distance, growing out of the muzzle.
	if _beam_root == null:
		return
	_beam_root.scale = Vector3(1.0, maxf(0.05, length), 1.0)


func _thick(value: float) -> void:
	if _beam_root != null:
		_beam_root.visible = value > 0.01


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


func _aim_dir(origin: Vector3) -> Vector3:
	# Always straight out of the camera, whichever view is active: shoot_target is only
	# refreshed while aiming, and using it stale sent the beam off behind the player.
	if player_input != null and player_input.has_method(&"get_camera_base_quaternion"):
		var b: Basis = Basis(player_input.get_camera_base_quaternion())
		return -b.z.normalized()
	return -global_transform.basis.z


func _basis_y_along(dir: Vector3) -> Basis:
	var d: Vector3 = dir.normalized()
	var up: Vector3 = Vector3.UP
	if absf(d.dot(up)) > 0.985:
		up = Vector3.RIGHT
	var x: Vector3 = up.cross(d).normalized()
	var z: Vector3 = d.cross(x).normalized()
	return Basis(x, d, z)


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
	if _charge < CHARGE_MIN:
		_charge = 0.0
		return
	_fire()
	_charge = 0.0
	_cool = COOLDOWN


func _fire() -> void:
	var player: Node3D = _player()
	var origin: Vector3 = _muzzle_point()
	var dir: Vector3 = _aim_dir(origin)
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
			# Two hits: the charged shot is worth more than one rifle round.
			collider.call(&"hit")
			collider.call(&"hit")
		_spawn_impact(at)

	_thick(1.0)
	_clip(dist)
	_beam_life = BEAM_LIFE
	if _shot_sound != null:
		_shot_sound.play()
	if player_input != null and player_input.has_method(&"kick_cannon"):
		player_input.kick_cannon()


func _spawn_impact(at: Vector3) -> void:
	var scene: PackedScene = load("res://enemies/red_robot/laser/impact_effect/impact_effect.tscn")
	if scene == null:
		return
	var blast: Node3D = scene.instantiate()
	get_tree().get_root().add_child(blast)
	blast.global_position = at


func _process(delta: float) -> void:
	if _cool > 0.0:
		_cool -= delta
	if _beam_life > 0.0:
		_beam_life -= delta
		if _beam_life <= 0.0 and _beam_root != null:
			_thick(0.0)
	if _holding:
		# Charging shows a short pilot beam that grows with the gathered energy.
		_thick(1.0)
		_clip(0.8 + 2.4 * (_charge / CHARGE_FULL))
	if _muzzle != null:
		_muzzle.visible = _holding or _charge > 0.0
		var s: float = 0.25 + 1.35 * (_charge / CHARGE_FULL)
		_muzzle.scale = Vector3(s, s, s)
	if _pivot != null:
		var origin: Vector3 = _muzzle_point()
		_pivot.global_transform = Transform3D(_basis_y_along(_aim_dir(origin)), origin)
