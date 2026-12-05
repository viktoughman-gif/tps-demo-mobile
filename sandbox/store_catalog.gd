extends RefCounted

# Models pulled from the Godot Asset Store and baked into the build.
#
# Japanese Animals (Kobo Assets, free license): six models sharing ONE rig with
# the exact same 26 joint names and the same 16 clip names, so a single clip
# plays on any of them. That is the "one skeleton, many bodies" setup the player
# asked for, only for quadrupeds.
#
# The 80s kit (EmacEArt, free license): a room kit, so only a handful of props
# ship here. Both licenses allow shipping inside a built game and forbid
# handing the raw files out as a downloadable asset pack - which is why these
# sit in res:// and are never exposed by the online downloader.

const ANIMALS: Array = [
	{"label": "SHIBA", "file": "kobo_shiba_inu.glb", "anim": "Idle"},
	{"label": "NEKO", "file": "kobo_mike_neko.glb", "anim": "Idle"},
	{"label": "TANUKI", "file": "kobo_tanuki.glb", "anim": "Idle"},
	{"label": "FOX", "file": "kobo_kitsune_fox.glb", "anim": "Idle"},
	{"label": "DEER", "file": "kobo_sika_deer.glb", "anim": "Idle"},
	{"label": "BOAR", "file": "kobo_inoshishi_boar.glb", "anim": "Idle"},
]

const ATLAS: String = "res://assets/store/the80s_all/Materials/EAThe80_Texture.tres"
const MESH_DIR: String = "res://assets/store/the80s_all/Meshes/"

# Every model in the kit paints from one shared 2048x2048 atlas, so each prop
# only needs the atlas material and its own UVs - no per-prop tint needed any
# more. The free download has 567 meshes; the old hand-picked list of ten was
# just the flat files that happened to sit at the zip root.
const PROPS: Array = []   # filled from MESH_DIR on first use

# Bootstrap cards. The store pack is lazy, so before it is downloaded the meshes
# folder does not exist at all - and a catalog that lists nothing cannot be
# tapped, so the pack would never be fetched. These ten are the pack's most
# recognisable pieces and double as the "download me" affordance.
const FALLBACK: Array = [
	"EAThe80_ArmChair_01a.glb", "EA_Prop_F_Sofa_01a.glb", "EAThe80_Lamp_Red_01a.glb",
	"EAThe80_Prop_Radio_01a.glb", "EAThe80_Prop_Clock_01a.glb", "EAThe80_Prop_Carpet_01a.glb",
	"EAThe80_BedsideTable_01a.glb", "EAThe80_KitchenTable.glb", "EAThe80_Posters_02a.glb",
	"EAThe80_Chatter_Telephone_Toy_01a.glb",
]

const GROUPS: Array = [
	{"name": "80S ROOM KIT", "keys": ["wall", "window", "door", "ceiling", "celin", "floor", "cornice", "skirt", "column", "plank", "detail", "sunshaft"]},
	{"name": "80S KITCHEN", "keys": ["kitchen", "cup", "bowl", "plate", "bottle", "mixer", "toast", "microwave", "cooker", "coffee", "kettle", "knife", "fork", "spoon", "bread", "cake", "food", "yoghurt", "sink", "pot", "canister", "trash", "salt", "pepper", "mustard", "tea", "tray", "dough", "vase"]},
	{"name": "80S ELECTRONICS", "keys": ["tv", "radio", "cassette", "headphone", "computer", "console", "screen", "telephone", "phone", "record", "camera", "lamp"]},
	{"name": "80S FURNITURE", "keys": ["armchair", "sofa", "table", "desk", "bed", "bunk", "cupboard", "wardrobe", "shelf", "chair", "cushion", "rug", "carpet", "clock", "mirror", "stool"]},
]

const ANIMAL_DIR: String = "res://assets/store/animals/"
const PROP_DIR: String = "res://assets/store/the80s/"


static var _items_cache: Array = []


static func items() -> Array:
	if not _items_cache.is_empty():
		return _items_cache
	var out: Array = []
	for a in ANIMALS:
		out.append({
			"label": str(a["label"]),
			"res": ANIMAL_DIR + str(a["file"]),
			"anim": str(a.get("anim", "")),
			"group": "ANIMALS",
		})
	for p in _props():
		out.append({
			"label": str(p["label"]),
			"res": MESH_DIR + str(p["file"]),
			"anim": "",
			"mat": ATLAS,
			"tint": Color(1, 1, 1),
			"group": str(p["group"]),
		})
	# Cards are drawn in list order, so the buckets have to be contiguous: the
	# kit's filenames are alphabetical, which would otherwise interleave a
	# "80S PROPS" header between every two pieces of furniture.
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ra: int = _rank(str(a["group"]))
		var rb: int = _rank(str(b["group"]))
		if ra != rb:
			return ra < rb
		return str(a["label"]) < str(b["label"]))
	# Never memoise a catalog that has no 80s models: the panel asks for the list
	# while the store pack is still downloading, and caching that answer meant
	# the section stayed at six animals even after the pack mounted.
	var has_props: bool = false
	for e in out:
		if str(e.get("group", "")) != "ANIMALS":
			has_props = true
			break
	if has_props:
		_items_cache = out
	return out


static func invalidate() -> void:
	_items_cache.clear()


static func _rank(group: String) -> int:
	if group == "ANIMALS":
		return 0
	var i: int = 0
	for g in GROUPS:
		if str(g["name"]) == group:
			return i + 1
		i += 1
	return GROUPS.size() + 1


static func _group_for(lower_name: String) -> String:
	for g in GROUPS:
		for k in g["keys"]:
			if lower_name.contains(str(k)):
				return str(g["name"])
	return "80S PROPS"


