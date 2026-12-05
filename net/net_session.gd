extends Node

# Two-player session layer.
#
# The web build cannot listen on a UDP port, so the only transport a browser can
# offer is WebRTC: the host builds an offer, the two players swap one short code
# each (offer -> answer) by copy/paste, and the data channels do the rest. No
# relay server is involved, which is why there is a code to swap at all.
#
# On desktop/APK the same layer falls back to ENet on port 7777 so the sync code
# can be exercised locally without a browser.
#
# Replication is deliberately hand-rolled instead of leaning on the player scene's
# MultiplayerSynchronizers: those are server-authoritative and drag the whole
# physics/input graph along. Ten packets per second of position, facing, speed and
# skin are enough for a co-op sandbox and behave the same on both transports.

signal status(text: String)
signal code_ready(code: String)
signal joined
signal failed(reason: String)
signal mode_requested(mode_id: String)

const PLAYER_SCENE: PackedScene = preload("res://player/player.tscn")
const Skins: GDScript = preload("res://player/character_skins.gd")

const ENET_PORT: int = 7777
const SEND_INTERVAL: float = 0.08
const CODE_DELAY: float = 1.4

# Signalling without a server of our own: a public ntfy topic acts as a tiny
# mailbox. The host posts one offer, the guest posts one answer, both poll the
# same topic - so the players only swap a 6-character room code, never a wall
# of SDP text.
const RELAY: String = "https://ntfy.sh"
const ROOM_ALPHABET: String = "0123456789"
const WAIT_SECONDS: int = 150

var role: String = "off"          # off / host / client
var transport: String = "none"    # none / webrtc / enet
var mode_id: String = ""
var local_id: int = 1
var joined_flag: bool = false

var _rtc: WebRTCMultiplayerPeer = null
var _enet: ENetMultiplayerPeer = null
var _conn: WebRTCPeerConnection = null
var _cands: Array = []
var _offer_sdp: String = ""
var _code_at: float = -1.0
var room_code: String = ""
var _post: HTTPRequest = null
var _poll: HTTPRequest = null
var _poll_active: bool = false
var _poll_at: float = 0.0
var _since: int = 0
var _deadline: int = 0
var _pub_kind: String = ""
var _pub_blob: String = ""
var _answer_sent: bool = false

var _stage: Node = null
var _local_player: Node3D = null
var _puppets: Dictionary = {}
var _puppet_skin: Dictionary = {}
var _puppet_state: Dictionary = {}
var _send_t: float = 0.0


func _ready() -> void:
	_post = HTTPRequest.new()
	_post.timeout = 12.0
	add_child(_post)
	_poll = HTTPRequest.new()
	_poll.timeout = 12.0
	_poll.request_completed.connect(_on_poll_done)
	add_child(_poll)
	# Dev hooks: two processes on one machine, no lobby UI, for exercising the
	# packet layer over ENet without a browser.
	var host_mode: String = OS.get_environment("NET_HOST_MODE")
	if host_mode != "":
		start_host.call_deferred(host_mode)
	if OS.has_environment("NET_JOIN_DEV"):
		start_join.call_deferred()
	if OS.has_environment("NET_TEST_MOVE"):
		# Headless harness: drive one axis so the other peer's puppet can be
		# checked without a real keyboard.
		var walk: Timer = Timer.new()
		walk.wait_time = 4.0
		walk.one_shot = true
		walk.timeout.connect(func() -> void:
			Input.action_press("move_left")
			var turn: Timer = Timer.new()
			turn.wait_time = 3.0
			turn.one_shot = true
			turn.timeout.connect(func() -> void:
				Input.action_release("move_left"))
			add_child(turn)
			turn.start())
		add_child(walk)
		walk.start()
	if OS.has_environment("NET_DEBUG"):
		var t: Timer = Timer.new()
		t.wait_time = 1.0
		t.timeout.connect(_debug_dump)
		add_child(t)
		t.start()


func _debug_dump() -> void:
	if _local_player != null and is_instance_valid(_local_player):
		print("[net] local id=%d pos=%s peers=%s" % [local_id, str(_local_player.global_position.snapped(Vector3.ONE * 0.1)), str(multiplayer.get_peers())])
	for id in _puppets.keys():
		var p: Node3D = _puppets[id]
		if is_instance_valid(p):
			var model: Node3D = p.get_node_or_null("PlayerModel")
			print("[net] puppet %d pos=%s rot=%s model_rot=%s" % [int(id), str(p.global_position.snapped(Vector3.ONE * 0.1)), str(p.rotation_degrees.snapped(Vector3.ONE * 0.1)), str(model.rotation_degrees.snapped(Vector3.ONE * 0.1)) if model != null else "none"])


