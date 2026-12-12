class_name Player
extends CharacterBody3D


enum Animations {
	JUMP_UP,
	JUMP_DOWN,
	# Third-person AIM stance only (gun raised, body turned towards the camera).
	# Renamed from STRAFE on purpose: "strafe" also means the first-person sideways
	# step, and mixing those two meanings up is what repeatedly put first person
	# into the aiming stance by mistake.
	TP_AIM,
	WALK,
	FIRST_PERSON,
}

const BULLET_SCENE: PackedScene = preload("res://player/bullet/bullet.tscn")
# Preloaded instead of relying on the global class cache: a freshly added script
# has no entry there until the project is reimported, which broke the web build.
const Skins = preload("res://player/character_skins.gd")
const MOTION_INTERPOLATE_SPEED: float = 10.0
const ROTATION_INTERPOLATE_SPEED: float = 10.0

const MIN_AIRBORNE_TIME: float = 0.1
const JUMP_SPEED: float = 10.2
const CLIMB_SPEED: float = 2.6
# Nothing except an actual jump may push the body up faster than this while it
# is standing on something. Without the cap a near vertical face (floor_max_angle
# is 89 deg, so a wall counts as floor) turned a 5 m/s walk into a 5 m/s climb
# and the robot simply flew away.
const CLIMB_MAX_UP: float = 2.2
const JUMP_LIFT_TIME: float = 0.28
# Walking speed in first person, where the body is driven by the stick instead of
# the animation's root motion.
const FP_MOVE_SPEED: float = 4.2

var airborne_time: float = 100.0
# Climb assist state: pushing into a face that refuses the walk gets a short
# burst of lift, which is what makes 80-89° ramps climbable at all.
var _climb_hold: float = 0.0
var _climb_cooldown: float = 0.0
var _jump_lift: float = 0.0

var orientation := Transform3D()
var root_motion := Transform3D()
var motion := Vector2()

@onready var initial_position: Vector3 = transform.origin

@onready var player_input: PlayerInputSynchronizer = $InputSynchronizer
@onready var animation_tree: AnimationTree = $AnimationTree
@onready var player_model: Node3D = $PlayerModel
@onready var shoot_from: Marker3D = player_model.get_node(^"Robot_Skeleton/Skeleton3D/GunBone/ShootFrom")
@onready var crosshair: TextureRect = $Crosshair
@onready var fire_cooldown: Timer = $FireCooldown

@onready var sound_effects: Node = $SoundEffects
@onready var sound_effect_jump: AudioStreamPlayer = sound_effects.get_node(^"Jump")
@onready var sound_effect_land: AudioStreamPlayer = sound_effects.get_node(^"Land")
@onready var sound_effect_shoot: AudioStreamPlayer = sound_effects.get_node(^"Shoot")

# Puppets (the other player's body) never read local input, so the controller
# only drives itself when this flag is on.
@export var local_control: bool = true

@export var player_id: int = 1:
	set(value):
		player_id = value
		# The whole body has to belong to its own peer. Only the input synchronizer
		# used to be re-owned, so a guest's controller compared its authority (default
		# 1) against its unique id (2), decided it was not the driver and never called
		# make_current(): the camera stayed on the level's static camera and the body
		# ignored every touch.
		set_multiplayer_authority(value, true)
		$InputSynchronizer.set_multiplayer_authority(value)

@export var current_animation := Animations.WALK


var _flash_light: OmniLight3D = null
var _flash_energy: float = 0.0


func _build_impact_flash() -> void:
	# A permanent, always-present light that sits at energy 0. Pulsing it at an impact
	# costs nothing, while adding a light at runtime would force the web renderer to
	# rebuild every lit material in view, which is what froze the page on a shot.
	if _flash_light != null or not is_inside_tree():
		return
	_flash_light = OmniLight3D.new()
	_flash_light.name = "ImpactFlash"
	_flash_light.light_energy = 0.0
	_flash_light.omni_range = 9.0
	_flash_light.shadow_enabled = false
	_flash_light.light_color = Color(1.0, 0.78, 0.42)
	add_to_group(&"impact_flash_owner")
	var parent: Node = get_parent()
	if parent != null:
		parent.add_child(_flash_light)


func flash_impact(at: Vector3) -> void:
	if _flash_light == null:
		_build_impact_flash()
	if _flash_light == null:
		return
	_flash_light.global_position = at + Vector3(0, 0.4, 0)
	_flash_energy = 2.6


