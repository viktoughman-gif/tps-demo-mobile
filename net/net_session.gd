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

var _stage: Node = null
var _local_player: Node3D = null
var _puppets: Dictionary = {}
var _puppet_skin: Dictionary = {}
var _send_t: float = 0.0


func _ready() -> void:
	# Dev hooks: two processes on one machine, no lobby UI, for exercising the
	# packet layer over ENet without a browser.
	var host_mode: String = OS.get_environment("NET_HOST_MODE")
	if host_mode != "":
		start_host.call_deferred(host_mode)
	if OS.has_environment("NET_JOIN_DEV"):
		start_join.call_deferred()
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
	return OS.has_feature("web")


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


func start_join() -> void:
	reset()
	role = "client"
	mode_id = ""
	if is_web():
		transport = "webrtc"
		status.emit("PASTE THE HOST CODE")
	else:
		transport = "enet"
		_join_enet()


func reset() -> void:
	joined_flag = false
	local_id = 1
	_cands.clear()
	_offer_sdp = ""
	_code_at = -1.0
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


# WebRTC: browser path. Offer/answer are exchanged as copy/paste codes.
func _host_webrtc() -> void:
	_rtc = WebRTCMultiplayerPeer.new()
	if _rtc.create_server() != OK:
		failed.emit("WEBRTC UNAVAILABLE")
		return
	_conn = _make_conn()
	if _conn == null:
		failed.emit("WEBRTC UNAVAILABLE")
		return
	if _rtc.add_peer(_conn, 2) != OK:
		failed.emit("WEBRTC PEER REJECTED")
		return
	multiplayer.multiplayer_peer = _rtc
	local_id = 1
	_wire_peer_signals()
	status.emit("BUILDING ROOM CODE...")
	if _conn.create_offer() != OK:
		failed.emit("OFFER FAILED")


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
	if type == "offer":
		_offer_sdp = sdp
		# Candidates keep trickling in after the description is ready; the code
		# carries them, so it is only safe to emit once gathering settles.
		_code_at = Time.get_ticks_msec() + int(CODE_DELAY * 1000.0)
		set_process(true)
	else:
		code_ready.emit(_pack_code("answer", sdp))


func _on_ice_candidate(media: String, index: int, name: String) -> void:
	_cands.append({"m": media, "i": index, "n": name})


func _process(_delta: float) -> void:
	if _code_at < 0.0:
		return
	if Time.get_ticks_msec() < _code_at:
		return
	_code_at = -1.0
	if _offer_sdp != "":
		code_ready.emit(_pack_code("offer", _offer_sdp))


func submit_offer(code: String) -> void:
	# Client step one: turn the host offer into an answer.
	var blob: Dictionary = _unpack_code(code)
	if blob.is_empty() or str(blob.get("t", "")) != "offer":
		failed.emit("CODE NOT RECOGNISED")
		return
	_rtc = WebRTCMultiplayerPeer.new()
	if _rtc.create_client(2) != OK:
		failed.emit("WEBRTC UNAVAILABLE")
		return
	_conn = _make_conn()
	if _conn == null:
		failed.emit("WEBRTC UNAVAILABLE")
		return
	if _rtc.add_peer(_conn, 1) != OK:
		failed.emit("WEBRTC PEER REJECTED")
		return
	multiplayer.multiplayer_peer = _rtc
	local_id = 2
	_wire_peer_signals()
	if _conn.set_remote_description("offer", str(blob["s"])) != OK:
		failed.emit("OFFER APPLY FAILED")
		return
	for c in blob.get("c", []):
		_conn.add_ice_candidate(str(c["m"]), int(c["i"]), str(c["n"]))
	status.emit("BUILDING ANSWER...")


func submit_answer(code: String) -> void:
	# Host step two: accept the client's answer and finish the handshake.
	var blob: Dictionary = _unpack_code(code)
	if blob.is_empty() or str(blob.get("t", "")) != "answer":
		failed.emit("ANSWER NOT RECOGNISED")
		return
	if _conn == null:
		failed.emit("NO ROOM OPEN")
		return
	if _conn.set_remote_description("answer", str(blob["s"])) != OK:
		failed.emit("ANSWER APPLY FAILED")
		return
	for c in blob.get("c", []):
		_conn.add_ice_candidate(str(c["m"]), int(c["i"]), str(c["n"]))
	status.emit("CONNECTING...")


func _pack_code(kind: String, sdp: String) -> String:
	# SDP is extremely repetitive, so gzip turns a 4-6 KB blob into a few
	# hundred bytes before base64: one line of text, not a wall of it.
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
		# Older plain-base64 codes still decode, so a room opened before this
		# build can be joined by a player who just updated.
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
	rpc("_net_state", local_id, _local_player.global_position, _local_player.rotation.y, speed, _skin_id())


func _skin_id() -> String:
	return Skins.current


func _physics_process(delta: float) -> void:
	_process_state(delta)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _net_state(id: int, pos: Vector3, yaw: float, speed: float, skin: String) -> void:
	if id == local_id:
		return
	var body: Node3D = _ensure_puppet(id)
	if body == null:
		return
	body.global_position = pos
	_drive_puppet(id, body, yaw, speed, skin)


func _ensure_puppet(id: int) -> Node3D:
	if _puppets.has(id) and is_instance_valid(_puppets[id]):
		return _puppets[id]
	if _stage == null or not is_instance_valid(_stage):
		return null
	var body: Node3D = PLAYER_SCENE.instantiate()
	body.name = "peer_%d" % id
	# A ghost body: keep the script (its synchronizers reference its properties)
	# but stop the input loop and the HUD.
	body.set("player_id", id)
	for child in body.get_children():
		# The HUD nodes of a puppet must never draw over the local player's.
		if child is Control:
			child.visible = false
	_mute_sync(body)
	body.set_physics_process(false)
	body.set_process(false)
	body.collision_layer = 0
	body.collision_mask = 0
	var cam: Camera3D = body.get_node_or_null("CameraBase/CameraRot/SpringArm3D/Camera3D")
	if cam != null:
		cam.current = false
	_stage.add_child(body)
	_puppets[id] = body
	return body


func _drive_puppet(id: int, body: Node3D, yaw: float, speed: float, skin: String) -> void:
	if _puppet_skin.get(id, "") != skin:
		_puppet_skin[id] = skin
		Skins.apply(body, skin)
	# Our controller turns the PlayerModel, not the root body, and the animal
	# holder copies that basis. Rotating the root would leave every puppet
	# facing the same way, which is what it looked like before.
	var model: Node3D = body.get_node_or_null("PlayerModel")
	if model != null:
		model.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3.ZERO)
	if skin.begins_with("pet_"):
		Skins.update_pet(body, speed, true, 0.0)
		return
	# Robot/blocky bodies follow the stock AnimationTree walk blend space.
	var tree: AnimationTree = body.get_node_or_null("AnimationTree")
	if tree == null:
		return
	body.set("motion", Vector2(speed, 0.0))
	tree["parameters/aim/add_amount"] = 0.0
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


func status_text() -> String:
	if role == "off":
		return "SOLO"
	if role == "host":
		return "HOST"
	return "CLIENT"