static func _pretty(file: String) -> String:
	# EAThe80_ArmChair_01a -> "ArmChair 01a"; EA_Prop_F_Sofa_01a -> "Prop F Sofa 01a".
	var base: String = file.get_basename()
	base = base.replace("EAThe80_", "").replace("EA_", "")
	base = base.replace("_", " ")
	# "Prop Books 01a" is how the kit names things; the cards are one thumb wide,
	# so the redundant prefix is dropped and long names are clipped.
	if base.begins_with("Prop "):
		base = base.substr(5)
	if base.length() > 18:
		base = base.substr(0, 17) + "…"
	return base


static func _fallback_props() -> Array:
	var out: Array = []
	for f in FALLBACK:
		out.append({"label": _pretty(str(f)), "file": str(f), "group": "80S PROPS"})
	return out


static func _props() -> Array:
	if not PROPS.is_empty():
		return PROPS
	var dir: DirAccess = DirAccess.open(MESH_DIR)
	if dir == null:
		return _fallback_props()
	var files: Array = []
	for f in dir.get_files():
		# Inside a mounted .pck the directory lists the import sidecars
		# ("*.glb.import") instead of the raw files the editor sees, so the
		# suffix has to be normalised before the filter - otherwise the catalog
		# came back empty in the web build and the whole section vanished.
		var name: String = str(f)
		if name.ends_with(".import"):
			name = name.substr(0, name.length() - 7)
		elif name.ends_with(".remap"):
			name = name.substr(0, name.length() - 6)
		# The project folder holds both "x.glb" and "x.glb.import", the pck only
		# the latter, so keep the first occurrence of either.
		if name.ends_with(".glb") and not files.has(name):
			files.append(name)
	files.sort()
	if files.is_empty():
		return _fallback_props()
	var out: Array = []
	for f in files:
		var label: String = _pretty(str(f))
		out.append({"label": label, "file": str(f), "group": _group_for(label.to_lower())})
	return out


# Instantiate one stored model. Kept out of the panel so the sandbox side can
# reuse it when a prop has to be rebuilt.
static var _mat_cache: Dictionary = {}


static func _material(path: String, tint: Color = Color(1, 1, 1)) -> Material:
	if path == "":
		return null
	var cache_key: String = path + str(tint)
	if _mat_cache.has(cache_key):
		return _mat_cache[cache_key]
	var mat: Material = load(path) as Material
	if mat is StandardMaterial3D:
		# The kit's atlas material is authored slightly metallic, which drains
		# the 80s palette to grey under stage light. Kill the metal and keep the
		# roughness so the colours come back as painted surfaces.
		var std: StandardMaterial3D = (mat as StandardMaterial3D).duplicate() as StandardMaterial3D
		std.metallic = 0.0
		std.metallic_specular = 0.2
		std.roughness = 1.0
		std.albedo_color = tint
		if tint != Color(1, 1, 1):
			# The atlas is close to white wherever these props land, so the tint
			# alone would still read as plain white under stage light. Drop the
			# texture for tinted props and let the colour come from the material.
			std.albedo_texture = null
		mat = std
	if mat != null:
		_mat_cache[cache_key] = mat
	return mat


static func _apply_material(node: Node, mat: Material) -> void:
	if mat != null and node is MeshInstance3D:
		var mi: MeshInstance3D = node as MeshInstance3D
		var mesh: Mesh = mi.mesh
		if mesh != null:
			# The kit ships grey placeholder materials and paints everything from
			# one shared atlas, so every surface takes the atlas override.
			for i in range(mesh.get_surface_count()):
				mi.set_surface_override_material(i, mat)
	for child in node.get_children():
		_apply_material(child, mat)


static func build(path: String, anim: String, mat_path: String = "", tint: Color = Color(1, 1, 1)) -> Node3D:
	if not ResourceLoader.exists(path):
		return null
	var ps: PackedScene = load(path) as PackedScene
	if ps == null:
		return null
	var node: Node3D = ps.instantiate() as Node3D
	if node == null:
		return null
	bind_skins(node)
	_apply_material(node, _material(mat_path, tint))
	if anim != "":
		# play() only works once the body is in the tree, and a card is built
		# long before it is dropped, so the clip is armed for tree_entered
		# instead. Dragging an animal out used to leave a frozen statue for
		# exactly this reason.
		var ap: AnimationPlayer = find_player(node)
		if ap != null and ap.has_animation(anim):
			var clip_anim: Animation = ap.get_animation(anim)
			if clip_anim != null and clip_anim.loop_mode == Animation.LOOP_NONE:
				clip_anim.loop_mode = Animation.LOOP_LINEAR
			node.tree_entered.connect(func() -> void: ap.play(anim), CONNECT_ONE_SHOT)

	return node


static func bind_skins(root: Node) -> void:
	# The imported animals arrive with a Skin but no skeleton path on the mesh,
	# and an unbound skinned mesh is drawn in its rest pose no matter what the
	# AnimationPlayer does: the clips play, the bones rotate, the picture never
	# changes. Every skinned mesh gets pointed at the Skeleton3D above it.
	var stack: Array = [root]
	while stack.size() > 0:
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi: MeshInstance3D = n as MeshInstance3D
			if mi.skin != null and mi.skeleton.is_empty():
				var up: Node = mi.get_parent()
				while up != null and not (up is Skeleton3D):
					up = up.get_parent()
				if up != null:
					mi.skeleton = mi.get_path_to(up)
		for c in n.get_children():
			stack.append(c)


static func find_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node as AnimationPlayer
	for child in node.get_children():
		var hit: AnimationPlayer = find_player(child)
		if hit != null:
			return hit
	return null
