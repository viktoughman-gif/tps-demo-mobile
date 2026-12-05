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

const PROPS: Array = [
	{"label": "ARMCHAIR", "file": "EAThe80_ArmChair_01a.glb", "mat": "res://assets/store/the80s/mats/EAThe80_Texture.tres"},
	{"label": "SOFA", "file": "EA_Prop_F_Sofa_01a.glb", "mat": "res://assets/store/the80s/mats/EAThe80_Texture.tres"},
	{"label": "LAMP", "file": "EAThe80_Lamp_Red_01a.glb", "mat": "res://assets/store/the80s/mats/EAThe80_Texture.tres"},
	{"label": "RADIO", "file": "EAThe80_Prop_Radio_01a.glb", "mat": "res://assets/store/the80s/mats/EAThe80_Texture.tres"},
	{"label": "CLOCK", "file": "EAThe80_Prop_Clock_01a.glb", "mat": "res://assets/store/the80s/mats/EAThe80_Texture.tres"},
	{"label": "CARPET", "file": "EAThe80_Prop_Carpet_01a.glb", "mat": "res://assets/store/the80s/mats/EAThe80_Texture.tres"},
	{"label": "TABLE", "file": "EAThe80_BedsideTable_01a.glb", "mat": "res://assets/store/the80s/mats/EAThe80_Texture.tres"},
	{"label": "KITCHEN", "file": "EAThe80_KitchenTable.glb", "mat": "res://assets/store/the80s/mats/EAThe80_Texture.tres"},
	{"label": "POSTER", "file": "EAThe80_Posters_02a.glb", "mat": "res://assets/store/the80s/mats/EAThe80_MoviePostersTexture.tres"},
	{"label": "PHONE", "file": "EAThe80_Chatter_Telephone_Toy_01a.glb", "mat": "res://assets/store/the80s/mats/EAThe80_Texture.tres"},
]

const ANIMAL_DIR: String = "res://assets/store/animals/"
const PROP_DIR: String = "res://assets/store/the80s/"


static func items() -> Array:
	var out: Array = []
	for a in ANIMALS:
		out.append({
			"label": str(a["label"]),
			"res": ANIMAL_DIR + str(a["file"]),
			"anim": str(a.get("anim", "")),
		})
	for p in PROPS:
		out.append({
			"label": str(p["label"]),
			"res": PROP_DIR + str(p["file"]),
			"anim": "",
			"mat": str(p.get("mat", "")),
		})
	return out


# Instantiate one stored model. Kept out of the panel so the sandbox side can
# reuse it when a prop has to be rebuilt.
static var _mat_cache: Dictionary = {}


static func _material(path: String) -> Material:
	if path == "":
		return null
	if _mat_cache.has(path):
		return _mat_cache[path]
	var mat: Material = load(path) as Material
	if mat != null:
		_mat_cache[path] = mat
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


static func build(path: String, anim: String, mat_path: String = "") -> Node3D:
	if not ResourceLoader.exists(path):
		return null
	var ps: PackedScene = load(path) as PackedScene
	if ps == null:
		return null
	var node: Node3D = ps.instantiate() as Node3D
	if node == null:
		return null
	_apply_material(node, _material(mat_path))
	if anim != "":
		var ap: AnimationPlayer = find_player(node)
		if ap != null and ap.has_animation(anim):
			ap.play(anim)
	return node


static func find_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node as AnimationPlayer
	for child in node.get_children():
		var hit: AnimationPlayer = find_player(child)
		if hit != null:
			return hit
	return null