func is_multi() -> bool:
	return joined_flag


func is_web() -> bool:
	# NET_FORCE_WEB lets a desktop build exercise the browser signalling UI.
	return OS.has_feature("web") or OS.has_environment("NET_FORCE_WEB")


# ---------------------------------------------------------------- host / join

func start_host(mode: String) -> void:
	reset()
	role = "host"
	mode_id = mode
	if is_web():
		transport = "webrtc"
		_host_webrtc()
	else:
		transport = "enet"
		_host_enet()


func start_join(code: String = "") -> void:
	reset()
	role = "client"
	mode_id = ""
	room_code = code.strip_edges().to_upper().replace(" ", "").replace("-", "")
	room_code = room_code.substr(0, 6)
	if is_web():
		transport = "webrtc"
		_join_webrtc()
	else:
		transport = "enet"
		_join_enet()


func reset() -> void:
	joined_flag = false
	local_id = 1
	_cands.clear()
	_offer_sdp = ""
	_code_at = -1.0
	room_code = ""
	_poll_active = false
	_pub_kind = ""
	_pub_blob = ""
	_answer_sent = false
	_since = 0
	if _poll != null and _poll.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		_poll.cancel_request()
	_clear_puppets()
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


# ENet: same-machine / same-LAN verification path.
func _host_enet() -> void:
	_enet = ENetMultiplayerPeer.new()
	if _enet.create_server(ENET_PORT, 1) != OK:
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
	local_id = 2
	_wire_peer_signals()
	_retarget_local_id()


# WebRTC: browser path. The offer/answer travel through a public ntfy topic,
# so the players only share a short room code.
func _new_room_code() -> String:
	var code: String = ""
	for i in 6:
		code += ROOM_ALPHABET[randi() % ROOM_ALPHABET.length()]
	return code


func _topic() -> String:
	return "tps2p-" + room_code.to_lower()


func _host_webrtc() -> void:
	if room_code == "":
		room_code = _new_room_code()
	_rtc = WebRTCMultiplayerPeer.new()
	if _rtc.create_server() != OK:
		failed.emit("WEBRTC UNAVAILABLE IN THIS BROWSER")
		return
	_conn = _make_conn()
	if _conn == null:
		failed.emit("WEBRTC UNAVAILABLE IN THIS BROWSER")
		return
	if _rtc.add_peer(_conn, 2) != OK:
		failed.emit("2P NEEDS WEBRTC - OPEN THIS LINK IN CHROME OR SAFARI")
		return
	multiplayer.multiplayer_peer = _rtc
	local_id = 1
	_wire_peer_signals()
	status.emit("OPENING ROOM...")
	_deadline = int(Time.get_unix_time_from_system()) + WAIT_SECONDS
	if _conn.create_offer() != OK:
		failed.emit("OFFER FAILED")


func _join_webrtc() -> void:
	if room_code.length() < 6:
		failed.emit("TYPE ALL 6 DIGITS")
		return
	status.emit("LOOKING FOR ROOM %s..." % room_code)
	_deadline = int(Time.get_unix_time_from_system()) + WAIT_SECONDS
	# A room opened seconds ago is still cached, so look back a few minutes and
	# take the freshest offer for this code.
	_since = int(Time.get_unix_time_from_system()) - 600
	_poll_active = true
	_poll_at = 0.0


func _make_conn() -> WebRTCPeerConnection:
	var conn: WebRTCPeerConnection = WebRTCPeerConnection.new()
	var cfg: Dictionary = {
		"iceServers": [{"urls": ["stun:stun.l.google.com:19302"]}],
	}
	if conn.initialize(cfg) != OK:
		return null
	conn.session_description_created.connect(_on_local_description)
	conn.ice_candidate_created.connect(_on_ice_candidate)
	return conn


func _on_local_description(type: String, sdp: String) -> void:
	if _conn == null:
		return
	_conn.set_local_description(type, sdp)
	# Candidates keep trickling after the description is ready, so the blob is
	# only packed once gathering has had a moment to settle.
	if type == "offer":
		_offer_sdp = sdp
		_pub_kind = "offer"
		_pub_blob = ""
		_code_at = Time.get_ticks_msec() + int(CODE_DELAY * 1000.0)
	else:
		_answer_sdp = sdp
		_pub_kind = "answer"
		_pub_blob = ""
		_code_at = Time.get_ticks_msec() + int(CODE_DELAY * 1000.0)


func _on_ice_candidate(media: String, index: int, name: String) -> void:
	_cands.append({"m": media, "i": index, "n": name})


