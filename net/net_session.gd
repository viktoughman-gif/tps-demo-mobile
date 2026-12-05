extends Node

# Multiplayer session layer for 1-4 players.
#
# The web build cannot listen on a UDP port, so a browser uses WebRTC over a
# public ntfy topic: the host opens a room, every guest posts a short "join"
# message carrying its own tag, the host answers with one offer per guest and
# the guest sends back one answer. That is a full mesh, so 2, 3 or 4 players
# all work - a plain offer/answer pair only ever allowed two.
#
# Desktop/APK falls back to ENet on port 7777, which is also how the fan-out is
# verified locally without a browser.
#
# Replication is hand-rolled: ten packets a second of position, facing, speed,
# floor state, vertical speed and skin, plus prop transforms and shot tracers.

signal status(text: String)
signal rooms_found(rooms: Array)
signal joined
signal failed(reason: String)

const PLAYER_SCENE: PackedScene = preload("res://player/player.tscn")
const BULLET_SCENE: PackedScene = preload("res://player/bullet/bullet.tscn")
const Skins: GDScript = preload("res://player/character_skins.gd")

const ENET_PORT: int = 7777
const MAX_PLAYERS: int = 4
const SEND_INTERVAL: float = 0.08
const PROP_INTERVAL: float = 0.2

const RELAY: String = "https://ntfy.sh"
const LOBBY_TOPIC: String = "tps2p-lobby-v2"
const ROOM_ALPHABET: String = "0123456789"
const WAIT_SECONDS: int = 150
const ROOM_TTL: int = 30

var role: String = "off"          # off / host / client
var transport: String = "none"    # none / webrtc / enet
var mode_id: String = ""
var local_id: int = 1
var joined_flag: bool = false
var room_code: String = ""
var own_tag: String = ""
var my_slot: int = 0        # 0 = host, 1..3 = guests, used to spread spawn points
var room_password: String = ""   # host only, empty means the room is open
var join_password: String = ""   # guest only, "" unless the room asked for one

var _rtc: WebRTCMultiplayerPeer = null
var _enet: ENetMultiplayerPeer = null
var _links: Dictionary = {}       # host only: tag -> {conn, id, sdp, cands}
var _conn: WebRTCPeerConnection = null   # guest only
var _sdp: String = ""
var _cands: Array = []
var _remote_set: bool = false   # guest: remote offer applied, ICE can be trickled
var _connect_watch: float = 0.0 # guest: when the answer went out, to time it out
var _next_peer_id: int = 2
var _next_slot: int = 1
var _peer_slot: Dictionary = {}

var _post: HTTPRequest = null
var _lpost: HTTPRequest = null
var _outbox: Array = []           # publishes queue: one HTTPRequest at a time
var _join_at: float = 0.0         # guest: when it last asked to join
var _join_tries: int = 0
var _poll: HTTPRequest = null
var _lobby_get: HTTPRequest = null
var _poll_active: bool = false
var _poll_at: float = 0.0
var _since: int = 0
var _deadline: int = 0
var _lobby_at: float = 0.0
var _lobby_since: int = 0
var _heart_at: float = 0.0

var _stage: Node = null
var _local_player: Node3D = null
var _puppets: Dictionary = {}
var _puppet_skin: Dictionary = {}
var _puppet_state: Dictionary = {}
var _send_t: float = 0.0
var _prop_t: float = 0.0
var _prop_cache: Dictionary = {}
var _prop_seq: Dictionary = {}
var _ghosts: Array = []


func _ready() -> void:
	_post = HTTPRequest.new()
	_post.timeout = 12.0
	add_child(_post)
	_poll = HTTPRequest.new()
	_poll.timeout = 12.0
	_poll.request_completed.connect(_on_poll_done)
	add_child(_poll)
	_lpost = HTTPRequest.new()
	_lpost.timeout = 12.0
	add_child(_lpost)
	_lobby_get = HTTPRequest.new()
	_lobby_get.timeout = 12.0
	_lobby_get.request_completed.connect(_on_lobby_done)
	add_child(_lobby_get)
	# Dev hooks: several processes on one machine, no lobby UI.
	var host_mode: String = OS.get_environment("NET_HOST_MODE")
	if host_mode != "":
		start_host.call_deferred(host_mode, OS.get_environment("NET_HOST_PW"))
	if OS.has_environment("NET_JOIN_DEV"):
		start_join.call_deferred()
	if OS.has_environment("NET_TEST_MOVE"):
		var walk: Timer = Timer.new()
		walk.wait_time = 4.0
		walk.one_shot = true
		walk.timeout.connect(func() -> void:
			Input.action_press("move_left"))
		add_child(walk)
		walk.start()
	if OS.has_environment("NET_TEST_PROP"):
		var pm: Timer = Timer.new()
		pm.wait_time = 6.0
		pm.one_shot = true
		pm.timeout.connect(func() -> void:
			for n in get_tree().get_nodes_in_group(&"editor_prop"):
				if n.has_meta(&"net_id") and int(n.get_meta(&"net_id")) == 0:
					(n as Node3D).global_position += Vector3(2.0, 0.0, 0.0)
					print("[net] moved prop0")
					break)
		add_child(pm)
		pm.start()
	if OS.has_environment("NET_TEST_SHOT"):
		var sm: Timer = Timer.new()
		sm.wait_time = 7.0
		sm.one_shot = true
		sm.timeout.connect(func() -> void: send_shot(Vector3(0.0, 1.4, 10.0), Vector3(0.0, 0.0, 1.0)))
		add_child(sm)
		sm.start()
	if OS.has_environment("NET_DEBUG"):
		var t: Timer = Timer.new()
		t.wait_time = 1.0
		t.timeout.connect(_debug_dump)
		add_child(t)
		t.start()


