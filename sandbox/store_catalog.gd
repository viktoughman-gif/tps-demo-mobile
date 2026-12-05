extends RefCounted

# Store packs streamed from the project's own GitHub repo.
#
# The models are committed in this repository and served by jsDelivr, so the
# web build does NOT carry them: the first tap on a card downloads one glb into
# user://store, every later tap is instant. That is the same mechanism the
# ONLINE section uses for the Khronos collection, only the source is ours.
#
# Licences (both packs allow shipping inside a built game, forbid handing the
# raw files out as an asset pack of their own): the files stay inside this
# repo as part of the game's own resources, never as a separate asset download.

const CDN: Array = [
	"https://fastly.jsdelivr.net/gh/viktoughman-gif/tps-demo-mobile@main/",
	"https://gcore.jsdelivr.net/gh/viktoughman-gif/tps-demo-mobile@main/",
	"https://cdn.jsdmirror.com/gh/viktoughman-gif/tps-demo-mobile@main/",
	"https://cdn.jsdelivr.net/gh/viktoughman-gif/tps-demo-mobile@main/",
]

const CACHE_DIR: String = "user://store"
const ATLAS: String = "assets/store/the80s/mats/EAThe80_Texture.png"
const POSTER_ATLAS: String = "assets/store/the80s/mats/EAThe80_MoviePostersTexture.png"

const ANIMALS: Array = [
	{"label": "SHIBA", "file": "kobo_shiba_inu.glb", "anim": "Idle"},
	{"label": "NEKO", "file": "kobo_mike_neko.glb", "anim": "Idle"},
	{"label": "TANUKI", "file": "kobo_tanuki.glb", "anim": "Idle"},
	{"label": "FOX", "file": "kobo_kitsune_fox.glb", "anim": "Idle"},
	{"label": "DEER", "file": "kobo_sika_deer.glb", "anim": "Idle"},
	{"label": "BOAR", "file": "kobo_inoshishi_boar.glb", "anim": "Idle"},
]

const PROPS: Array = [
	{"label": "ARMCHAIR", "file": "EAThe80_ArmChair_01a.glb"},
	{"label": "SOFA", "file": "EA_Prop_F_Sofa_01a.glb"},
	{"label": "LAMP", "file": "EAThe80_Lamp_Red_01a.glb"},
	{"label": "RADIO", "file": "EAThe80_Prop_Radio_01a.glb"},
	{"label": "CLOCK", "file": "EAThe80_Prop_Clock_01a.glb"},
	{"label": "CARPET", "file": "EAThe80_Prop_Carpet_01a.glb"},
	{"label": "TABLE", "file": "EAThe80_BedsideTable_01a.glb"},
	{"label": "KITCHEN", "file": "EAThe80_KitchenTable.glb"},
	{"label": "POSTER", "file": "EAThe80_Posters_02a.glb", "poster": true},
	{"label": "PHONE", "file": "EAThe80_Chatter_Telephone_Toy_01a.glb"},
]

const ANIMAL_REL: String = "assets/store/animals/"
const PROP_REL: String = "assets/store/the80s/"


static func items() -> Array:
	var out: Array = []
	for a in ANIMALS:
		out.append({
			"label": str(a["label"]),
			"rel": ANIMAL_REL + str(a["file"]),
			"anim": str(a.get("anim", "")),
			"kind": "animal",
		})
	for p in PROPS:
		out.append({
			"label": str(p["label"]),
			"rel": PROP_REL + str(p["file"]),
			"anim": "",
			"kind": "prop",
			"poster": bool(p.get("poster", false)),
		})
	return out


# --- streaming ---------------------------------------------------------------

static func request(host: Node, key: String, rel: String, kind: String, poster: bool, on_done: Callable) -> void:
	var cache: String = _cache_path(rel)
	if FileAccess.file_exists(cache):
		_finish(host, cache, kind, poster, on_done)
		return
	_fetch(host, rel, 0, func(body: PackedByteArray) -> void:
		if body.is_empty():
			on_done.call(null)
			return
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CACHE_DIR))
		var f: FileAccess = FileAccess.open(cache, FileAccess.WRITE)
		if f == null:
			on_done.call(null)
			return
		f.store_buffer(body)
		f.close()
		_finish(host, cache, kind, poster, on_done)
	)