func _process(_delta: float) -> void:
	if _code_at >= 0.0 and Time.get_ticks_msec() >= _code_at:
		_code_at = -1.0
		if _pub_kind == "offer":
			_publish("offer", _pack_code("offer", _offer_sdp))
			status.emit("ROOM %s  ·  WAITING FOR FRIEND" % room_code)
			_since = int(Time.get_unix_time_from_system()) - 1
			_poll_active = true
			_poll_at = 0.0
		elif _pub_kind == "answer":
			_publish("answer", _pack_code("answer", _answer_sdp))
			status.emit("ANSWER SENT  ·  CONNECTING...")
		_pub_kind = ""
	_tick_poll()


func _publish(kind: String, blob: String) -> void:
	if _post == null:
		return
	var body: String = kind + "|" + blob
	var headers: PackedStringArray = PackedStringArray(["Content-Type: text/plain"])
	var err: int = _post.request(RELAY + "/" + _topic(), headers, HTTPClient.METHOD_POST, body)
	if err != OK:
		failed.emit("RELAY UNREACHABLE (%d)" % err)


func _tick_poll() -> void:
	if not _poll_active:
		return
	if int(Time.get_unix_time_from_system()) > _deadline:
		_poll_active = false
		failed.emit("NOBODY JOINED - CODE %s EXPIRED" % room_code)
		return
	if _poll == null or _poll.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	if now < _poll_at:
		return
	_poll_at = now + 1.0
	var url: String = RELAY + "/" + _topic() + "/json?poll=1&since=" + str(_since)
	if _poll.request(url, PackedStringArray(), HTTPClient.METHOD_GET) != OK:
		_poll_at = now + 3.0


func _on_poll_done(_result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if code != 200:
		return
	var text: String = body.get_string_from_utf8()
	for line in text.split("\n", false):
		var parsed: Variant = JSON.parse_string(line)
		if not parsed is Dictionary:
			continue
		var msg: Dictionary = parsed
		if str(msg.get("event", "")) != "message":
			continue
		_since = maxi(_since, int(msg.get("time", _since)))
		var payload: String = str(msg.get("message", ""))
		var cut: int = payload.find("|")
		if cut <= 0:
			continue
		var kind: String = payload.substr(0, cut)
		var blob: Dictionary = _unpack_code(payload.substr(cut + 1))
		if blob.is_empty():
			continue
		if role == "host" and kind == "answer":
			_accept_answer(blob)
		elif role == "client" and kind == "offer":
			_accept_offer(blob)


func _accept_offer(blob: Dictionary) -> void:
	if role != "client" or _conn != null:
		return
	_poll_active = false
	status.emit("ROOM FOUND  ·  BUILDING ANSWER...")
	_rtc = WebRTCMultiplayerPeer.new()
	if _rtc.create_client(2) != OK:
		failed.emit("WEBRTC UNAVAILABLE IN THIS BROWSER")
		return
	_conn = _make_conn()
	if _conn == null:
		failed.emit("WEBRTC UNAVAILABLE IN THIS BROWSER")
		return
	if _rtc.add_peer(_conn, 1) != OK:
		failed.emit("2P NEEDS WEBRTC - OPEN THIS LINK IN CHROME OR SAFARI")
		return
	multiplayer.multiplayer_peer = _rtc
	local_id = 2
	_wire_peer_signals()
	if _conn.set_remote_description("offer", str(blob.get("s", ""))) != OK:
		failed.emit("OFFER APPLY FAILED")
		return
	for c in blob.get("c", []):
		_conn.add_ice_candidate(str(c["m"]), int(c["i"]), str(c["n"]))


var _answer_sdp: String = ""


func _accept_answer(blob: Dictionary) -> void:
	if role != "host" or _conn == null or _answer_sent:
		return
	_answer_sent = true
	_poll_active = false
	status.emit("FRIEND FOUND  ·  CONNECTING...")
	if _conn.set_remote_description("answer", str(blob.get("s", ""))) != OK:
		failed.emit("ANSWER APPLY FAILED")
		return
	for c in blob.get("c", []):
		_conn.add_ice_candidate(str(c["m"]), int(c["i"]), str(c["n"]))


func _pack_code(kind: String, sdp: String) -> String:
	# SDP is extremely repetitive, so gzip turns a 4-6 KB blob into a few
	# hundred bytes before base64: small enough for one relay message.
	var blob: Dictionary = {"t": kind, "s": sdp, "c": _cands}
	var raw: String = JSON.stringify(blob)
	var packed: PackedByteArray = raw.to_utf8_buffer().compress(FileAccess.COMPRESSION_GZIP)
	return Marshalls.raw_to_base64(packed)


func _unpack_code(code: String) -> Dictionary:
	var cleaned: String = code.strip_edges().replace("\n", "").replace("\r", "").replace(" ", "")
	var bytes: PackedByteArray = Marshalls.base64_to_raw(cleaned)
	var raw: String = ""
	if not bytes.is_empty():
		raw = bytes.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP).get_string_from_utf8()
	if raw.is_empty():
		raw = Marshalls.base64_to_utf8(cleaned)
	var parsed: Variant = JSON.parse_string(raw)
	if parsed is Dictionary:
		return parsed
	return {}