func _process(delta: float) -> void:
	# The cannon has its own trigger contract: held gathers energy, released fires.
	if player_input.cannon_mode and player_input.cannon != null:
		if player_input.shooting:
			player_input.cannon.call(&"hold_charge")
		else:
			player_input.cannon.call(&"release_fire")
	if _flash_energy > 0.0:
		_flash_energy = maxf(0.0, _flash_energy - delta * 12.0)
		if _flash_light != null:
			_flash_light.light_energy = _flash_energy


# The first shot of a session used to build a bullet from scratch: instantiate the
# scene, upload its meshes and compile the particle shaders. On a phone browser that
# one frame could hold the page for seconds. So the gun's working set is built and
# drawn once while the stage is still settling, out of sight, and every later shot
# reuses it: nothing new is created at the moment the player taps FIRE.
var _prewarm_done: bool = false


func _prewarm_shot() -> void:
	if _prewarm_done:
		return
	_prewarm_done = true
	var shots: Array = []
	for i in 2:
		var bullet: CharacterBody3D = null
		if i == 0:
			bullet = Bullet.take()
		if bullet == null:
			bullet = BULLET_SCENE.instantiate()
		get_parent().add_child(bullet, true)
		bullet.global_position = shoot_from.global_position + Vector3(0, 0, 0)
		bullet.scale = Vector3(0.02, 0.02, 0.02)
		var light: Node = bullet.get_node_or_null(^"OmniLight3D")
		if light is OmniLight3D:
			(light as OmniLight3D).visible = false
		shots.append(bullet)
	# The muzzle flash and the shot sound belong to the same first-shot cost, so
	# they are paid here as well: the flash at zero emission volume, the sound at
	# mute. Neither is seen or heard.
	var flash_node: Node = shoot_from.get_node_or_null(^"ShootParticle")
	if flash_node is CPUParticles3D:
		(flash_node as CPUParticles3D).emitting = true
	var muzzle_node: Node = shoot_from.get_node_or_null(^"MuzzleFlash")
	if muzzle_node is CPUParticles3D:
		(muzzle_node as CPUParticles3D).emitting = true
	if sound_effect_shoot != null:
		sound_effect_shoot.volume_db = -60.0
		sound_effect_shoot.play()
	# The impact is part of the same first-shot bill: the burst, the explosion
	# animation and the impact light all run once here, out of sight.
	if shots.size() > 1:
		(shots[1] as Node).call(&"explode")
	# Two frames on screen at 2% size is enough for the driver to build the pipelines
	# without anything visible happening.
	await get_tree().process_frame
	await get_tree().process_frame
	if sound_effect_shoot != null:
		sound_effect_shoot.stop()
		sound_effect_shoot.volume_db = 0.0
	if flash_node is CPUParticles3D:
		(flash_node as CPUParticles3D).emitting = false
	if muzzle_node is CPUParticles3D:
		(muzzle_node as CPUParticles3D).emitting = false
	for bullet in shots:
		if is_instance_valid(bullet):
			bullet.call(&"destroy")


func _ready() -> void:
	# Roblox-style traversal: treat any surface short of a true vertical wall as
	# ground. The stock 45° limit made every steep ramp a wall, so a jump that
# landed on one slid straight back off instead of letting you run up it.
	floor_max_angle = deg_to_rad(89.0)
	floor_snap_length = 0.45
	safe_margin = 0.02
	# No runtime lights anywhere in the shot any more. A light that appears for the
	# first time in a web build makes the renderer rebuild every lit material of the
	# stage, and on a phone that is the frame where the page stops responding for
	# good. The impact is drawn with particles only.
	call_deferred("_prewarm_shot")
	# Pre-initialize orientation transform.
	orientation = player_model.global_transform
	orientation.origin = Vector3()
	# Frame budget readout, one per running scene. Every mode (level, sandbox, roll)
	# gets the same four numbers, so a bad spot can be blamed on scripts, the solver
	# or the phone's fill rate without guessing at it.
	if get_tree() != null and get_tree().get_first_node_in_group(&"perf_overlay") == null:
		var overlay: Control = preload("res://ui/perf_overlay.gd").new()
		overlay.add_to_group(&"perf_overlay")
		var layer: CanvasLayer = CanvasLayer.new()
		layer.layer = 40
		# The tree is still assembling us here, so both adds have to wait a frame.
		get_tree().root.add_child.call_deferred(layer)
		layer.add_child.call_deferred(overlay)

	# Body is a separate concern from the controller: the skin registry can swap
	# the whole humanoid without touching movement, the rig or the animation tree.
	Skins.apply(self)
	if OS.has_environment("SKIN_PET"):
		Skins.apply(self, OS.get_environment("SKIN_PET"))
	if OS.has_environment("SKIN_REMOTE"):
		# Debug hook used to eyeball a downloaded body without tapping through the
		# panel: SKIN_REMOTE=cesiumman godot --path . res://sandbox/sandbox.tscn
		var remote_id: String = OS.get_environment("SKIN_REMOTE")
		Skins.request_remote(self, remote_id, func(root: Node3D) -> void:
			if root != null:
				Skins.apply_remote(self, remote_id, root)
		)

	if not multiplayer.is_server():
		set_process(false)


