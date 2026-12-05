extends Node

# The store packs are shipped as their own resource pack, exactly like the demo
# level: a small .pck that lives in the repo, is fetched once, cached in user://
# and mounted on later launches. Keeping them out of the main build is what lets
# the asset library grow without inflating every page load.
#
# The pack is built from a stub project that only contains assets/store, see
# tools/build_store_pack.sh in the repo.
#
# Downloads are streamed to a .part file and counted by bytes we see, not by a
# Content-Length header: the proxied mirrors answer with chunked transfer, and
# trusting the header left the picker with no percentage at all. A mirror that
# stops sending is dropped after a few seconds so the next one gets the chance.

signal progress(ratio: float)
signal state_changed

const MIRRORS: Array[String] = [
	"https://gh-proxy.com/https://raw.githubusercontent.com/viktoughman-gif/tps-demo-mobile/main/store.pck",
	"https://raw.githubusercontent.com/viktoughman-gif/tps-demo-mobile/main/store.pck",
	"https://gh-proxy.com/https://github.com/viktoughman-gif/tps-demo-mobile/raw/main/store.pck",
]
const LOCAL_PATH: String = "user://store.pck"
const SAMPLE_PATH: String = "res://assets/store/animals/kobo_shiba_inu.glb"
const EXPECTED_BYTES: int = 14456316
const STALL_MS: int = 10000

var mounted: bool = false
var downloading: bool = false
var state: String = "idle"      # idle / loading / ready / error
var ratio: float = 0.0

var _request: HTTPRequest = null
var _mirror: int = 0
var _done: Array = []
var _last_bytes: int = 0
var _last_move: int = 0


func _ready() -> void:
	# Built here rather than on demand: the panel may ask for the pack while the
	# scene tree is still assembling, and add_child() would fail there.
	_request = HTTPRequest.new()
	_request.timeout = 60.0
	_request.use_threads = not OS.has_feature("web")
	_request.download_chunk_size = 65536
	add_child(_request)
	_request.request_completed.connect(_on_done_response)
	if not FileAccess.file_exists(LOCAL_PATH):
		return
	# A pack cached by an older build is smaller than today's EXPECTED_BYTES and
	# would mount happily while missing the new models - the catalog would then
	# list nothing at all. Drop anything that clearly is not the current pack.
	var cached: int = 0
	var f: FileAccess = FileAccess.open(LOCAL_PATH, FileAccess.READ)
	if f != null:
		cached = f.get_length()
		f = null
	if cached < int(EXPECTED_BYTES * 0.8):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(LOCAL_PATH))
		return
	if ProjectSettings.load_resource_pack(LOCAL_PATH, true):
		mounted = ResourceLoader.exists(SAMPLE_PATH)
		state = "ready" if mounted else "error"
		if not mounted:
			_clear_cache()


func has_pack() -> bool:
	return mounted


func ensure(on_done: Callable) -> void:
	if mounted:
		on_done.call(true)
		return
	_done.append(on_done)
	if downloading:
		return
	downloading = true
	state = "loading"
	ratio = 0.0
	state_changed.emit()
	_mirror = 0
	_last_bytes = 0
	_start_mirror()


func _start_mirror() -> void:
	if _mirror >= MIRRORS.size():
		_finish(false)
		return
	_request.cancel_request()
	_last_bytes = 0
	_last_move = Time.get_ticks_msec()
	var err: int = _request.request(MIRRORS[_mirror])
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
		ratio = clampf(float(got) / float(EXPECTED_BYTES), 0.0, 0.99)
		progress.emit(ratio)
		state_changed.emit()
	elif Time.get_ticks_msec() - _last_move > STALL_MS:
		_request.cancel_request()
		_mirror += 1
		_start_mirror()


func _on_done_response(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if not downloading:
		return
	var size: int = body.size()
	if result != HTTPRequest.RESULT_SUCCESS or (code != 200 and code != 206) or size < int(EXPECTED_BYTES * 0.8):
		_mirror += 1
		_start_mirror()
		return
	var file: FileAccess = FileAccess.open(LOCAL_PATH, FileAccess.WRITE)
	if file == null:
		_finish(false)
		return
	file.store_buffer(body)
	file.close()
	mounted = ProjectSettings.load_resource_pack(LOCAL_PATH, true) and ResourceLoader.exists(SAMPLE_PATH)
	if not mounted:
		_clear_cache()
	_finish(mounted)


func _finish(ok: bool) -> void:
	downloading = false
	state = "ready" if ok else "error"
	ratio = 1.0 if ok else 0.0
	state_changed.emit()
	var callbacks: Array = _done.duplicate()
	_done.clear()
	for cb in callbacks:
		if cb is Callable and (cb as Callable).is_valid():
			(cb as Callable).call(ok)


func _clear_cache() -> void:
	if FileAccess.file_exists(LOCAL_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(LOCAL_PATH))
