class_name CharacterSkins
extends RefCounted

# Character skins: a small registry so the body can be swapped without touching
# the controller, the rig or the animation tree. Every skin writes into the same
# `PlayerModel/Robot_Skeleton/Skeleton3D`, so movement, animation and the cannon's
# muzzle marker keep working no matter which body is drawn.

const SKIN_ROBOT: String = "robot"
const SKIN_DUMMY: String = "dummy"
const SKIN_BLOCKY: String = "blocky"
const SKIN_CHUNKY: String = "chunky"

# Third-party bodies fetched at runtime instead of baked into the build. Anyone can
# add another entry here (id -> label + glb url) and it shows up in the picker.
const REMOTE_DIR: String = "user://skins"
const REMOTE: Dictionary = {
	# A foreign rig can only follow our animation after a per-model calibration pass.
	# Alicia is calibrated: Mixamo-style bone names (Hips/LeftArm/LeftUpLeg) resolve
	# through remote_rig.gd's role guesser, she ships no clip of her own so the
	# retarget driver is what moves her, and yaw 180 turns the VRM's +Z facing to
	# our controller's -Z. `toon` paints her with the cel shader instead of the raw
	# VRM sheet. Nothing is in the build: the first tap streams 7.6 MB.
	"alicia": {
		"label": "ALICIA",
		"url": [
			"https://gh-proxy.com/https://raw.githubusercontent.com/viktoughman-gif/tps-demo-mobile/main/assets/toon/alicia.glb",
			"https://raw.githubusercontent.com/viktoughman-gif/tps-demo-mobile/main/assets/toon/alicia.glb",
			"https://gh-proxy.com/https://github.com/viktoughman-gif/tps-demo-mobile/raw/main/assets/toon/alicia.glb",
		],
		"yaw": 180.0,
		"height": 1.72,
		"toon": true,
		# Off by default: the baked Mixamo library came out unposable because the
		# VRM's root rotates the whole skeleton frame, so clip keys baked in skeleton
		# space landed as identity. Left here as the switch for a later attempt;
		# until it is proven on screen the runtime retarget below is what runs.
		"anim_lib": "",
		# She ships zero clips and no transferable rig, so locomotion is driven by
		# player/anime_motion.gd: world-axis limb swings, no cross-rig copying.
		"procedural": true,
	},
}

static var current: String = SKIN_ROBOT
static var _remote_root: Node = null
static var available: Array = [SKIN_ROBOT, "pet_shiba", "pet_neko", "pet_tanuki", "pet_fox", "pet_deer", "pet_boar", SKIN_DUMMY, SKIN_BLOCKY, SKIN_CHUNKY]

# Animal bodies. They are not retargeted onto our rig: each animal carries its own
# 26-joint rig and its own clip set, so the controller drives the animal's own
# AnimationPlayer by movement state instead. That is the honest version of "play
# as the animals" - no cross-skeleton mapping, no sliding feet.
const PETS: Array = [
	{"id": "pet_shiba", "label": "SHIBA", "file": "kobo_shiba_inu.glb"},
	{"id": "pet_neko", "label": "NEKO", "file": "kobo_mike_neko.glb"},
	{"id": "pet_tanuki", "label": "TANUKI", "file": "kobo_tanuki.glb"},
	{"id": "pet_fox", "label": "FOX", "file": "kobo_kitsune_fox.glb"},
	{"id": "pet_deer", "label": "DEER", "file": "kobo_sika_deer.glb"},
	{"id": "pet_boar", "label": "BOAR", "file": "kobo_inoshishi_boar.glb"},
]
const PET_DIR: String = "res://assets/store/animals/"
const PET_HEIGHT: float = 1.15
const PET_NODE: String = "PetModel"
const PET_SPIN: String = "PetSpin"
const Catalog = preload("res://sandbox/store_catalog.gd")

const SKIN_FILE: String = "user://skin.cfg"
static var _loaded_pref: bool = false
static var _pet_id: String = ""
static var _pet_clip: String = ""

# Style table for the primitive bodies: how fat the limbs are, how big the head is
# and whether the limbs are boxes (Roblox-ish) or capsules (soft dummy).
const STYLES: Dictionary = {
	"dummy": {"limb": 1.0, "head": 0.118, "box": false, "skin": Color(0.94, 0.94, 0.95)},
	"blocky": {"limb": 1.35, "head": 0.135, "box": true, "skin": Color(0.86, 0.88, 0.92)},
	"chunky": {"limb": 1.5, "head": 0.165, "box": false, "skin": Color(0.97, 0.95, 0.90)},
}

# Joint pairs turned into rounded white limbs, measured from the rig's own rest
# pose so any humanoid body reads correctly without hand-tuning numbers.
const LIMBS: Array = [
	["neck", "head.001", 0.060],
	["upper_arm.L", "forearm.L", 0.060],
	["forearm.L", "hand.L", 0.045],
	["upper_arm.R", "forearm.R", 0.060],
	["forearm.R", "hand.R", 0.045],
	["thigh.L", "shin.L", 0.072],
	["shin.L", "foot.L", 0.058],
	["thigh.R", "shin.R", 0.072],
	["shin.R", "foot.R", 0.058],
	["foot.L", "toe.L", 0.050],
	["foot.R", "toe.R", 0.050],
]


