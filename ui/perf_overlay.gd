extends Label

# Frame budget readout shared by every scene. PROC means our own code is burning
# the frame, PHYS means the solver is, and DC climbing with a steady PROC means
# the phone is being asked to draw too much.
#
# It used to sit at the top left, on top of the MENU / ADD / SKIN pills, so it is
# anchored top-centre now: the middle of the pill row is empty in every scene.
# The second line reports what the character is actually doing, because "the
# animal does not move" and "the animal has no clip to move" look identical from
# a distance and need very different fixes.

var _t: float = 0.0
var _foot_prev: Vector3 = Vector3.ZERO
var _foot_speed: float = 0.0
var _foot_seen: bool = false
var _show_dc: bool = true


func _ready() -> void:
	add_theme_font_size_override("font_size", 20)
	add_theme_color_override("font_color", Color(0.72, 0.86, 1.0, 0.80))
	add_theme_color_override("font_outline_color", Color(0.02, 0.03, 0.05, 0.88))
	add_theme_constant_override("outline_size", 5)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	text = ""
	resized.connect(_recentre)
	get_viewport().size_changed.connect(_recentre)
	call_deferred("_recentre")


func _recentre() -> void:
	var vw: float = get_viewport_rect().size.x
	position = Vector2((vw - size.x) * 0.5, 22.0)


func _process(delta: float) -> void:
	_t += delta
	if _t < 0.5:
		return
	_t = 0.0
	var proc_ms: int = int(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
	var phys_ms: int = int(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
	var calls: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var prims: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
	text = "FPS %d  PROC %dms  PHYS %dms  DC %d  PR %d\n%s%s" % [
		int(Engine.get_frames_per_second()), proc_ms, phys_ms, calls, prims, _anim_line(), _room_line()
	]
	_recentre()


func _room_line() -> String:
	# The host has to be able to read its own room code after it has dropped into
	# the level, otherwise a locked room is impossible to share.
	var net: Node = get_node_or_null("/root/Net")
	if net == null:
		return ""
	if not bool(net.get("joined_flag")):
		var note: String = str(net.get("solo_note"))
		# A host that quits must not leave the other player staring at a room nobody
		# answers; say so on screen and they simply keep playing.
		if note != "" and Time.get_ticks_msec() - int(net.get("solo_note_at")) < 20000:
			return "\n" + note
		return ""
	if str(net.get("transport")) != "webrtc":
		return ""
	var pw: String = str(net.get("room_password"))
	var sig: String = str(net.call("signal_state"))
	return "\nROOM %s  %d/%d%s  SIG %s%s" % [
		str(net.get("room_code")), int(net.call("player_count")), 4,
		"  CODE " + pw if pw != "" else "", sig, _cam_line(net)
	]


func _cam_line(net: Node) -> String:
	# One screenshot answers "who is driving the eyes": the body this peer claims,
	# whether its camera is the current one, and what the authority says.
	var body: Node = net.get("_local_player")
	if body == null or not is_instance_valid(body):
		return "\nCAM no-body"
	var ctl: Node = body.get_node_or_null("InputSynchronizer")
	var cam: Camera3D = ctl.get("camera_camera") if ctl != null else null
	return "\nCAM %s cur=%d auth=%d me=%d pid=%d" % [
		str(cam.name) if cam != null else "null",
		1 if (cam != null and cam.is_current()) else 0,
		int(body.get_multiplayer_authority()), multiplayer.get_unique_id(),
		int(body.get("player_id"))]


func _anim_line() -> String:
	# One short line, readable in a phone screenshot: which body, which clip, and
	# whether that clip is actually advancing.
	var sync: Node = null
	if get_tree() != null:
		sync = get_tree().get_first_node_in_group(&"player_input_sync")
	var body: Node = sync.get_parent() if sync != null else null
	if body == null:
		return "SKIN -"
	var holder: Node = body.get_node_or_null("PetModel")
	if holder == null:
		return "SKIN robot"
	var ap: AnimationPlayer = null
	var skel: Skeleton3D = null
	var stack: Array = [holder]
	while stack.size() > 0:
		var n: Node = stack.pop_back()
		if n is AnimationPlayer and ap == null:
			ap = n
		if n is Skeleton3D and skel == null:
			skel = n
		for c in n.get_children():
			stack.append(c)
	if ap == null:
		return "SKIN pet  NO ANIM PLAYER"
	# How far a foot actually travels per second: a bone origin barely moves at
	# all in a seated idle, so this is the honest measure of visible motion.
	var feet: String = "-"
	if skel != null:
		var idx: int = skel.find_bone("foot.L")
		if idx < 0 and skel.get_bone_count() > 1:
			idx = 1
		if idx >= 0:
			var v: Vector3 = skel.get_bone_global_pose(idx).origin
			if _foot_seen:
				_foot_speed = lerpf(_foot_speed, v.distance_to(_foot_prev) / 0.5, 0.35)
			_foot_prev = v
			_foot_seen = true
			feet = "%.0fcm/s" % (_foot_speed * 100.0)
	return "SKIN pet  clip=%s  t=%.2f  play=%d  clips=%d  foot=%s" % [
		ap.current_animation, ap.current_animation_position, 1 if ap.is_playing() else 0,
		ap.get_animation_list().size(), feet
	]
