class_name PlayerInputSynchronizer
extends MultiplayerSynchronizer

const CAMERA_CONTROLLER_ROTATION_SPEED: float = 3.0
const CAMERA_MOUSE_ROTATION_SPEED: float = 0.001
# A minimum angle lower than or equal to -90 breaks movement if the player is looking upward.
const CAMERA_X_ROT_MIN: float = deg_to_rad(-89.9)
const CAMERA_X_ROT_MAX: float = deg_to_rad(70.0)

# Release aiming if the mouse/gamepad button was held for longer than 0.4 seconds.
# This works well for trackpads and is more accessible by not making long presses a requirement.
# If the aiming button was held for less than 0.4 seconds, keep aiming until the aiming button is pressed again.
const AIM_HOLD_THRESHOLD: float = 0.4

# If `true`, the aim button was toggled checked by a short press (instead of being held down).
var toggled_aim: bool = false

# The duration the aiming button was held for (in seconds).
var aiming_timer: float = 0.0

# Camera rotation accumulated from touch drags (in radians), consumed by _process.
# Enables camera control on touch devices without emulated mouse input.
var touch_camera_rotation: Vector2 = Vector2.ZERO

# Synchronized controls
@export var aiming: bool = false
@export var shoot_target := Vector3()
@export var motion := Vector2()
@export var shooting: bool = false
# This is handled via RPC for now
@export var jumping: bool = false

# First-person view: the spring arm's length is pulled to zero so the existing
# camera ends up in the robot's head (no second camera, so the aim/ZOOM animation
# and the shoot ray keep working untouched). The body is hidden meanwhile.
var first_person: bool = false
var fp_camera: Camera3D = null
var _view_tween: Tween = null
# The player body is drawn a second time by its own camera with a tiny near
# plane, composited over the main view. That is what keeps it from being sliced
# by the near plane when you look at your own feet.
var _fp_from: Vector3 = Vector3.ZERO
# Orientation when the exit flight starts, so the lens can rotate back onto the rig
# camera's aim instead of snapping when the camera hands over.
var _fp_from_basis: Basis = Basis.IDENTITY
var _fp_from_fov: float = FP_FOV
var _fp_blend: float = 0.0
var _model: Node3D = null
var _anchor: Node3D = null
# The body is drawn a second time, from the eye point, into its own viewport with
# a hair-thin near plane, then composited over the main view. Main view culls it,
# so it can never be sliced by the main near plane.
var _body_layer: CanvasLayer = null
var _body_vp: SubViewport = null
var _body_root: Node3D = null
var _body_cam: Camera3D = null
var _body_rect: TextureRect = null
var _body_layers: Array = []
var _body_saved: Array = []
var _body_mats: Array = []
var _clip_shader_res: Shader = null
var _head_anchor_node: Node3D = null
var _body_on: bool = false
var _skel: Skeleton3D = null
var _fp_arm_w: float = 0.0
var _recoil: float = 0.0
var _fp_local_x: float = 0.0
var _fp_freeze_w: float = 0.0
var _fp_exiting: bool = false
# Third-person kick works off a snapshot of the aim pose: reading the live pose back
# every frame would fold our own override into itself and spiral the arm upwards.
var _tp_kick_on: bool = false
var _tp_kick_base: Transform3D = Transform3D()
var _vm: Node3D = null
var _vm_mats: Array = []
var _vm_shader: Shader = null
# Eye point in CameraBase space: the robot's head is not exactly above the rig
# origin, which showed up as the view sitting slightly to one side of the body.
var _fp_eye_local: Vector3 = Vector3.ZERO
# Firing in first person only starts after the trigger is released and pressed again,
# so a held/stuck trigger from the touch layer cannot fire by itself on the switch.
var _fp_fire_armed: bool = false
# Set for one frame when the first-person trigger is really pressed.
var _fp_fire_request: bool = false
# Roll-run mode: the gun is out of the picture, FIRE means "let the object go".
var roll_mode: bool = false
# Roll Run borrows the whole screen while the player is picking and turning a prop:
# the drag that turns it is the same drag the look pad reads, so the pad is muted
# until the prop is away. Nothing else in the controls changes.
var look_locked: bool = false
# Firing lives in its own module: the gun only works while the player stands in the
# shooting zone, every other stage keeps it off.
var shoot_unlocked: bool = true
# Handed over by CannonZone: the red robot laser is only live inside its pad.
var cannon_mode: bool = false
var cannon: Node = null