func _physics_process(delta: float) -> void:
	# Animal bodies are not retargeted: their own clips are driven from the
	# controller's movement state, so a walk cycle always matches the actual speed.
	Skins.update_pet(self, Vector2(velocity.x, velocity.z).length(), is_on_floor(), velocity.y)
	# Streamed bodies that come with baked clips use the same move states.
	Skins.update_remote(self, Vector2(velocity.x, velocity.z).length(), is_on_floor(), velocity.y)
	if local_control:
		apply_input(delta)
	else:
		animate(current_animation, delta)


func animate(anim: int, _delta: float) -> void:
	current_animation = anim as Animations

	if anim == Animations.JUMP_UP:
		animation_tree["parameters/state/transition_request"] = "jump_up"

	elif anim == Animations.JUMP_DOWN:
		animation_tree["parameters/state/transition_request"] = "jump_down"

	elif anim == Animations.TP_AIM:
		animation_tree["parameters/state/transition_request"] = "strafe"
		# Change aim according to camera rotation.
		animation_tree["parameters/aim/add_amount"] = player_input.get_aim_rotation()
		# The animation's forward/backward axis is reversed.
		animation_tree["parameters/strafe/blend_position"] = Vector2(motion.x, -motion.y)

	elif anim == Animations.FIRST_PERSON:
		# Plain walk/run. First person must never borrow the aim stance: that pose reads
		# as "aiming on" the moment you switch in, and it is a third-person pose anyway.
		animation_tree["parameters/aim/add_amount"] = 0.0
		animation_tree["parameters/state/transition_request"] = "walk"
		animation_tree["parameters/walk/blend_position"] = Vector2(motion.length(), 0)

	elif anim == Animations.WALK:
		# Aim to zero (no aiming while walking).
		animation_tree["parameters/aim/add_amount"] = 0
		# Change state to walk.
		animation_tree["parameters/state/transition_request"] = "walk"
		# Blend position for walk speed based checked motion.
		animation_tree["parameters/walk/blend_position"] = Vector2(motion.length(), 0)


func _can_rpc() -> bool:
	# In a 2P session each peer owns its own body under a different node path, so
	# a sound rpc from the guest lands on a node the host never created. Keep the
	# sound local instead of spraying "node not found" every jump.
	var net: Node = get_node_or_null("/root/Net")
	if net != null and net.has_method("is_multi") and net.is_multi():
		return false
	return true


func _fp_move_dir() -> Vector3:
	# Heading from the yaw-only basis: the pitching rig camera points straight down
	# as soon as you look down, which collapses its flattened Z axis to zero.
	var yaw_basis: Basis = player_input.camera_base.global_transform.basis
	var yaw_x: Vector3 = yaw_basis.x
	var yaw_z: Vector3 = yaw_basis.z
	yaw_x.y = 0.0
	yaw_z.y = 0.0
	if yaw_x.length() < 0.001 or yaw_z.length() < 0.001:
		return Vector3.ZERO
	yaw_x = yaw_x.normalized()
	yaw_z = yaw_z.normalized()
	# The yaw basis of CameraBase points the opposite way from the pitching rig
	# camera, so both axes are negated here.
	return -(yaw_x * motion.x + yaw_z * motion.y)


