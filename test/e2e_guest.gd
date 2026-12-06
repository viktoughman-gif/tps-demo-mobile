extends Node
var t := 0.0
var phase := 0
var next_at := 0.0
func _ready() -> void:
	Net.status.connect(func(s): print("GUEST STATUS[%.1f]: %s" % [t, s]))
	Net.failed.connect(func(s): print("GUEST FAILED[%.1f]: %s" % [t, s]))
	Net.joined.connect(_on_joined)
	multiplayer.peer_connected.connect(func(id): print("GUEST + PEER ", id, " at ", t, " uniq=", multiplayer.get_unique_id()))
	multiplayer.peer_disconnected.connect(func(id): print("GUEST - PEER ", id, " at ", t))
	var code := ""
	if FileAccess.file_exists("/tmp/e2e_code.txt"):
		code = FileAccess.get_file_as_string("/tmp/e2e_code.txt").strip_edges()
	print("GUEST CODE=", code)
	next_at = 1.0
func _on_joined() -> void:
	print("GUEST JOINED at ", t, " uniq=", multiplayer.get_unique_id())
	if phase == 0:
		phase = 1
		next_at = t + 3.0
func _process(d) -> void:
	t += d
	if next_at > 0.0 and t >= next_at:
		var code := FileAccess.get_file_as_string("/tmp/e2e_code.txt").strip_edges()
		if phase == 0:
			print("### FIRST JOIN")
			Net.start_join(code, "", "sandbox")
			next_at = -1.0
		elif phase == 1:
			print("### LEAVE")
			Net.reset()
			phase = 2
			next_at = t + 2.0
		elif phase == 2:
			print("### SECOND JOIN")
			Net.start_join(code, "", "sandbox")
			phase = 3
			next_at = t + 45.0
		elif phase == 3:
			print("### END")
			get_tree().quit()
