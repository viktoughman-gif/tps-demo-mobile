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

const ATLAS: String = "res://assets/store/the80s/mats/EAThe80_Texture.tres"
const POSTERS: String = "res://assets/store/the80s/mats/EAThe80_MoviePostersTexture.tres"

# The kit's atlas is mostly empty white: a few props sit on a painted patch, the
# rest took their colour from the author's prefab materials, and those prefabs are
# not in the free download. Each prop therefore carries its palette tint here so
# the furniture reads as 80s beige / red instead of plain white.
const PROPS: Array = [
	{"label": "ARMCHAIR", "file": "EAThe80_ArmChair_01a.glb", "mat": ATLAS, "tint": Color(0.74, 0.46, 0.31)},
	{"label": "SOFA", "file": "EA_Prop_F_Sofa_01a.glb", "mat": ATLAS, "tint": Color(0.82, 0.71, 0.55)},
	{"label": "LAMP", "file": "EAThe80_Lamp_Red_01a.glb", "mat": ATLAS, "tint": Color(0.86, 0.26, 0.22)},
	{"label": "RADIO", "file": "EAThe80_Prop_Radio_01a.glb", "mat": ATLAS, "tint": Color(0.84, 0.76, 0.60)},
	{"label": "CLOCK", "file": "EAThe80_Prop_Clock_01a.glb", "mat": ATLAS, "tint": Color(0.33, 0.34, 0.36)},
	{"label": "CARPET", "file": "EAThe80_Prop_Carpet_01a.glb", "mat": ATLAS, "tint": Color(0.47, 0.30, 0.38)},
	{"label": "TABLE", "file": "EAThe80_BedsideTable_01a.glb", "mat": ATLAS, "tint": Color(0.64, 0.45, 0.30)},
	{"label": "KITCHEN", "file": "EAThe80_KitchenTable.glb", "mat": ATLAS, "tint": Color(0.71, 0.55, 0.38)},
	{"label": "POSTER", "file": "EAThe80_Posters_02a.glb", "mat": POSTERS, "tint": Color(0.24, 0.26, 0.33)},
	{"label": "PHONE", "file": "EAThe80_Chatter_Telephone_Toy_01a.glb", "mat": ATLAS, "tint": Color(0.90, 0.86, 0.72)},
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
			"tint": p.get("tint", Color(1, 1, 1)),
		})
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