static func _cache_path(rel: String) -> String:
	return "%s/%s" % [CACHE_DIR, rel.replace("assets/store/", "").replace("/", "_")]


static func _fetch(host: Node, rel: String, attempt: int, done: Callable) -> void:
	if attempt >= CDN.size():
		done.call(PackedByteArray())
		return
	var http: HTTPRequest = HTTPRequest.new()
	http.timeout = 30.0
	host.add_child(http)
	http.request_completed.connect(func(_r: int, code: int, _h: PackedStringArray, body: PackedByteArray) -> void:
		http.queue_free()
		if code != 200 or body.size() < 64:
			_fetch(host, rel, attempt + 1, done)
			return
		done.call(body)
	)
	if http.request(str(CDN[attempt]) + rel) != OK:
		http.queue_free()
		_fetch(host, rel, attempt + 1, done)


static func _finish(host: Node, cache: String, kind: String, poster: bool, on_done: Callable) -> void:
	var node: Node3D = _instantiate(cache)
	if node == null:
		on_done.call(null)
		return
	if kind == "animal":
		_play(node)
	if kind != "prop":
		on_done.call(node)
		return
	# A prop is useless without its atlas, and the two downloads can finish in any
	# order: wait for the png, then paint every surface before handing it over.
	var rel: String = POSTER_ATLAS if poster else ATLAS
	if FileAccess.file_exists(_cache_path(rel)):
		_apply_material(node, _atlas(poster))
		on_done.call(node)
		return
	_fetch(host, rel, 0, func(body: PackedByteArray) -> void:
		if not body.is_empty():
			DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CACHE_DIR))
			var f: FileAccess = FileAccess.open(_cache_path(rel), FileAccess.WRITE)
			if f != null:
				f.store_buffer(body)
				f.close()
		_apply_material(node, _atlas(poster))
		on_done.call(node)
	)


static func _instantiate(path: String) -> Node3D:
	var doc: GLTFDocument = GLTFDocument.new()
	var state: GLTFState = GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		return null
	var scene: Node = doc.generate_scene(state)
	if scene is Node3D:
		return scene as Node3D
	var wrap: Node3D = Node3D.new()
	wrap.add_child(scene)
	return wrap


static func _play(node: Node) -> void:
	var ap: AnimationPlayer = find_player(node)
	if ap != null and ap.has_animation("Idle"):
		ap.play("Idle")


static func find_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node as AnimationPlayer
	for child in node.get_children():
		var hit: AnimationPlayer = find_player(child)
		if hit != null:
			return hit
	return null


# --- material ----------------------------------------------------------------

# The 80s kit ships grey placeholder materials and paints every surface from two
# shared atlases, so the atlas png streams once and stays cached.
static var _mat_cache: Dictionary = {}


static func _atlas(poster: bool) -> Material:
	var cache_id: int = 1 if poster else 0
	if _mat_cache.has(cache_id):
		return _mat_cache[cache_id]
	var rel: String = POSTER_ATLAS if poster else ATLAS
	var cache: String = _cache_path(rel)
	if not FileAccess.file_exists(cache):
		return null
	var img: Image = Image.load_from_file(ProjectSettings.globalize_path(cache))
	if img == null or img.is_empty():
		return null
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_texture = ImageTexture.create_from_image(img)
	mat.roughness = 1.0
	mat.metallic = 0.15
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	_mat_cache[cache_id] = mat
	return mat


static func prefetch_atlas(host: Node, poster: bool) -> void:
	var rel: String = POSTER_ATLAS if poster else ATLAS
	if FileAccess.file_exists(_cache_path(rel)):
		return
	_fetch(host, rel, 0, func(body: PackedByteArray) -> void:
		if body.is_empty():
			return
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CACHE_DIR))
		var f: FileAccess = FileAccess.open(_cache_path(rel), FileAccess.WRITE)
		if f == null:
			return
		f.store_buffer(body)
		f.close()
	)


static func _apply_material(node: Node, mat: Material) -> void:
	if mat != null and node is MeshInstance3D:
		var mi: MeshInstance3D = node as MeshInstance3D
		var mesh: Mesh = mi.mesh
		if mesh != null:
			for i in range(mesh.get_surface_count()):
				mi.set_surface_override_material(i, mat)
	for child in node.get_children():
		_apply_material(child, mat)
