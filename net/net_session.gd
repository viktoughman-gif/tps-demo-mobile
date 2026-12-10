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
signal diag(line: String)

const PLAYER_SCENE: PackedScene = preload("res://player/player.tscn")
const BULLET_SCENE: PackedScene = preload("res://player/bullet/bullet.tscn")
const Skins: GDScript = preload("res://player/character_skins.gd")

const ENET_PORT: int = 7777
const HOST_ID: int = 1
const MAX_PLAYERS: int = 4
const SEND_INTERVAL: float = 0.08
const PROP_INTERVAL: float = 0.2

# Candidate relays, in the order they are tried. The quota that actually bites
# is "messages" (250 per twelve hours on ntfy.sh), not the request count, so a
# relay is kept only while it keeps accepting our posts.
const RELAYS: PackedStringArray = [
	"https://ntfy.mzte.de",       # 1000000 messages / 24h - the only one that does
	                              # not run out after two or three rooms
	"https://ntfy.envs.net",      # 17280 messages / 12h
	"https://ntfy.sh",            # last resort: 250 messages / 12h
]
var RELAY: String = RELAYS[0]
var relay_i: int = 0
const LOBBY_TOPIC: String = "tps2p-lobby-v2"
const ROOM_ALPHABET: String = "0123456789"
const WAIT_SECONDS: int = 150
const ROOM_TTL: int = 90
const STUN_SERVERS: Array = [
	# Google's STUN is blocked on Chinese mobile networks, so gathering used to
	# stall there while the peer waited for a mapped address it would never get.
	"stun:stun.miwifi.com:3478",
	"stun:stun.chat.bilibili.com:3478",
	"stun:stun.cloudflare.com:3478",
]

var dbg: bool = false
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
var _client_due: float = -1.0  # guest: when its answer goes out
var _connect_watch: float = 0.0 # guest: when the answer went out, to time it out
var _next_peer_id: int = 2
var _next_slot: int = 1
var _peer_slot: Dictionary = {}

var _post: HTTPRequest = null
var _lpost: HTTPRequest = null
var _adpost: HTTPRequest = null
var _outbox: Array = []           # publishes queue: one HTTPRequest at a time
var _inflight: String = ""        # body currently being posted
var _post_block_at: float = 0.0   # backoff after a refused publish
var _post_at: float = 0.0         # when the last publish actually left
var _join_at: float = 0.0         # guest: when it last asked to join
var _join_tries: int = 0
var _join_start: float = 0.0
var _got_ack: bool = false
var _ack_at: int = 0
var _reack_tag: String = ""
var _reack_at: int = 0
var _poll: HTTPRequest = null
var _lobby_get: HTTPRequest = null
var _poll_active: bool = false
var _poll_at: float = 0.0
var _poll_issued_at: float = 0.0   # watchdog: when the current GET went out
var _poll_ok_at: float = 0.0       # watchdog: last 200 from the relay
var _post_issued_at: float = 0.0
var _post_ok_at: float = 0.0
var _refuse_n: int = 0
var _since: int = 0
var _deadline: int = 0
var _lobby_at: float = 0.0
var _lobby_since: int = 0
var _lobby_force: bool = false
var _heart_at: float = 0.0

var _stage: Node = null
var _local_player: Node3D = null
# Health lives on every peer, not on an authority: a hit is broadcast once and the
# same numbers are applied everywhere, so the bars never disagree.
const HP_MAX: int = 100
const HP_HIT: int = 24
var _hp: Dictionary = {}
# Boot markers, newest last. Shown on the readout panel: when a scene dies halfway
# through _ready there is no body and no camera, and the last marker names the
# step that never finished.
var boot_log: Array[String] = []
const BUILD: String = "demo-scene-2"

func boot(step: String) -> void:
	boot_log.append(step)
	if boot_log.size() > 12:
		boot_log.remove_at(0)
var _puppets: Dictionary = {}
var _puppet_skin: Dictionary = {}
var _puppet_aim: Dictionary = {}
var _puppet_state: Dictionary = {}
var _send_t: float = 0.0
var _prop_t: float = 0.0
var _prop_cache: Dictionary = {}
var _prop_next: int = 0
var _remote_spawn: bool = false
var _prop_seq: Dictionary = {}
var _ghosts: Array = []
var _diag_ring: PackedStringArray = []
var _host_gone_flag: bool = false
var _ad_dirty: bool = false
var _peer_seen_at: int = 0
var _peer_state_at: Dictionary = {}
var _last_reset_at: int = 0
var solo_note: String = ""
var solo_note_at: int = 0


func _dq(t: String) -> void:
	# A short trace of the last network steps, drawn on screen: a screenshot then
	# says whether the knock left, was refused, or was answered - instead of
	# "it does not work".
	if _diag_ring.size() > 0 and _diag_ring[_diag_ring.size() - 1] == t:
		return
	_diag_ring.append(t)
	while _diag_ring.size() > 5:
		_diag_ring.remove_at(0)
	diag.emit(t)


func diag_tail() -> String:
	return " · ".join(_diag_ring)


func _ready() -> void:
	_post = HTTPRequest.new()
	_post.timeout = 4.0
	_post.request_completed.connect(_on_post_done)
	add_child(_post)
	_poll = HTTPRequest.new()
	_poll.timeout = 12.0
	_poll.request_completed.connect(_on_poll_done)
	add_child(_poll)
	_lpost = HTTPRequest.new()
	_lpost.timeout = 12.0
	add_child(_lpost)
	_adpost = HTTPRequest.new()
	_adpost.timeout = 8.0
	_adpost.request_completed.connect(_on_ad_done)
	add_child(_adpost)
	_lobby_get = HTTPRequest.new()
	_lobby_get.timeout = 12.0
	_lobby_get.request_completed.connect(_on_lobby_done)
	add_child(_lobby_get)
	if OS.has_feature("web"):
		# Browser-visible dev hooks: a headless browser can host a room for a
		# real device to join, which is how this handshake gets debugged without
		# guessing what a phone did.
		var auto: String = _web_query("autohost")
		if auto != "":
			var pw: String = _web_query("autopw")
			start_host.call_deferred(auto, pw)
			# A browser host sitting on the menu cannot be joined in a meaningful
			# way, so take the same scene the guests will load.
			var scenes: Dictionary = {
				"sandbox": "res://sandbox/sandbox.tscn",
				"roll": "res://roll/roll.tscn",
				"level": "res://levels/demo.tscn",
			}
			if scenes.has(auto):
				get_tree().change_scene_to_file(str(scenes[auto]))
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


	_autotest()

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
	var n: int = multiplayer.get_peers().size() + 1
	if role == "host" and transport == "webrtc":
		n = maxi(n, _links.size() + 1)
	return n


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


func start_join(code: String = "", password: String = "", mode: String = "") -> void:
	reset()
	role = "client"
	mode_id = mode.to_lower()
	join_password = password.strip_edges()
	_join_tries = 0
	_join_at = 0.0
	room_code = code.strip_edges().to_upper().replace(" ", "").replace("-", "").substr(0, 6)
	own_tag = _new_tag()
	if is_web():
		transport = "webrtc"
		_deferred_join()
	else:
		transport = "enet"
		_join_enet()


func reset() -> void:
	_fast_polls = 0
	if role == "client" and own_tag != "" and room_code.length() >= 6:
		# Tell the host to release the slot before the connection dies, otherwise a
		# quick leave-and-rejoin runs into a slot the transport still thinks is busy.
		if _adpost.get_http_client_status() == HTTPClient.STATUS_DISCONNECTED:
			_adpost.request(RELAY + "/" + _topic(), PackedStringArray(["Content-Type: text/plain"]), HTTPClient.METHOD_POST, "leave|" + own_tag)
	_host_gone_flag = false
	_last_reset_at = Time.get_ticks_msec()
	if room_code != "" and role == "host":
		# Tell the board the room is gone instead of letting it rot for the TTL.
		_lbye = room_code
		_lbye_tries = 0
		_lbye_at = Time.get_ticks_msec() + 100.0
	joined_flag = false
	local_id = 1
	_sdp = ""
	_offer_clean()
	room_code = ""
	own_tag = ""
	_poll_active = false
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
	_peer_state_at.clear()
	_next_slot = 1
	_next_peer_id = 2
	my_slot = 0
	room_password = ""
	join_password = ""
	if _post != null and _post.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		_post.cancel_request()
	if _lpost != null and _lpost.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		_lpost.cancel_request()
	_outbox.clear()
	_inflight = ""
	_post_block_at = 0.0
	_join_at = 0.0
	_join_start = 0.0
	_got_ack = false
	close_signal_line()
	if _conn != null:
		_conn.close()
	_conn = null
	if _rtc != null:
		_rtc.close()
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
	_ice_t = 0.0
	_client_due = -1.0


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

func _web_query(key: String) -> String:
	if not OS.has_feature("web"):
		return ""
	var raw: String = str(JavaScriptBridge.eval(
		"new URLSearchParams(window.location.search).get('%s') || ''" % key, true))
	return raw.strip_edges()


func _web_title(t: String) -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("document.title = %s" % JSON.stringify(t), true)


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
	open_signal_line("topic")
	_deadline = int(Time.get_unix_time_from_system()) + WAIT_SECONDS
	# The host goes straight into the game: players can join whenever, and the
	# room keeps advertising itself from inside the scene.
	joined_flag = true
	joined.emit()
	_web_title("ROOM %s P%d" % [room_code, player_count()])
	status.emit("ROOM %s OPEN - LISTED FOR OTHERS" % room_code)


func _deferred_join() -> void:
	# Leaving and re-joining straight away left the previous peer connection half
	# torn down; the new one then competed with the corpse and ICE never settled.
	var wait: float = 0.0
	if _last_reset_at > 0:
		wait = clampf(1.4 - float(Time.get_ticks_msec() - _last_reset_at) / 1000.0, 0.0, 1.4)
	if wait > 0.0:
		await get_tree().create_timer(wait).timeout
		if role != "client" or room_code.length() < 6:
			return
	_join_webrtc()