static func apply(player: Node3D, id: String = "", remember: bool = true) -> void:
	if player == null:
		return
	if id == "":
		_load_pref()
	elif remember:
		# Only the body the player is driving may rewrite the saved choice. A
		# friend's skin arriving over the network used to overwrite `current`, so
		# both bodies flipped together the next time anything re-applied the skin.
		_save_pref(id)
	var want: String = id if id != "" else current
	var model: Node3D = player.get_node_or_null("PlayerModel") as Node3D
	if model == null:
		return
	if want.begins_with("remote:"):
		# A streamed body that was worn last session comes back from the cache on
		# launch: without this, every respawn put the robot back and the player had
		# to tap ALICIA again (the file was local, so it was instant, but it still
		# read as "my skin keeps resetting").
		_restore_remote(player, want.substr(7), remember)
		return
	var skel: Skeleton3D = _find_skeleton(model)
	if skel == null:
		return
	clear_remote(player)
	_clear_dummy(skel)
	_set_original_visible(model, true)
	if want.begins_with("pet_") and _pet_path(want) == "":
		# The animals live in the downloadable store pack. Until it is mounted
		# there is nothing to draw, but the choice is kept: the panel re-applies
		# it as soon as the pack reports ready, so picking a pet during the
		# download still ends with the animal on screen.
		if remember:
			current = want
		return
	if _pet_path(want) != "":
		# Animal body: the robot mesh and every dummy shell are hidden and the
		# animal plays its own clips.
		_set_original_visible(model, false)
		_clear_dummy(skel)
		_attach_pet(player, want)
		if remember:
			current = want
		return
	_clear_pet(player)
	if STYLES.has(want):
		_set_original_visible(model, false)
		_build_dummy(skel, str(want))
	if remember:
		current = want


static func _load_pref() -> void:
	if _loaded_pref:
		return
	_loaded_pref = true
	var cfg: ConfigFile = ConfigFile.new()
	if cfg.load(SKIN_FILE) != OK:
		return
	var id: String = str(cfg.get_value("skin", "current", SKIN_ROBOT))
	if id == SKIN_ROBOT or STYLES.has(id) or id.begins_with("pet_") or id.begins_with("remote:"):
		current = id


static func _restore_remote(player: Node3D, id: String, remember: bool) -> void:
	var cache: String = "%s/%s.glb" % [REMOTE_DIR, id]
	if not FileAccess.file_exists(cache):
		# Chosen but never downloaded (or the cache was wiped): stand in as the
		# robot and leave the saved choice alone, so the next tap only re-downloads.
		if remember:
			current = SKIN_ROBOT
		return
	var root: Node3D = _instantiate(cache)
	if root != null and apply_remote(player, id, root):
		return
	if remember:
		current = SKIN_ROBOT


static func _save_pref(id: String) -> void:
	var cfg: ConfigFile = ConfigFile.new()
	cfg.set_value("skin", "current", id)
	cfg.save(SKIN_FILE)


static func has_skin(id: String) -> bool:
	# Whether this device can actually draw that body right now.
	return id == SKIN_ROBOT or STYLES.has(id) or _pet_path(id) != ""


static func _pet_path(id: String) -> String:
	if not id.begins_with("pet_"):
		return ""
	for p in PETS:
		if str(p["id"]) == id:
			var path: String = PET_DIR + str(p["file"])
			return path if ResourceLoader.exists(path) else ""
	return ""


static func _attach_pet(player: Node3D, id: String) -> void:
	# Per body: with two players on screen a global "last skin" made every
	# rebuild fight the other player's, which showed up as a flickering pet.
	if str(player.get_meta("pet_skin", "")) == id and player.get_node_or_null(PET_NODE) != null:
		return
	_clear_pet(player)
	var path: String = _pet_path(id)
	if path == "":
		return
	var animal: Node3D = Catalog.build(path, "")
	if animal == null:
		return
	Catalog.bind_skins(animal)
	var ap: AnimationPlayer = Catalog.find_player(animal)
	if ap == null or ap.get_animation_list().size() == 0:
		# A body with no clips would stand there as a statue, which reads as
		# "the animation is broken" from the outside. Leave the robot up.
		animal.queue_free()
		return
	_make_loops(ap)
	var box: AABB = _aabb(animal)
	var height: float = maxf(box.size.y, 0.001)
	var holder: Node3D = Node3D.new()
	holder.name = PET_NODE
	holder.scale = Vector3.ONE * (PET_HEIGHT / height)
	holder.position = Vector3(0.0, -box.position.y * (PET_HEIGHT / height), 0.0)
	player.add_child(holder)
	var spin: Node3D = Node3D.new()
	spin.name = PET_SPIN
	# The animal glbs face -Z already, the same as our controller, so no spin is
	# needed; the 180 here used to point every pet at the camera.
	spin.rotation_degrees.y = 0.0
	holder.add_child(spin)
	spin.add_child(animal)
	var skel: Skeleton3D = null
	var walker: Array = [animal]
	while walker.size() > 0:
		var q: Node = walker.pop_back()
		if q is Skeleton3D and skel == null:
			skel = q
		for k in q.get_children():
			walker.append(k)
	if skel != null:
		var motion: Node = load("res://player/pet_motion.gd").new()
		motion.name = "PetMotion"
		holder.add_child(motion)
		motion.call("bind", skel)
	_pet_id = id
	player.set_meta("pet_skin", id)
	# Left empty on purpose: the first update_pet() after the body enters the tree
	# plays the clip, instead of this one claiming Idle was already running.
	_pet_clip = ""


