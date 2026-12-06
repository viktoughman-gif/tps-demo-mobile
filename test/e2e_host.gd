extends Node
var t := 0.0
func _ready() -> void:
	Net.status.connect(func(s): print("HOST STATUS: ", s))
	Net.failed.connect(func(s): print("HOST FAILED: ", s))
	Net.start_host("sandbox")
	print("HOST CODE=", Net.room_code, " role=", Net.role, " tr=", Net.transport)
	var f := FileAccess.open("/tmp/e2e_code.txt", FileAccess.WRITE)
	f.store_string(Net.room_code)
	f.close()
	multiplayer.peer_connected.connect(func(id): print("HOST + PEER ", id, " at ", t))
	multiplayer.peer_disconnected.connect(func(id): print("HOST - PEER ", id, " at ", t))
func _process(d) -> void:
	t += d