func _debug_dump() -> void:
	if _local_player != null and is_instance_valid(_local_player):
		print("[net] local id=%d pos=%s peers=%s" % [local_id, str(_local_player.global_position.snapped(Vector3.ONE * 0.1)), str(multiplayer.get_peers())])
	for n in get_tree().get_nodes_in_group(&"editor_prop"):
		if n.has_meta(&"net_id") and int(n.get_meta(&"net_id")) == 0:
			print("[net] prop0 pos=%s" % str((n as Node3D).global_position.snapped(Vector3.ONE * 0.01)))
			break
	print("[net] ghosts=%d" % _ghosts.size())
	for id in _puppets.keys():
		var p: Node3D = _puppets[id]
		if is_instance_valid(p):
			var model: Node3D = p.get_node_or_null("PlayerModel")
			print("[net] puppet %d pos=%s model_rot=%s" % [int(id), str(p.global_position.snapped(Vector3.ONE * 0.1)), str(model.rotation_degrees.snapped(Vector3.ONE * 0.1)) if model != null else "none"])


func is_multi() -> bool:
	return joined_flag


func is_web() -> bool:
	# NET_FORCE_WEB lets a desktop build exercise the browser signalling UI.
	return OS.has_feature("web") or OS.has_environment("NET_FORCE_WEB")


func player_count() -> int:
	if not joined_flag:
		return 1
	return multiplayer.get_peers().size() + 1


# ---------------------------------------------------------------- host / join

func start_host(mode: String, password: String = "") -> void:
	reset()
	role = "host"
	mode_id = mode
	room_password = password.strip_edges()
	if is_web():
		transport = "webrtc"
		_host_webrtc()
	else:
		transport = "enet"
		_host_enet()


func start_join(code: String = "", password: String = "") -> void:
	reset()
	role = "client"
	mode_id = ""
	join_password = password.strip_edges()
	_join_tries = 0
	_join_at = 0.0
	room_code = code.strip_edges().to_upper().replace(" ", "").replace("-", "").substr(0, 6)
	own_tag = _new_tag()
	if is_web():
		transport = "webrtc"
		_join_webrtc()
	else:
		transport = "enet"
		_join_enet()


func reset() -> void:
	joined_flag = false
	local_id = 1
	_sdp = ""
	_offer_clean()
	room_code = ""
	own_tag = ""
	_poll_active = false
	_since = 0
	_pub_kind = ""
	_pub_blob = ""
	_since = 0
	if _poll != null and _poll.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		_poll.cancel_request()
	_clear_puppets()
	_clear_ghosts()
	for tag in _links.keys():
		var l: Dictionary = _links[tag]
		var c = l.get("conn")
		if c != null:
			c.close()
	_links.clear()
	_peer_slot.clear()
	_next_slot = 1
	_next_peer_id = 2
	my_slot = 0
	room_password = ""
	join_password = ""
	_outbox.clear()
	_join_at = 0.0
	if _conn != null:
		_conn.close()
	_conn = null
	_rtc = null
	_enet = null
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	role = "off"
	transport = "none"


func leave() -> void:
	reset()


func _offer_clean() -> void:
	_cands.clear()
	_remote_set = false
	_connect_watch = 0.0
	_offer_sdp = ""
	_code_at = -1.0
	_pub_kind = ""
	_pub_blob = ""
	_answer_sent = false


func _host_enet() -> void:
	_enet = ENetMultiplayerPeer.new()
	if _enet.create_server(ENET_PORT, MAX_PLAYERS - 1) != OK:
		failed.emit("ENET PORT BUSY")
		return
	multiplayer.multiplayer_peer = _enet
	local_id = 1
	_wire_peer_signals()
	joined_flag = true
	_strip_sync()
	status.emit("LAN ROOM ON PORT %d" % ENET_PORT)
	joined.emit()


