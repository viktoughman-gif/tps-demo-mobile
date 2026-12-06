extends Node3D


signal quit

const RedRobot: PackedScene = preload("res://enemies/red_robot/red_robot.tscn")
const PlayerScene: PackedScene = preload("res://player/player.tscn")

var lightmap_gi: LightmapGI = null

@onready var world_environment: WorldEnvironment = $WorldEnvironment
@onready var robot_spawn_points: Node3D = $RobotSpawnpoints
@onready var player_spawn_points: Node3D = $PlayerSpawnpoints
@onready var spawned_nodes: Node3D = $SpawnedNodes


func _ready() -> void:
	Net.boot("1 stage")
	if OS.has_environment("NET_DEBUG"):
		print("[lvl] ready local=%s server=%s" % [str(Net.local_id), str(multiplayer.is_server())])
	Net.register_stage(self)

	# The server owns the red robots; every peer owns exactly one body of its own.
	# Gating the player spawn on is_server() left a WebRTC guest with no body and
	# therefore no camera at all - it watched the host's puppet and nothing else.
	if multiplayer.is_server():
		for child in robot_spawn_points.get_children():
			spawn_robot(child)
	# The scene ships with a static Camera3D marked current. It is the camera the
	# level was framed with, not a gameplay one, and whenever the player camera
	# failed to claim the view this is what everybody ended up looking at.
	var static_cam: Camera3D = get_node_or_null("Camera3D")
	if static_cam != null:
		static_cam.current = false
	Net.boot("2 cam")
	_build_play_cam()
	randomize()
	var spawn_points = player_spawn_points.get_children()
	# "Pick a random marker" put both peers on the same one often enough to matter:
	# the bodies stood inside each other and the guest camera ended up in the other
	# robot's chest. A marker per peer has to be deterministic and distinct.
	var slot: int = int(Net.local_id) - 1
	if int(Net.my_slot) > 0:
		slot = int(Net.my_slot)
	if slot < 0 or slot >= spawn_points.size():
		slot = 0
	# Only the local body is spawned here; the other player arrives as a Net puppet,
	# so the stock "spawn every peer" loop would double it.
	if OS.has_environment("NET_DEBUG"):
		print("[lvl] spawn slot=%d of %d" % [slot, spawn_points.size()])
	add_player(Net.local_id, spawn_points[slot])
	Net.boot("3 body")
	Net.joined.connect(_on_joined)
	# Graphics setup runs last and deferred: on one phone it threw, and because it
	# sat above the spawn and camera code the peer was left with no body at all and
	# the static level camera - the "stuck inside the scene structure" view. Nothing
	# that can fail is allowed to stand in front of having a body and a camera.
	call_deferred("_late_setup")


func _late_setup() -> void:
	Net.boot("4 gfx")
	Settings.apply_graphics_settings(get_window(), world_environment.environment, self)
	if Settings.config_file.get_value("rendering", "gi_type") == Settings.GIType.SDFGI:
		setup_sdfgi()
	elif Settings.config_file.get_value("rendering", "gi_type") == Settings.GIType.VOXEL_GI:
		setup_voxelgi()
	else:
		setup_lightmapgi()
	Net.boot("5 gi")


func _on_joined() -> void:
	# The spawn marker was picked before the room said which seat this peer has.
	var body := local_body()
	var own: int = int(Net.my_slot)
	var marks: Array = player_spawn_points.get_children()
	if body != null and own > 0 and own < marks.size():
		var mark: Marker3D = marks[own]
		if body.global_position.distance_to(mark.global_position) > 0.5:
			body.global_transform = mark.global_transform


# ------------------------------------------------------------------ the eyes
# The view belongs to the level, not to the body. Carrying the camera on the body
# through a SpringArm3D meant a guest could end up with the boom collapsed (the
# arm hits the body it hangs from, or the player standing in the same spawn
# marker) and the camera sitting inside a robot's chest - the "it looks at the
# sky and I cannot control it" report. It also let any camera spawned later steal
# the viewport. This rig follows the local body's head from a fixed offset and
# takes the view back every frame, so nothing else can hold it.
var play_cam: Camera3D = null


func _build_play_cam() -> void:
	play_cam = Camera3D.new()
	play_cam.name = "PlayCam"
	play_cam.fov = 78.0
	play_cam.near = 0.05
	play_cam.far = 300.0
	add_child(play_cam)
	play_cam.current = true


func local_body() -> Node3D:
	var b: Variant = Net.get("_local_player")
	if b != null and is_instance_valid(b):
		return b as Node3D
	return spawned_nodes.get_node_or_null(str(Net.local_id)) as Node3D