func apply_input(delta: float) -> void:
	var fp_driven: bool = false
	motion = motion.lerp(player_input.motion, MOTION_INTERPOLATE_SPEED * delta)

	var camera_basis: Basis = player_input.get_camera_rotation_basis()
	var camera_z: Vector3 = camera_basis.z
	var camera_x: Vector3 = camera_basis.x

	camera_z.y = 0
	camera_z = camera_z.normalized()
	camera_x.y = 0
	camera_x = camera_x.normalized()

	# Jump/in-air logic.
	airborne_time += delta
	if is_on_floor():
		if airborne_time > 0.5 and _can_rpc():
			land.rpc()
		airborne_time = 0

	var on_air: bool = airborne_time > MIN_AIRBORNE_TIME

	if not on_air and player_input.jumping:
		velocity.y = JUMP_SPEED
		_jump_lift = JUMP_LIFT_TIME
		on_air = true
		# Increase airborne time so next frame on_air is still true
		airborne_time = MIN_AIRBORNE_TIME
		if _can_rpc():
			jump.rpc()

	player_input.jumping = false

	if on_air:
		if velocity.y > 0:
			animate(Animations.JUMP_UP, delta)
		else:
			animate(Animations.JUMP_DOWN, delta)
	elif player_input.is_first_person():
		# First person: the body never turns towards the stick, it only follows the
		# view yaw, so backpedalling walks straight backwards instead of spinning the
		# robot around. Displacement comes from the stick too, because the walk clip
		# only travels forwards. The aim branch is checked first on purpose: first
		# person must never end up in the slow strafe/aim state.
		var q_fp_from: Quaternion = orientation.basis.get_rotation_quaternion()
		var q_fp_to: Quaternion = player_input.get_camera_base_quaternion()
		orientation.basis = Basis(q_fp_from.slerp(q_fp_to, delta * ROTATION_INTERPOLATE_SPEED))
		# FIRST_PERSON only. It is a separate animation entry precisely so the
		# third-person TP_AIM stance can never leak in here again.
		animate(Animations.FIRST_PERSON, delta)
		root_motion = Transform3D()
		fp_driven = true
		var fp_dir: Vector3 = _fp_move_dir()
		velocity.x = fp_dir.x * FP_MOVE_SPEED
		velocity.z = fp_dir.z * FP_MOVE_SPEED
		# Same rule as third person: the trigger only works while aiming. Switching to
		# first person therefore does not hand you a live gun by itself.
		if player_input.aiming:
			_try_fire()
	elif player_input.aiming:
		# Third person aim: body turns with the camera and takes the strafe clip, so
		# the robot raises its gun over its shoulder exactly like the demo did.
		# Convert orientation to quaternions for interpolating rotation.
		var q_from: Quaternion = orientation.basis.get_rotation_quaternion()
		var q_to: Quaternion = player_input.get_camera_base_quaternion()
		# Interpolate current rotation with desired one.
		orientation.basis = Basis(q_from.slerp(q_to, delta * ROTATION_INTERPOLATE_SPEED))

		# Change state to strafe.
		animate(Animations.TP_AIM, delta)

		root_motion = Transform3D(animation_tree.get_root_motion_rotation(), animation_tree.get_root_motion_position())

		_try_fire()


	else: # Not in air or aiming, idle.
		# Convert orientation to quaternions for interpolating rotation.
		var target: Vector3 = camera_x * motion.x + camera_z * motion.y
		if target.length() > 0.001:
			var q_from: Quaternion = orientation.basis.get_rotation_quaternion()
			var q_to: Quaternion = Basis.looking_at(target).get_rotation_quaternion()
			# Interpolate current rotation with desired one.
			orientation.basis = Basis(q_from.slerp(q_to, delta * ROTATION_INTERPOLATE_SPEED))

		animate(Animations.WALK, delta)

		root_motion = Transform3D(animation_tree.get_root_motion_rotation(), animation_tree.get_root_motion_position())

	# Apply root motion to orientation.
	orientation *= root_motion

	if not fp_driven:
		var h_velocity: Vector3 = orientation.origin / delta
		velocity.x = h_velocity.x
		velocity.z = h_velocity.z
	if player_input.is_first_person() and not fp_driven:
		# Airborne first person: the jump clips carry no forward travel, so root motion
		# hands back zero horizontal speed and the robot hops straight up on the spot.
		# Keep the stick's speed instead, so running off a jump keeps its momentum.
		var air_dir: Vector3 = _fp_move_dir()
		velocity.x = air_dir.x * FP_MOVE_SPEED
		velocity.z = air_dir.z * FP_MOVE_SPEED
	velocity += get_gravity() * delta
	# Grounded on a slope: aim the speed along the surface instead of the flat, so
	# running uphill is not eaten by gravity every frame. Without this the stock
	# controller can only make progress on near-flat ground.
	# Blocked while still asking to walk: the surface ahead is too steep for the
	# projected speed alone, so lift the body along it for a moment.
	_jump_lift = maxf(0.0, _jump_lift - delta)
	_climb_cooldown = maxf(0.0, _climb_cooldown - delta)
	if _climb_hold > 0.0:
		_climb_hold -= delta
		if _climb_hold <= 0.0:
			_climb_cooldown = 0.7
	if _climb_hold > 0.0 and not player_input.roll_mode and is_on_floor() and velocity.y <= 0.2:
		velocity.y = minf(CLIMB_SPEED, CLIMB_MAX_UP)
	# Not on the frame the jump was launched: the body still reports floor contact for
	# a frame after a jump, and the slope block below would clamp the launch back onto
	# the surface - a 30 degree ramp turned every jump into a slide along the ground.
	if is_on_floor() and _jump_lift <= 0.0:
		var n: Vector3 = get_floor_normal()
		var flat_speed: float = Vector2(velocity.x, velocity.z).length()
		if flat_speed > 0.05 and n.y < 0.985:
			var want: Vector3 = Vector3(velocity.x, 0.0, velocity.z) / flat_speed
			var along: Vector3 = want - n * want.dot(n)
			if along.length() > 0.001:
				along = along.normalized()
				velocity.x = along.x * flat_speed
				velocity.z = along.z * flat_speed
				# The slope may tip the walk along its surface, never lift the
				# body faster than a climb: an 89 deg face would otherwise turn
				# a 5 m/s walk straight into a 5 m/s ascent.
				velocity.y = minf(velocity.y, minf(along.y * flat_speed, CLIMB_MAX_UP))
		if _jump_lift <= 0.0 and velocity.y > CLIMB_MAX_UP:
			velocity.y = CLIMB_MAX_UP
	set_velocity(velocity)
	set_up_direction(Vector3.UP)
	move_and_slide()
	_unstick_if_wedged(delta)
	# Detect the "walking into a wall" case from the physics result rather than a
	# guess: asked for speed but got almost none back.
	if not player_input.roll_mode and airborne_time < MIN_AIRBORNE_TIME:
		var asked: float = Vector2(velocity.x, velocity.z).length()
		var got: float = Vector2(get_real_velocity().x, get_real_velocity().z).length()
		if asked > 0.8 and got < asked * 0.45 and _climb_cooldown <= 0.0 and motion.length() > 0.25:
			_climb_hold = 0.45

	orientation.origin = Vector3() # Clear accumulated root motion displacement (was applied to speed).
	orientation = orientation.orthonormalized() # Orthonormalize orientation.

	player_model.global_transform.basis = orientation.basis

	# If we're below -40, respawn (teleport to the initial position).
	if transform.origin.y < -40.0:
		transform.origin = initial_position