static func _aabb(node: Node3D) -> AABB:
	var box: AABB = AABB()
	var first: bool = true
	for mi in _all_meshes(node):
		var m: MeshInstance3D = mi as MeshInstance3D
		if m.mesh == null:
			continue
		var local: AABB = m.mesh.get_aabb()
		var xf: Transform3D = m.transform
		var parent: Node = m.get_parent()
		while parent != null and parent != node:
			if parent is Node3D:
				xf = (parent as Node3D).transform * xf
			parent = parent.get_parent()
		var world: AABB = xf * local
		box = world if first else box.merge(world)
		first = false
	return box


static func _all_meshes(node: Node) -> Array:
	var out: Array = []
	if node is MeshInstance3D:
		out.append(node)
	for c in node.get_children():
		out.append_array(_all_meshes(c))
	return out


static func _clear_pet(player: Node3D) -> void:
	var old: Node = player.get_node_or_null(PET_NODE)
	if old != null:
		old.queue_free()
		player.remove_child(old)
	_pet_id = ""
	_pet_clip = ""


static func _make_loops(ap: AnimationPlayer) -> void:
	# The kit's clips are authored as one-shots. Idle/Walk/Run are locomotion
	# cycles, so without this they play once, stop, and the animal freezes in a
	# half-step - which reads exactly like "the animation never changes".
	for name in ["Idle", "Walk", "Walk_Back", "Run", "Jump_Air"]:
		if not ap.has_animation(name):
			continue
		var anim: Animation = ap.get_animation(name)
		if anim != null and anim.loop_mode == Animation.LOOP_NONE:
			anim.loop_mode = Animation.LOOP_LINEAR


static func update_pet(player: Node3D, speed: float, on_floor: bool, vy: float) -> void:
	if player == null:
		return
	var holder: Node3D = player.get_node_or_null(PET_NODE) as Node3D
	if holder == null:
		return
	var animal: Node3D = holder.get_child(0).get_child(0) as Node3D if holder.get_child_count() > 0 else null
	if animal == null:
		return
	# The body has to turn with the controller. The robot is drawn by PlayerModel,
	# whose basis is rewritten from the player's orientation every frame, but the
	# animal hangs off its own holder and used to keep the rotation it was born
	# with - so it walked sideways through the level, always facing the same way.
	var model: Node3D = player.get_node_or_null("PlayerModel") as Node3D
	if model != null:
		var q: Quaternion = model.transform.basis.get_rotation_quaternion()
		holder.transform.basis = Basis(q).scaled(holder.transform.basis.get_scale())
	var ap: AnimationPlayer = Catalog.find_player(animal)
	if ap == null:
		return
	var clip_key: StringName = &"_pet_clip"
	var cur_clip: String = str(holder.get_meta(clip_key, ""))
	var clip: String = "Idle"
	if not on_floor:
		clip = "Jump_Start" if vy > 0.4 else ("Jump_Air" if vy < -0.4 else "Jump_Air")
	elif speed > 4.6:
		clip = "Run"
	elif speed > 0.22:
		clip = "Walk"
	if clip == cur_clip:
		# Same clip: keep the stride in step with the real speed so the feet do
		# not skate. Walk is authored around a 2 m/s stride, Run around 5.
		if not ap.is_playing():
			# First play() ran before the body entered the tree, so nothing was
			# playing and every later state change short-circuited here. Re-arm.
			ap.play(clip, 0.1)
		if clip == "Walk":
			ap.speed_scale = clampf(speed / 2.0, 0.55, 1.5)
		elif clip == "Run":
			ap.speed_scale = clampf(speed / 5.0, 0.7, 1.5)
		else:
			ap.speed_scale = 1.0
		return
	if not ap.has_animation(clip):
		for fallback in ["Run", "Walk", "Idle"]:
			if ap.has_animation(fallback):
				clip = fallback
				break
	holder.set_meta(clip_key, clip)
	_pet_clip = clip
	ap.speed_scale = clampf(speed / (2.0 if clip == "Walk" else 5.0), 0.55, 1.5) if clip in ["Walk", "Run"] else 1.0
	ap.play(clip, 0.15)


static func apply_to_model(model_root: Node3D) -> void:
	# Same treatment for bodies that are not a full player node (the CPU line in
	# ROLL RUN instantiates the model alone, with its script stripped).
	if model_root == null:
		return
	var skel: Skeleton3D = _find_skeleton(model_root)
	if skel == null:
		return
	_clear_dummy(skel)
	_set_original_visible(model_root, current == SKIN_ROBOT)
	if STYLES.has(current):
		_build_dummy(skel, str(current))


static func cycle(player: Node3D) -> String:
	var idx: int = available.find(current)
	idx = (idx + 1) % available.size()
	apply(player, str(available[idx]))
	return current


static func request_remote(host: Node, id: String, on_done: Callable) -> void:
	if not REMOTE.has(id):
		on_done.call(null)
		return
	var cache: String = "%s/%s.glb" % [REMOTE_DIR, id]
	if FileAccess.file_exists(cache):
		on_done.call(_instantiate(cache))
		return
	# Nothing is shipped in the build: the first tap streams a single glb and keeps
	# it in the user folder, every later tap is instant.
	_download_mirror(host, id, cache, 0, on_done)