# First-person eye point, relative to CameraRot (the head). Slightly in front of
# the visor so the head mesh does not fill the view, close enough that the robot's
# own arms stay in frame.
const FP_FORWARD: float = 0.03
# Small offset from the head bone origin towards the visor.
const FP_ANCHOR_FWD: float = 0.42
# Small lift so the lens lines up with the visor instead of sitting slightly low.
const FP_ANCHOR_UP: float = 0.0
# Head position in CameraBase space, measured in the idle pose (the head bone origin
# sits ~0.20 below the rig and a hair to the side). Constant on purpose, see above.
const FP_EYE_LOCAL: Vector3 = Vector3(0.159, 1.512, -0.166)
# A sphere of this radius around the eye is cut out of the body with a shader, so
# the head shell the camera sits inside stays invisible while the chest, arms and
# feet around it are drawn normally.
const FP_CLIP_RADIUS: float = 0.10
# Everything of the body above this height (relative to the robot's feet) is the
# head and gets cut away entirely in first person: the camera lives there, so its
# shell and its hollow inside are exactly what used to fill the screen.
# Where the first-person gun arm is pointed, in model space (+Z is forward).
# Where the raised arm sits relative to the lens, in camera space (x right, y up,
# z back): forward about a metre, a little to the right and below the eye line.
const FP_ARM_OFFSET_CAM: Vector3 = Vector3(0.14, -0.20, -1.02)
const FP_HAND_OFFSET: Vector3 = Vector3(0.30, -0.34, -1.05)
const FP_ARM_BLEND: float = 1.0
# The raised arm no longer inherits the walk clip's up/down swing (which looked wrong
# once the gun was up); a much smaller sway of our own stands in for it.
const FP_ARM_CHAIN_BONES: Array = ["forearm.R", "hand.R", "cannon.R"]
# How fast the raise/lower blend is eased (per second).
const FP_ARM_EASE: float = 9.0
# Recoil: a short kick that decays back to zero. The camera takes a small share of
# it, the gun arm takes a bigger one, and the shot direction is never touched.
# No camera shake at all: only the gun arm kicks. Screen shake reads as discomfort
# for some players, especially on a phone held close, so the lens stays put and the
# shot direction never changes either.
const RECOIL_CAM: float = 0.0
# Third person gets its kick from the gun arm instead: the camera barely moves,
# while the shoulder throws the arm (and with it the cannon) up and back down.
const RECOIL_CAM_TP: float = 0.0
const RECOIL_ARM_TP: float = 0.140
const RECOIL_ARM: float = 0.150
const RECOIL_DECAY: float = 7.5
const UPPER_BODY_BONES: Array = ["hips", "spine1", "spine2", "chest", "neck", "neck.001", "head.001"]
const HEAD_CUT_HEIGHT: float = 1.34
# Where the head cut starts from while the camera flies in: above the head, so
# nothing is clipped yet, then it slides down and the head melts away instead of
# popping off in a single frame.
const HEAD_CUT_TOP: float = 2.35
const FP_LIFT: float = 0.02
const FP_ARC: float = 0.34
# Viewmodel: the robot's own right arm is drawn a second time, in front of the lens,
# clipped to the forearm so it reads like a first-person weapon in the lower right.
const VM_TARGET: Vector3 = Vector3(0.26, -0.26, -0.55)
const VM_RADIUS: float = 0.22
const FP_FOV: float = 82.0
# Where the demo's aim animation parks the spring arm in third person.
const AIM_ARM_OFFSET: Vector3 = Vector3(-0.6, -0.3, 1.1)
const FP_TWEEN_TIME: float = 0.38
# A very short near plane is what stops the visor and shoulders from being sliced
# off when the camera looks at its own body; far is pulled in to keep the depth
# buffer precise enough in the web renderer.
const FP_NEAR: float = 0.01
const FP_FAR: float = 80.0
const TP_NEAR: float = 0.05
const TP_FAR: float = 300.0

# --- Continuous view distance -------------------------------------------------
# Pinch (mobile) and the wheel (desktop) drive one axis: 0 is the demo's normal
# third-person boom, positive pulls the camera in until the eye takes over, and
# negative pushes it out. The boom is eased towards that value instead of being
# set, so the handover happens on top of a boom that is already almost at the
# head, which is what makes the switch read as one motion instead of a cut.
const VIEW_BASE: float = 2.4
const VIEW_NEAR: float = 1.05
const VIEW_FAR: float = 4.2
# How fast the boom follows the axis (per second). Fast enough to keep up with a
# pinch, slow enough that the toggle's one-step reset does not snap the picture.
const VIEW_EASE: float = 14.0
# Axis value that hands the view to the eye, and the one that hands it back.
# The gap is deliberate hysteresis: without it a thumb resting on the threshold
# would flip the view back and forth.
const VIEW_IN_AT: float = 0.86
const VIEW_OUT_AT: float = 0.55
const WHEEL_STEP: float = 0.10
# -1 fully pushed out, 0 default boom, 1 eye.
var view_zoom: float = 0.0

# Camera and effects
@export var camera_animation: AnimationPlayer
@export var crosshair: TextureRect
@export var camera_base: Node3D
@export var camera_rot: Node3D
@export var camera_camera: Camera3D
@export var color_rect: ColorRect


var _owned: bool = false
	# True only while the player deliberately hands the pointer to the camera (CAPTURE
	# chip or Esc). Any other grab is undone next frame, so a test run or a scene change
	# can never leave the desktop cursor parked mid-screen with no way back.
var _capture_intent: bool = false
# A level can borrow the viewport camera (the roll course follows its own prop down
# the chute). While that is on, this body must stop reclaiming the view every frame.
var cam_yield: bool = false


func _ready() -> void:
	add_to_group(&"player_input_sync")
	_claim_if_mine()


func _claim_if_mine() -> void:
	# Ownership is re-checked every frame until it lands instead of being decided
	# once in _ready. A body can enter the tree before Net knows which peer it
	# belongs to (the id arrives over the network a frame later), and the first
	# version then locked itself out for good: no camera, no input, in that scene
	# only. Component behaves the same in every level now.
	var body: Node = get_parent()
	var mine: bool = get_multiplayer_authority() == multiplayer.get_unique_id()
	var net: Node = get_node_or_null("/root/Net")
	if not mine and net != null and body != null:
		if int(net.get("local_id")) == int(body.get("player_id")):
			mine = true
		elif net.has_method("is_local_body") and bool(net.call("is_local_body", body)):
			mine = true
	if not mine:
		if OS.has_environment("NET_DEBUG"):
			print("[cam] skip body=%s auth=%d uniq=%d local=%d" % [
				str(body.get("player_id")) if body != null else "?",
				get_multiplayer_authority(), multiplayer.get_unique_id(),
				int(net.get("local_id")) if net != null else -1])
		return
	_owned = true
	if body is CollisionObject3D:
		var arm: SpringArm3D = _spring_arm()
		if arm != null and (body as CollisionObject3D).get_rid().is_valid():
			# The arm must not collide with the capsule it hangs off. It used to, so
			# the boom collapsed to zero whenever another body stood next to the
			# player: the view snapped into the robot's chest.
			arm.add_excluded_object((body as CollisionObject3D).get_rid())
	camera_camera.make_current()
	if OS.has_environment("NET_DEBUG"):
		print("[cam] claim body=%s auth=%d uniq=%d local=%d cam=%s cur=%s" % [
			str(body.get("player_id")) if body != null else "?",
			get_multiplayer_authority(), multiplayer.get_unique_id(),
			int(net.get("local_id")) if net != null else -1,
			camera_camera.name, str(camera_camera.is_current())])
	# Grabbing the OS pointer on spawn is wrong on desktop: on macOS MOUSE_MODE_CAPTURED
	# warps the user's own cursor to the screen centre and hides it, so merely launching
	# the demo steals their pointer. Capture is explicit now (CAPTURE chip / Esc).
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED if not _desktop_pointer() else Input.MOUSE_MODE_VISIBLE)
	set_process(true)
	set_process_input(true)


