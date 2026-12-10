extends Control

# A one-glance answer to "what am I actually looking at". Every guess about a
# broken view so far cost a round trip because the level HUD could not be read
# from a screenshot. This panel sits above every scene, in the top-left corner,
# and states the scene, the body this peer owns, and the camera that currently
# holds the viewport - position, direction, and the node name.

# 开发期的整套绿字读数（场景/网络/相机/接管提示）。正式发布前把它改成 false，
# 整块一起消失，不需要逐行删代码。
const DEV_HUD: bool = true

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
	if not DEV_HUD:
		_label.text = ""
		return
	_label.text = _report()


func _report() -> String:
	# Kept deliberately short: build id, net identity, player count, HP table.
	# Camera/scene/boot traces were useful while chasing the desktop camera bug
	# and are gone now that it is fixed - they only crowded the screen.
	var lines: Array[String] = []
	var net: Node = get_node_or_null("/root/Net")
	if net != null:
		lines.append("BUILD %s" % str(net.get("BUILD")))
		var tagged: bool = str(net.get("own_tag")) != ""
		lines.append("NET id=%d %s %dp %s" % [int(net.get("local_id")), str(net.get("transport")).to_lower(),
			int(net.call("player_count")), "joined" if bool(net.get("joined_flag")) else ("handshake" if tagged else "idle")])
		var note: String = str(net.get("migrate_note"))
		if note != "":
			lines.append(note)
		var table: Variant = net.get("_hp")
		if table is Dictionary and (table as Dictionary).size() > 0:
			var bits: Array[String] = []
			for k in (table as Dictionary).keys():
				bits.append("%s:%d" % [str(k), int((table as Dictionary)[k])])
			lines.append("HP " + " ".join(bits))
	return "\n".join(lines)
