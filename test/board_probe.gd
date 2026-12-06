extends Node
# Headless board probe. Depends on nothing but HTTP/WS, so it runs on the cloud
# host where WebRTC does not exist.
#   PROBE=host  MODE=level SECONDS=30  -> create a room, advertise, then leave
#   PROBE=guest SECONDS=60             -> scan the board, print every change

var _t0: int = 0
var _on_board: bool = false
var _room_at: float = -1.0


func _ready() -> void:
	_t0 = Time.get_ticks_msec()
	var who: String = OS.get_environment("PROBE")
	var secs: int = int(OS.get_environment("SECONDS")) if OS.get_environment("SECONDS") != "" else 30
	Net.status.connect(_on_status)
	Net.diag.connect(func(l: String) -> void: _p("diag " + l))
	Net.rooms_found.connect(_on_rooms)
	if who == "host":
		var mode: String = OS.get_environment("MODE") if OS.get_environment("MODE") != "" else "level"
		Net.start_host(mode)
		_p("HOST START code=%s role=%s transport=%s" % [Net.room_code, Net.role, Net.transport])
		await _sleep(secs)
		_p("HOST LEAVE (reset)")
		Net.reset()
		await _sleep(25)
		_p("HOST END")
		get_tree().quit()
	else:
		Net.scan_rooms(true)
		_p("GUEST SCAN START")
		await _sleep(secs)
		_p("GUEST END")
		get_tree().quit()


func _on_status(s: String) -> void:
	_p("status " + s)


func _on_rooms(rooms: Array) -> void:
	var codes: String = ""
	for r in rooms:
		codes += str(r.get("code", "?")) + " "
	_p("ROOMS[%d] %s" % [rooms.size(), codes])


func _p(s: String) -> void:
	print("[%.1fs] %s" % [(Time.get_ticks_msec() - _t0) / 1000.0, s])


func _sleep(s: int) -> void:
	await get_tree().create_timer(float(s)).timeout