func _process(delta: float) -> void:
	if not _owned:
		_claim_if_mine()
		if not _owned:
			if color_rect != null:
				color_rect.hide()
				# It is a black fade sheet, not a button: it must never eat a click, or the
				# click that recaptures the pointer never reaches the unhandled pass.
				color_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
			return
	if _desktop_pointer() and not _capture_intent \
			and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	# Something else in the level can steal the viewport camera (a scene camera
	# marked current, a re-instanced body). Whoever owns this body reclaims the
	# view, so in every level the human actually drives their own eyes.
	# Only outside first person. This line ran unconditionally, so it took the
	# viewport back from the first-person camera every frame and the toggle did
	# nothing at all - it looked like first person was broken in the demo level
	# only because that is the level people actually play.
	if not cam_yield and not first_person and not _fp_exiting and camera_camera != null and not camera_camera.is_current():
		camera_camera.make_current()
	_update_recoil(delta)
	_update_view_axis(delta)
	motion = Vector2(
			Input.get_action_strength(&"move_right") - Input.get_action_strength(&"move_left"),
			Input.get_action_strength(&"move_back") - Input.get_action_strength(&"move_forward"))
	var camera_move := Vector2(
			Input.get_action_strength(&"view_right") - Input.get_action_strength(&"view_left"),
			Input.get_action_strength(&"view_up") - Input.get_action_strength(&"view_down"))
	var camera_speed_this_frame: float = delta * CAMERA_CONTROLLER_ROTATION_SPEED
	if aiming:
		camera_speed_this_frame *= 0.5
	rotate_camera(camera_move * camera_speed_this_frame)
	if first_person or _fp_exiting:
		_freeze_head(delta)
	if first_person:
		_sync_head_cut()
		# The rig animation is disabled in first person, so the crosshair and the aim
		# zoom are driven straight from the first-person camera instead. Aiming works
		# the same way as in third person: aim first, then the trigger is live.
		crosshair.self_modulate.a = 1.0 if aiming else 0.0
		var fpc: Camera3D = _ensure_fp_camera()
		# Ease the zoom instead of snapping it: an instant 82 -> 72 switch reads as
		# the picture jerking the moment aim is pressed.
		var fov_target: float = FP_FOV - (10.0 if aiming else 0.0)
		fpc.fov = lerpf(fpc.fov, fov_target, clampf(delta * 8.0, 0.0, 1.0))
	if touch_camera_rotation != Vector2.ZERO:
		if not look_locked:
			rotate_camera(touch_camera_rotation * (0.75 if aiming else 1.0))
		touch_camera_rotation = Vector2.ZERO
	var current_aim: bool = false

	# Keep aiming if the button wasn't held for long enough: a short tap toggles aim
	# so the player can keep firing without holding the button down.
	if Input.is_action_just_released(&"aim") and aiming_timer <= AIM_HOLD_THRESHOLD:
		current_aim = true
		toggled_aim = true
	else:
		current_aim = toggled_aim or Input.is_action_pressed("aim")
		if Input.is_action_just_pressed("aim"):
			toggled_aim = false

	if current_aim:
		aiming_timer += delta
	else:
		aiming_timer = 0.0

	if aiming != current_aim:
		aiming = current_aim
		# The over-the-shoulder camera tilt only belongs to third person. In first
		# person it would shift the rig while the eye is glued to the head, which is
		# exactly what made the view look broken after switching while aiming.
		if not first_person:
			if aiming:
				camera_animation.play("shoot")
			else:
				camera_animation.play("far")

	if Input.is_action_just_pressed("jump"):
		jump.rpc()

	shooting = Input.is_action_pressed("shoot")
	# A trigger that is still held from third person must not fire by itself: in first
	# person the trigger is only live after it was seen released at least once.
	if first_person:
		if _fp_fire_armed:
			pass
		elif not Input.is_action_pressed(&"shoot"):
			_fp_fire_armed = true
		else:
			shooting = false
	if shooting:
		# Aim off the camera the player is actually looking through, otherwise the
		# shot is computed from the third-person rig while the view comes from the
		# first-person lens and the hit lands below the crosshair.
		var aim_cam: Camera3D = _ensure_fp_camera() if first_person else camera_camera
		var ch_pos = crosshair.position + crosshair.size * 0.5
		var ray_from = aim_cam.project_ray_origin(ch_pos)
		var ray_dir = aim_cam.project_ray_normal(ch_pos)

		var exclude: Array = Array([self], TYPE_RID, "", null)
		if first_person:
			# From the head the ray can start on the player's own capsule, so skip it.
			var body: CollisionObject3D = get_parent() as CollisionObject3D
			if body != null:
				exclude.append(body.get_rid())
		var col = get_parent().get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(ray_from, ray_from + ray_dir * 1000, 0b11, exclude))
		if col.is_empty():
			shoot_target = ray_from + ray_dir * 1000.0
		else:
			shoot_target = col.position

	# Fade out to black if falling out of the map. -17 is lower than
	# the lowest valid position checked the map (which is a bit under -16).
	# At 15 units below -17 (so -32), the screen turns fully black.
	var player_transform: Transform3D = get_parent().global_transform
	if player_transform.origin.y < -17.0:
		color_rect.modulate.a = minf((-17.0 - player_transform.origin.y) / 15.0, 1.0)
	else:
		# Fade out the black ColorRect progressively after being teleported back.
		color_rect.modulate.a *= 1.0 - delta * 4.0