func _join_enet() -> void:
	_enet = ENetMultiplayerPeer.new()
	if _enet.create_client("127.0.0.1", ENET_PORT) != OK:
		failed.emit("ENET CONNECT FAILED")
		return
	multiplayer.multiplayer_peer = _enet
	_wire_peer_signals()
	status.emit("CONNECTING...")
	_retarget_local_id()


# ------------------------------------------------------------- browser relay

func _new_room_code() -> String:
	var code: String = ""
	for i in 6:
		code += ROOM_ALPHABET[randi() % ROOM_ALPHABET.length()]
	return code


func _new_tag() -> String:
	var tag: String = ""
	for i in 4:
		tag += ROOM_ALPHABET[randi() % ROOM_ALPHABET.length()]
	return tag


func _topic() -> String:
	return "tps2p-" + room_code.to_lower()


func _host_webrtc() -> void:
	room_code = _new_room_code()
	_rtc = WebRTCMultiplayerPeer.new()
	if OS.has_environment("NET_FAKE_RTC"):
		# Dev only: desktop has no WebRTC extension, so signalling can still be
		# exercised against a real browser host or with curl.
		pass
	elif _rtc.create_server() != OK:
		failed.emit("WEBRTC UNAVAILABLE IN THIS BROWSER")
		return
	multiplayer.multiplayer_peer = _rtc
	local_id = 1
	_wire_peer_signals()
	_since = int(Time.get_unix_time_from_system()) - 2
	_poll_active = true
	_poll_at = 0.0
	_deadline = int(Time.get_unix_time_from_system()) + WAIT_SECONDS
	# The host goes straight into the game: players can join whenever, and the
	# room keeps advertising itself from inside the scene.
	joined_flag = true
	joined.emit()
	status.emit("ROOM %s OPEN - LISTED FOR OTHERS" % room_code)


func _join_webrtc() -> void:
	if room_code.length() < 6:
		failed.emit("TYPE ALL 6 DIGITS")
		return
	status.emit("LOOKING FOR ROOM %s..." % room_code)
	_deadline = int(Time.get_unix_time_from_system()) + WAIT_SECONDS
	_since = int(Time.get_unix_time_from_system()) - 600
	_poll_active = true
	_poll_at = 0.0
	_join_at = Time.get_ticks_msec() / 1000.0
	_publish_raw("join|%s|%s" % [own_tag, join_password])


func _make_conn(tag: String) -> WebRTCPeerConnection:
	var conn: WebRTCPeerConnection = WebRTCPeerConnection.new()
	var cfg: Dictionary = {
		"iceServers": [{"urls": ["stun:stun.l.google.com:19302"]}],
	}
	if conn.initialize(cfg) != OK:
		return null
	conn.session_description_created.connect(_on_local_description.bind(tag))
	conn.ice_candidate_created.connect(_on_ice_candidate.bind(tag))
	return conn


func _on_local_description(type: String, sdp: String, tag: String) -> void:
	# Publish the description the moment it exists and let ICE trickle behind it.
	# Waiting for a fixed window used to mean the peer got an offer with no
	# candidates in it and sat on "CONNECTING..." forever.
	if role == "host":
		var l: Dictionary = _links.get(tag, {})
		if l.is_empty():
			return
		l["sdp"] = sdp
		_publish_raw("offer|%s|%d|%s" % [tag, int(l["id"]), _pack({"s": sdp})])
		# Anything gathered before the offer could be published goes right after it.
		var buf: Array = l.get("cands", [])
		for c in buf:
			_publish_raw("cand|%s|H|%s|%d|%s" % [tag, str(c["m"]), int(c["i"]), str(c["n"])])
		buf.clear()
		status.emit("OFFER SENT  ·  %d/%d" % [_links.size() + 1, MAX_PLAYERS])
	else:
		_sdp = sdp
		_publish_raw("answer|%s|%s" % [own_tag, _pack({"s": sdp})])
		status.emit("HANDSHAKE SENT  ·  CONNECTING...")


func _on_ice_candidate(media: String, index: int, name: String, tag: String) -> void:
	if role == "host":
		var l: Dictionary = _links.get(tag, {})
		if l.is_empty():
			return
		if str(l.get("sdp", "")) == "":
			(l["cands"] as Array).append({"m": media, "i": index, "n": name})
			return
		_publish_raw("cand|%s|H|%s|%d|%s" % [tag, media, index, name])
	else:
		if not _remote_set:
			_cands.append({"m": media, "i": index, "n": name})
			return
		_publish_raw("cand|%s|G|%s|%d|%s" % [own_tag, media, index, name])


var _pub_tag: String = ""
var _offer_sdp: String = ""
var _code_at: float = -1.0
var _pub_kind: String = ""
var _pub_blob: String = ""
var _answer_sent: bool = false

# --------------------------------------------------------------- host links