func _join_webrtc() -> void:
	if room_code.length() < 6:
		failed.emit("TYPE ALL 6 DIGITS")
		return
	status.emit("LOOKING FOR ROOM %s..." % room_code)
	_deadline = int(Time.get_unix_time_from_system()) + WAIT_SECONDS
	_since = int(Time.get_unix_time_from_system()) - 30
	_poll_active = true
	_poll_at = 0.0
	open_signal_line("topic")
	_join_at = Time.get_ticks_msec() / 1000.0
	_join_start = _join_at
	_got_ack = false
	_publish_raw("join|%s|%s" % [own_tag, join_password])


func _make_conn(tag: String) -> WebRTCPeerConnection:
	var conn: WebRTCPeerConnection = WebRTCPeerConnection.new()
	# Two phones on mobile data sit behind carrier NAT, where a plain STUN punch
	# usually fails. If a relay is configured it is used first; otherwise this is
	# a direct-only build and the UI says so.
	var ice: Array = []
	for srv in STUN_SERVERS:
		ice.append({"urls": [srv]})
	var turn_url: String = OS.get_environment("NET_TURN_URL")
	if turn_url != "":
		ice.append({
			"urls": [turn_url],
			"username": OS.get_environment("NET_TURN_USER"),
			"credential": OS.get_environment("NET_TURN_PASS"),
		})
	var cfg: Dictionary = {
		"iceServers": ice,
	}
	if conn.initialize(cfg) != OK:
		return null
	conn.session_description_created.connect(_on_local_description.bind(tag))
	conn.ice_candidate_created.connect(_on_ice_candidate.bind(tag))
	return conn


func _free_id() -> int:
	# The multi-peer keeps its own list of peer ids, and a drop does not always take
	# effect at once. Only reading our own table meant a reconnect asked for an id
	# the transport still owned, add_peer failed silently, and the guest waited
	# forever for an offer that was never built.
	var taken: Array = []
	if _rtc != null:
		for pid in _rtc.get_peers().keys():
			taken.append(int(pid))
	for k in _links.keys():
		var lid: int = int(_links[k].get("id", 0))
		if not taken.has(lid):
			taken.append(lid)
	for i in range(2, MAX_PLAYERS + 2):
		if not taken.has(i):
			return i
	return -1


# --------------------------------------------------------------- host links

func _on_join(tag: String) -> void:
	# Answer the knock before doing any work: if the handshake below fails, the
	# guest at least learns the host is alive instead of retrying blind.
	_publish_raw("ack|%s" % tag)
	_reack_tag = tag
	_reack_at = Time.get_ticks_msec() + 1500
	if _links.has(tag):
		var old: Dictionary = _links[tag]
		var unanswered: bool = not bool(old.get("answered", false))
		var stale: bool = Time.get_ticks_msec() / 1000.0 - float(old.get("born", 0.0)) > 6.0
		if unanswered and stale:
			# Offer went out into the void (dropped publish, or the guest's socket
			# was asleep). Throw the half-built link away and negotiate afresh.
			_drop_link(tag)
		elif str(old.get("sdp", "")) != "" and unanswered:
			old["sent"] = false
			old["due"] = Time.get_ticks_msec() + 100.0
			return
		else:
			return
	var pid: int = _free_id()
	if pid < 0:
		_publish_raw("full|" + tag)
		return
	var conn: WebRTCPeerConnection = _make_conn(tag)
	if conn == null:
		failed.emit("WEBRTC UNAVAILABLE IN THIS BROWSER")
		return
	if _rtc.add_peer(conn, pid) != OK:
		# A slot the transport has not released yet: evict it and try once more
		# instead of dropping the knock on the floor in silence.
		_rtc.remove_peer(pid)
		if _rtc.add_peer(conn, pid) != OK:
			conn.close()
			_publish_raw("busy|" + tag)
			status.emit("SLOT %d BUSY - ASK AGAIN" % pid)
			return
	_links[tag] = {"conn": conn, "id": pid, "sdp": "", "cands": [], "due": 0.0,
		"sent": false, "born": Time.get_ticks_msec() / 1000.0}
	status.emit("PLAYER JOINING  ·  %d/%d" % [_links.size() + 1, MAX_PLAYERS])
	_publish_roster()
	_deadline = int(Time.get_unix_time_from_system()) + WAIT_SECONDS
	conn.create_offer()


func _on_local_description(type: String, sdp: String, tag: String) -> void:
	# This is the step the 2P build had and the mesh rewrite dropped: Godot hands
	# us the SDP but does not install it, so it has to be set by hand on both ends
	# or the peer never leaves "new".
	var now: float = Time.get_ticks_msec()
	if role == "host":
		var l: Dictionary = _links.get(tag, {})
		if l.is_empty():
			return
		var c = l.get("conn")
		if c != null:
			c.set_local_description("offer", sdp)
		l["sdp"] = sdp
		l["due"] = now + 300.0
	else:
		if _conn != null:
			_conn.set_local_description("answer", sdp)
		_sdp = sdp
		_client_due = now + 1500.0


func _on_ice_candidate(media: String, index: int, name: String, tag: String) -> void:
	if role == "host":
		var l: Dictionary = _links.get(tag, {})
		if l.is_empty():
			return
		(l["cands"] as Array).append({"m": media, "i": index, "n": name})
		# Before the offer leaves, every candidate is already packed inside it. Posting
		# them one by one as well is what filled the relay quota and earned refusals.
		# Each candidate used to be its own publish. They already travel inside the
		# offer blob and a repeat offer re-packs all of them, so the extra posts only
		# shortened the relay budget that the handshake itself depends on.
		if str(l.get("sdp", "")) != "" and bool(l.get("sent", false)) and bool(l.get("answered", false)):
			_publish_raw("cand|%s|H|%s|%d|%s" % [tag, media, index, name])
	else:
		_cands.append({"m": media, "i": index, "n": name})


func _apply_answer(tag: String, blob: Dictionary) -> void:
	var l: Dictionary = _links.get(tag, {})
	if l.is_empty():
		return
	var c = l.get("conn")
	if c == null or bool(l.get("answered", false)):
		return
	l["answered"] = true
	if c.set_remote_description("answer", str(blob.get("s", ""))) != OK:
		failed.emit("ANSWER APPLY FAILED")
		return
	for cd in blob.get("c", []):
		c.add_ice_candidate(str(cd["m"]), int(cd["i"]), str(cd["n"]))
	for cd in (l.get("cands", []) as Array):
		_publish_raw("cand|%s|H|%s|%d|%s" % [tag, str(cd["m"]), int(cd["i"]), str(cd["n"])])


func _accept_offer(blob: Dictionary, pid: int) -> void:
	if _conn != null or joined_flag:
		return
	_join_at = 0.0
	status.emit("ROOM FOUND  ·  BUILDING ANSWER...")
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
	_connect_watch = Time.get_ticks_msec() / 1000.0
	if _conn.set_remote_description("offer", str(blob.get("s", ""))) != OK:
		failed.emit("OFFER APPLY FAILED")
		return
	for cd in blob.get("c", []):
		_conn.add_ice_candidate(str(cd["m"]), int(cd["i"]), str(cd["n"]))
	_remote_set = true


func _publish_due() -> void:
	var now: float = Time.get_ticks_msec()
	if role == "host":
		for tag in _links.keys():
			var l: Dictionary = _links[tag]
			if bool(l.get("sent", false)) or str(l.get("sdp", "")) == "":
				continue
			if float(l.get("due", 0.0)) <= 0.0 or now < float(l["due"]):
				continue
			l["sent"] = true
			l["sent_at"] = now / 1000.0
			l["knocks"] = int(l.get("knocks", 0)) + 1
			_publish_raw("offer|%s|%d|%s" % [tag, int(l["id"]), _pack({"s": l["sdp"], "c": l["cands"]})])
		# Watchdog: an offer that never drew an answer is repeated, because a single
		# relay hop dropping one message used to read as "no answer yet".
		for tag in _links.keys():
			var w: Dictionary = _links[tag]
			if not bool(w.get("sent", false)) or bool(w.get("answered", false)):
				continue
			if int(w.get("knocks", 0)) >= 3:
				# Nobody answered after three offers: the guest is gone (closed tab,
				# radio dropped). Holding the link pins one of the four ids forever.
				if (now / 1000.0) - float(w.get("sent_at", 0.0)) > 20.0:
					_drop_link(tag)
				continue
			if (now / 1000.0) - float(w.get("sent_at", 0.0)) < 5.0:
				continue
			w["sent"] = false
			w["due"] = now + 50.0
	elif role == "client":
		if _client_due > 0.0 and now >= _client_due:
			_client_due = -1.0
			var ans: String = "answer|%s|%s" % [own_tag, _pack({"s": _sdp, "c": _cands})]
			_publish_raw(ans)
			status.emit("HANDSHAKE SENT  ·  CONNECTING...")


# A browser HTTPRequest that is cancelled or whose tab was frozen can stay
# "busy" forever: request_completed never fires, so every later call is refused
# and the room goes silent - the host hears no knock, or answers none. Both
# requests are therefore recreated from scratch when they stall.

func _rebuild_poll() -> void:
	if _poll != null:
		_poll.cancel_request()
		_poll.queue_free()
	_poll = HTTPRequest.new()
	_poll.timeout = 12.0
	_poll.request_completed.connect(_on_poll_done)
	add_child(_poll)
	_poll_at = Time.get_ticks_msec() / 1000.0 + 0.4


func _rebuild_lpost() -> void:
	if _lpost != null:
		_lpost.cancel_request()
		_lpost.queue_free()
	_lpost = HTTPRequest.new()
	_lpost.timeout = 7.0
	_lpost.request_completed.connect(_on_lpost_done)
	add_child(_lpost)
	_lpost_issued_at = 0.0


func _rebuild_post() -> void:
	if _post != null:
		_post.cancel_request()
		_post.queue_free()
	_post = HTTPRequest.new()
	_post.timeout = 4.0
	_post.request_completed.connect(_on_post_done)
	add_child(_post)
	_post_at = 0.0


# ------------------------------------------------------------ live signal line

