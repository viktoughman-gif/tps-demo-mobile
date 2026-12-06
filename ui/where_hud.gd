extends Control

# A one-glance answer to "what am I actually looking at". Every guess about a
# broken view so far cost a round trip because the level HUD could not be read
# from a screenshot. This panel sits above every scene, in the top-left corner,
# and states the scene, the body this peer owns, and the camera that currently
# holds the viewport - position, direction, and the node name.

var _label: Label = null
var _t: float = 0.0


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label = Label.new()
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.add_theme_font_size_override("font_size", 26)
	_label.add_theme_color_override("font_color", Color(0.1, 1.0, 0.35))
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_label.add_theme_constant_override("outline_size", 8)
	_label.position = Vector2(24, 26)
	add_child(_label)


func _process(delta: float) -> void:
	_t += delta
	if _t < 0.4:
		return
	_t = 0.0
	_label.text = _report()


func _report() -> String:
	var lines: Array[String] = []
	var scene: Node = get_tree().current_scene
	lines.append("SCN %s" % (scene.name if scene != null else "?"))
	var n0: Node = get_node_or_null("/root/Net")
	if n0 != null:
		lines.append("BUILD %s" % str(n0.get("BUILD")))
	var net: Node = get_node_or_null("/root/Net")
	if net != null:
		var body: Variant = net.get("_local_player")
		var body_txt: String = "none"
		if body != null and is_instance_valid(body):
			var b: Node3D = body
			body_txt = "%s@(%.1f %.1f %.1f) pid=%d" % [b.name, b.global_position.x, b.global_position.y, b.global_position.z, int(b.get("player_id"))]
		lines.append("NET id=%d slot=%d %s joined=%s body=%s" % [int(net.get("local_id")), int(net.get("my_slot")), str(net.get("transport")), str(net.get("joined_flag")), body_txt])
		var stage: Variant = net.get("_stage")
		lines.append("STAGE %s" % (str(stage.name) if stage != null and is_instance_valid(stage) else "none"))
	var vp: Viewport = get_viewport()
	var cam: Camera3D = vp.get_camera_3d()
	if cam == null:
		lines.append("CAM none")
	else:
		var path: String = str(vp.get_camera_3d().get_path())
		var fwd: Vector3 = -cam.global_transform.basis.z
		lines.append("CAM %s" % cam.name)
		lines.append("   pos=(%.1f %.1f %.1f) fwd=(%.2f %.2f %.2f)" % [cam.global_position.x, cam.global_position.y, cam.global_position.z, fwd.x, fwd.y, fwd.z])
		lines.append("   %s" % path)
	var hp_net: Node = get_node_or_null("/root/Net")
	if hp_net != null:
		var table: Variant = hp_net.get("_hp")
		if table is Dictionary and (table as Dictionary).size() > 0:
			lines.append("HP %s" % str(table))
	var net2: Node = get_node_or_null("/root/Net")
	if net2 != null:
		var boot: Variant = net2.get("boot_log")
		if boot is Array and boot.size() > 0:
			lines.append("BOOT " + " > ".join(PackedStringArray(boot).slice(max(0, boot.size() - 5))))
	return "\n".join(lines)
