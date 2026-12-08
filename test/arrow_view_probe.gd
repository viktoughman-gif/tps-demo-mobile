extends Node

# Loads the real ROLL scene and photographs the arrow pair from under the deck,
# above it, and from both sides, so the orientation can be judged from seats that
# are not the usual chase-cam spot.

var roll: Node3D = null
var cam: Camera3D = null

const CENTRE: Vector3 = Vector3(0.0, 22.35, 0.35)

func _shot(name: String, from: Vector3) -> void:
	cam.global_position = from
	cam.look_at(CENTRE, Vector3.UP)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	img.save_png("res://../shots/arrow_%s.png" % name)
	print("SHOT arrow_%s.png cam=%s" % [name, str(cam.global_position)])

func _ready() -> void:
	var ps: PackedScene = load("res://roll/roll.tscn")
	roll = ps.instantiate()
	add_child(roll)
	await get_tree().create_timer(2.5).timeout

	# player_input re-claims the camera every frame, so quiet it first or every shot
	# comes back as the chase view.
	for n in get_tree().root.find_children("*", "", true, false):
		var sc = n.get_script()
		if sc != null and String(sc.resource_path).find("player_input") >= 0:
			n.set_process(false)
			n.set_physics_process(false)
			n.set_process_input(false)

	# Own camera, so we are not looking through the player's chase rig.
	cam = Camera3D.new()
	cam.fov = 70.0
	cam.near = 0.05
	cam.far = 400.0
	add_child(cam)
	cam.make_current()

	await _shot("under_front", Vector3(0.0, 15.2, 8.0))
	await _shot("under_left", Vector3(-11.0, 14.5, 3.2))
	await _shot("under_right", Vector3(11.0, 14.5, 3.2))
	await _shot("under_back", Vector3(0.0, 14.5, -7.0))
	await _shot("above_front", Vector3(0.0, 30.0, 13.0))
	await _shot("side_high", Vector3(-15.0, 24.0, 9.0))
	print("done")
	get_tree().quit()