func _add_link(tag: String) -> void:
	if _links.size() >= MAX_PLAYERS - 1:
		_publish_raw("full|" + tag)
		return
	var conn: WebRTCPeerConnection = _make_conn(tag)
	if conn == null:
		failed.emit("WEBRTC UNAVAILABLE IN THIS BROWSER")
		return
	var pid: int = _next_peer_id
	_next_peer_id += 1
	_links[tag] = {"conn": conn, "id": pid, "sdp": "", "cands": []}
	if _rtc.add_peer(conn, pid) != OK:
		_links.erase(tag)
		return
	status.emit("PLAYER JOINING  ·  %d/%d" % [_links.size() + 1, MAX_PLAYERS])
	_deadline = int(Time.get_unix_time_from_system()) + WAIT_SECONDS
	conn.create_offer()


func _resend_offer(tag: String) -> void:
	var l: Dictionary = _links.get(tag, {})
	if l.is_empty() or str(l.get("sdp", "")) == "":
		return
	_publish_raw("offer|%s|%d|%s" % [tag, int(l["id"]), _pack({"s": l["sdp"]})])
	for c in (l.get("cands", []) as Array):
		_publish_raw("cand|%s|H|%s|%d|%s" % [tag, str(c["m"]), int(c["i"]), str(c["n"])])


func _apply_answer(tag: String, blob: Dictionary) -> void:
	var l: Dictionary = _links.get(tag, {})
	if l.is_empty():
		return
	var conn = l.get("conn")
	if conn == null:
		return
	conn.set_remote_description("answer", str(blob.get("s", "")))
	for c in blob.get("c", []):
		conn.add_ice_candidate(str(c["m"]), int(c["i"]), str(c["n"]))
	# Host candidates buffered before the answer arrived still need to reach the guest.
	for c in (l.get("cands", []) as Array):
		_publish_raw("cand|%s|H|%s|%d|%s" % [tag, str(c["m"]), int(c["i"]), str(c["n"])])
	(l["cands"] as Array).clear()


func _accept_offer(blob: Dictionary, pid: int) -> void:
	_poll_active = false
	status.emit("ROOM FOUND  ·  CONNECTING...")
	_rtc = WebRTCMultiplayerPeer.new()
	if _rtc.create_client(pid) != OK:
		failed.emit("WEBRTC UNAVAILABLE IN THIS BROWSER")
		return
	_conn = _make_conn(own_tag)
	if _conn == null:
		failed.emit("WEBRTC UNAVAILABLE IN THIS BROWSER")
		return
	if _rtc.add_peer(_conn, 1) != OK:
		failed.emit("WEBRTC REFUSED - ROOM MAY BE FULL")
		return
	multiplayer.multiplayer_peer = _rtc
	local_id = pid
	_wire_peer_signals()
	if _conn.set_remote_description("offer", str(blob.get("s", ""))) != OK:
		failed.emit("OFFER APPLY FAILED")
		return
	_remote_set = true
	for c in blob.get("c", []):
		_conn.add_ice_candidate(str(c["m"]), int(c["i"]), str(c["n"]))
	# Candidates we gathered while the offer was still in flight go out now.
	for c in _cands:
		_publish_raw("cand|%s|G|%s|%d|%s" % [own_tag, str(c["m"]), int(c["i"]), str(c["n"])])
	_cands.clear()
	_connect_watch = Time.get_ticks_msec() / 1000.0


# ------------------------------------------------------------------ packets

func _process(delta: float) -> void:
	_flush_outbox()
	_tick_join_watch()
	_tick_poll()
	_tick_lobby(delta)
	_tick_ghosts(delta)


func _tick_join_watch() -> void:
	# A guest that got no answer is not left staring at a spinner: it re-asks once
	# or twice and then says so.
	if role != "client" or joined_flag:
		return
	if _connect_watch > 0.0:
		# Answer is out but the peer never came up: report the real ICE state so a
		# screenshot says whether it is still checking or actually failed.
		_ice_t += get_process_delta_time()
		if _ice_t > 2.0:
			_ice_t = 0.0
			status.emit("CONNECTING  ·  ICE %s" % _ice_name())
		if Time.get_ticks_msec() / 1000.0 - _connect_watch > 14.0:
			_connect_watch = 0.0
			_poll_active = false
			failed.emit("COULD NOT CONNECT - TAP THE ROOM AGAIN")
		return
	if _join_at <= 0.0:
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	if _poll_active and now - _join_at > 8.0 and _join_tries < 2:
		_join_tries += 1
		_join_at = now
		status.emit("NO ANSWER YET - ASKING AGAIN")
		_publish_raw("join|%s|%s" % [own_tag, join_password])
	if now - _join_at > 16.0 and _join_tries >= 2:
		_join_at = 0.0
		_poll_active = false
		failed.emit("NO ANSWER - HOST MAY BE IN A MENU")


