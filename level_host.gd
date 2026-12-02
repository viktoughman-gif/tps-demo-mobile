extends Node

# The demo level is shipped as a separate resource pack (roughly 32 MB) that
# lives outside the build, because the whole build has to stay under 50 MB.
# It is fetched once, cached in user:// and mounted on later launches.

signal progress(ratio: float)
signal failed(reason: String)
signal level_ready

const MIRRORS: Array[String] = [
	"https://raw.githubusercontent.com/viktoughman-gif/tps-level-host/main/level.pck",
	"https://gh-proxy.com/https://raw.githubusercontent.com/viktoughman-gif/tps-level-host/main/level.pck",
	"https://gh-proxy.com/https://github.com/viktoughman-gif/tps-level-host/raw/main/level.pck",
]
const LOCAL_PATH: String = "user://level.pck"
const SCENE_PATH: String = "res://level/level.tscn"

var mounted: bool = false
var downloading: bool = false
var _request: HTTPRequest = null
var _mirror: int = 0
var _done_cb: Callable = Callable()


func _ready() -> void:
	if not FileAccess.file_exists(LOCAL_PATH):
		return
	if ProjectSettings.load_resource_pack(LOCAL_PATH, true):
		mounted = ResourceLoader.exists(SCENE_PATH)
		if not mounted:
			_clear_cache()


func has_level() -> bool:
	return mounted or ResourceLoader.exists(SCENE_PATH)


func ensure(on_done: Callable) -> void:
	if has_level():
		on_done.call(true)
		return
	if downloading:
		_done_cb = on_done
		return
	_done_cb = on_done
	downloading = true
	_mirror = 0
	_start_mirror()


func _start_mirror() -> void:
	if _mirror >= MIRRORS.size():
		downloading = false
		failed.emit("Level download failed - check the network")
		if _done_cb.is_valid():
			_done_cb.call(false)
			_done_cb = Callable()
		return
	if _request == null:
		_request = HTTPRequest.new()
		_request.timeout = 40.0
		add_child(_request)
		_request.request_completed.connect(_on_request_done)
	var err: int = _request.request(MIRRORS[_mirror])
	if err != OK:
		_mirror += 1
		_start_mirror()


func _process(_delta: float) -> void:
	if not downloading or _request == null:
		return
	var total: float = float(_request.get_body_size())
	if total <= 0.0:
		return
	progress.emit(clampf(float(_request.get_downloaded_bytes()) / total, 0.0, 1.0))


func _on_request_done(_result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if code != 200 or body.size() < 1024:
		_mirror += 1
		_start_mirror()
		return
	var file: FileAccess = FileAccess.open(LOCAL_PATH, FileAccess.WRITE)
	if file == null:
		_finish(false)
		return
	file.store_buffer(body)
	file.close()
	mounted = ProjectSettings.load_resource_pack(LOCAL_PATH, true) and ResourceLoader.exists(SCENE_PATH)
	if not mounted:
		_clear_cache()
	_finish(mounted)


func _finish(ok: bool) -> void:
	downloading = false
	if ok:
		progress.emit(1.0)
		level_ready.emit()
	else:
		failed.emit("Level package could not be mounted")
	if _done_cb.is_valid():
		_done_cb.call(ok)
		_done_cb = Callable()


func _clear_cache() -> void:
	var abs_path: String = ProjectSettings.globalize_path(LOCAL_PATH)
	if FileAccess.file_exists(LOCAL_PATH):
		DirAccess.remove_absolute(abs_path)