func _spring_arm() -> SpringArm3D:
	return camera_rot.get_node_or_null("SpringArm3D") as SpringArm3D


func zoom_view(amount: float) -> void:
	# Fed by the touch layer (pinch) and by the wheel. Only the value is moved
	# here; the boom and the eye handover follow in _update_view_axis, once per
	# frame, so a burst of drag events can never toggle the view twice.
	if not _owned or amount == 0.0:
		return
	view_zoom = clampf(view_zoom + amount, -1.0, 1.0)


func view_zoom_value() -> float:
	return view_zoom


func replace_view_zoom(t: float) -> void:
	view_zoom = clampf(t, -1.0, 1.0)


func _view_busy() -> bool:
	# The fly in/out is a tween; while it runs, or while the exit flight owns the
	# camera, another toggle would fight it and end in a half-flown view.
	if _fp_exiting:
		return true
	return _view_tween != null and _view_tween.is_valid() and _view_tween.is_running()


func _update_view_axis(delta: float) -> void:
	var arm: SpringArm3D = _spring_arm()
	if arm == null:
		return
	var target: float = VIEW_BASE
	if view_zoom > 0.0:
		target = lerpf(VIEW_BASE, VIEW_NEAR, view_zoom)
	elif view_zoom < 0.0:
		target = lerpf(VIEW_BASE, VIEW_FAR, -view_zoom)
	# Rate limited follow, not assignment: the pinch moves the axis in small
	# steps but the toggles reset it in one go, and both have to look continuous.
	arm.spring_length = lerpf(arm.spring_length, target, clampf(delta * VIEW_EASE, 0.0, 1.0))
	if _view_busy():
		return
	# Hysteresis: enter high, leave low, so a thumb sitting on the threshold
	# cannot flip the view every other frame.
	if first_person:
		if view_zoom <= VIEW_OUT_AT and not toggle_first_person():
			# A body without a rig cannot hand the view back; drop the axis so the
			# failed toggle is not retried every frame.
			view_zoom = 0.0
	elif view_zoom >= VIEW_IN_AT and not toggle_first_person():
		view_zoom = 0.0


func _ensure_fp_camera() -> Camera3D:
	if fp_camera == null or not is_instance_valid(fp_camera):
		fp_camera = Camera3D.new()
		fp_camera.name = "FpCamera"
		fp_camera.near = FP_NEAR
		fp_camera.far = FP_FAR
		camera_rot.add_child(fp_camera)
	return fp_camera


func _body_meshes(n: Node, out: Array) -> void:
	for c in n.get_children():
		if c is MeshInstance3D:
			out.append(c)
		_body_meshes(c, out)


func _set_body_overlay(on: bool) -> void:
	if _body_layer == null or not is_instance_valid(_body_layer):
		_body_layers.clear()
		var m: Node3D = _player_model()
		if m != null:
			_body_meshes(m, _body_layers)
		if _body_layers.is_empty():
			return
		_body_layer = CanvasLayer.new()
		_body_layer.layer = 2
		get_tree().root.add_child(_body_layer)
		_body_vp = SubViewport.new()
		_body_vp.transparent_bg = true
		_body_vp.own_world_3d = false
		_body_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		_body_layer.add_child(_body_vp)
		# Has to be the exact same world the player lives in, or the body is drawn
		# into an empty one. Assigned only once the viewport is in the tree.
		_body_vp.world_3d = get_viewport().world_3d
		_body_root = Node3D.new()
		_body_vp.add_child(_body_root)
		_body_cam = Camera3D.new()
		_body_cam.cull_mask = 2
		_body_cam.near = 0.002
		_body_cam.far = 80.0
		_body_root.add_child(_body_cam)
		_body_cam.current = true
		_body_rect = TextureRect.new()
		_body_rect.texture = _body_vp.get_texture()
		_body_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_body_rect.stretch_mode = TextureRect.STRETCH_SCALE
		_body_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_body_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_body_layer.add_child(_body_rect)
	for mi in _body_layers:
		if on:
			mi.layers = 2
		else:
			mi.layers = 1
	_body_layer.visible = on
	camera_camera.cull_mask = (0xFFFFF & ~2) if on else 0xFFFFF
	_body_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED


func _sync_head_cut() -> void:
	var body: Node3D = get_parent() as Node3D
	if body == null:
		return
	var h: float = lerpf(HEAD_CUT_TOP, HEAD_CUT_HEIGHT, clampf(_fp_blend, 0.0, 1.0))
	for sm in _body_mats:
		if is_instance_valid(sm):
			sm.set_shader_parameter(&"cut_y", body.global_position.y + h)


func _sync_body_overlay() -> void:
	if _body_layer == null or not is_instance_valid(_body_layer) or not _body_layer.visible:
		return
	var vp_size: Vector2 = get_viewport().get_visible_rect().size
	if _body_vp.size != Vector2i(vp_size):
		_body_vp.size = Vector2i(vp_size)
	_body_root.transform = fp_camera.global_transform
	_body_cam.fov = fp_camera.fov


