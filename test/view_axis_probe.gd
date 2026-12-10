extends SceneTree

# Headless probe for the pinch/wheel view axis: no rendering, just the state machine.
# Checks that the boom follows the axis, that the axis hands the view to the eye and
# back, and that nothing toggles on its own while the fly tween is running.

var _p: Node = null


func _initialize() -> void:
	_run()


func _run() -> void:
	var scene: PackedScene = load("res://player/player.tscn")
	_p = scene.instantiate()
	root.add_child(_p)
	for i in 6:
		await process_frame
	var sync: Node = _p.get_node_or_null("InputSynchronizer")
	if sync == null:
		for n in get_nodes_in_group(&"player_input_sync"):
			sync = n
			break
	if sync == null:
		print("PROBE FAIL: no synchronizer")
		quit(1)
		return
	var arm: SpringArm3D = sync.get_node_or_null("../CameraBase/CameraRot/SpringArm3D")
	if arm == null:
		print("PROBE FAIL: no spring arm")
		quit(1)
		return
	print("owned=%s base_arm=%.3f fp=%s axis=%.3f" % [
		str(sync.get("_owned")), arm.spring_length, str(sync.get("first_person")), float(sync.get("view_zoom"))])

	# 1) half way in: the boom has to shorten without handing the view over.
	sync.call(&"zoom_view", 0.5)
	for i in 20:
		await process_frame
	print("half: arm=%.3f fp=%s axis=%.3f" % [arm.spring_length, str(sync.get("first_person")), float(sync.get("view_zoom"))])

	# 2) all the way in: around 0.86 the eye takes over.
	sync.call(&"zoom_view", 0.5)
	for i in 40:
		await process_frame
	print("in: fp=%s arm=%.3f axis=%.3f cam=%s" % [
		str(sync.get("first_person")), arm.spring_length, float(sync.get("view_zoom")),
		str(sync.get("camera_camera").is_current())])

	# 3) pinch back out: the eye hands the view over and the boom grows again.
	sync.call(&"zoom_view", -0.6)
	for i in 200:
		await process_frame
		if not bool(sync.get("_fp_exiting")):
			break
	print("out: fp=%s arm=%.3f axis=%.3f exiting=%s cam_back=%s" % [
		str(sync.get("first_person")), arm.spring_length, float(sync.get("view_zoom")),
		str(sync.get("_fp_exiting")), str(sync.get("camera_camera").is_current())])
	quit(0)
