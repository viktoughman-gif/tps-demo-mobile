extends Node

# Test harness: brings the real join path up first, then loads the DEMO level,
# so both peers behave exactly like the shipped lobby -> level flow.

func _ready() -> void:
	await get_tree().create_timer(1.2).timeout
	var net: Node = get_node("/root/Net")
	if OS.has_environment("NET_HOST_MODE"):
		net.call("start_host", "level")
	else:
		net.call("start_join", "")
	await net.joined
	print("[test] joined local_id=%d" % int(net.get("local_id")))
	var r = get_tree().change_scene_to_file("res://level/level.tscn")
	print("[test] change_scene=%d" % int(r))