static func _urls_of(id: String) -> Array:
	var u: Variant = REMOTE[id].get("url", "")
	if u is String:
		return [str(u)]
	return u as Array


static func _download_mirror(host: Node, id: String, cache: String, at: int, on_done: Callable) -> void:
	# Three mirrors of the same file (gh-proxy, raw, github.com raw). raw.github is
	# blocked in mainland China often enough that a single URL is a coin flip.
	var urls: Array = _urls_of(id)
	if at >= urls.size():
		on_done.call(null)
		return
	var http: HTTPRequest = HTTPRequest.new()
	http.timeout = 120.0
	host.add_child(http)
	http.request_completed.connect(func(res: int, code: int, _h: PackedStringArray, body: PackedByteArray) -> void:
		http.queue_free()
		if res != HTTPRequest.RESULT_SUCCESS or code != 200 or body.is_empty():
			_download_mirror(host, id, cache, at + 1, on_done)
			return
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(REMOTE_DIR))
		var f: FileAccess = FileAccess.open(cache, FileAccess.WRITE)
		f.store_buffer(body)
		f.close()
		on_done.call(_instantiate(cache))
	)
	http.request(str(urls[at]))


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


const TOON_SHADER: String = "res://assets/shaders/toon.gdshader"
const OUTLINE_SHADER: String = "res://assets/shaders/outline.gdshader"


static func _apply_toon(node: Node3D) -> void:
	# Same treatment the showcase scene uses, minus the hand-tuned camera: every
	# surface keeps its own albedo sheet (the character's colours live in the
	# texture) and gets a two-step cel ramp plus a front-culled outline shell. The
	# outline is thinner on hair and eyes, or a 7.6 MB VRM turns into a black blob.
	var toon_shader: Shader = load(TOON_SHADER) as Shader
	var outline_shader: Shader = load(OUTLINE_SHADER) as Shader
	if toon_shader == null or outline_shader == null:
		return
	for n in _all_meshes(node):
		var mi: MeshInstance3D = n as MeshInstance3D
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var src: Material = mi.get_active_material(i)
			var mat: ShaderMaterial = ShaderMaterial.new()
			mat.shader = toon_shader
			var tex: Texture2D = null
			var col: Color = Color(1, 1, 1)
			if src is BaseMaterial3D:
				tex = (src as BaseMaterial3D).albedo_texture
				col = (src as BaseMaterial3D).albedo_color
			mat.set_shader_parameter("albedo_tex", tex)
			mat.set_shader_parameter("use_tex", tex != null)
			mat.set_shader_parameter("albedo_color", col)
			var low: String = mi.name.to_lower()
			var w: float = 0.0035
			if low.findn("hair") >= 0 or low.findn("ribbon") >= 0:
				w = 0.0016
			elif low.findn("eye") >= 0 or low.findn("face") >= 0:
				w = 0.0012
			var outline: ShaderMaterial = ShaderMaterial.new()
			outline.shader = outline_shader
			outline.set_shader_parameter("width", w)
			mat.next_pass = outline
			mi.set_surface_override_material(i, mat)


static func apply_remote(player: Node3D, id: String, root: Node3D) -> bool:
	var model: Node3D = player.get_node_or_null("PlayerModel") as Node3D
	if model == null or root == null:
		return false
	var dst: Skeleton3D = _find_skeleton(model)
	var src: Skeleton3D = _find_skeleton(root)
	if dst == null or src == null:
		return false
	clear_remote(player)
	# A streamed body is a whole body, so an animal that was being worn has to go:
	# otherwise ALICIA arrives with the fox still standing on the same capsule.
	_clear_pet(player)
	_clear_dummy(dst)
	_set_original_visible(model, false)
	var cfg: Dictionary = REMOTE.get(id, {})
	var yaw: float = float(cfg.get("yaw", 0.0))
	if not is_zero_approx(yaw):
		# glTF faces -Z, which is our controller's forward; VRM is authored facing
		# +Z, so every VRM body arrives walking backwards until it is turned.
		root.rotation_degrees.y += yaw
	if bool(cfg.get("toon", false)):
		_apply_toon(root)
	model.add_child(root)
	root.set_meta(&"skin_remote", true)
	_fit_remote(root, model, dst, float(cfg.get("height", 0.0)))
	# Three ways to make a download move, best first: its own clips, a baked clip
	# library shipped in the build, and only then bone-by-bone retargeting of our
	# rig (which cannot survive a rig whose rest axes disagree with ours).
	var animated: bool = _play_intrinsic(root)
	if not animated and str(cfg.get("anim_lib", "")) != "":
		animated = _attach_clips(id, root, str(cfg["anim_lib"]))
	if not animated and bool(cfg.get("procedural", false)):
		var motion: Node = preload("res://player/anime_motion.gd").new()
		motion.name = "AnimeMotion"
		motion.set_meta(&"skin_remote", true)
		model.add_child(motion)
		motion.call("bind", src)
		animated = true
	if not animated:
		var driver: Node = preload("res://player/remote_rig.gd").new()
		driver.set_meta(&"skin_remote", true)
		model.add_child(driver)
		driver.call("setup", dst, src)
	_remote_root = root
	current = "remote:" + id
	return true