func _set_body_cull(root: Node) -> void:
	# Cut a sphere out of the body around the eye point. The camera lives inside
	# the head shell in first person; without this the inner faces of the head fill
	# the screen. The cut is a shader discard, so the rest of the body keeps its
	# normal shading and is drawn in full at any angle.
	# Guard: toggling faster than the tween can end calls this again while it is
	# already applied. Overriding an override would sample the clip shader as the
	# "original" material, and since only albedo colour/texture are carried over, the
	# textures vanished when switching quickly.
	if not _body_saved.is_empty() and not _body_mats.is_empty():
		return
	_body_saved.clear()
	_body_mats.clear()
	for c in root.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = c
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var src: Material = mi.get_active_material(i)
			_body_saved.append([mi, i, src])
			var sm: ShaderMaterial = ShaderMaterial.new()
			sm.shader = _clip_shader()
			sm.set_shader_parameter(&"clip_radius", FP_CLIP_RADIUS)
			if src is BaseMaterial3D:
				var bm: BaseMaterial3D = src
				sm.set_shader_parameter(&"albedo_color", bm.albedo_color)
				sm.set_shader_parameter(&"albedo_tex", bm.albedo_texture)
				sm.set_shader_parameter(&"use_tex", bm.albedo_texture != null)
			mi.set_surface_override_material(i, sm)
			_body_mats.append(sm)


func _clip_shader() -> Shader:
	if _clip_shader_res != null:
		return _clip_shader_res
	_clip_shader_res = Shader.new()
	_clip_shader_res.code = """
shader_type spatial;
render_mode cull_back;
varying vec3 wpos;
uniform float clip_radius = 0.10;
uniform float cut_y = 1.34;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform bool use_tex = false;
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	// Nothing is clipped or hidden here any more: with the head bone pinned and the
	// lens sitting just outside the visor, the head is simply behind the camera.

	vec3 col = albedo_color.rgb;
	if (use_tex) {
		col *= texture(albedo_tex, UV).rgb;
	}
	ALBEDO = col;
	ROUGHNESS = 0.55;
	SPECULAR = 0.4;
}
"""
	return _clip_shader_res

func _player_model() -> Node3D:
	# The glb instance that draws the robot. It is what gets hidden in first
	# person: without a body mesh in front of the lens there is nothing the near
	# plane can slice, which is exactly how first-person shooters handle this.
	if _model == null or not is_instance_valid(_model):
		var p: Node = get_parent()
		if p != null:
			_model = p.get_node_or_null("PlayerModel") as Node3D
	return _model


func _fp_anchor() -> Node3D:
	if _anchor == null or not is_instance_valid(_anchor):
		_anchor = Node3D.new()
		_anchor.name = "FpAnchor"
		camera_rot.add_child(_anchor)
		_anchor.position = Vector3(0.0, FP_LIFT, -FP_FORWARD)
	return _anchor


# Live endpoint of the eye point: recomputed every frame from the anchor parented
# to the rig, so it keeps following the robot if it walks during the transition.
func _ensure_skel() -> void:
	if _skel != null and is_instance_valid(_skel):
		return
	var m: Node3D = _player_model()
	if m == null:
		return
	var skels: Array = m.find_children("*", "Skeleton3D", true, false)
	if not skels.is_empty():
		_skel = skels[0]


func _head_bone_index() -> int:
	_ensure_skel()
	if _skel == null or not is_instance_valid(_skel):
		return -1
	return _skel.find_bone("head.001")


func _freeze_head(delta: float) -> void:
	# Freeze the torso and head at their rest transform, position included, so the
	# head can never animate away from the eye point the lens is anchored to.
	_ensure_skel()
	if _skel == null or not is_instance_valid(_skel):
		return
	# The pin is faded instead of being cut the moment the toggle is pressed: on the
	# way out the torso and the raised arm ease back into the animation while the
	# camera is still flying, which is what removed the hard stretch/snap.
	var freeze_target: float = 1.0 if first_person else 0.0
	_fp_freeze_w = lerpf(_fp_freeze_w, freeze_target, clampf(delta * 6.0, 0.0, 1.0))
	if _fp_freeze_w <= 0.01:
		_fp_freeze_w = 0.0
		_release_head()
		_fp_exiting = false
		return
	_pose_fp_arm(delta)
	for bone_name in UPPER_BODY_BONES:
		var b: int = _skel.find_bone(bone_name)
		if b < 0:
			continue
		_skel.set_bone_global_pose_override(b, _skel.get_bone_global_rest(b), _fp_freeze_w, true)


func _pose_fp_arm(delta: float) -> void:
	# Two separate states, like the third-person rig: while aiming the gun arm is
	# raised and pointed down the lens axis; while not aiming nothing is driven at
	# all and the arm hangs from the walk clip like the other one.
	if _skel == null or not is_instance_valid(_skel):
		return
	var ua: int = _skel.find_bone(&"upper_arm.R")
	if ua < 0:
		return
	var target_w: float = FP_ARM_BLEND if (aiming and first_person and not _fp_exiting and fp_camera != null) else 0.0
	_fp_arm_w = lerpf(_fp_arm_w, target_w, clampf(delta * FP_ARM_EASE, 0.0, 1.0))
	if _fp_arm_w < 0.002:
		_fp_arm_w = 0.0
		_skel.set_bone_global_pose_override(ua, Transform3D(), 0.0, false)
		for bn in FP_ARM_CHAIN_BONES:
			var bi: int = _skel.find_bone(bn)
			if bi >= 0:
				_skel.set_bone_global_pose_override(bi, Transform3D(), 0.0, false)
		return
	var hb: int = _skel.find_bone(&"hand.R")
	if hb < 0:
		return
	# Rest shaped chain, aimed down the lens axis.
	var rest: Transform3D = _skel.get_bone_global_rest(ua)
	var dir: Vector3 = _skel.get_bone_global_rest(hb).origin - rest.origin
	if dir.length() < 0.001:
		return
	var sk_inv2: Basis = _skel.global_transform.basis.inverse()
	var cam2: Transform3D = fp_camera.global_transform
	var fwd2: Vector3 = sk_inv2 * (-cam2.basis.z)
	if fwd2.length() < 0.001:
		return
	fwd2 = fwd2.normalized()
	var off: Vector3 = sk_inv2 * (cam2.basis * FP_ARM_OFFSET_CAM)
	var aim_basis: Basis = Basis(Quaternion(dir.normalized(), fwd2)) * rest.basis.orthonormalized()
	var kickback: Vector3 = -fwd2 * (0.055 * _recoil)
	var fallback: Transform3D = Transform3D(aim_basis, rest.origin + off + kickback)
	_skel.set_bone_global_pose_override(ua, fallback, _fp_arm_w, true)
	for bn in FP_ARM_CHAIN_BONES:
		var bi: int = _skel.find_bone(bn)
		if bi < 0:
			continue
		_skel.set_bone_global_pose_override(bi, fallback * (rest.affine_inverse() * _skel.get_bone_global_rest(bi)), _fp_arm_w, true)


