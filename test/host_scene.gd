extends Node

func _ready() -> void:
	await get_tree().create_timer(0.4).timeout
	Net.start_host("sandbox")
	await get_tree().create_timer(2.0).timeout
	print("[probe] code=%s sig=%s" % [str(Net.room_code), str(Net.signal_state())])
	var f: FileAccess = FileAccess.open("/tmp/host_code.txt", FileAccess.WRITE)
	if f != null:
		f.store_string(str(Net.room_code))
