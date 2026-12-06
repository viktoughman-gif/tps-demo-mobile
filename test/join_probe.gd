extends SceneTree

func _initialize() -> void:
	var net: Node = root.get_node("Net")
	net.call("start_join", "999999", "", "sandbox")
	await process_frame
	print("[probe] role=%s code='%s' transport=%s" % [
		str(net.get("role")), str(net.get("room_code")), str(net.get("transport"))])
	await process_frame
	print("[probe] outbox=%s" % str(net.get("_outbox")))
	for i in 3:
		for j in 2:
			await process_frame
	print("[probe] diag=%s" % str(net.call("diag_tail")))
	quit()