func _pose_tp_recoil() -> void:
	# Third person: the shoulder takes the kick, so the whole gun arm (and the
	# cannon on it) snaps up and settles back, exactly like the rig's own aim arm.
	if first_person:
		return
	_ensure_skel()
	if _skel == null or not is_instance_valid(_skel):
		return
	var ua: int = _skel.find_bone(&"upper_arm.R")
	if ua < 0:
		return
	if _recoil <= 0.001:
		if _tp_kick_on:
			_tp_kick_on = false
			_skel.set_bone_global_pose_override(ua, Transform3D(), 0.0, false)
		return
	if not _tp_kick_on:
		_tp_kick_on = true
		_tp_kick_base = _skel.get_bone_global_pose(ua)
	var cam_basis: Basis = camera_camera.global_transform.basis if (camera_camera != null and is_instance_valid(camera_camera)) else _skel.global_transform.basis
	var sk_inv: Basis = _skel.global_transform.basis.inverse()
	var fwd: Vector3 = sk_inv * (-cam_basis.z)
	var lat: Vector3 = fwd.cross(Vector3.UP)
	if lat.length() < 0.001:
		return
	var rot: Basis = Basis(lat.normalized(), -_recoil * RECOIL_ARM_TP)
	var posed: Transform3D = _tp_kick_base
	_skel.set_bone_global_pose_override(ua, Transform3D(rot * posed.basis, posed.origin), 1.0, true)


func _vm_shader_res() -> Shader:
	if _vm_shader != null:
		return _vm_shader
	_vm_shader = Shader.new()
	_vm_shader.code = """
shader_type spatial;
render_mode cull_back, unshaded;
varying vec3 wpos;
uniform vec3 center = vec3(0.0);
uniform float radius = 0.34;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform bool use_tex = false;
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	if (distance(wpos, center) > radius) {
		discard;
	}
	vec3 col = albedo_color.rgb;
	if (use_tex) {
		col *= texture(albedo_tex, UV).rgb;
	}
	ALBEDO = col;
}
"""
	return _vm_shader


func _build_viewmodel() -> void:
	if _vm != null and is_instance_valid(_vm):
		return
	var m: Node3D = _player_model()
	var cam: Camera3D = _ensure_fp_camera()
	if m == null or cam == null:
		return
	var copy: Node3D = m.duplicate() as Node3D
	if copy == null:
		return
	_vm = copy
	cam.add_child(_vm)
	_vm.transform = Transform3D(Basis(), Vector3.ZERO)
	# Turn the hanging arm into a forward pointing one: rotate the copy a quarter turn
	# about X, then slide it so the forearm lands at VM_TARGET in camera space.
	# The rig's arms hang down at its sides, so a quarter turn about X swings the
	# forearm forward into the lens; then the hand itself is placed on VM_TARGET so
	# the framing does not depend on the rig's proportions.
	_vm.basis = Basis(Vector3.RIGHT, deg_to_rad(78.0))
	_vm.position = Vector3.ZERO
	for sk in _vm.find_children("*", "Skeleton3D", true, false):
		var s3: Skeleton3D = sk
		var hi: int = s3.find_bone(&"hand.R")
		if hi >= 0:
			var rest_world: Vector3 = s3.global_transform * s3.get_bone_global_rest(hi).origin
			var cam_local: Vector3 = fp_camera.global_transform.affine_inverse() * rest_world
			_vm.position = VM_TARGET - cam_local
		break
	_vm_mats.clear()
	for mi in _vm.find_children("*", "MeshInstance3D", true, false):
		var mesh: MeshInstance3D = mi
		if mesh.mesh == null:
			continue
		for i in mesh.mesh.get_surface_count():
			var src: Material = mesh.get_active_material(i)
			var sm: ShaderMaterial = ShaderMaterial.new()
			sm.shader = _vm_shader_res()
			sm.set_shader_parameter(&"radius", VM_RADIUS)
			if src is BaseMaterial3D:
				var bm: BaseMaterial3D = src
				sm.set_shader_parameter(&"albedo_color", bm.albedo_color)
				sm.set_shader_parameter(&"albedo_tex", bm.albedo_texture)
				sm.set_shader_parameter(&"use_tex", bm.albedo_texture != null)
			mesh.set_surface_override_material(i, sm)
			_vm_mats.append(sm)


func _drop_viewmodel() -> void:
	if _vm != null and is_instance_valid(_vm):
		_vm.queue_free()
	_vm = null
	_vm_mats.clear()


func _sync_viewmodel() -> void:
	if _vm == null or not is_instance_valid(_vm) or fp_camera == null:
		return
	var center: Vector3 = fp_camera.global_transform * VM_TARGET
	for sm in _vm_mats:
		var mat: ShaderMaterial = sm
		mat.set_shader_parameter(&"center", center)


func kick_recoil() -> void:
	_recoil = 1.0


func kick_cannon() -> void:
	# The charged shot shoves the camera a little; the rifle keeps its old recoil.
	var body: Node = get_parent()
	if body != null and body.has_method(&"add_camera_shake_trauma"):
		body.call(&"add_camera_shake_trauma", 5.0)


func get_fp_forward() -> Vector3:
	if fp_camera == null:
		return Vector3(0.0, 0.0, -1.0)
	return (-fp_camera.global_basis.z).normalized()


