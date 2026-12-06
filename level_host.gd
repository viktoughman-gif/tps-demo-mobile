extends Node

# The demo level is shipped as a separate resource pack (roughly 32 MB) that
# lives outside the build, because the whole build has to stay under 50 MB.
# It is fetched once, cached in user:// and mounted on later launches.
#
# Two things changed after the first phone run: the plain github raw host is
# frequently unreachable from Chinese networks, so the CDN proxy is tried
# first; and the fraction is computed from the bytes actually received against
# the known pack size, because a proxied response arrives chunked with no
# Content-Length - which left the bar pinned at 0 while megabytes were landing.
# A mirror that stops sending is abandoned after a few seconds.

signal progress(ratio: float)
signal failed(reason: String)
signal level_ready

const MIRRORS: Array[String] = [
	"https://gh-proxy.com/https://raw.githubusercontent.com/viktoughman-gif/tps-level-host/main/level.pck",
	"https://raw.githubusercontent.com/viktoughman-gif/tps-level-host/main/level.pck",
	"https://gh-proxy.com/https://github.com/viktoughman-gif/tps-level-host/raw/main/level.pck",
]
const LOCAL_PATH: String = "user://level.pck"
const SCENE_PATH: String = "res://level/level.tscn"
# The pack carries geometry and textures only. The scene and its script ship in the
# build itself, because a mounted pack overrides the build's files: every fix made
# to level.gd in the app was silently replaced by whatever copy sat inside the
# thirteen-megabyte pack, which is why a guest phone kept showing the level's
# framing camera and no body while the same build played fine on the host.
const GEOMETRY_PATH: String = "res://level/geometry/scenes/structure.tscn"
const EXPECTED_BYTES: int = 33273512
const STALL_MS: int = 12000

var mounted: bool = false
var downloading: bool = false
var _request: HTTPRequest = null
var _mirror: int = 0
var _done_cb: Callable = Callable()
var _last_bytes: int = 0
var _last_move: int = 0


func _ready() -> void:
	if not FileAccess.file_exists(LOCAL_PATH):
		return
	if ProjectSettings.load_resource_pack(LOCAL_PATH, false):
		mounted = ResourceLoader.exists(GEOMETRY_PATH)
		if not mounted:
			_clear_cache()


func has_level() -> bool:
	return ResourceLoader.exists(SCENE_PATH) and ResourceLoader.exists(GEOMETRY_PATH)


func ensure(on_done: Callable) -> void:
	if has_level():
		on_done.call(true)
		return
	# A later caller waits on the running download instead of starting another.
	_done_cb = on_done
	if downloading:
		return
	downloading = true
	_mirror = 0
	_last_bytes = 0
	_start_mirror()


func _request_host() -> HTTPRequest:
	if _request == null:
		_request = HTTPRequest.new()
		_request.timeout = 60.0
		_request.use_threads = not OS.has_feature("web")
		_request.download_chunk_size = 65536
		add_child(_request)
		_request.request_completed.connect(_on_request_done)
	return _request


func _start_mirror() -> void:
	if _mirror >= MIRRORS.size():
		_finish(false, "Level download failed - check the network")
		return
	var req: HTTPRequest = _request_host()
	req.cancel_request()
	_last_bytes = 0
	_last_move = Time.get_ticks_msec()
	var err: int = req.request(MIRRORS[_mirror])
	if err != OK:
		_mirror += 1
		_start_mirror()


func _process(_delta: float) -> void:
	if not downloading or _request == null:
		return
	var got: int = _request.get_downloaded_bytes()
	if got > 0 and got != _last_bytes:
		_last_bytes = got
		_last_move = Time.get_ticks_msec()
		progress.emit(clampf(float(got) / float(EXPECTED_BYTES), 0.0, 0.99))
	elif Time.get_ticks_msec() - _last_move > STALL_MS:
		# Nothing arrived for a while: this mirror is a dead end, try the next.
		_request.cancel_request()
		_mirror += 1
		_start_mirror()


func _on_request_done(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if not downloading:
		return
	var size: int = body.size()
	if result != HTTPRequest.RESULT_SUCCESS or (code != 200 and code != 206) or size < int(EXPECTED_BYTES * 0.9):
		_mirror += 1
		_start_mirror()
		return
	var file: FileAccess = FileAccess.open(LOCAL_PATH, FileAccess.WRITE)
	if file == null:
		_finish(false, "Could not store the level package")
		return
	file.store_buffer(body)
	file.close()
	mounted = ProjectSettings.load_resource_pack(LOCAL_PATH, true) and ResourceLoader.exists(SCENE_PATH)
	if not mounted:
		_clear_cache()
		_finish(false, "Level package could not be mounted")
		return
	_finish(true, "")


func _finish(ok: bool, reason: String) -> void:
	downloading = false
	if ok:
		progress.emit(1.0)
		level_ready.emit()
	else:
		failed.emit(reason)
	if _done_cb.is_valid():
		_done_cb.call(ok)
		_done_cb = Callable()


func _clear_cache() -> void:
	if FileAccess.file_exists(LOCAL_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(LOCAL_PATH))