func _process(_delta: float) -> void:
	if play_cam == null:
		return
	var body := local_body()
	if body == null or not is_instance_valid(body):
		return
	var rot := body.get_node_or_null("CameraBase/CameraRot") as Node3D
	if rot == null:
		return
	var body_cam: Camera3D = body.get_node_or_null("CameraBase/CameraRot/SpringArm3D/Camera3D") as Camera3D
	if body_cam != null and body_cam.current:
		body_cam.current = false
	play_cam.global_transform = rot.global_transform * Transform3D(Basis(), Vector3(0.0, 0.45, 2.35))
	if not play_cam.current:
		play_cam.current = true
	if not rot.has_meta("rig_ready"):
		rot.set_meta("rig_ready", true)
		if OS.has_environment("NET_DEBUG"):
			print("[cam] rig mounted body=%d bodypos=%s campos=%s fwd=%s" % [int(body.get("player_id")), str(body.global_position.snapped(Vector3.ONE * 0.1)), str(play_cam.global_position.snapped(Vector3.ONE * 0.1)), str((-play_cam.global_transform.basis.z).snapped(Vector3.ONE * 0.01))])


func setup_sdfgi() -> void:
	world_environment.environment.sdfgi_enabled = true
	$VoxelGI.hide()
	$ReflectionProbes.hide()
	# LightmapGI nodes override SDFGI (even when hidden)
	# so we need to free the LightmapGI node if it exists
	if lightmap_gi != null:
		lightmap_gi.queue_free()

	if Settings.config_file.get_value("rendering", "gi_quality") == Settings.GIQuality.HIGH:
		RenderingServer.environment_set_sdfgi_ray_count(RenderingServer.ENV_SDFGI_RAY_COUNT_96)
	elif Settings.config_file.get_value("rendering", "gi_quality") == Settings.GIQuality.LOW:
		RenderingServer.environment_set_sdfgi_ray_count(RenderingServer.ENV_SDFGI_RAY_COUNT_32)
	else:
		world_environment.environment.sdfgi_enabled = false


func setup_voxelgi() -> void:
	world_environment.environment.sdfgi_enabled = false
	$VoxelGI.show()
	$ReflectionProbes.hide()
	# LightmapGI nodes override VoxelGI (even when hidden)
	# so we need to free the LightmapGI node if it exists
	if lightmap_gi != null:
		lightmap_gi.queue_free()

	if Settings.config_file.get_value("rendering", "gi_quality") == Settings.GIQuality.HIGH:
		RenderingServer.voxel_gi_set_quality(RenderingServer.VOXEL_GI_QUALITY_HIGH)
	elif Settings.config_file.get_value("rendering", "gi_quality") == Settings.GIQuality.LOW:
		RenderingServer.voxel_gi_set_quality(RenderingServer.VOXEL_GI_QUALITY_LOW)
	else:
		$VoxelGI.hide()


func setup_lightmapgi() -> void:
	world_environment.environment.sdfgi_enabled = false
	$VoxelGI.hide()
	$ReflectionProbes.show()
	# If no LightmapGI node, create one
	if lightmap_gi == null:
		var new_gi := LightmapGI.new()
		new_gi.light_data = load("res://level/level.lmbake")
		new_gi.name = "LightmapGI"
		lightmap_gi = new_gi
		add_child(new_gi)

	if Settings.config_file.get_value("rendering", "gi_quality") == Settings.GIQuality.DISABLED:
		lightmap_gi.hide()
		$ReflectionProbes.hide()


func spawn_robot(spawn_point) -> void:
	var robot: CharacterBody3D = RedRobot.instantiate()
	robot.transform = spawn_point.transform
	robot.exploded.connect(_respawn_robot.bind(spawn_point))
	spawned_nodes.add_child(robot, true)


func _respawn_robot(spawn_point) -> void:
	await get_tree().create_timer(15.0).timeout
	spawn_robot(spawn_point)


func del_player(id: int) -> void:
	if not spawned_nodes.has_node(str(id)):
		return
	spawned_nodes.get_node(str(id)).queue_free()


func add_player(id: int, spawn_point: Marker3D = null) -> void:
	if spawn_point == null:
		spawn_point = player_spawn_points.get_child(randi() % player_spawn_points.get_child_count())
	var player: CharacterBody3D = PlayerScene.instantiate()
	player.name = str(id)
	player.player_id = id
	player.transform = spawn_point.transform
	spawned_nodes.add_child(player)
	Net.register_player(player)
	if int(id) == int(Net.local_id):
		# Two peers on one marker used to stand inside each other; once the slot is
		# known, move to the marker that belongs to this peer.
		var own: int = int(Net.my_slot)
		var marks: Array = player_spawn_points.get_children()
		if own > 0 and own < marks.size():
			player.global_transform = (marks[own] as Marker3D).global_transform
		# The body owns the view from here on: state it again once the tree has
		# settled, because a scene camera or a freshly re-instanced body can grab
		# the viewport in the same frame the body is added.
		var ctl: Node = player.get_node_or_null("InputSynchronizer")
		if ctl != null and ctl.has_method("_claim_if_mine"):
			ctl.call_deferred("_claim_if_mine")
			await get_tree().process_frame
			if is_instance_valid(ctl):
				ctl.call("_claim_if_mine")


func _input(input_event: InputEvent) -> void:
	if input_event.is_action_pressed(&"quit"):
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		quit.emit()