func _wire_peer_signals() -> void:
	if not multiplayer.peer_connected.is_connected(_on_peer_connected):
		multiplayer.peer_connected.connect(_on_peer_connected)
	if not multiplayer.peer_disconnected.is_connected(_on_peer_disconnected):
		multiplayer.peer_disconnected.connect(_on_peer_disconnected)


func _on_peer_connected(id: int) -> void:
	# ENet hands each client a random unique id, not 2, so the body and its input
	# synchronizer must be stamped with the id the session actually reports.
	if role == "client":
		local_id = int(multiplayer.get_unique_id())
	if role == "host":
		rpc_id(id, "_net_mode", mode_id)
		joined_flag = true
		_strip_sync()
		joined.emit()
	else:
		status.emit("CONNECTED, WAITING FOR MODE...")


func _on_peer_disconnected(id: int) -> void:
	_drop_puppet(id)
	if joined_flag:
		status.emit("PLAYER LEFT")


@rpc("authority", "call_remote", "reliable")
func _net_mode(mode: String) -> void:
	local_id = int(multiplayer.get_unique_id())
	mode_id = mode
	joined_flag = true
	_strip_sync()
	joined.emit()


# ------------------------------------------------------------------- puppets

func register_stage(stage: Node) -> void:
	_stage = stage
	_retarget_local_id()
	_strip_sync()
	if not joined_flag:
		return
	for id in multiplayer.get_peers():
		_ensure_puppet(id)


func register_player(player: Node3D) -> void:
	_local_player = player
	_strip_sync()


func _strip_sync() -> void:
	# In a 2P session the stock synchronizers would replicate a node the other
	# peer never created, so the hand-rolled packets are the only channel.
	if _local_player == null or not is_instance_valid(_local_player):
		return
	# Do NOT free them: the player script reads input through InputSynchronizer.
	# An empty replication config keeps the local data carrier alive while
	# stopping the replication of node paths the other peer never created.
	_mute_sync(_local_player)


func _retarget_local_id() -> void:
	# A scene is usually built once the role is known, but the dev harness and
	# a host that re-enters a scene can have a body stamped "1" already.
	var body: Node3D = _local_player
	if body == null or not is_instance_valid(body) or local_id <= 0:
		return
	if int(body.get("player_id")) == local_id:
		return
	# Renaming a node that is already registered with the multiplayer API
	# breaks every stored node path, so the local body keeps a fixed name and
	# only its player_id changes.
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
	# The controller turns PlayerModel, not the root, so the root yaw is always
	# zero. Reading the model basis is what makes the other player face the way
	# it is actually walking.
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
	_tick_puppets(delta)


func _tick_puppets(delta: float) -> void:
	# 12 packets a second is not enough to look smooth on its own, so the puppet
	# glides toward the newest packet instead of snapping to it.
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
		_drive_puppet(id, body, float(st["yaw"]), float(st["speed"]), str(st["skin"]), bool(st["floor"]), float(st["vy"]))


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
	# A puppet is a body, not a second controller: dropping the script removes
	# every rpc and HUD it would otherwise fire on node paths this peer does not
	# have, which is what flooded the session with "node not found" every frame.
	body.set_script(null)
	_strip_ghost(body)
	var cam: Camera3D = body.get_node_or_null("CameraBase/CameraRot/SpringArm3D/Camera3D")
	if cam != null:
		cam.current = false
	_stage.add_child(body)
	_puppets[id] = body
	return body


func _strip_ghost(node: Node) -> void:
	# Called before the node enters the tree, so nothing has registered yet.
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
		# Real floor/jump state, otherwise the animal only ever idles and walks
		# and every jump the sender makes is invisible on this side.
		Skins.update_pet(body, speed, on_floor, vy)
		return
	# Robot/blocky bodies follow the stock AnimationTree walk blend space.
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


func _clear_puppets() -> void:
	for id in _puppets.keys():
		_drop_puppet(id)
	_puppets.clear()
	_puppet_skin.clear()
	_puppet_state.clear()


func status_text() -> String:
	if role == "off":
		return "SOLO"
	if role == "host":
		return "HOST"
	return "CLIENT"