func get_fp_muzzle() -> Vector3:
	# The tracer has to leave the gun in the hand, not from the lens: with the arm
	# raised the cannon bone is already sitting out in front, so read its posed
	# position straight out of the skeleton.
	if _skel != null and is_instance_valid(_skel):
		var idx: int = _skel.find_bone(&"cannon.R")
		if idx < 0:
			idx = _skel.find_bone(&"hand.R")
		if idx >= 0:
			return _skel.global_transform * _skel.get_bone_global_pose(idx).origin
	if fp_camera != null:
		return fp_camera.global_position + get_fp_forward() * 0.6
	return camera_camera.global_position
	return fp_camera.global_position + get_fp_forward() * 1.1


func _fp_goal() -> Vector3:
	# The tween target is not a world point. It is a fixed offset inside the robot's
	# own coordinate system: the eye sits just in front of the head, wherever the
	# robot happens to be at that frame. A world point would be left behind by every
	# step the player takes during the 0.38s flight, which is why the entry point
	# depended on whether and how you were moving when you pressed the toggle.
	var m: Node3D = _player_model()
	if m == null:
		return camera_base.global_position
	# Yaw only: the model's basis carries the body heading; the lens must not inherit
	# the animation's roll or the aim stance.
	var basis: Basis = m.global_transform.basis.orthonormalized()
	basis = basis * Basis(Vector3.UP, 0.0)
	return m.global_position + basis * Vector3(FP_EYE_LOCAL.x, FP_EYE_LOCAL.y, FP_EYE_LOCAL.z + FP_ANCHOR_FWD)


func _update_recoil(delta: float) -> void:
	if _recoil > 0.0:
		_recoil = maxf(0.0, _recoil - delta * RECOIL_DECAY)
	# Absolute offset, not an accumulated one: the camera is driven straight from the
	# current kick amount, so when the kick decays to zero the lens is exactly back
	# on its normal axis instead of drifting a little further with every shot.
	if first_person:
		var fp: Camera3D = fp_camera
		if fp != null and is_instance_valid(fp):
			fp.rotation.x = _fp_local_x + _recoil * RECOIL_CAM
	else:
		if camera_camera != null and is_instance_valid(camera_camera):
			camera_camera.rotation.x = _recoil * RECOIL_CAM_TP
		_pose_tp_recoil()


func _set_fp_blend(t: float) -> void:
	_fp_blend = t
	# Halfway through the flight the view is close enough to the head that the
	# main pass would start showing the inside of the shell: hand the body over to
	# its own render layer exactly there.
	# The body stays in the main pass on purpose: the eye rides on the head bone, so
	# when the walk animation leans forward the camera leans with it and never
	# saws through the mesh. Only the surfaces the camera can see from inside are
	# culled (backfaces), nothing is hidden.
	pass
	if fp_camera == null or not is_instance_valid(fp_camera):
		return
	var arc: Vector3 = Vector3.UP * (sin(t * PI) * FP_ARC)
	if first_person:
		# Fly into the head while the third-person camera keeps moving with the
		# player, so the blend never lands somewhere the robot used to be.
		fp_camera.global_position = camera_camera.global_position.lerp(_fp_goal(), t) + arc
	else:
		fp_camera.global_position = _fp_from.lerp(camera_camera.global_position, t) + arc
		# Rotate back onto the rig camera's own aim during the flight. Without this the
		# view direction jumped on the frame the rig camera took over (first person is
		# level, the third-person camera is pitched down by the spring arm), which is
		# the "snap" when leaving first person.
		var q_a: Quaternion = _fp_from_basis.get_rotation_quaternion()
		var q_b: Quaternion = camera_camera.global_basis.orthonormalized().get_rotation_quaternion()
		fp_camera.global_basis = Basis(q_a.slerp(q_b, t))
		fp_camera.fov = lerpf(_fp_from_fov, camera_camera.fov, t)


func _release_head() -> void:
	if _skel != null and is_instance_valid(_skel):
		_skel.clear_bones_global_pose_override()


func _clear_body_cull() -> void:
	for entry in _body_saved:
		var mi: MeshInstance3D = entry[0]
		if is_instance_valid(mi):
			mi.set_surface_override_material(entry[1], entry[2])
	_body_saved.clear()
	_body_mats.clear()


func toggle_first_person() -> bool:
	if camera_rot == null or camera_camera == null:
		return false
	var fp: Camera3D = _ensure_fp_camera()
	var arm: SpringArm3D = _spring_arm()
	if first_person:
		# Fly back out and hand the view back to the rig camera.
		# The aim state is shared between both views: it belongs to the player, not to
		# the camera. So put the rig back exactly where aiming (or not aiming) expects
		# it, and keep the state itself untouched.
		# Stop the rig animation FIRST, then place the arm. Stopping an AnimationPlayer
		# applies its RESET pose, which is the centred offset - so setting the arm before
		# the stop had it wiped right back to centre, aim and no-aim ending up swapped.
		camera_animation.stop()
		var exit_arm: SpringArm3D = _spring_arm()
		if exit_arm != null:
			exit_arm.position = AIM_ARM_OFFSET if aiming else Vector3.ZERO
		first_person = false
		_fp_exiting = true
		_fp_from = fp.global_position
		_fp_from_basis = fp.global_basis.orthonormalized()
		_fp_from_fov = fp.fov
		_fp_blend = 0.0
		_run_fp_tween(1.0, func() -> void:
			if not first_person:
				camera_camera.make_current()
				_clear_body_cull()
				# Hand the crosshair back to the rig animation's own control.
				crosshair.self_modulate.a = 1.0 if aiming else 0.0
		)
		# Handing the view back means the boom is the normal demo distance again,
		# whatever the pinch had it at.
		view_zoom = 0.0
		fp.near = FP_NEAR
		fp.far = FP_FAR
		return false
	# Fly in. The camera copies the rig's own basis (an identity camera under
	# CameraRot looks the opposite way, at the robot's back) and travels to the
	# eye anchor that is parented to the head.
	# Enter on a level view. Two things have to be done in this order:
	# 1) reset the rig's own pitch first, so the camera rig itself is level;
	# 2) then align the first-person camera with the rig's *horizontal* heading.
	# Doing it the other way round (setting the basis, then zeroing the pitch) left the
	# compensation baked into the local transform, and the view ended up pitched the
	# other way - the "sometimes it switches upside down" case.
	camera_rot.rotation.x = 0.0
	camera_base.orthonormalize()
	var entry_fwd: Vector3 = camera_base.global_basis.z
	entry_fwd.y = 0.0
	if entry_fwd.length() < 0.05:
		entry_fwd = -camera_base.global_basis.z
		entry_fwd.y = 0.0
	entry_fwd = entry_fwd.normalized()
	fp.global_basis = Basis.looking_at(entry_fwd, Vector3.UP)
	_fp_fire_armed = not Input.is_action_pressed(&"shoot")
	_fp_exiting = false
	_fp_freeze_w = 1.0
	_fp_local_x = fp.rotation.x
	fp.fov = FP_FOV
	fp.near = FP_NEAR
	fp.far = FP_FAR
	fp.make_current()
	_set_body_cull(_player_model())
	_set_body_overlay(false)
	fp.global_position = camera_camera.global_position
	_fp_blend = 0.0
	first_person = true
	# The axis sits at the eye end while the eye owns the view, so the first pinch
	# out starts from the top of the travel instead of jumping to it.
	view_zoom = 1.0
	_run_fp_tween(1.0, Callable())
	return true


