extends Node

var ws: WebSocketPeer
var t0: int = 0

func _ready() -> void:
	t0 = Time.get_ticks_msec()
	ws = WebSocketPeer.new()
	var since: int = int(Time.get_unix_time_from_system()) - 30
	ws.connect_to_url("wss://ntfy.sh/tps2p-lobby-v2/ws?since=%d" % since, TLSOptions.client())
	print("[ws] connecting")

func _process(_d: float) -> void:
	if ws == null:
		return
	ws.poll()
	var st: int = ws.get_ready_state()
	if st == WebSocketPeer.STATE_OPEN:
		while ws.get_available_packet_count() > 0:
			print("[ws] %.1fs packet %s" % [(Time.get_ticks_msec() - t0) / 1000.0, ws.get_packet().get_string_from_utf8().substr(0, 90)])
	elif st == WebSocketPeer.STATE_CLOSED:
		print("[ws] %.1fs closed code=%d reason=%s" % [(Time.get_ticks_msec() - t0) / 1000.0, ws.get_close_code(), ws.get_close_reason()])
		get_tree().quit()