@rpc("call_local")
func jump() -> void:
	animate(Animations.JUMP_UP, 0.0)
	sound_effect_jump.play()


@rpc("call_local")
func land() -> void:
	animate(Animations.JUMP_DOWN, 0.0)
	sound_effect_land.play()


var _wedge_timer: float = 0.0
var _wedge_pos: Vector3 = Vector3.ZERO
var _wedge_cooldown: float = 0.0


func _unstick_if_wedged(delta: float) -> void:
	# Standing between two rigid bodies (a racing prop and a CPU racer) makes their
	# contact normals cancel out, so the capsule reports zero motion while the stick
	# is still pushing. Detect that and shove the capsule along the requested direction;
	# it only fires in Roll Run, where being squeezed is actually possible.
	if _wedge_cooldown > 0.0:
		_wedge_cooldown -= delta
	if not player_input.roll_mode or not is_on_floor():
		_wedge_timer = 0.0
		_wedge_pos = global_position
		return
	var wish: Vector2 = player_input.motion
	if wish.length() < 0.35:
		_wedge_timer = 0.0
		_wedge_pos = global_position
		return
	var travelled: float = Vector2(global_position.x - _wedge_pos.x, global_position.z - _wedge_pos.z).length()
	if travelled > 0.04:
		_wedge_timer = 0.0
		_wedge_pos = global_position
		return
	_wedge_timer += delta
	if _wedge_timer < 0.15 or _wedge_cooldown > 0.0:
		return
	var basis_cam: Basis = Basis(player_input.get_camera_base_quaternion())
	var dir: Vector3 = basis_cam.x * wish.x + (-basis_cam.z) * wish.y
	dir.y = 0.0
	if dir.length() < 0.01:
		_wedge_timer = 0.0
		return
	dir = dir.normalized()
	global_position += dir * 0.06 + Vector3(0.0, 0.03, 0.0)
	velocity += dir * 4.0
	_wedge_timer = 0.0
	_wedge_cooldown = 0.25
	_wedge_pos = global_position