var _ice_t: float = 0.0


func _ice_name() -> String:
	if _conn == null:
		return "NO LINK"
	var names: Array = ["NEW", "CHECKING", "CONNECTED", "DISCONNECTED", "FAILED", "CLOSED"]
	var st: int = int(_conn.get_connection_state())
	return str(names[st]) if st >= 0 and st < names.size() else str(st)


func _publish_raw(body: String) -> void:
	if room_code == "":
		return
	# One HTTPRequest cannot run two transfers, and a dropped offer used to mean a
	# guest hanging on "CONNECTING..." forever, so publishes are queued.
	_outbox.append(body)


func _flush_outbox() -> void:
	if _outbox.is_empty() or _post == null:
		return
	if _post.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return
	var body: String = _outbox[0]
	if _post.request(RELAY + "/" + _topic(), PackedStringArray(["Content-Type: text/plain"]), HTTPClient.METHOD_POST, body) == OK:
		_outbox.remove_at(0)
		if OS.has_environment("NET_DEBUG"):
			print("[net] posted %s" % body.substr(0, 20))


func _tick_poll() -> void:
	if not _poll_active:
		return
	if role != "host" and int(Time.get_unix_time_from_system()) > _deadline:
		_poll_active = false
		failed.emit("ROOM %s NOT FOUND" % room_code)
		return
	if _poll == null or _poll.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	if now < _poll_at:
		return
	_poll_at = now + 1.0
	if OS.has_environment("NET_DEBUG"):
		print("[net] poll ask since=%d role=%s" % [_since, role])
	var url: String = RELAY + "/" + _topic() + "/json?poll=1&since=" + str(_since)
	var err: int = _poll.request(url, PackedStringArray(), HTTPClient.METHOD_GET)
	if OS.has_environment("NET_DEBUG") and err != OK:
		print("[net] poll request failed %d" % err)


func _on_poll_done(_result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if code != 200:
		return
	var text: String = body.get_string_from_utf8()
	if OS.has_environment("NET_DEBUG") and text.strip_edges() != "":
		print("[net] poll %d bytes code=%d role=%s" % [text.length(), code, role])
	for line in text.split("\n", false):
		var parsed: Variant = JSON.parse_string(line)
		if not parsed is Dictionary:
			continue
		var msg: Dictionary = parsed
		if str(msg.get("event", "")) != "message":
			continue
		# ntfy treats "since" as inclusive: step past the message or the same
		# join is handed to us again on the next poll.
		_since = maxi(_since, int(msg.get("time", _since)) + 1)
		var payload: String = str(msg.get("message", ""))
		var parts: PackedStringArray = payload.split("|")
		if parts.size() < 2:
			continue
		var kind: String = parts[0]
		if OS.has_environment("NET_DEBUG"):
			print("[net] %s saw %s" % [role, payload.substr(0, 20)])
		if role == "host":
			if kind == "join":
				var given: String = parts[2] if parts.size() >= 3 else ""
				if room_password != "" and given != room_password:
					_publish_raw("deny|" + parts[1])
					continue
				if _links.has(parts[1]):
					# A guest that lost the offer asks again: hand it the same one
					# instead of silently ignoring the request.
					_resend_offer(parts[1])
				else:
					_add_link(parts[1])
			elif kind == "answer" and parts.size() >= 3:
				_apply_answer(parts[1], _unpack(parts[2]))
			elif kind == "bye":
				_drop_link(parts[1])
		elif role == "client" and parts[1] == own_tag:
			if kind == "offer" and parts.size() >= 4:
				if not _remote_set:
					_accept_offer(_unpack(parts[3]), int(parts[2]))
			elif kind == "cand" and parts.size() >= 6 and parts[2] == "H":
				if _conn == null or not _remote_set:
					# Offer not applied yet: hold it and send it once the offer lands.
					_cands.append({"m": parts[3], "i": int(parts[4]), "n": parts[5]})
				else:
					_conn.add_ice_candidate(parts[3], int(parts[4]), parts[5])
			elif kind == "deny":
				_join_at = 0.0
				_poll_active = false
				failed.emit("WRONG ROOM CODE")
			elif kind == "full":
				_join_at = 0.0
				failed.emit("THIS ROOM IS FULL (4 PLAYERS)")


func _drop_link(tag: String) -> void:
	var l: Dictionary = _links.get(tag, {})
	if l.is_empty():
		return
	_links.erase(tag)
	var conn = l.get("conn")
	if conn != null:
		conn.close()


func _pack(blob: Dictionary) -> String:
	var raw: String = JSON.stringify(blob)
	return Marshalls.raw_to_base64(raw.to_utf8_buffer().compress(FileAccess.COMPRESSION_GZIP))


func _unpack(code: String) -> Dictionary:
	var bytes: PackedByteArray = Marshalls.base64_to_raw(code.strip_edges())
	if bytes.is_empty():
		return {}
	var raw: String = bytes.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP).get_string_from_utf8()
	var parsed: Variant = JSON.parse_string(raw)
	return parsed if parsed is Dictionary else {}


