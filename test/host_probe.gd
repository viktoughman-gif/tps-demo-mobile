extends SceneTree

func _initialize() -> void:
	var net: Node = root.get_node("Net")
	net.call("start_host", "sandbox")
	await process_frame
	var f: FileAccess = FileAccess.open("/tmp/host_code.txt", FileAccess.WRITE)
	if f != null:
		f.store_string(str(net.get("room_code")))
	f = null
	print("[probe] host code=%s ws=%s" % [str(net.get("room_code")), str(net.call("signal_state"))])
	await create_timer(45.0).timeout
	quit()