static func _attach_clips(id: String, root: Node3D, lib_path: String) -> bool:
	if not ResourceLoader.exists(lib_path):
		return false
	var lib: AnimationLibrary = load(lib_path) as AnimationLibrary
	if lib == null or lib.get_animation_list().is_empty():
		return false
	var ap: AnimationPlayer = AnimationPlayer.new()
	ap.name = "SkinAnims"
	root.add_child(ap)
	if ap.has_animation_library(&""):
		ap.remove_animation_library(&"")
	ap.add_animation_library(&"", lib)
	ap.set_meta(&"skin_remote", true)
	var first: StringName = _lib_clip(lib, "idle")
	if first == &"":
		first = lib.get_animation_list()[0]
	ap.play(first)
	return true


static func _lib_clip(lib: AnimationLibrary, want: String) -> StringName:
	for c in lib.get_animation_list():
		if str(c).to_lower() == want:
			return c
	return &""


static func _remote_motion(node: Node3D) -> Node:
	var model: Node3D = node.get_node_or_null("PlayerModel") as Node3D
	if model == null:
		return null
	for c in model.get_children():
		if c.has_method("bind") and c.get("speed") != null and c.has_meta(&"skin_remote"):
			return c
	return null


static func _remote_anim(node: Node3D) -> AnimationPlayer:
	var model: Node3D = node.get_node_or_null("PlayerModel") as Node3D
	if model == null:
		return null
	for c in model.get_children():
		if not c.has_meta(&"skin_remote"):
			continue
		var ap: AnimationPlayer = c.get_node_or_null("SkinAnims") as AnimationPlayer
		if ap != null:
			return ap
	return null


static func update_remote(player: Node3D, speed: float, on_floor: bool, vy: float) -> void:
	# Same state machine the animals use. Two drivers can be behind a streamed body:
	# a baked clip library, or the procedural limb swinger for a rig that has
	# neither its own clips nor a shareable rest pose.
	var motion: Node = _remote_motion(player)
	if motion != null:
		motion.set("speed", speed)
		motion.set("on_floor", on_floor)
		motion.set("vy", vy)
		return
	var ap: AnimationPlayer = _remote_anim(player)
	if ap == null:
		return
	var want: String = "idle"
	if not on_floor:
		want = "idle"
	elif speed > 4.6:
		want = "run"
	elif speed > 0.22:
		want = "walk"
	var clip: StringName = _ap_clip(ap, want)
	if clip == &"":
		return
	if ap.current_animation == String(clip):
		if want == "walk":
			ap.speed_scale = clampf(speed / 2.0, 0.6, 1.45)
		elif want == "run":
			ap.speed_scale = clampf(speed / 5.0, 0.75, 1.4)
		return
	ap.speed_scale = 1.0
	ap.play(clip, 0.18)


static func _ap_clip(ap: AnimationPlayer, want: String) -> StringName:
	for c in ap.get_animation_list():
		if str(c).to_lower() == want:
			return c
	return &""


static func _play_intrinsic(n: Node) -> bool:
	for c in n.get_children():
		if c is AnimationPlayer:
			var ap: AnimationPlayer = c as AnimationPlayer
			var clips: PackedStringArray = ap.get_animation_list()
			if clips.is_empty():
				continue
			var clip: String = str(clips[0])
			var anim: Animation = ap.get_animation(clip)
			if anim != null:
				anim.loop_mode = Animation.LOOP_LINEAR
			ap.play(clip)
			return true
		if _play_intrinsic(c):
			return true
	return false


static func clear_remote(player: Node3D) -> void:
	var model: Node3D = player.get_node_or_null("PlayerModel") as Node3D
	if model == null:
		return
	for c in model.get_children():
		if c.has_meta(&"skin_remote"):
			model.remove_child(c)
			c.queue_free()
	_remote_root = null


# Scale the downloaded body to our height and slide it so the hips and the soles
# land where the rig expects them.
static func _fit_remote(root: Node3D, model: Node3D, skel: Skeleton3D, height: float = 0.0) -> void:
	# Everything here happens in PlayerModel space, not world space: the player can
	# be standing anywhere, so world coordinates would drop the body at the origin.
	var inv: Transform3D = model.global_transform.affine_inverse()
	var a: AABB = _walk_aabb(root, inv)
	if a.size.y < 0.001:
		return
	var want: float = height if height > 0.0 else 1.80
	root.scale = root.scale * (want / a.size.y)
	var b: AABB = _walk_aabb(root, inv)
	var hips_i: int = skel.find_bone("hips")
	var skel_x: Transform3D = inv * skel.global_transform
	var hips: Vector3 = (skel_x * skel.get_bone_global_rest(hips_i)).origin if hips_i >= 0 else Vector3.ZERO
	var sole: float = 0.0
	var have: bool = false
	for fb in ["foot.L", "foot.R"]:
		var i: int = skel.find_bone(str(fb))
		if i < 0:
			continue
		var y: float = (skel_x * skel.get_bone_global_rest(i)).origin.y
		sole = y if not have else minf(sole, y)
		have = true
	var c: Vector3 = b.get_center()
	root.position += Vector3(hips.x - c.x, sole - b.position.y, hips.z - c.z)


static func _walk_aabb(root: Node3D, space: Transform3D = Transform3D.IDENTITY) -> AABB:
	var box: AABB = AABB()
	var first: bool = true
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
			var mi: MeshInstance3D = n as MeshInstance3D
			var a: AABB = (space * mi.global_transform) * mi.mesh.get_aabb()
			if first:
				box = a
				first = false
			else:
				box = box.merge(a)
		for ch in n.get_children():
			stack.append(ch)
	return box