# ------------------------------------------------------------- room discovery

func scan_rooms(on: bool) -> void:
	if not on:
		_lobby_since = 0
		return
	_lobby_since = int(Time.get_unix_time_from_system()) - 40
	_lobby_at = 0.0


func _tick_lobby(delta: float) -> void:
	# Hosts advertise their open room; guests read the same public board. That is
	# what removes the "type the code" step: the room simply appears in the list.
	if role == "host" and room_code != "":
		_heart_at -= delta
		if _heart_at <= 0.0:
			_heart_at = 5.0
			var body: String = "room|%s|%s|%d|%d" % [room_code, mode_id, player_count(), 1 if room_password != "" else 0]
			_lpost.request(RELAY + "/" + LOBBY_TOPIC, PackedStringArray(["Content-Type: text/plain"]), HTTPClient.METHOD_POST, body)
	if role != "client" and role != "off":
		return
	if _lobby_since == 0:
		return
	if _lobby_get == null or _lobby_get.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	if now < _lobby_at:
		return
	_lobby_at = now + 2.0
	_lobby_get.request(RELAY + "/" + LOBBY_TOPIC + "/json?poll=1&since=" + str(_lobby_since), PackedStringArray(), HTTPClient.METHOD_GET)


func _on_lobby_done(_result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if code != 200:
		return
	var now: int = int(Time.get_unix_time_from_system())
	var found: Dictionary = {}
	for line in body.get_string_from_utf8().split("\n", false):
		var parsed: Variant = JSON.parse_string(line)
		if not parsed is Dictionary:
			continue
		var msg: Dictionary = parsed
		if str(msg.get("event", "")) != "message":
			continue
		var parts: PackedStringArray = str(msg.get("message", "")).split("|")
		if parts.size() < 3 or parts[0] != "room":
			continue
		if now - int(msg.get("time", 0)) > ROOM_TTL:
			continue
		if parts[1] == room_code:
			continue
		var count: int = int(parts[3]) if parts.size() >= 4 else 2
		if count >= MAX_PLAYERS:
			continue
		var locked: bool = parts.size() >= 5 and parts[4] == "1"
		found[parts[1]] = {"code": parts[1], "mode": parts[2], "count": count, "locked": locked}
	if found.size() > 0 or _rooms_visible:
		_rooms_visible = found.size() > 0
		rooms_found.emit(found.values())


var _rooms_visible: bool = false


# ---------------------------------------------------------------- connections

func _wire_peer_signals() -> void:
	if not multiplayer.peer_connected.is_connected(_on_peer_connected):
		multiplayer.peer_connected.connect(_on_peer_connected)
	if not multiplayer.peer_disconnected.is_connected(_on_peer_disconnected):
		multiplayer.peer_disconnected.connect(_on_peer_disconnected)


func _on_peer_connected(id: int) -> void:
	if role == "client":
		local_id = int(multiplayer.get_unique_id())
	if role == "host":
		if not _peer_slot.has(id):
			_peer_slot[id] = _next_slot
			_next_slot += 1
		rpc_id(id, "_net_mode", mode_id, int(_peer_slot[id]))
		if not joined_flag:
			joined_flag = true
			_strip_sync()
			joined.emit()
		else:
			_ensure_puppet(id)
			status.emit("PLAYER %d JOINED  ·  %d PLAYERS" % [id, player_count()])
	else:
		status.emit("CONNECTED, WAITING FOR MODE...")


func _on_peer_disconnected(id: int) -> void:
	_drop_puppet(id)
	if joined_flag:
		status.emit("PLAYER %d LEFT" % id)


@rpc("authority", "call_remote", "reliable")
func _net_mode(mode: String, slot: int = 0) -> void:
	local_id = int(multiplayer.get_unique_id())
	my_slot = slot
	mode_id = mode
	joined_flag = true
	_strip_sync()
	joined.emit()


# ------------------------------------------------------------------- puppets

func register_stage(stage: Node) -> void:
	_stage = stage
	_retarget_local_id()
	_strip_sync()
	_prop_cache.clear()
	_prop_seq.clear()
	if not joined_flag:
		return
	for id in multiplayer.get_peers():
		_ensure_puppet(id)


func register_player(player: Node3D) -> void:
	_local_player = player
	_strip_sync()


func _strip_sync() -> void:
	if _local_player == null or not is_instance_valid(_local_player):
		return
	_mute_sync(_local_player)


func _retarget_local_id() -> void:
	var body: Node3D = _local_player
	if body == null or not is_instance_valid(body) or local_id <= 0:
		return
	if int(body.get("player_id")) == local_id:
		return
	body.set("player_id", local_id)


func _mute_sync(node: Node) -> void:
	for child in node.get_children():
		if child is MultiplayerSynchronizer:
			child.replication_config = SceneReplicationConfig.new()
		_mute_sync(child)


func _find_local_player() -> Node3D:
	var stage: Node = _stage
	if stage == null or not is_instance_valid(stage):
		return null
	for node in stage.get_children():
		if node is CharacterBody3D and node.get("player_id") == local_id:
			return node
	return null


func _process_state(delta: float) -> void:
	if not joined_flag:
		return
	_send_t += delta
	if _send_t < SEND_INTERVAL:
		return
	_send_t = 0.0
	if _local_player == null or not is_instance_valid(_local_player):
		_local_player = _find_local_player()
		if _local_player == null:
			return
	var speed: float = Vector2(_local_player.velocity.x, _local_player.velocity.z).length()
	var yaw: float = _model_yaw(_local_player)
	var on_floor: bool = true
	if _local_player.has_method("is_on_floor"):
		on_floor = _local_player.call("is_on_floor")
	rpc("_net_state", local_id, _local_player.global_position, yaw, speed, on_floor, _local_player.velocity.y, _skin_id())


func _model_yaw(body: Node3D) -> float:
	var model: Node3D = body.get_node_or_null("PlayerModel")
	if model == null:
		return body.rotation.y
	var b: Basis = model.global_transform.basis
	return atan2(b.z.x, b.z.z)


func _skin_id() -> String:
	return Skins.current


func _physics_process(delta: float) -> void:
	_process_state(delta)
	_sync_props(delta)
	_tick_puppets(delta)


func _tick_puppets(delta: float) -> void:
	if not joined_flag:
		return
	var w: float = clampf(delta * 12.0, 0.0, 1.0)
	for id in _puppets.keys():
		var body: Node3D = _puppets[id]
		if not is_instance_valid(body) or not _puppet_state.has(id):
			continue
		var st: Dictionary = _puppet_state[id]
		body.global_position = body.global_position.lerp(st["pos"], w)
		var model: Node3D = body.get_node_or_null("PlayerModel")
		if model != null:
			var q_from: Quaternion = model.transform.basis.get_rotation_quaternion()
			var q_to: Quaternion = Basis(Vector3.UP, float(st["yaw"])).get_rotation_quaternion()
			model.transform.basis = Basis(q_from.slerp(q_to, w))
		_drive_puppet(int(id), body, float(st["yaw"]), float(st["speed"]), str(st["skin"]), bool(st["floor"]), float(st["vy"]))


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _net_state(id: int, pos: Vector3, yaw: float, speed: float, on_floor: bool, vy: float, skin: String) -> void:
	if id == local_id:
		return
	var body: Node3D = _ensure_puppet(id)
	if body == null:
		return
	_puppet_state[id] = {"pos": pos, "yaw": yaw, "speed": speed, "floor": on_floor, "vy": vy, "skin": skin}
	if body.global_position.distance_to(pos) > 4.0:
		body.global_position = pos
	if _puppet_skin.get(id, "") != skin:
		_puppet_skin[id] = skin
		Skins.apply(body, skin)


func _ensure_puppet(id: int) -> Node3D:
	if _puppets.has(id) and is_instance_valid(_puppets[id]):
		return _puppets[id]
	if _stage == null or not is_instance_valid(_stage):
		return null
	var body: Node3D = PLAYER_SCENE.instantiate()
	body.name = "peer_%d" % id
	# A ghost body, not a second controller: dropping the script removes every
	# rpc and HUD it would fire on node paths this peer does not own.
	body.set_script(null)
	_strip_ghost(body)
	var cam: Camera3D = body.get_node_or_null("CameraBase/CameraRot/SpringArm3D/Camera3D")
	if cam != null:
		cam.current = false
	_stage.add_child(body)
	_puppets[id] = body
	return body


func _strip_ghost(node: Node) -> void:
	var doomed: Array = []
	for child in node.get_children():
		if child is MultiplayerSynchronizer or child is Control or child is CanvasLayer:
			doomed.append(child)
			continue
		_strip_ghost(child)
	for d in doomed:
		node.remove_child(d)
		d.free()


func _drive_puppet(_id: int, body: Node3D, _yaw: float, speed: float, skin: String, on_floor: bool = true, vy: float = 0.0) -> void:
	if skin.begins_with("pet_"):
		Skins.update_pet(body, speed, on_floor, vy)
		return
	var tree: AnimationTree = body.get_node_or_null("AnimationTree")
	if tree == null:
		return
	tree["parameters/aim/add_amount"] = 0.0
	if not on_floor:
		tree["parameters/state/transition_request"] = "jump_up" if vy > 0.4 else "jump_down"
	else:
		tree["parameters/state/transition_request"] = "walk"
		tree["parameters/walk/blend_position"] = Vector2(clampf(speed, 0.0, 6.0), 0.0)


func _drop_puppet(id: int) -> void:
	if _puppets.has(id):
		var p: Node = _puppets[id]
		if is_instance_valid(p):
			p.queue_free()
		_puppets.erase(id)
	_puppet_skin.erase(id)
	_puppet_state.erase(id)


func _clear_puppets() -> void:
	for id in _puppets.keys():
		_drop_puppet(id)
	_puppets.clear()
	_puppet_skin.clear()
	_puppet_state.clear()


# ----------------------------------------------------------------- prop sync

func _sync_props(delta: float) -> void:
	# The sandbox editor moves/rotates/scales props locally. Every prop that
	# carries a net_id is compared against the last sent transform, so only the
	# object actually being dragged costs a packet.
	if not joined_flag or _stage == null or not is_instance_valid(_stage):
		return
	_prop_t += delta
	if _prop_t < PROP_INTERVAL:
		return
	_prop_t = 0.0
	var sent: int = 0
	for node in get_tree().get_nodes_in_group(&"editor_prop"):
		if sent >= 6:
			break
		var n: Node3D = node as Node3D
		if n == null or not n.has_meta(&"net_id"):
			continue
		if not _stage.is_ancestor_of(n):
			continue
		var id: int = int(n.get_meta(&"net_id"))
		var xf: Transform3D = n.global_transform
		var prev: Variant = _prop_cache.get(id)
		if prev != null and (prev as Transform3D).is_equal_approx(xf):
			continue
		_prop_cache[id] = xf
		rpc("_net_prop", id, xf, Time.get_ticks_msec())
		sent += 1


@rpc("any_peer", "call_remote", "unreliable")
func _net_prop(id: int, xf: Transform3D, seq: int) -> void:
	if _stage == null or not is_instance_valid(_stage):
		return
	for node in get_tree().get_nodes_in_group(&"editor_prop"):
		var n: Node3D = node as Node3D
		if n == null or not n.has_meta(&"net_id"):
			continue
		if not _stage.is_ancestor_of(n):
			continue
		if int(n.get_meta(&"net_id")) == id:
			# Newest edit wins: a peer that had not seen the edit yet would else
			# send its old transform straight back and undo it.
			if int(_prop_seq.get(id, 0)) > seq:
				return
			_prop_seq[id] = seq
			n.global_transform = xf
			_prop_cache[id] = xf
			return


# --------------------------------------------------------------- shot tracers

func send_shot(origin: Vector3, dir: Vector3) -> void:
	if not joined_flag:
		return
	rpc("_net_shot", local_id, origin, dir)


@rpc("any_peer", "call_remote", "unreliable")
func _net_shot(id: int, origin: Vector3, dir: Vector3) -> void:
	if id == local_id or not joined_flag:
		return
	if _stage == null or not is_instance_valid(_stage):
		return
	_spawn_ghost(origin, dir)


func _spawn_ghost(origin: Vector3, dir: Vector3) -> void:
	# The bullet scene only simulates on a server, so a remote round would freeze
	# at the muzzle. A ghost is moved here instead and only draws the tracer.
	var ghost: Node3D = BULLET_SCENE.instantiate()
	_stage.add_child(ghost)
	ghost.global_transform.origin = origin
	if dir.length() > 0.001:
		ghost.look_at(origin + dir.normalized())
	if ghost.has_method("arm"):
		ghost.call("arm")
	ghost.set_physics_process(false)
	var shape: CollisionShape3D = ghost.get_node_or_null("CollisionShape3D")
	if shape != null:
		shape.disabled = true
	_ghosts.append({"node": ghost, "dir": dir.normalized(), "t": 0.0})


func _tick_ghosts(delta: float) -> void:
	for i in range(_ghosts.size() - 1, -1, -1):
		var g: Dictionary = _ghosts[i]
		var node: Node3D = g["node"]
		if not is_instance_valid(node):
			_ghosts.remove_at(i)
			continue
		g["t"] = float(g["t"]) + delta
		if float(g["t"]) > 4.0:
			node.queue_free()
			_ghosts.remove_at(i)
			continue
		node.global_transform.origin = node.global_transform.origin + (g["dir"] as Vector3) * 20.0 * delta


func _clear_ghosts() -> void:
	for g in _ghosts:
		var node = g.get("node")
		if is_instance_valid(node):
			node.queue_free()
	_ghosts.clear()


func status_text() -> String:
	if role == "off":
		return "SOLO"
	if role == "host":
		return "HOST %d/%d" % [player_count(), MAX_PLAYERS]
	return "CLIENT"