func relay_switch(reason: String) -> void:
	# Only while idle. Once a room exists, hopping relays silently moved the room to
	# another hostname: the guest stayed on the old one, read an empty board, and
	# burned its whole join window on "could not connect". Two devices never agree
	# on a switch, so the room must not move at all mid-session.
	if room_code != "" or role != "off" or joined_flag:
		_refuse_n = 0
		_post_block_at = Time.get_ticks_msec() / 1000.0 + 4.0
		_ad_fail_n = 0
		return
	relay_i = (relay_i + 1) % RELAYS.size()
	RELAY = RELAYS[relay_i]
	_refuse_n = 0
	_ad_fail_n = 0
	var now: int = int(Time.get_unix_time_from_system())
	_since = now - 90
	_lobby_since = now - ROOM_TTL if _scanning else 0
	_dq("RLY%d" % (relay_i + 1))
	if OS.has_environment("NET_DEBUG"):
		print("[net] relay -> %s (%s)" % [RELAY, reason])
	if _ws != null and _ws_kind != "":
		open_signal_line(_ws_kind)
	if role == "host" and room_code != "":
		_ad_dirty = true


func _ws_url() -> String:
	var topic: String = LOBBY_TOPIC if _ws_kind == "lobby" else _topic()
	var since: int = _lobby_since if _ws_kind == "lobby" else _since
	return RELAY.replace("https://", "wss://") + "/%s/ws?since=%d" % [topic, since]


func open_signal_line(kind: String) -> void:
	_ws_kind = kind
	_ws_msgs = 0
	_ws_last_at = 0
	_ws_tries = 0
	_ws_open_logged = false
	_ws_retry_at = 0.0
	if _ws != null:
		_ws.close()
		_ws = null
	_ws = WebSocketPeer.new()
	_ws.connect_to_url(_ws_url(), TLSOptions.client())
	_ws_issued_at = Time.get_ticks_msec() / 1000.0


func close_signal_line() -> void:
	if _ws != null:
		_ws.close()
		_ws = null
	_ws_kind = ""
	_ws_retry_at = 0.0
	_ws_tries = 0


func _tick_ws() -> void:
	if _ws == null:
		return
	_ws.poll()
	var st: int = _ws.get_ready_state()
	# A socket can stay OPEN while the phone's radio has stopped delivering: the
	# host then sits deaf and every guest knocks into a void. A line that was
	# carrying messages and goes quiet is cycled instead of trusted.
	if st == WebSocketPeer.STATE_OPEN and _ws_msgs > 0 and _ws_last_at > 0:
		if Time.get_ticks_msec() - _ws_last_at > 120000:
			_dq("WSQ")
			_ws_last_at = 0
			_ws_msgs = 0
			_ws.close()
			return
	if st == WebSocketPeer.STATE_OPEN:
		if _ws_tries < 0:
			pass
		_ws_tries = 0
		if not _ws_open_logged:
			_ws_open_logged = true
			if OS.has_environment("NET_DEBUG"):
				print("[net] signal line open (%s)" % _ws_kind)
			_dq("WSO")
		while _ws.get_available_packet_count() > 0:
			var packet: PackedByteArray = _ws.get_packet()
			var line: String = packet.get_string_from_utf8().strip_edges()
			if line == "":
				continue
			var parsed: Variant = JSON.parse_string(line)
			if not parsed is Dictionary:
				continue
			var msg: Dictionary = parsed
			if str(msg.get("event", "")) != "message":
				continue
			if not _fresh_msg(msg):
				continue
			_ws_last_at = Time.get_ticks_msec()
			_ws_msgs += 1
			if _ws_kind == "lobby":
				_lobby_msg(str(msg.get("message", "")), int(msg.get("time", 0)))
			else:
				_since = maxi(_since, int(msg.get("time", _since)) + 1)
				_net_msg(str(msg.get("message", "")), int(msg.get("time", 0)))
	elif st == WebSocketPeer.STATE_CONNECTING:
		# A socket that hangs in CONNECTING never retries by itself.
		if Time.get_ticks_msec() / 1000.0 - _ws_issued_at > 10.0:
			_ws_tries += 1
			_ws_issued_at = Time.get_ticks_msec() / 1000.0
			var keepk: String = _ws_kind
			_ws.close()
			_ws = WebSocketPeer.new()
			_ws.connect_to_url(_ws_url(), TLSOptions.client())
			_ws_kind = keepk
	elif st == WebSocketPeer.STATE_CLOSED:
		var now: float = Time.get_ticks_msec() / 1000.0
		if _ws_retry_at <= 0.0:
			_ws_retry_at = now + minf(1.5 + float(_ws_tries) * 0.8, 6.0)
		elif now >= _ws_retry_at:
			_ws_retry_at = 0.0
			_ws_tries += 1
			if _ws_tries > 8:
				# A signal line that keeps dying still gets retried, just slowly: the
				# HTTP poll is already covering delivery, and a fresh socket often
				# works again once the radio settles.
				_ws_tries = 8
			var keep: String = _ws_kind
			_dq("WSX")
			_ws = WebSocketPeer.new()
			_ws.connect_to_url(_ws_url(), TLSOptions.client())
			_ws_kind = keep


# ------------------------------------------------------------------ packets

func _process(delta: float) -> void:
	_tick_ws()
	_flush_outbox()
	_publish_due()
	_tick_join_watch()
	_tick_poll()
	_tick_lobby_ui()
	_tick_lobby(delta)
	_tick_ghosts(delta)
	_tick_peer_watch()
	_tick_body_watch()
	if role == "client" and joined_flag and _peer_seen_at > 0 and not _host_gone_flag:
		var lag: int = Time.get_ticks_msec() - _peer_seen_at
		if lag > 9000:
			if multiplayer.get_peers().has(HOST_ID):
				# Silence is not absence: the data channel still lists the host, so
				# this is a stall (a long frame, a backgrounded tab), not a leave.
				# Declaring it gone flipped the guest into solo mid-match while the
				# host was still playing.
				_peer_seen_at = Time.get_ticks_msec()
				rpc_id(HOST_ID, "_net_ping")
			elif lag > 24000:
				_host_gone()


var _body_watch_at: float = 0.0
var net_cam: Camera3D = null


func _tick_body_watch() -> void:
	# A scene whose own _ready died leaves the peer with no body, and then nothing
	# exists to move or to hang a camera on - which is exactly what a guest phone
	# kept reporting while the same build played fine elsewhere. Net runs in every
	# scene regardless, so it builds the missing body itself after a short grace.
	var scene: Node = get_tree().current_scene
	if scene == null or not (scene.has_node("SpawnedNodes") or scene.has_node("PlayerSpawnpoints")):
		_body_watch_at = 0.0
		net_cam = null if net_cam == null or not is_instance_valid(net_cam) else net_cam
		return
	if _local_player != null and is_instance_valid(_local_player):
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	if _body_watch_at <= 0.0:
		_body_watch_at = now
		return
	if now - _body_watch_at < 3.0:
		return
	_build_local_body(scene)


func _build_local_body(scene: Node) -> void:
	var packed: PackedScene = load("res://player/player.tscn") as PackedScene
	if packed == null:
		boot("body:no-scene")
		return
	var body: CharacterBody3D = packed.instantiate()
	body.name = str(local_id)
	body.set("player_id", local_id)
	var marks: Node = scene.get_node_or_null("PlayerSpawnpoints")
	var slots: Array = marks.get_children() if marks != null else []
	var at: int = int(my_slot) if int(my_slot) > 0 else 0
	if at < slots.size():
		body.transform = (slots[at] as Node3D).transform
	var holder: Node = scene.get_node_or_null("SpawnedNodes")
	if holder == null:
		holder = scene
	holder.add_child(body)
	register_player(body)
	boot("body:built")


func _tick_peer_watch() -> void:
	# A phone that leaves without a clean disconnect (closed tab, radio dropped)
	# kept its peer id and its slot on the host for the whole session. The next
	# guest then landed on a slot the transport still thought was taken, and the
	# join failed until the zombie aged out - the "wait ten to thirty seconds"
	# everybody hit after leaving and coming straight back.
	if role == "host":
		for tag in _links.keys():
			var l: Dictionary = _links[tag]
			var c = l.get("conn")
			var st: int = -1
			if c != null:
				st = int(c.get_connection_state())
			var age: float = Time.get_ticks_msec() / 1000.0 - float(l.get("born", 0.0))
			var dead: bool = st == 3 or st == 4 or st == 5 \
				or (st == -1 and age > 12.0) or (st == 0 and age > 15.0)
			if dead:
				# A link whose WebRTC channel died never answered again, so the same
				# guest knocking was turned away by its own ghost.
				_drop_link(tag)
				status.emit("SLOT RECLAIMED  ·  %s" % tag.substr(0, 4))
	if role != "host" or _peer_state_at.is_empty():
		return
	var now: int = Time.get_ticks_msec()
	for id in _peer_state_at.keys():
		if int(id) == local_id:
			continue
		var last: int = int(_peer_state_at[id])
		# Three seconds of silence is nothing for a phone: Safari throttles timers to
		# 1 Hz when the screen dims or the tab loses focus, and the state packets stop
		# long before the channel does. Dropping the peer on that alone is what turned
		# "connected" into "offline" on the Apple-host side.
		var conn_live: bool = false
		for tag in _links.keys():
			if int(_links[tag].get("id", 0)) == int(id):
				var c = _links[tag].get("conn")
				conn_live = c != null and int(c.get_connection_state()) == 2
				break
		var limit_ms: int = 12000 if conn_live else 3000
		if last <= 0 or now - last < limit_ms:
			continue
		_peer_state_at.erase(id)
		_peer_seen_at = 0
		_drop_puppet(int(id))
		_peer_slot.erase(int(id))
		if _rtc != null:
			_rtc.remove_peer(int(id))
		_broadcast_peer_gone(int(id))
		status.emit("PLAYER %d TIMED OUT" % int(id))


