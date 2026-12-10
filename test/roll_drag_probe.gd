extends SceneTree

# Headless probe for the roller grab rules: only the finger that landed on the prop
# may turn it or slide the row, and the turn rate has to be the graded one.

var _roll: Node = null


func _initialize() -> void:
	_run()


func _run() -> void:
	_roll = (load("res://roll/roll.tscn") as PackedScene).instantiate()
	root.add_child(_roll)
	for i in 8:
		await process_frame
	_roll.call("_enter_aim")
	await process_frame
	var yaw0: float = float(_roll.get("_aim_yaw"))

	# 1) a drag from a finger that is not on the prop: nothing moves.
	_roll.call("_drag_finger", 5, Vector2(120.0, 0.0))
	await process_frame
	print("stranger_drag yaw=%.2f (want %.2f)" % [float(_roll.get("_aim_yaw")), yaw0])

	# 2) the owning finger: 120 px turns 36 degrees at 0.30 deg/px.
	_roll.set("_aim_grab", 3)
	_roll.call("_drag_finger", 3, Vector2(120.0, 0.0))
	await process_frame
	print("owner_drag yaw=%.2f (want %.2f)" % [float(_roll.get("_aim_yaw")), yaw0 + 36.0])

	# 3) another finger again, with a grab already held: still ignored.
	var yaw1: float = float(_roll.get("_aim_yaw"))
	_roll.call("_drag_finger", 7, Vector2(200.0, 60.0))
	await process_frame
	print("other_finger yaw=%.2f (want %.2f)" % [float(_roll.get("_aim_yaw")), yaw1])

	# 4) the row: a swipe only steps when the grabbing finger moves it.
	_roll.set("_state", "select")
	_roll.set("_grab_slot", 0)
	_roll.set("_grab_touch", 2)
	_roll.set("_swipe", 0.0)
	_roll.call("_drag_finger", 6, Vector2(-80.0, 0.0))
	print("row_stranger swipe=%.1f (want 0.0)" % float(_roll.get("_swipe")))
	_roll.call("_drag_finger", 2, Vector2(-80.0, 0.0))
	print("row_owner swipe=%.1f (want 0.0, stepped)" % float(_roll.get("_swipe")))

	# 4b) pitch must not stop at the old +-72 clamp: six 100 px drags down is 132 deg.
	_roll.set("_state", "aim")
	_roll.set("_aim_grab", 3)
	_roll.set("_aim_pitch", 0.0)
	for i in 6:
		_roll.call("_drag_finger", 3, Vector2(0.0, 100.0))
	print("pitch_full=%.1f (want 132.0, old clamp stopped at 72)" % float(_roll.get("_aim_pitch")))
	_roll.set("_aim_pitch", 0.0)

	# 5) the held prop's screen disc is the grab target, and only that.
	_roll.set("_state", "aim")
	_roll.call("_update_cards")
	for i in 12:
		await process_frame
	var cam: Camera3D = root.get_viewport().get_camera_3d()
	if cam == null:
		print("held_hit: no camera")
	else:
		var holder: Node3D = _roll.get("_shelf_root").get_node_or_null(_roll.call("_armed_kind"))
		var p2: Vector2 = cam.unproject_position(holder.global_position)
		print("held_hit centre=%s miss=%s (want true false)" % [
			str(_roll.call("_held_screen_hit", p2)),
			str(_roll.call("_held_screen_hit", p2 + Vector2(320.0, 240.0)))])
	quit(0)