@rpc("call_local")
func _try_fire() -> void:
	if player_input.roll_mode:
		return
	# Inside the cannon pad the trigger belongs to the charged laser, not the rifle.
	if player_input.cannon_mode:
		return
	if not player_input.shoot_unlocked:
		return
	if not player_input.shooting or fire_cooldown.time_left > 0:
		return
	# The demo started this timer inside the RPC handler; in a single-player web
	# build that handler is not always reached, which dropped the fire interval and
	# turned the gun into a continuous stream. Start it here so the 0.4s gap holds.
	fire_cooldown.start()
	player_input.kick_recoil()
	# In first person the gun arm sits ahead of the lens, so the shot leaves from the
	# muzzle position along the lens axis; that keeps the tracer on the crosshair.
	var shoot_origin: Vector3 = shoot_from.global_transform.origin
	var shoot_dir: Vector3 = (player_input.shoot_target - shoot_origin).normalized()
	if player_input.is_first_person():
		shoot_origin = player_input.get_fp_muzzle()
		shoot_dir = (player_input.shoot_target - shoot_origin).normalized()
		if shoot_dir.length() < 0.001:
			shoot_dir = player_input.get_fp_forward()

	# Reuse a recycled bullet when one is parked in the pool, so firing does not
	# allocate a fresh particle set (and compile its shaders) every shot.
	var bullet: CharacterBody3D = Bullet.take()
	if bullet == null:
		bullet = BULLET_SCENE.instantiate()
	elif bullet.get_parent() == null:
		bullet.arm()
	get_parent().add_child(bullet, true)
	bullet.set("shooter_id", int(player_id))
	bullet.global_transform.origin = shoot_origin
	# If we don't rotate the bullets there is no useful way to control the particles ..
	bullet.look_at(shoot_origin + shoot_dir)
	bullet.add_collision_exception_with(self)
	if _can_rpc():
		shoot.rpc()
	# Multiplayer: every other peer draws the same tracer from this event.
	var net: Node = get_node_or_null("/root/Net")
	if net != null and net.has_method("send_shot"):
		net.send_shot(shoot_origin, shoot_dir)


@rpc("call_local")
func shoot() -> void:
	var shoot_particle = $PlayerModel/Robot_Skeleton/Skeleton3D/GunBone/ShootFrom/ShootParticle
	shoot_particle.restart()
	shoot_particle.emitting = true
	var muzzle_particle = $PlayerModel/Robot_Skeleton/Skeleton3D/GunBone/ShootFrom/MuzzleFlash
	muzzle_particle.restart()
	muzzle_particle.emitting = true
	fire_cooldown.start()
	sound_effect_shoot.play()
	# Screen shake is off on purpose: only the gun arm kicks, the lens never moves.
	add_camera_shake_trauma(0.0)


@rpc("call_local")
func hit() -> void:
	add_camera_shake_trauma(0.0)


func hit_by(by_id: int) -> void:
	# A round from another player. The shoot and the hit both happen on the
	# shooter's peer, so the health change is broadcast from there.
	var net: Node = get_node_or_null("/root/Net")
	if net != null and net.has_method("send_damage"):
		net.send_damage(int(player_id), 24, by_id)
	if net != null and net.has_method("local_body") and net.call("local_body") == self:
		add_camera_shake_trauma(8.0)


@rpc("call_local")
func add_camera_shake_trauma(amount: float) -> void:
	player_input.camera_camera.add_trauma(amount)