func _tick_join_watch() -> void:
	# A guest that got no answer is not left staring at a spinner: it re-asks once
	# or twice and then says so.
	if role != "client" or joined_flag:
		return
	if _await_handover:
		if Time.get_ticks_msec() / 1000.0 > _handover_deadline:
			_await_handover = false
			migrate_note = "MIGRATE no new host appeared"
			failed.emit("HOST LEFT  ·  NO TAKE-OVER")
		return
	if _connect_watch > 0.0:
		# Answer is out but the peer never came up: report the real ICE state so a
		# screenshot says whether it is still checking or actually failed.
		_ice_t += get_process_delta_time()
		if _ice_t > 2.0:
			_ice_t = 0.0
			status.emit("CONNECTING  ·  ICE %s" % _ice_name())
		var ice_now: String = _ice_name()
		if ice_now == "failed" or ice_now == "disconnected":
			_connect_watch = 0.0
			_poll_active = false
			failed.emit("CONNECT BLOCKED  ·  DIFFERENT NETWORKS NEED A RELAY")
			return
		if Time.get_ticks_msec() / 1000.0 - _connect_watch > 14.0:
			_connect_watch = 0.0
			_poll_active = false
			failed.emit("COULD NOT CONNECT - TAP THE ROOM AGAIN")
		return
	if _join_at <= 0.0 or _conn != null or _client_due > 0.0:
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	if _got_ack and _ack_at > 0 and _join_tries < 5 \
			and Time.get_ticks_msec() - _ack_at > 3000:
		# The host said it heard us but the offer never landed: ask again at once
		# instead of sitting on ASKING THE HOST until the eighty-five second timeout.
		_ack_at = Time.get_ticks_msec()
		_join_tries += 1
		_join_at = now
		_dq("KR%d" % _join_tries)
		_drop_stale_knocks()
		_publish_raw("join|%s|%s" % [own_tag, join_password])
		return
	# Graduated knocks. The relay grants sixty publishes per five minutes per
	# public IP, and both phones sit behind the same one: hammering it every
	# five seconds spent the whole budget and starved the room adverts, which
	# is why rooms stopped showing up at all.
	var gap: float = [5.0, 9.0, 14.0, 22.0, 32.0][mini(_join_tries, 4)]
	if now < _post_block_at:
		# Refused by the relay: every extra knock today costs a message from a two
		# hundred and fifty per twelve hours budget, so wait instead of retrying.
		status.emit("RELAY LIMIT  ·  WAITING FOR THE WINDOW")
		return
	if _poll_active and now - _join_at > gap and _join_tries < 5:
		_join_tries += 1
		_join_at = now
		_dq("K%d" % _join_tries)
		status.emit("ASKING THE HOST  ·  TRY %d" % (_join_tries + 1))
		_publish_raw("join|%s|%s" % [own_tag, join_password])
	if _join_start > 0.0 and now - _join_start > 85.0:
		_join_at = 0.0
		_join_start = 0.0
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
	var kind: String = body.split("|")[0]
	_dq("Q" + kind.substr(0, 4))
	_outbox.append(body)


func _drop_stale_knocks() -> void:
	var keep: Array = []
	for m in _outbox:
		if not str(m).begins_with("join|"):
			keep.append(m)
	if keep.size() != _outbox.size():
		_outbox = keep


func _flush_outbox() -> void:
	if _outbox.is_empty() or _post == null:
		return
	if _post == null or _post.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		if _post != null and Time.get_ticks_msec() / 1000.0 - _post_issued_at > 7.0:
			# A publish that never came back used to block the whole outbox, so
			# acks and offers stopped going out while the room looked alive.
			_rebuild_post()
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	if now < _post_block_at or now - _post_at < 0.25:
		return
	_post_at = now
	var body: String = str(_outbox[0])
	_post_issued_at = now
	if _post.request(RELAY + "/" + _topic(), PackedStringArray(["Content-Type: text/plain"]), HTTPClient.METHOD_POST, body) == OK:
		_outbox.remove_at(0)
		_inflight = body
		if OS.has_environment("NET_DEBUG"):
			print("[net] posted %s" % body.substr(0, 24))