func _run_fp_tween(to_t: float, done: Callable) -> void:
	if _view_tween != null and _view_tween.is_valid():
		_view_tween.kill()
	_view_tween = create_tween()
	_view_tween.tween_method(_set_fp_blend, _fp_blend, to_t, FP_TWEEN_TIME).set_trans(Tween.TRANS_CUBIC)
	if done.is_valid():
		_view_tween.tween_callback(done)


func is_first_person() -> bool:
	return first_person


func _desktop_pointer() -> bool:
	# Only a desktop has a real cursor to protect. A touch device (native mobile or
	# web on a phone) reports a touchscreen, so it keeps handing the pointer over at
	# spawn exactly like before.
	return not OS.has_feature("mobile") and not DisplayServer.is_touchscreen_available()


func request_capture(on: bool) -> void:
	_capture_intent = on
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED if on else Input.MOUSE_MODE_VISIBLE)


func _input(input_event: InputEvent) -> void:
	if not _owned:
		return
	if input_event is InputEventKey and input_event.pressed and not input_event.echo \
			and (input_event as InputEventKey).keycode == KEY_ESCAPE:
		# Desktop: the pointer is grabbed for look, so there has to be a way back to it
		# that does not dump the player straight out of the level. The first Esc frees
		# the cursor, and the level turns the next one into the quit it always was.
		# A toggle, not a release: clicking must never grab the pointer back, or the
		# first click after freeing it makes the cursor vanish again mid-aim. Esc is
		# the one thing that both lets go and takes hold.
		if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			request_capture(false)
		elif Input.get_mouse_mode() == Input.MOUSE_MODE_VISIBLE:
			request_capture(true)
		get_viewport().set_input_as_handled()
		return
	if input_event is InputEventKey and input_event.pressed and not input_event.echo \
			and (input_event as InputEventKey).keycode == KEY_V:
		# V, not Tab: Tab is the inventory/panel key in every shooter and browsers
		# still like to hand it to focus navigation. V sits next to WASD and is
		# what PUBG/Fortnite use for the same switch.
		toggle_first_person()
		return
	if input_event is InputEventMouseButton:
		# Desktop equivalent of the pinch: wheel up pulls in, wheel down pushes out.
		# It drives the same axis, so the handover behaves identically.
		var mb: InputEventMouseButton = input_event as InputEventMouseButton
		if mb.pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			zoom_view(WHEEL_STEP if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -WHEEL_STEP)
			return
	if input_event is InputEventMouseMotion:
		# On a touch device the mouse events are synthetic (emulated from touch),
		# so they would rotate the camera while the stick is being dragged.
		# Camera rotation there comes from touch_camera_rotation instead.
		if OS.has_feature("web") and DisplayServer.is_touchscreen_available():
			return
		var camera_speed_this_frame = CAMERA_MOUSE_ROTATION_SPEED
		if aiming:
			camera_speed_this_frame *= 0.75
		# screen_relative is what a grabbed pointer reports; relative is the fallback
		# that also carries synthetic motion, so a test harness can turn the camera.
		var rel: Vector2 = input_event.screen_relative
		if rel.length() < 0.001:
			rel = input_event.relative
		rotate_camera(rel * camera_speed_this_frame)


func rotate_camera(move: Vector2) -> void:
	camera_base.rotate_y(-move.x)
	# After relative transforms, camera needs to be renormalized.
	camera_base.orthonormalize()
	camera_rot.rotation.x = clampf(camera_rot.rotation.x + move.y, CAMERA_X_ROT_MIN, CAMERA_X_ROT_MAX)


func get_aim_rotation() -> float:
	var camera_x_rot: float = clampf(camera_rot.rotation.x, CAMERA_X_ROT_MIN, CAMERA_X_ROT_MAX)
	# Change aim according to camera rotation.
	if camera_x_rot >= 0.0: # Aim up.
		return -camera_x_rot / CAMERA_X_ROT_MAX
	else: # Aim down.
		return camera_x_rot / CAMERA_X_ROT_MIN


func get_camera_base_quaternion() -> Quaternion:
	return camera_base.global_transform.basis.get_rotation_quaternion()


func get_camera_rotation_basis() -> Basis:
	return camera_rot.global_transform.basis


@rpc("call_local")
func jump() -> void:
	jumping = true
