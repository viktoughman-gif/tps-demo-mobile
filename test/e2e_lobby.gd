extends Node
var t := 0.0
func _ready() -> void:
	Net.rooms_found.connect(func(rs):
		var s := ""
		for r in rs: s += "%s/%s " % [r.get("code",""), r.get("count",0)]
		print("ROOMS[%.1f]: %s" % [t, s if s != "" else "(none)"])
	)
	Net.scan_rooms(true)
	print("LOBBY SCAN START")
func _process(d) -> void:
	t += d
	if t > 50.0: get_tree().quit()