func _on_post_done(_result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	# A public relay answers 429 when it thinks we are too eager. Silently dropping
	# the offer there is what turned into "no answer yet", so put it back in line.
	_dq("P%d" % code)
	if code == 200 or code == 201 or code == 204:
		_post_ok_at = Time.get_ticks_msec() / 1000.0
		_refuse_n = 0
		_inflight = ""
		return
	if _inflight != "":
		_outbox.push_front(_inflight)
		_inflight = ""
	# This used to be written in milliseconds while the throttle compares
	# seconds, so a single refused publish silenced the room for good: no acks,
	# no offers, and guests knocked forever. Two phones on one wifi share a
	# public IP, so the relay refuses them often.
	_refuse_n = mini(_refuse_n + 1, 6)
	if _refuse_n >= 2:
		relay_switch("post %d" % code)
	var wait: float = minf(1.2 * float(_refuse_n), 9.0)
	for h in _headers:
		var kv: PackedStringArray = str(h).split(":", true, 1)
		if kv.size() == 2 and kv[0].strip_edges().to_lower() == "retry-after":
			var ra: float = float(kv[1].strip_edges())
			if ra > 0.0:
				wait = minf(maxf(wait, ra), 30.0)
	_post_block_at = Time.get_ticks_msec() / 1000.0 + wait
	if OS.has_environment("NET_DEBUG"):
		print("[net] post refused %d, back off %.1fs (%d in a row)" % [code, wait, _refuse_n])


func _tick_poll() -> void:
	if role == "host" and room_code != "" and not _poll_active:
		_poll_active = true
	if not _poll_active:
		return

	if role != "host" and int(Time.get_unix_time_from_system()) > _deadline:
		_poll_active = false
		failed.emit("ROOM %s NOT FOUND" % room_code)
		return
	if _poll == null:
		_rebuild_poll()
		return
	if _poll.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		# Stuck GET: tear the node down rather than waiting for an event that
		# will never arrive.
		if Time.get_ticks_msec() / 1000.0 - _poll_issued_at > 7.0:
			_rebuild_poll()
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	if now < _poll_at:
		return
	var ws_live: bool = _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN \
		and _ws_kind == "topic"
	# A host sitting alone used to read its own room every eight seconds, which
	# alone burns the relay's sixty-requests-per-five-minutes budget and starves
	# the advert that makes the room visible. Thirty seconds while the line is
	# open, ten while it is down: still inside the budget with a guest on the
	# same public IP, and the knock is answered by the push channel anyway.
	# The push channel can look OPEN and still deliver nothing (seen on phones in
	# CN: frames only arrive on the next poll). During a handshake the answer must
	# not wait half a minute for that, so poll fast until the link is up.
	var handshake: bool = (role != "host" and not joined_flag) or (role == "host" and _links.size() > 0)
	if handshake and _fast_polls < 8:
		_fast_polls += 1
		_poll_at = now + 2.0
	else:
		_poll_at = now + (30.0 if ws_live else 6.0)
	if OS.has_environment("NET_DEBUG"):
		print("[net] poll ask since=%d role=%s" % [_since, role])
	var url: String = RELAY + "/" + _topic() + "/json?poll=1&since=" + str(_since)
	_poll_issued_at = now
	var err: int = _poll.request(url, PackedStringArray(), HTTPClient.METHOD_GET)
	if OS.has_environment("NET_DEBUG") and err != OK:
		print("[net] poll request failed %d" % err)


func _on_poll_done(_result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_dq("G%d" % code)
	if code != 200:
		if code == 429:
			relay_switch("read 429")
		return
	_poll_ok_at = Time.get_ticks_msec() / 1000.0
	var text: String = body.get_string_from_utf8()
	for line in text.split("\n", false):
		var parsed: Variant = JSON.parse_string(line)
		if not parsed is Dictionary:
			continue
		var msg: Dictionary = parsed
		if str(msg.get("event", "")) != "message":
			continue
		if not _fresh_msg(msg):
			continue
		_since = maxi(_since, int(msg.get("time", _since)) + 1)
		_net_msg(str(msg.get("message", "")), int(msg.get("time", 0)))


func _fresh_msg(msg: Dictionary) -> bool:
	var id: String = str(msg.get("id", ""))
	if id == "":
		return true
	if _seen.has(id):
		return false
	_seen[id] = 1
	if _seen.size() > 240:
		var keys: Array = _seen.keys()
		for i in range(mini(80, keys.size())):
			_seen.erase(keys[i])
	return true


func _net_msg(payload: String, t: int = 0) -> void:
	var parts: PackedStringArray = payload.split("|")
	if parts.size() < 2:
		return
	var kind: String = parts[0]
	if dbg or OS.has_environment("NET_DEBUG"):
		print("[net] %s saw %s" % [role, payload.substr(0, 28)])
	if kind == "roster" and parts.size() >= 2:
		# The room census, so a survivor knows who may take the seat when the
		# host vanishes. Only the host sends it, so guests just record it.
		if role == "client":
			_roster.clear()
			for tagname in parts[1].split(",", false):
				if str(tagname) != "":
					_roster.append(str(tagname))
		return
	if kind == "handover" and parts.size() >= 3:
		# The successor opened a new room and told the old one where it is.
		if role == "client" and str(parts[2]) != own_tag:
			_takeover_join(parts[1])
		return
	if role == "host":
		if kind == "join":
			# A knock is proof there is a guest looking for us: renew the advert
			# so the room cannot age off the board under their nose.
			_ad_dirty = true
			var given: String = parts[2] if parts.size() >= 3 else ""
			if room_password != "" and given != room_password:
				_publish_raw("deny|" + parts[1])
				return
			_on_join(parts[1])
		elif kind == "answer" and parts.size() >= 3:
			_apply_answer(parts[1], _unpack(parts[2]))
		elif kind == "cand" and parts.size() >= 6 and parts[2] == "G":
			var l: Dictionary = _links.get(parts[1], {})
			var c = l.get("conn")
			if c != null:
				c.add_ice_candidate(parts[3], int(parts[4]), parts[5])
	elif role == "client" and parts[1] == own_tag:
		if kind == "offer" and parts.size() >= 4:
			_dq("OFF")
			_accept_offer(_unpack(parts[3]), int(parts[2]))
		elif kind == "cand" and parts.size() >= 6 and parts[2] == "H":
			if _conn != null and _remote_set:
				_conn.add_ice_candidate(parts[3], int(parts[4]), parts[5])
		elif kind == "ack":
			_got_ack = true
			_ack_at = Time.get_ticks_msec()
			_dq("ACK")
			status.emit("HOST ANSWERED  ·  NEGOTIATING...")
		elif kind == "leave" and parts.size() >= 2:
			# The guest went home on purpose: free its slot now, so it can walk
			# straight back in instead of waiting for the silence watchdog.
			for key in _links.keys():
				if str(key) == parts[1]:
					_drop_link(str(key))
			_ad_dirty = true
		elif kind == "busy":
			_join_at = 0.0
			failed.emit("HOST IS RELEASING A SLOT - TAP THE ROOM AGAIN")
		elif kind == "deny":
			_join_at = 0.0
			_poll_active = false
			failed.emit("WRONG ROOM CODE")
		elif kind == "full":
			_join_at = 0.0
			failed.emit("THIS ROOM IS FULL (4 PLAYERS)")


signal roll_state(id: int, pos: Vector3, quat: Quaternion, vel: Vector3, kind: String)


func send_roll(pos: Vector3, quat: Quaternion, vel: Vector3, kind: String) -> void:
	# Roll Run is a physics toy: the object is simulated where it was released and its
	# transform is broadcast, so the others watch the real roll instead of running a
	# private copy of the race on their own machine.
	if not joined_flag or role == "off":
		return
	rpc("_net_roll", local_id, pos, quat, vel, kind)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _net_roll(id: int, pos: Vector3, quat: Quaternion, vel: Vector3, kind: String) -> void:
	if multiplayer.is_server() and multiplayer.get_peers().size() > 1:
		rpc("_net_roll", id, pos, quat, vel, kind)
	if id == local_id:
		return
	roll_state.emit(id, pos, quat, vel, kind)


func _broadcast_peer_gone(id: int) -> void:
	# Star again: guest A has no wire to guest B, so it only learns that B left if
	# the host says so. Without this the departed guest stayed standing on every
	# other screen, frozen at its last packet.
	if id != HOST_ID and multiplayer.is_server() and multiplayer.get_peers().size() >= 1:
		rpc("_net_peer_gone", id)


@rpc("any_peer", "call_remote", "reliable")
func _net_peer_gone(id: int) -> void:
	if id == local_id:
		return
	_drop_puppet(id)
	_hp.erase(id)
	_peer_state_at.erase(id)
	_puppet_skin.erase(id)
	_puppet_aim.erase(id)
	_puppet_state.erase(id)
	status.emit("PLAYER %d LEFT" % id)


func _drop_link(tag: String) -> void:
	var l: Dictionary = _links.get(tag, {})
	if l.is_empty():
		return
	_links.erase(tag)
	var gone: int = int(l.get("id", 0))
	var conn = l.get("conn")
	if conn != null:
		conn.close()
	# Release the slot in the multi-peer too. Leaving it occupied burned one of the
	# four ids on every reconnect until no room was left and ICE never restarted.
	if _rtc != null:
		_rtc.remove_peer(int(l.get("id", 0)))
	if gone > 0:
		_broadcast_peer_gone(gone)
	_publish_roster()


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
	if on and _poll_active:
		# Reading the board must never take the signal line away from a session:
		# a lobby socket that opened mid-handshake swallowed the offer and the join
		# died on the doorstep.
		return
	if not on:
		_scanning = false
		if _ws_kind == "lobby":
			close_signal_line()
		_lobby_since = 0
		_rooms.clear()
		_rooms_visible = false
		return
	# One advert cycle is twenty-four seconds, so a ten second window refreshed into
	# an empty board whenever the scan landed between two adverts.
	_scanning = true
	_lobby_since = int(Time.get_unix_time_from_system()) - ROOM_TTL
	_lobby_at = 0.0
	# Walking into the lobby used to inherit whatever request the previous screen
	# left in flight, and an eight second cadence on top of that read as "the
	# board is empty for a while". Cancel it and read the board at once.
	if _lobby_get != null and _lobby_get.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		_lobby_get.cancel_request()
	_lobby_force = true
	# A tap on refresh (or walking into the lobby) is an event: read the board
	# now, over HTTP, whatever the socket thinks of itself. History is cached for
	# twelve hours by the relay, so one read always returns every live room.
	_lobby_force = true
	open_signal_line("lobby")


func _tick_lobby(delta: float) -> void:
	if _reack_at > 0 and Time.get_ticks_msec() >= _reack_at:
		_reack_at = 0
		if _reack_tag != "" and role == "host":
			_publish_raw("ack|%s" % _reack_tag)
		_reack_tag = ""
	# Hosts advertise their open room; guests read the same public board. The relay
	# is a public web service, so this works over any network, not only one Wi-Fi.
	if _lbye != "" and Time.get_ticks_msec() >= _lbye_at:
		# Send the withdrawal on its own request object: the session outbox may be
		# torn down by reset() at this very moment, and a bye that never leaves
		# leaves a room on the board that nobody can join.
		if _adpost.get_http_client_status() == HTTPClient.STATUS_DISCONNECTED:
			_dq("BYE")
			_adpost.request(RELAY + "/" + LOBBY_TOPIC, PackedStringArray(["Content-Type: text/plain"]), HTTPClient.METHOD_POST, "bye|" + _lbye)
			_lbye_tries += 1
			if _lbye_tries >= 3:
				_lbye = ""
			else:
				_lbye_at = Time.get_ticks_msec() + 2500.0
	if _lpost != null and _lpost.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		if Time.get_ticks_msec() / 1000.0 - _lpost_issued_at > 7.0:
			_rebuild_lpost()
	if role == "host" and room_code != "":
		# The advert is an event, not a heartbeat: posted when the room opens, again
		# only when the player count changes, and withdrawn with bye on the way out.
		# The board keeps it for ROOM_TTL, so nobody has to repeat it on a clock.
		if _ad_dirty:
			_ad_dirty = false
			_heart_at = 0.0
		_heart_at -= delta
		if _heart_at <= 0.0:
			# The relay allows sixty publishes per five minutes per public IP and
			# both phones share one, so the advert is a lease, not a drumbeat.
			# Twenty-four seconds: a room shows up on the other phone's board within
			# one advert, and two phones behind one IP still fit the relay budget.
			# The board entry expires, so the room has to renew its lease or a
			# room created five minutes ago becomes invisible. One advert covers
			# every phone that reads the board, and three per five minutes is
			# nothing like the old twelve-second scan.
			_heart_at = 20.0
			var body: String = "room|%s|%s|%d|%d" % [room_code, mode_id, player_count(), 1 if room_password != "" else 0]
			# The board post has its own request object, so it does not have to wait
			# for the room outbox: gating it on that meant a host stopped advertising
			# itself the moment it was busy negotiating.
			if _adpost.get_http_client_status() == HTTPClient.STATUS_DISCONNECTED:
				_adpost.request(RELAY + "/" + LOBBY_TOPIC, PackedStringArray(["Content-Type: text/plain"]), HTTPClient.METHOD_POST, body)
	if _lobby_since == 0 or not _scanning:
		return
	if role != "host":
		var now_s: int = int(Time.get_unix_time_from_system())
		var dead: Array = []
		for k in _rooms.keys():
			if now_s - int(_rooms[k].get("t", 0)) > ROOM_TTL:
				dead.append(k)
		if dead.size() > 0:
			for k in dead:
				_rooms.erase(k)
			_publish_rooms()
	if _lobby_get == null or _lobby_get.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		if _lobby_get != null and Time.get_ticks_msec() / 1000.0 - _lget_issued_at > 7.0:
			_lobby_get.cancel_request()
			_lobby_get.queue_free()
			_lobby_get = HTTPRequest.new()
			_lobby_get.timeout = 12.0
			_lobby_get.request_completed.connect(_on_lobby_done)
			add_child(_lobby_get)
			_lobby_at = 0.0
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	if now < _lobby_at:
		return
	var lob_ws: bool = _ws != null and _ws_kind == "lobby" and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN
	if _lobby_force:
		_lobby_force = false
		_lobby_at = now + 8.0
	else:
		# Trusting the push socket with "never poll again" left the board frozen
		# whenever the socket looked open but delivered nothing, which is exactly
		# what happens on phones here. Keep a slow read underneath it instead.
		_lobby_at = now + (12.0 if lob_ws else 8.0)
	_lget_issued_at = now
	_lobby_get.request(RELAY + "/" + LOBBY_TOPIC + "/json?poll=1&since=" + str(_lobby_since), PackedStringArray(), HTTPClient.METHOD_GET)


func _on_lobby_done(_result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if code != 200:
		_dq("BHTTP%d" % code)
		return
	var seen: int = 0
	for line in body.get_string_from_utf8().split("\n", false):
		var parsed: Variant = JSON.parse_string(line)
		if not parsed is Dictionary:
			continue
		var msg: Dictionary = parsed
		if str(msg.get("event", "")) != "message":
			continue
		if not _fresh_msg(msg):
			continue
		_lobby_since = maxi(_lobby_since, int(msg.get("time", _lobby_since)) + 1)
		_lobby_msg(str(msg.get("message", "")), int(msg.get("time", 0)))
		seen += 1
	_dq("B%d" % seen)


var _ad_fail_n: int = 0


func _on_ad_done(_result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	# The advert is the only thing that makes a room visible, so its result is
	# written where the player can read it: AD200 means listed, AD429 means the
	# relay refused the public IP and nobody can see the room.
	_dq("AD%d" % code)
	if code >= 200 and code < 300:
		_ad_fail_n = 0
		return
	_ad_fail_n = mini(_ad_fail_n + 1, 5)
	if _ad_fail_n >= 2:
		relay_switch("board %d" % code)
	var wait: Array = [5.0, 15.0, 45.0, 120.0, 300.0]
	_heart_at = minf(_heart_at, float(wait[_ad_fail_n - 1]))


func _on_lpost_done(_result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	_dq("P%d" % code)
	if code == 200 or code == 201 or code == 204:
		_ad_fail_n = 0
		return
	_ad_fail_n = mini(_ad_fail_n + 1, 5)
	if OS.has_environment("NET_DEBUG"):
		print("[net] board post refused %d (%d in a row)" % [code, _ad_fail_n])
	# Try again soon, with backoff: a dropped ad means the room is invisible
	# while it still accepts players.
	_heart_at = minf(_heart_at, minf(1.0 * float(_ad_fail_n), 5.0))


func _lobby_msg(payload: String, t: int) -> void:
	if t <= 0:
		t = int(Time.get_unix_time_from_system())
	var now: int = int(Time.get_unix_time_from_system())
	var parts: PackedStringArray = payload.split("|")
	if parts.size() < 2:
		return
	if parts[0] == "bye" or parts[0] == "dead":
		_rooms.erase(parts[1])
		_publish_rooms()
		# If someone declared our own room dead, we are very much alive: put the
		# advert back at once instead of waiting out the next lease.
		if role == "host" and parts[1] == room_code:
			_ad_dirty = true
		return
	if parts[0] != "room" or parts.size() < 3:
		return
	if now - t > ROOM_TTL:
		return
	if parts[1] == room_code:
		return
	_rooms[parts[1]] = {
		"code": parts[1],
		"mode": parts[2],
		"count": int(parts[3]) if parts.size() >= 4 else 2,
		"locked": parts.size() >= 5 and parts[4] == "1",
		"t": t,
	}
	_publish_rooms()


var _lobby_tick_at: float = 0.0
var _rooms_sig: String = ""


func _tick_lobby_ui() -> void:
	# Expiry used to run only when a new board message arrived, so once a host
	# vanished nothing ever removed it: the list showed dead rooms, and tapping
	# one dropped you into a room whose host no longer existed.
	var now: float = Time.get_ticks_msec() / 1000.0
	if now < _lobby_tick_at:
		return
	_lobby_tick_at = now + 1.0
	_publish_rooms()


func _publish_rooms() -> void:
	# Expire whatever stopped advertising, so a host that walked away or lost
	# signal does not leave a dead entry sitting in the list.
	var now: int = int(Time.get_unix_time_from_system())
	var alive: Dictionary = {}
	for k in _rooms.keys():
		var r: Dictionary = _rooms[k]
		if now - int(r.get("t", 0)) > ROOM_TTL:
			continue
		if int(r.get("count", 2)) >= MAX_PLAYERS:
			continue
		alive[k] = {"code": r["code"], "mode": r["mode"], "count": r["count"],
			"locked": r["locked"], "t": int(r.get("t", 0))}
	var sig: String = ""
	for k in alive.keys():
		sig += str(alive[k]["code"]) + str(alive[k]["count"]) + ("L" if alive[k]["locked"] else "o") + ";"
	_rooms = alive
	_rooms_visible = alive.size() > 0
	# Rebuild the buttons only when the set actually changed, so a tap is never
	# pulled out from under a finger by a one-second redraw.
	if sig != _rooms_sig:
		_rooms_sig = sig
		rooms_found.emit(alive.values())


var _rooms_visible: bool = false
var _scanning: bool = false
var _rooms: Dictionary = {}      # code -> {code, mode, count, locked, t}
var _ws: WebSocketPeer = null    # live signal line (wss), replaces slow polling
var _ws_kind: String = ""
var _fast_polls: int = 0         # quick-poll budget spent on this handshake
var migrate_note: String = ""   # dev HUD: what host hand-over is doing right now
var _roster: Array = []          # guest: tags the host said are in the room
var _await_handover: bool = false
var _handover_deadline: float = 0.0
var _ws_retry_at: float = 0.0
var _ws_tries: int = 0
var _ws_issued_at: float = 0.0
var _ws_open_logged: bool = false
var _ws_last_at: int = 0          # last message seen on the signal line
var _ws_msgs: int = 0             # messages this socket delivered
var _seen: Dictionary = {}        # msg id -> 1, stops a retried frame being handled twice
var _lbye: String = ""           # room code we still have to withdraw
var _lbye_tries: int = 0
var _prune_at: float = 0.0
var _lbye_at: float = 0.0
var _lpost_issued_at: float = 0.0
var _lget_issued_at: float = 0.0


# ---------------------------------------------------------------- connections

func _wire_peer_signals() -> void:
	if not multiplayer.peer_connected.is_connected(_on_peer_connected):
		multiplayer.peer_connected.connect(_on_peer_connected)
	if not multiplayer.peer_disconnected.is_connected(_on_peer_disconnected):
		multiplayer.peer_disconnected.connect(_on_peer_disconnected)


func _on_peer_connected(id: int) -> void:
	_heart_at = 0.0
	_ad_dirty = true
	_web_title("ROOM %s P%d  +%d" % [room_code, player_count(), id])
	# Only a guest may stop listening. Turning the poll off on the host meant that
	# after the first friend connected, the room was reachable through the live
	# socket alone - and when that socket went quiet the host went deaf, which is
	# exactly the "asking the host, forever" case.
	if role == "client":
		_poll_active = false
	_connect_watch = 0.0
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
	_heart_at = 0.0
	_ad_dirty = true
	_web_title("ROOM %s P%d  -%d" % [room_code, player_count(), id])
	_peer_slot.erase(id)
	_drop_puppet(id)
	if role == "host":
		for tag in _links.keys():
			if int(_links[tag].get("id", 0)) == id:
				_drop_link(tag)
				break
		if _rtc != null:
			_rtc.remove_peer(id)
	if role == "client" and id == 1 and joined_flag:
		_host_gone()
		return
	if joined_flag:
		status.emit("PLAYER %d LEFT" % id)


var _rejoin_left: int = 3


func _successor_tag() -> String:
	# Deterministic election: the smallest tag in the census takes the seat, so
	# two survivors never race for it.
	var best: String = ""
	for t in _roster:
		if best == "" or str(t) < best:
			best = str(t)
	return best


func _publish_roster() -> void:
	if role != "host" or room_code == "":
		return
	var tags: Array[String] = []
	for t in _links.keys():
		tags.append(str(t))
	tags.sort()
	if tags.is_empty():
		return
	_publish_raw("roster|" + ",".join(tags))


func _post_topic(topic: String, body: String) -> void:
	if _adpost == null or _adpost.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return
	_adpost.request(RELAY + "/" + topic, PackedStringArray(["Content-Type: text/plain"]), HTTPClient.METHOD_POST, body)


func _migrate_now() -> void:
	var succ: String = _successor_tag()
	if succ == own_tag:
		_become_host()
		return
	# Someone else takes the seat: keep listening on the old room for its
	# hand-over note instead of walking back into a dead room.
	_await_handover = true
	_handover_deadline = Time.get_ticks_msec() / 1000.0 + 15.0
	_poll_active = true
	_deadline = int(Time.get_unix_time_from_system()) + 60
	_host_gone_flag = true
	migrate_note = "MIGRATE host left · %dp · waiting new host" % _roster.size()
	print("[migrate] waiting, roster=%s succ=%s" % [str(_roster), succ])
	status.emit("HOST LEFT  ·  TAKING OVER...")


func _become_host() -> void:
	var old_code: String = room_code
	var old_tag: String = own_tag
	var old_pw: String = join_password
	var old_mode: String = mode_id
	var n: int = _roster.size()
	_await_handover = false
	_host_gone_flag = true
	start_host(old_mode, old_pw)
	if room_code == "":
		return
	_post_topic("tps2p-" + old_code.to_lower(), "handover|%s|%s" % [room_code, old_tag])
	_roster.clear()
	migrate_note = "MIGRATE host left · %dp · you are host" % maxi(2, n)
	print("[migrate] became host room=%s old=%s" % [room_code, old_code])
	status.emit("YOU ARE THE HOST NOW  ·  ROOM %s" % room_code)


func _takeover_join(code: String) -> void:
	# A fresh room, so the census from the dead one is dropped with it.
	_await_handover = false
	_roster.clear()
	migrate_note = "MIGRATE joining new host %s" % code
	print("[migrate] following handover to %s" % code)
	status.emit("HOST CHANGED  ·  JOINING %s" % code)
	start_join(code, "")


func _host_gone() -> void:
	# A WebRTC channel that drops mid-match used to end the session: the guest went
	# solo while the host was still playing. The room code is still known, so try to
	# walk back into the same room first and only fall back to solo when that fails
	# three times.
	if _host_gone_flag:
		return
	if role == "client" and _roster.size() >= 1 and not _await_handover:
		_migrate_now()
		return
	var code: String = room_code
	var pw: String = join_password
	if code.length() >= 6 and _rejoin_left > 0 and role == "client":
		_rejoin_left -= 1
		status.emit("LINK DROPPED  ·  REJOINING %s (%d)" % [code, _rejoin_left])
		start_join(code, pw)
		return
	reset()
	_host_gone_flag = true
	local_id = 1
	joined_flag = false
	_retarget_local_id()
	solo_note = "HOST LEFT  ·  PLAYING SOLO"
	solo_note_at = Time.get_ticks_msec()
	status.emit(solo_note)
	_dq(solo_note)


@rpc("authority", "call_remote", "reliable")
func _net_mode(mode: String, slot: int = 0) -> void:
	local_id = int(multiplayer.get_unique_id())
	my_slot = slot
	mode_id = mode
	joined_flag = true
	_rejoin_left = 3
	# The scene is usually built before this packet lands, so the body was created
	# with the id the peer had at that moment - for a guest that is still 1. Left
	# alone, the controller never owns it: no camera and no touch controls, while
	# the host happily sees the puppet walking around. Hand the body over now.
	if _local_player == null or not is_instance_valid(_local_player):
		_local_player = _find_local_player()
	_retarget_local_id()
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
	# No bar on our own body: it sits in the exact spot the camera hangs off, so it
	# filled the middle of the screen with a yellow stripe. Own health is on the readout.
	# The body may have been built before this peer's id was known, so claim it now.
	if player != null and is_instance_valid(player):
		if int(player.get("player_id")) != local_id:
			player.set("player_id", local_id)
		var ctl: Node = player.get_node_or_null("InputSynchronizer")
		if ctl != null and ctl.has_method("_claim_if_mine"):
			ctl.call_deferred("_claim_if_mine")
	_strip_sync()


func is_local_body(node: Node) -> bool:
	return node != null and _local_player == node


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
	rpc("_net_state", local_id, _local_player.global_position, yaw, speed, on_floor, _local_player.velocity.y, _skin_id(), _local_aiming(), _local_aim_pitch())


func _model_yaw(body: Node3D) -> float:
	var model: Node3D = body.get_node_or_null("PlayerModel")
	if model == null:
		return body.rotation.y
	var b: Basis = model.global_transform.basis
	return atan2(b.z.x, b.z.z)


func signal_state() -> String:
	# Readable in a phone screenshot: the pipe carrying the handshake, and on the
	# side that is stuck at "connecting" also the ICE state and how many candidates
	# each peer produced - the pair of numbers that says whether the offer even
	# carried a reachable address.
	var rtc: String = ""
	if role == "host" and _links.size() > 0:
		var l: Dictionary = _links.values()[0]
		var c: Variant = l.get("conn")
		if c is WebRTCPeerConnection:
			rtc = " h%d/c%d" % [int((c as WebRTCPeerConnection).get_connection_state()), (l.get("cands", []) as Array).size()]
	elif role == "client" and _conn != null:
		rtc = " g%d/c%d" % [int(_conn.get_connection_state()), _cands.size()]
	var rel: String = "R%d" % (relay_i + 1)
	if _ws == null:
		return "HTTP" + rel + rtc
	var st: int = _ws.get_ready_state()
	if st == WebSocketPeer.STATE_OPEN:
		return "LIVE" + rel + rtc
	if st == WebSocketPeer.STATE_CONNECTING:
		return "CONN" + rel + rtc
	return "RETRY" + rel


func _pose_aim(body: Node3D, id: int, aim: bool, pitch: float) -> void:
	# A puppet never runs its own controller, so the raise is replayed from the state
	# packet: same pitch value the shooter's own tree is using, same state machine
	# branch, so both screens show one pose instead of two different guesses.
	var tree: AnimationTree = body.get_node_or_null("AnimationTree") as AnimationTree
	if tree == null:
		return
	var val: float = clampf(pitch, -1.0, 1.0) if aim else 0.0
	var stamp: String = ("a%.2f" % val) if aim else "idle"
	if str(_puppet_aim.get(id, "")) == stamp:
		return
	_puppet_aim[id] = stamp
	tree.set("parameters/aim/add_amount", val)
	tree.set("parameters/state/transition_request", "strafe" if aim else "walk")


func send_damage(target: int, amount: int, by: int) -> void:
	_apply_damage(target, amount, by)
	if joined_flag:
		rpc("_net_damage", target, amount, by)


@rpc("any_peer", "call_remote", "reliable")
func _net_damage(target: int, amount: int, by: int) -> void:
	if multiplayer.is_server() and multiplayer.get_peers().size() > 1:
		rpc("_net_damage", target, amount, by)
	_apply_damage(target, amount, by)


func _apply_damage(target: int, amount: int, by: int) -> void:
	var left: int = int(_hp.get(target, HP_MAX)) - amount
	boot("hit%d=%d" % [target, maxi(0, left)])
	_hp[target] = maxi(0, left)
	_paint_bar(target)
	if left <= 0:
		_respawn(target, by)


func _find_body(id: int) -> Node3D:
	if _local_player != null and is_instance_valid(_local_player) and int(_local_player.get("player_id")) == id:
		return _local_player
	if _puppets.has(id) and is_instance_valid(_puppets[id]):
		return _puppets[id]
	if _stage != null and is_instance_valid(_stage):
		var holder: Node = _stage.get_node_or_null("SpawnedNodes")
		if holder != null:
			return holder.get_node_or_null(str(id)) as Node3D
	return null


func _respawn(target: int, by: int) -> void:
	var body: Node3D = _find_body(target)
	_hp[target] = HP_MAX
	if body == null:
		return
	var marks: Array = []
	if _stage != null and is_instance_valid(_stage):
		var holder: Node = _stage.get_node_or_null("PlayerSpawnpoints")
		if holder != null:
			marks = holder.get_children()
	var slot: int = target - 1
	if target == int(local_id) and int(my_slot) > 0:
		slot = int(my_slot)
	if slot >= 0 and slot < marks.size():
		body.global_position = (marks[slot] as Marker3D).global_position
	body.set("velocity", Vector3.ZERO)
	_paint_bar(target)
	status.emit("PLAYER %d RESPAWNED" % target)


func _attach_bar(body: Node3D, id: int) -> void:
	if body == null or not is_instance_valid(body) or body.has_node("HpBar"):
		return
	var bar: MeshInstance3D = MeshInstance3D.new()
	bar.name = "HpBar"
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(0.9, 0.075)
	bar.mesh = quad
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.no_depth_test = true
	mat.albedo_color = Color(0.35, 1.0, 0.45, 0.9)
	bar.material_override = mat
	bar.position = Vector3(0.0, 2.35, 0.0)
	bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(bar)
	if not _hp.has(id):
		_hp[id] = HP_MAX
	_paint_bar(id)


func _paint_bar(id: int) -> void:
	var body: Node3D = _find_body(id)
	if body == null:
		return
	var bar: Node = body.get_node_or_null("HpBar")
	if bar == null:
		return
	var frac: float = float(_hp.get(id, HP_MAX)) / float(HP_MAX)
	# Nothing to show until something is lost: a full bar above every robot just
	# clutters the view.
	(bar as Node).visible = frac < 0.999
	(bar as Node3D).scale = Vector3(maxf(0.02, frac), 1.0, 1.0)
	var mat: StandardMaterial3D = (bar as MeshInstance3D).material_override as StandardMaterial3D
	if mat != null:
		if frac > 0.6:
			mat.albedo_color = Color(0.35, 1.0, 0.45, 0.9)
		elif frac > 0.3:
			mat.albedo_color = Color(1.0, 0.85, 0.3, 0.9)
		else:
			mat.albedo_color = Color(1.0, 0.3, 0.25, 0.9)


func _local_aim_pitch() -> float:
	# The stock tree does not blend an "aim on/off" pose: `aim/add_amount` is the
	# camera's pitch, -1 pointing up and +1 pointing down. Sending a bare 1 put the
	# arm at full droop, which is why the raise looked like it landed somewhere else.
	if _local_player == null or not is_instance_valid(_local_player):
		return 0.0
	var ctl: Node = _local_player.get_node_or_null("InputSynchronizer")
	if ctl == null or not bool(ctl.get("aiming")):
		return 0.0
	if ctl.has_method("get_aim_rotation"):
		return float(ctl.call("get_aim_rotation"))
	return 0.0


func _local_aiming() -> bool:
	if _local_player == null or not is_instance_valid(_local_player):
		return false
	var ctl: Node = _local_player.get_node_or_null("InputSynchronizer")
	return bool(ctl.get("aiming")) if ctl != null else false


func _skin_id() -> String:
	return Skins.current


func _physics_process(delta: float) -> void:
	_process_state(delta)
	_sync_props(delta)
	_tick_puppets(delta)


var _puppet_last: Dictionary = {}


func _tick_puppets(delta: float) -> void:
	# Belt and braces for the notification path: if a guest's packets stop arriving
	# for a while (host crashed the link, relay ate the farewell), the body is
	# removed here too instead of becoming furniture.
	if role == "client":
		var now: int = Time.get_ticks_msec()
		for id in _puppet_last.keys():
			if int(id) == HOST_ID:
				continue
			if now - int(_puppet_last[id]) > 20000 and _puppets.has(int(id)):
				_drop_puppet(int(id))
				_hp.erase(int(id))
				_puppet_skin.erase(int(id))
				_puppet_aim.erase(int(id))
				_puppet_state.erase(int(id))
				_puppet_last.erase(id)
				status.emit("PLAYER %d LOST" % int(id))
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
func _net_state(id: int, pos: Vector3, yaw: float, speed: float, on_floor: bool, vy: float, skin: String, aim: bool = false, pitch: float = 0.0) -> void:
	_peer_seen_at = Time.get_ticks_msec()
	_peer_state_at[id] = _peer_seen_at
	# Star, not mesh: every guest is only wired to the host. Without this hop the
	# host saw three bodies while guest A and guest B never saw each other at all.
	if id != local_id and multiplayer.is_server() and multiplayer.get_peers().size() > 1:
		rpc("_net_state", id, pos, yaw, speed, on_floor, vy, skin, aim, pitch)
	if id == local_id:
		return
	var body: Node3D = _ensure_puppet(id)
	if body == null:
		return
	_puppet_state[id] = {"pos": pos, "yaw": yaw, "speed": speed, "floor": on_floor, "vy": vy, "skin": skin, "aim": aim}
	_puppet_last[id] = Time.get_ticks_msec()
	if body.global_position.distance_to(pos) > 4.0:
		body.global_position = pos
	if _puppet_skin.get(id, "") != skin:
		_puppet_skin[id] = skin
		Skins.apply(body, skin, false)
		if skin.begins_with("pet_") and not Skins.has_skin(skin):
			# The animals live in the store pack, not in this build. Without asking
			# for it, a host that never opened the picker drew everyone as the
			# default robot while the guest walked around as a dog.
			_ensure_skin_pack()
	_pose_aim(body, id, aim, pitch)
	_attach_bar(body, id)


var _skin_pack_asked: bool = false


func _ensure_skin_pack() -> void:
	if _skin_pack_asked:
		return
	_skin_pack_asked = true
	if StorePack.has_pack():
		return
	status.emit("FETCHING SKIN PACK")
	StorePack.ensure(func() -> void:
		for pid in _puppet_skin.keys():
			var b: Node3D = _find_body(int(pid))
			if b != null:
				Skins.apply(b, str(_puppet_skin[pid]), false)
		status.emit("SKIN PACK READY")
	)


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
	_stage.add_child(body)
	_puppets[id] = body
	return body


const GHOST_DROP: Array = ["BulletCache", "SoundEffects", "CameraBase", "FireCooldown"]


func _strip_ghost(node: Node) -> void:
	# A puppet only needs the body and its animation tree. Anything that reacts on
	# its own - the pooled round in BulletCache, muzzle bursts, audio, timers, the
	# player camera - would fire once the moment the ghost enters the tree. That is
	# where the stray explosion hanging in the sky came from: BulletCache ran its
	# own _ready at the world origin.
	var doomed: Array = []
	for child in node.get_children():
		if child is MultiplayerSynchronizer or child is Control or child is CanvasLayer:
			doomed.append(child)
			continue
		if child is GPUParticles3D or child is CPUParticles3D:
			doomed.append(child)
			continue
		if child is AudioStreamPlayer or child is AudioStreamPlayer3D:
			doomed.append(child)
			continue
		if GHOST_DROP.has(str(child.name)):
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

func note_prop_added(node: Node3D, kind: String) -> void:
	# Dragged-in props are created at runtime, so they had no net_id and never
	# travelled: the other player kept seeing an empty spot.
	if _remote_spawn or not joined_flag or _stage == null or node == null:
		return
	if not is_instance_valid(node):
		return
	_prop_next += 1
	var nid: int = 100000 + local_id * 1000 + _prop_next
	node.set_meta(&"net_id", nid)
	_prop_cache[nid] = node.global_transform
	rpc("_net_prop_add", kind, node.global_transform, nid)


func note_prop_removed(node: Node3D) -> void:
	if not joined_flag or node == null or not is_instance_valid(node):
		return
	if not node.has_meta(&"net_id"):
		return
	var nid: int = int(node.get_meta(&"net_id"))
	_prop_cache.erase(nid)
	rpc("_net_prop_remove", nid)


@rpc("any_peer", "call_remote", "reliable")
func _net_prop_add(kind: String, xf: Transform3D, nid: int) -> void:
	var stage: Node = _stage
	if stage == null or not is_instance_valid(stage) or not stage.has_method("spawn_item"):
		return
	_remote_spawn = true
	var made: Node3D = stage.call("spawn_item", kind, xf.origin)
	_remote_spawn = false
	if made == null or not is_instance_valid(made):
		return
	made.set_meta(&"net_id", nid)
	made.global_transform = xf
	_prop_cache[nid] = xf


@rpc("any_peer", "call_remote", "reliable")
func _net_prop_remove(nid: int) -> void:
	_prop_cache.erase(nid)
	for node in get_tree().get_nodes_in_group(&"editor_prop"):
		if node.has_meta(&"net_id") and int(node.get_meta(&"net_id")) == nid:
			node.queue_free()
			return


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


@rpc("any_peer", "call_remote", "unreliable")
func _net_ping() -> void:
	var from: int = multiplayer.get_remote_sender_id()
	if from > 0:
		rpc_id(from, "_net_pong")


@rpc("any_peer", "call_remote", "unreliable")
func _net_pong() -> void:
	_peer_seen_at = Time.get_ticks_msec()


# --------------------------------------------------------------- shot tracers

func send_impact(pos: Vector3) -> void:
	if not joined_flag:
		return
	rpc("_net_impact", pos)


@rpc("any_peer", "call_remote", "reliable")
func _net_impact(pos: Vector3) -> void:
	if multiplayer.is_server() and multiplayer.get_peers().size() > 1:
		rpc("_net_impact", pos)
	if not joined_flag:
		return
	_spawn_impact_visual(pos)


const BULLET_SCENE_PATH: String = "res://player/bullet/bullet.tscn"
var _impact_pool: Array = []


func _spawn_impact_visual(pos: Vector3) -> void:
	# The far side used to get a stand-in burst, which never matched the shot the
	# player just fired. This replays the round's own explosion instead - same mesh,
	# same emitters, same light - so both peers see the identical impact.
	var host: Node = _stage if (_stage != null and is_instance_valid(_stage)) else get_tree().current_scene
	if host == null:
		return
	var side: Node3D = null
	for candidate in _impact_pool:
		if is_instance_valid(candidate) and candidate.get_parent() == null:
			side = candidate
			break
	if side == null:
		var packed: PackedScene = load(BULLET_SCENE_PATH) as PackedScene
		if packed == null:
			return
		side = packed.instantiate() as Node3D
		_impact_pool.append(side)
		if _impact_pool.size() > 5:
			var old: Variant = _impact_pool.pop_front()
			if old != null and is_instance_valid(old) and (old as Node).get_parent() != null:
				(old as Node).queue_free()
	side.global_position = pos
	host.add_child(side)
	side.set("hit", true)
	side.set("fx_mode", true)
	side.set("shooter_id", -1)
	var shape: Node = side.get_node_or_null("CollisionShape3D")
	if shape != null:
		(shape as CollisionShape3D).disabled = true
	side.set_physics_process(false)
	if side.has_method("explode"):
		side.call("explode")
	get_tree().create_timer(1.6).timeout.connect(func() -> void:
		if is_instance_valid(side) and side.get_parent() != null:
			side.get_parent().remove_child(side)
	)


func _spawn_impact_placeholder(pos: Vector3) -> void:
	# The round's own blast only exists on the peer that fired it, so the other side
	# saw shots that did nothing. A short burst at the hit point is cheap enough to
	# build at runtime and dies on its own.
	var host: Node = _stage if (_stage != null and is_instance_valid(_stage)) else get_tree().current_scene
	if host == null:
		return
	var node: MeshInstance3D = MeshInstance3D.new()
	var shape: SphereMesh = SphereMesh.new()
	shape.radius = 0.32
	shape.height = 0.64
	shape.radial_segments = 8
	shape.rings = 4
	node.mesh = shape
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(1.0, 0.88, 0.66, 0.85)
	node.material_override = mat
	node.position = pos
	host.add_child(node)
	var light: OmniLight3D = OmniLight3D.new()
	light.light_energy = 2.4
	light.omni_range = 6.0
	light.shadow_enabled = false
	light.light_color = Color(1.0, 0.82, 0.5)
	node.add_child(light)
	var tw: Tween = create_tween()
	tw.set_parallel(true)
	tw.tween_property(node, "scale", Vector3(3.2, 3.2, 3.2), 0.24)
	tw.tween_property(mat, "albedo_color", Color(1.0, 0.6, 0.2, 0.0), 0.24)
	tw.tween_property(light, "light_energy", 0.0, 0.24)
	tw.chain().tween_callback(node.queue_free)


func send_shot(origin: Vector3, dir: Vector3) -> void:
	if not joined_flag:
		return
	rpc("_net_shot", local_id, origin, dir)


@rpc("any_peer", "call_remote", "reliable")
func _net_shot(id: int, origin: Vector3, dir: Vector3) -> void:
	if multiplayer.is_server() and multiplayer.get_peers().size() > 1:
		rpc("_net_shot", id, origin, dir)
	if id == local_id or not joined_flag:
		return
	if _stage == null or not is_instance_valid(_stage):
		return
	_spawn_ghost(origin, dir)
	# The arm kick is local state, so the other side saw a shot with no recoil.
	var body: Node = _stage.get_node_or_null(str(id)) if (_stage != null and is_instance_valid(_stage)) else null
	if body != null:
		var ctl: Node = body.get_node_or_null("InputSynchronizer")
		if ctl != null and ctl.has_method("kick_recoil"):
			ctl.call("kick_recoil")
	# The shooter's own recoil is local; the other side only saw a tracer and a
	# static gun arm. Kick the same arm on this peer.
	var shooter: Node = _stage.get_node_or_null(str(id)) if (_stage != null and is_instance_valid(_stage)) else null
	if shooter != null:
		var ctl: Node = shooter.get_node_or_null("InputSynchronizer")
		if ctl != null and ctl.has_method("kick_recoil"):
			ctl.call("kick_recoil")


func _spawn_ghost(origin: Vector3, dir: Vector3) -> void:
	# The bullet only simulates on the server, so a remote round froze at the muzzle
	# and nothing visibly travelled - which read as "shots are not synchronised".
	# Draw the tracer here instead: a stretched glow that fades in a third of a
	# second, no physics and no particles, so it cannot end up invisible.
	var n: Vector3 = dir.normalized() if dir.length() > 0.001 else Vector3(0.0, 0.0, -1.0)
	if _stage == null or not is_instance_valid(_stage):
		return
	var beam: MeshInstance3D = MeshInstance3D.new()
	var mesh: CylinderMesh = CylinderMesh.new()
	mesh.top_radius = 0.010
	mesh.bottom_radius = 0.010
	mesh.height = 7.0
	mesh.radial_segments = 4
	mesh.rings = 1
	beam.mesh = mesh
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.albedo_color = Color(1.0, 0.88, 0.5, 0.95)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	beam.material_override = mat
	_stage.add_child(beam)
	beam.global_transform = Transform3D(Basis(Quaternion(Vector3.UP, n)), origin + n * 3.5)
	_ghosts.append({"node": beam, "dir": n, "t": 0.0, "life": 0.30})


func _tick_ghosts(delta: float) -> void:
	for i in range(_ghosts.size() - 1, -1, -1):
		var g: Dictionary = _ghosts[i]
		var node: Node3D = g["node"]
		if not is_instance_valid(node):
			_ghosts.remove_at(i)
			continue
		g["t"] = float(g["t"]) + delta
		var life: float = float(g.get("life", 4.0))
		if float(g["t"]) > life:
			node.queue_free()
			_ghosts.remove_at(i)
			continue
		if node is MeshInstance3D:
			var mat: StandardMaterial3D = (node as MeshInstance3D).material_override as StandardMaterial3D
			if mat != null:
				mat.albedo_color.a = 0.95 * clampf(1.0 - float(g["t"]) / maxf(life, 0.01), 0.0, 1.0)
		else:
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


# --- 临时自测：web 下 ?auto=host / ?auto=join&code=XXXXXX&cycle=N ---
func _autotest() -> void:
	if not OS.has_feature("web"):
		return
	var q: String = str(JavaScriptBridge.eval("window.location.search", true))
	if not "auto=" in q:
		return
	dbg = true
	await get_tree().create_timer(2.0).timeout
	if "auto=host" in q:
		start_host("demo-scene-2", "")
		await get_tree().create_timer(0.5).timeout
		print("AUTOCODE ", room_code)
		for i in 10:
			await get_tree().create_timer(2.0).timeout
			print("AUTOHOST ", room_code, " ", signal_state(), " n=", player_count())
	elif "auto=join" in q:
		var code: String = ""
		var ci: int = q.find("code=")
		if ci >= 0:
			code = q.substr(ci + 5, 6)
		var cyc: int = 1
		var yi: int = q.find("cycle=")
		if yi >= 0:
			cyc = int(q.substr(yi + 6, 1))
		for n in range(maxi(cyc, 1)):
			print("AUTOJOIN ", n, " code=", code)
			start_join(code, "", "demo-scene-2")
			for t in 22:
				await get_tree().create_timer(1.0).timeout
				print("AUTOSTATE ", n, " ", signal_state(), " joined=", joined_flag)
			print("AUTOLEAVE ", n)
			reset()
			await get_tree().create_timer(6.0).timeout