static func _find_skeleton(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n as Skeleton3D
	for c in n.get_children():
		var s: Skeleton3D = _find_skeleton(c)
		if s != null:
			return s
	return null


static func _set_original_visible(model: Node3D, on: bool) -> void:
	for mi in _meshes(model):
		if mi.has_meta(&"skin_dummy"):
			continue
		mi.visible = on


static func _meshes(n: Node) -> Array:
	var out: Array = []
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		out.append_array(_meshes(c))
	return out


static func _clear_dummy(skel: Skeleton3D) -> void:
	for c in skel.get_children():
		if c.has_meta(&"skin_dummy"):
			skel.remove_child(c)
			c.queue_free()
	# Skinned shells cannot live under a bone - they have to sit beside the skeleton and
	# point at it - so they are cleared from the model root as well.
	var host: Node = skel.get_parent()
	if host != null:
		for c in host.get_children():
			if c.has_meta(&"skin_dummy"):
				host.remove_child(c)
				c.queue_free()


static func _material(tint: Color = Color(0.94, 0.94, 0.95)) -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	# Plain matte white, the same look as a blank humanoid: no texture, no specular
	# highlights, so the silhouette reads on its own.
	mat.albedo_color = tint
	mat.roughness = 0.85
	mat.metallic = 0.0
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	return mat


static func _build_dummy(skel: Skeleton3D, style_id: String = SKIN_DUMMY) -> void:
	var st: Dictionary = STYLES.get(style_id, STYLES[SKIN_DUMMY])
	var limb_scale: float = float(st["limb"])
	var boxes: bool = bool(st["box"])
	var tint: Color = st["skin"]
	var mat: StandardMaterial3D = _material(tint)

	for entry in LIMBS:
		var a_name: String = str(entry[0])
		var b_name: String = str(entry[1])
		var radius: float = float(entry[2]) * limb_scale
		# Extra length past the far joint, in radii: the hand is not a second
		# object, it is this limb capsule running a little further and closing in
		# a round fist. Anything parented separately to the hand bone inherited
		# that bone's own scale and rotation and sheared off at a random angle.
		var over: float = (float(entry[3]) if entry.size() > 3 else 0.0) * radius
		var ia: int = skel.find_bone(a_name)
		var ib: int = skel.find_bone(b_name)
		if ia < 0 or ib < 0:
			continue
		var ga: Transform3D = skel.get_bone_global_rest(ia)
		var gb: Transform3D = skel.get_bone_global_rest(ib)
		# Direction and length in the parent bone's own space, so the mesh lines up
		# with the joint it hangs from.
		var delta: Vector3 = ga.basis.inverse() * (gb.origin - ga.origin)
		var seg_len: float = delta.length()
		if seg_len < 0.02:
			continue
		var mesh: Mesh = CapsuleMesh.new()
		if boxes:
			var bm: BoxMesh = BoxMesh.new()
			bm.size = Vector3(radius * 1.8, seg_len + radius * 0.6 + over * 2.0, radius * 1.8)
			mesh = bm
		else:
			var cap: CapsuleMesh = mesh as CapsuleMesh
			cap.radius = radius
			# Growing the capsule by 2*over and pushing its centre out by over leaves
			# the proximal end exactly on the joint it hangs from; only the far end
			# reaches, so the limb never grows back into the torso.
			cap.height = maxf(seg_len + over * 2.0, radius * 2.0)
			cap.radial_segments = 14
			cap.rings = 6
		var mi: MeshInstance3D = MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = mat
		mi.set_meta(&"skin_dummy", true)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		var dir: Vector3 = delta.normalized()
		var basis: Basis = Basis.IDENTITY
		if absf(dir.dot(Vector3.UP)) < 0.999:
			basis = Basis(Quaternion(Vector3.UP, dir))
		mi.transform = Transform3D(basis, delta * 0.5 + dir * over)
		_attach(skel, a_name, mi)

	_end_cap(skel, mat, "forearm.L", "hand.L", 0.068 * limb_scale, 0.205)
	_end_cap(skel, mat, "forearm.R", "hand.R", 0.068 * limb_scale, 0.205)

	var body_w: float = 1.0 + 0.55 * (limb_scale - 1.0)
	var square: float = 0.02 if boxes else 0.46
	_torso(skel, mat, body_w, square, 0.00, 0.54, "hips", 1.0, 1.0, 0.80)
	_torso(skel, mat, body_w, square, 0.40, 1.02, "chest", 1.0, 0.76, 1.0)
	# The trunk hangs off the chest bone, so any spine bend walks its hem away from the
	# thigh roots and the butt looks detached while running. A pelvis that hangs off
	# the hips bone - the very joint the legs rotate around - keeps that corner shut no
	# matter what the spine does, because it rotates with the legs' pivot instead of
	# with the ribs.
	_pelvis(skel, mat, body_w, square)

	# Shoulders and the neck column. Without these the slab stops at the chest and
	# there is a visible hole from the collarbone up to the head.
	_collar(skel, mat, limb_scale)

	# Head and hands: spheres read as a blank mannequin head without any face.
	_sphere(skel, "head.001", Vector3(0.0, 0.070, 0.0), float(st["head"]) * 1.05, mat)
	# Hands are the end of the forearm, not a ball parked in the air: a short capsule
	# that continues the forearm's own axis, so the wrist reads as a joint on a limb.


static func _pelvis(skel: Skeleton3D, mat: StandardMaterial3D, body_w: float, square: float) -> void:
	var ih: int = skel.find_bone("hips")
	var ic: int = skel.find_bone("chest")
	if ih < 0 or ic < 0:
		return
	var gh: Transform3D = skel.get_bone_global_rest(ih)
	var gc: Transform3D = skel.get_bone_global_rest(ic)
	# Up the spine, in the hips' own space, same trick as the limb capsules.
	var up: Vector3 = gh.basis.inverse() * (gc.origin - gh.origin)
	if up.length() < 0.10:
		return
	var axis: Vector3 = up.normalized()
	var height: float = 0.235
	var radius: float = 0.138 * body_w
	var mesh: Mesh
	if absf(square - 0.02) < 0.01:
		var bm: BoxMesh = BoxMesh.new()
		bm.size = Vector3(radius * 1.9, height, radius * 1.55)
		mesh = bm
	else:
		var cap: CapsuleMesh = CapsuleMesh.new()
		cap.radius = radius
		cap.height = maxf(height, radius * 2.0)
		cap.radial_segments = 16
		cap.rings = 6
		mesh = cap
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.set_meta(&"skin_dummy", true)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var basis: Basis = Basis.IDENTITY
	if absf(axis.dot(Vector3.UP)) < 0.999:
		basis = Basis(Quaternion(Vector3.UP, axis))
	# Which way the body faces, measured off the feet: the toe sits ahead of the ankle.
	# Pushing the pelvis forward along that line is what stops it reading as a bustle
	# hung off the back; it belongs over the crotch, not behind the tailbone.
	var fwd: Vector3 = Vector3.ZERO
	var it: int = skel.find_bone("toe.L")
	var iff: int = skel.find_bone("foot.L")
	if it >= 0 and iff >= 0:
		var gt: Transform3D = skel.get_bone_global_rest(it)
		var gf: Transform3D = skel.get_bone_global_rest(iff)
		var toe_fwd: Vector3 = gh.basis.inverse() * (gt.origin - gf.origin)
		toe_fwd.y = 0.0
		if toe_fwd.length() > 0.01:
			fwd = toe_fwd.normalized()
	# Centred on the hip joint, a finger forward and a little up: far enough forward to
	# fill the crotch and both thigh tops, back enough that the tail keeps its own line.
	# Pushed forward the whole way it read as a bustle carried in front of the hips.
	mi.transform = Transform3D(basis, axis * 0.030 + fwd * 0.035)
	_attach(skel, "hips", mi)


static func _collar(skel: Skeleton3D, mat: StandardMaterial3D, limb_scale: float) -> void:
	var ic: int = skel.find_bone("chest")
	var inb: int = skel.find_bone("neck")
	if ic < 0 or inb < 0:
		return
	var gc: Transform3D = skel.get_bone_global_rest(ic)
	var gn: Transform3D = skel.get_bone_global_rest(inb)
	var span: Vector3 = gn.origin - gc.origin
	if span.length() < 0.05:
		return
	# The trunk itself already reaches the neck, so this is only the pair of shoulder
	# caps that hide the seam where the arms leave the body.
	var _unused_span: Vector3 = gc.basis.inverse() * (gn.origin - gc.origin)
	_sphere(skel, "upper_arm.L", Vector3.ZERO, 0.082 * limb_scale, mat)
	_sphere(skel, "upper_arm.R", Vector3.ZERO, 0.082 * limb_scale, mat)


static func _box_mesh(skel: Skeleton3D, bone: String, g: Transform3D, mat: StandardMaterial3D, size: Vector3, at: Vector3) -> void:
	if skel.find_bone(bone) < 0:
		return
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = box
	mi.material_override = mat
	mi.set_meta(&"skin_dummy", true)
	mi.position = at
	_attach(skel, bone, mi)


static func _torso_profile(t: float) -> Vector2:
	# Half-width and half-depth at a point along the spine: t 0 at the hips, 1 at the
	# neck. Narrow at the waist, widest over the ribs, a touch narrower at the collar.
	const KEYS: Array = [
		[0.00, 0.150, 0.095],
		[0.20, 0.118, 0.082],
		[0.48, 0.152, 0.098],
		[0.80, 0.172, 0.106],
		[1.02, 0.138, 0.084],
	]
	for i in range(KEYS.size() - 1):
		var a: Array = KEYS[i]
		var b: Array = KEYS[i + 1]
		if t <= float(b[0]) or i == KEYS.size() - 2:
			var f: float = clampf((t - float(a[0])) / maxf(0.001, float(b[0]) - float(a[0])), 0.0, 1.0)
			return Vector2(lerpf(float(a[1]), float(b[1]), f), lerpf(float(a[2]), float(b[2]), f))
	return Vector2(0.138, 0.084)


static func _torso(skel: Skeleton3D, mat: StandardMaterial3D, body_w: float = 1.0, square: float = 0.02, t0: float = 0.0, t1: float = 1.02, parent: String = "chest", radius_k: float = 1.0, tuck_a: float = 1.0, tuck_b: float = 1.0) -> void:
	# A slice of the same trunk, built in skeleton space and fitted into whichever bone
	# it hangs off. The body is assembled from a few of these - belly on the hips, ribs
	# on the chest, a belt on the hips over the join - because a single shell hung off
	# one bone either tears at the tailbone or slides the chest sideways over the belly
	# whenever the run cycle twists the spine.
	var ih: int = skel.find_bone("hips")
	var ic: int = skel.find_bone("chest")
	var inb: int = skel.find_bone("neck")
	if ih < 0 or ic < 0 or inb < 0:
		return
	var gh: Transform3D = skel.get_bone_global_rest(ih)
	var gn: Transform3D = skel.get_bone_global_rest(inb)
	var span: Vector3 = gn.origin - gh.origin
	if span.length() < 0.10:
		return
	var axis: Vector3 = span.normalized()
	var ref: Vector3 = Vector3.FORWARD if absf(Vector3.FORWARD.dot(axis)) < 0.93 else Vector3.RIGHT
	var right: Vector3 = ref.cross(axis).normalized()
	var fwd: Vector3 = right.cross(axis).normalized()
	var ip: int = skel.find_bone(parent)
	if ip < 0:
		return
	var gp: Transform3D = skel.get_bone_global_rest(ip)
	var to_parent: Transform3D = gp.affine_inverse()
	var steps: int = 6
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings: Array = []
	for k in steps:
		var f: float = float(k) / float(steps - 1)
		var t: float = lerpf(t0, t1, f)
		var pd: Vector2 = _torso_profile(t)
		var k_k: float = radius_k
		# Ends can be tucked inward so their rims sit inside the neighbouring slice
		# instead of standing proud of it as a lip that catches the light.
		if k == 0:
			k_k *= tuck_a
		elif k == steps - 1:
			k_k *= tuck_b
		var hw: float = pd.x * body_w * k_k
		var hd: float = pd.y * body_w * k_k
		var c: Vector3 = gh.origin + axis * (span.length() * t)
		var pts: Array = []
		var cuts: Array = [[1.0, square], [square, 1.0], [-square, 1.0], [-1.0, square], [-1.0, -square], [-square, -1.0], [square, -1.0], [1.0, -square]]
		for p2 in cuts:
			var wp: Vector3 = c + right * (hw * float(p2[0])) + fwd * (hd * float(p2[1]))
			pts.append(to_parent * wp)
		rings.append(pts)
	for r in range(rings.size() - 1):
		var a: Array = rings[r]
		var b: Array = rings[r + 1]
		for j in range(8):
			var j2: int = (j + 1) % 8
			for v in [a[j], a[j2], b[j2], b[j2], b[j], a[j]]:
				st.add_vertex(v)
	for ring_idx in [0, rings.size() - 1]:
		var ring: Array = rings[ring_idx]
		var c2: Vector3 = Vector3.ZERO
		for v in ring:
			c2 += v
		c2 /= float(ring.size())
		for j in range(8):
			var j2: int = (j + 1) % 8
			for v in [c2, ring[j], ring[j2]]:
				st.add_vertex(v)
	st.generate_normals()
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.set_meta(&"skin_dummy", true)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_attach(skel, parent, mi)


static func _attach(skel: Skeleton3D, bone: String, item: Node3D) -> void:
	var att: BoneAttachment3D = BoneAttachment3D.new()
	att.name = "SkinBone_%s" % bone
	att.set_meta(&"skin_dummy", true)
	att.bone_name = bone
	skel.add_child(att)
	att.add_child(item)


static func _end_cap(skel: Skeleton3D, mat: StandardMaterial3D, from_bone: String, bone: String, radius: float, length: float) -> void:
	# The hand: a fatter capsule that continues the forearm's own axis and stops at the
	# far joint. It has to hang off the FOREARM, not off the hand bone - the hand bone in
	# this rig carries its own scale and sits out at the fingertip, so anything parented
	# to it lands off the axis at a random angle. Parenting to the forearm keeps the
	# capsule exactly collinear with the arm, which is the only thing that reads as a hand.
	var ia: int = skel.find_bone(from_bone)
	var ib: int = skel.find_bone(bone)
	if ia < 0 or ib < 0:
		return
	var ga: Transform3D = skel.get_bone_global_rest(ia)
	var gb: Transform3D = skel.get_bone_global_rest(ib)
	var delta: Vector3 = ga.basis.inverse() * (gb.origin - ga.origin)
	if delta.length() < 0.06:
		return
	var dir: Vector3 = delta.normalized()
	var cap: CapsuleMesh = CapsuleMesh.new()
	cap.radius = radius
	cap.height = maxf(length, radius * 2.0)
	cap.radial_segments = 14
	cap.rings = 6
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = cap
	mi.material_override = mat
	mi.set_meta(&"skin_dummy", true)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var basis: Basis = Basis.IDENTITY
	if absf(dir.dot(Vector3.UP)) < 0.999:
		basis = Basis(Quaternion(Vector3.UP, dir))
	mi.transform = Transform3D(basis, delta - dir * (length * 0.5))
	_attach(skel, from_bone, mi)


static func _sphere(skel: Skeleton3D, bone: String, at: Vector3, radius: float, mat: StandardMaterial3D) -> void:
	if skel.find_bone(bone) < 0:
		return
	var ball: SphereMesh = SphereMesh.new()
	ball.radius = radius
	ball.height = radius * 2.0
	ball.radial_segments = 18
	ball.rings = 10
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = ball
	mi.material_override = mat
	mi.set_meta(&"skin_dummy", true)
	mi.position = at
	_attach(skel, bone, mi)
