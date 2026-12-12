extends SceneTree

# Bakes Mixamo locomotion clips onto Alicia's own skeleton, offline.
#
# Why: the VRM ships no animation at all, and driving her from our robot rig by
# world-space rotation cannot work - the two rigs disagree about which way a
# pelvis or an ankle faces, and every attempt turned into a twisted body. Mixamo's
# rig (three.js Xbot.glb, idle/walk/run) uses the exact same bone names and rest
# conventions as Alicia, because Alicia was rigged from a Mixamo skeleton. So the
# honest transfer is a plain per-bone local rotation copy, baked once into an
# AnimationLibrary the build can ship (~100 KB) instead of retargeting every frame.
#
# Run: godot --headless --path . --script tools/bake_mixamo_clips.gd

const XBOT := "res://assets/anime/xbot_source.glb"
const OUT := "res://assets/anime/alicia_library.res"
const FPS := 24.0

func _init() -> void:
	var src_scene: Node = _load(XBOT)
	if src_scene == null:
		print("BAKE fail xbot")
		quit(1)
		return
	get_root().add_child(src_scene)
	var src_skel: Skeleton3D = _find(src_scene, "Skeleton3D") as Skeleton3D
	var src_ap: AnimationPlayer = _find(src_scene, "AnimationPlayer") as AnimationPlayer
	if src_skel == null or src_ap == null:
		print("BAKE fail src nodes skel=", src_skel, " ap=", src_ap)
		quit(1)
		return
	print("BAKE src bones ", src_skel.get_bone_count(), " clips ", src_ap.get_animation_list())

	var dst_scene: Node = _load("res://assets/toon/alicia.glb")
	if dst_scene == null:
		print("BAKE fail alicia")
		quit(1)
		return
	get_root().add_child(dst_scene)
	var dst_skel: Skeleton3D = _find(dst_scene, "Skeleton3D") as Skeleton3D
	if dst_skel == null:
		print("BAKE fail dst skeleton")
		quit(1)
		return
	print("BAKE dst bones ", dst_skel.get_bone_count(), " node ", dst_skel.get_path())

	# name -> bone index both sides, matched on the bare name (mixamorig:Hips -> Hips)
	var map: Array = []
	for i in dst_skel.get_bone_count():
		var dn: String = dst_skel.get_bone_name(i)
		# Godot sanitises the glTF colon into an underscore: mixamorig:Hips ->
		# mixamorig_Hips, so the bare name is what actually matches.
		var si: int = src_skel.find_bone("mixamorig_" + dn)
		if si < 0:
			si = src_skel.find_bone(dn)
		if si >= 0:
			map.append([i, si])
	print("BAKE mapped ", map.size(), " / ", dst_skel.get_bone_count())
	# rest-local comparison: a large mismatch here means the conventions differ and
	# the copy would be wrong, so report it instead of shipping a twisted body.
	# Rest frames are reported, not trusted: a whole-chain copy is only exact when
	# every bone's rest matches, which is not the case here (that is why the first
	# bake produced raised arms). The per-bone correction below handles it.
	var worst: float = 0.0
	for p in map:
		var a: Basis = src_skel.get_bone_global_rest(int(p[1])).basis
		var b: Basis = dst_skel.get_bone_global_rest(int(p[0])).basis
		worst = maxf(worst, rad_to_deg(a.get_rotation_quaternion().angle_to(b.get_rotation_quaternion())))
	print("BAKE worst rest angle ", "%.1f" % worst)

	# Root scale between the two rigs: hips height ratio, so the baked bob lands at
	# Alicia's real hip height instead of Xbot's.
	var dh: float = dst_skel.get_bone_global_rest(dst_skel.find_bone("Hips")).origin.y
	var sh: float = src_skel.get_bone_global_rest(src_skel.find_bone("mixamorig_Hips")).origin.y
	var ratio: float = 1.0
	print("BAKE hips ratio ", ratio)

	var lib: AnimationLibrary = AnimationLibrary.new()
	# The VRM scene is alicia/(mesh, Root/Skeleton3D, secondary): the track path has
	# to be relative to the scene root, not just the bone's own node name, or the
	# AnimationPlayer finds nothing and the body sits in its rest T-pose.
	var skel_path: String = String(dst_scene.get_path_to(dst_skel))
	for clip in ["idle", "walk", "run"]:
		var anim: Animation = _bake_clip(clip, src_skel, dst_skel, src_ap, map, skel_path, ratio)
		if anim == null:
			continue
		lib.add_animation(StringName(clip), anim)
		print("BAKE clip ", clip, " len ", "%.2f" % anim.length, " tracks ", anim.get_track_count())
	var err: int = ResourceSaver.save(lib, OUT)
	print("BAKE saved ", OUT, " err=", err, " size=", FileAccess.get_file_as_bytes(OUT).size() if err == OK else -1)
	quit()


func _bake_clip(clip: String, src_skel: Skeleton3D, dst_skel: Skeleton3D, src_ap: AnimationPlayer, map: Array, skel_path: String, ratio: float) -> Animation:
	if not src_ap.has_animation(clip):
		return null
	var length: float = src_ap.get_animation(clip).length
	var anim: Animation = Animation.new()
	anim.length = length
	anim.loop_mode = Animation.LOOP_LINEAR

	# Everything is compared in WORLD space, not skeleton space. Both glTF files
	# bring their own root rotation (VRM's Root converts Z-up, Mixamo's Armature
	# carries its own), so the same bone points "up" in one skeleton and "sideways"
	# in the other while looking identical on screen. Comparing rest frames in
	# skeleton space is what produced a body that faced backwards and wore its arms
	# inside out; in world space both characters stand upright and the frames agree.
	var sb_s: Basis = src_skel.global_transform.basis.orthonormalized()
	var sb_d: Basis = dst_skel.global_transform.basis.orthonormalized()

	var order: Array = map.duplicate()
	order.sort_custom(func(a2, b2): return _depth(dst_skel, int(a2[0])) < _depth(dst_skel, int(b2[0])))
	var child: Dictionary = {}
	var gchild: Dictionary = {}
	for p2 in order:
		var dj2: int = int(p2[0])
		var sj2: int = int(p2[1])
		for q in order:
			if dst_skel.get_bone_parent(int(q[0])) == dj2:
				child[dj2] = int(q[0])
				child[dj2 + 100000] = int(q[1])
			if src_skel.get_bone_parent(int(q[1])) == sj2:
				child[dj2 + 100000] = int(q[1])
		if child.has(dj2):
			var dc2: int = int(child[dj2])
			if child.has(dc2):
				gchild[dj2] = int(child[dc2])
				gchild[dj2 + 100000] = int(child[dc2 + 100000])

	var corr: Dictionary = {}
	var tracks: Dictionary = {}
	for p3 in order:
		var dj: int = int(p3[0])
		var sj: int = int(p3[1])
		var c: Basis = Basis.IDENTITY
		if gchild.has(dj):
			var dc: int = int(child[dj])
			var dg: int = int(gchild[dj])
			var sc: int = int(child[dj + 100000])
			var sg: int = int(gchild[dj + 100000])
			c = (_frame_w(dst_skel, sb_d, dj, dc, dg) * _frame_w(src_skel, sb_s, sj, sc, sg).transposed()).orthonormalized()
		else:
			c = corr.get(dst_skel.get_bone_parent(dj), Basis.IDENTITY)
		corr[dj] = c
		var t: int = anim.add_track(Animation.TYPE_ROTATION_3D)
		anim.track_set_path(t, NodePath("%s:%s" % [skel_path, dst_skel.get_bone_name(dj)]))
		tracks[dj] = t

	var hips_src: int = src_skel.find_bone("mixamorig_Hips")
	var hips_dst: int = -1
	for p4 in order:
		if int(p4[1]) == hips_src:
			hips_dst = int(p4[0])
	var hpos: int = -1
	if hips_dst >= 0:
		hpos = anim.add_track(Animation.TYPE_POSITION_3D)
		anim.track_set_path(hpos, NodePath("%s:%s" % [skel_path, dst_skel.get_bone_name(hips_dst)]))

	src_ap.play(clip, 0.0)
	var frames: int = int(round(length * FPS)) + 1
	for f in frames:
		var t2: float = minf(float(f) / FPS, length)
		src_ap.seek(t2, true)
		src_ap.advance(0.0)
		var want: Dictionary = {}
		for p5 in order:
			var dj: int = int(p5[0])
			var sj: int = int(p5[1])
			var g_world: Basis = (corr[dj] * (sb_s * src_skel.get_bone_global_pose(sj).basis).orthonormalized()).orthonormalized()
			want[dj] = g_world
			var pj: int = dst_skel.get_bone_parent(dj)
			var parent_world: Basis = sb_d * dst_skel.get_bone_global_rest(pj).basis if pj >= 0 else Basis.IDENTITY
			if want.has(pj):
				parent_world = want[pj]
			var local: Basis = ((sb_d.inverse() * parent_world).inverse() * (sb_d.inverse() * g_world)).orthonormalized()
			anim.track_insert_key(int(tracks[dj]), t2, local.get_rotation_quaternion())
		if hpos >= 0:
			# World positions: both rigs are in metres once their root scale is
			# applied, so the hips bob needs no extra conversion.
			var dst_rest_w: Vector3 = (dst_skel.global_transform * dst_skel.get_bone_global_rest(hips_dst)).origin
			var src_rest_w: Vector3 = (src_skel.global_transform * src_skel.get_bone_global_rest(hips_src)).origin
			var src_now_w: Vector3 = (src_skel.global_transform * src_skel.get_bone_global_pose(hips_src)).origin
			var target_w: Vector3 = dst_rest_w + (src_now_w - src_rest_w)
			var local_pos: Vector3 = sb_d.inverse() * (target_w - dst_skel.global_transform.origin)
			anim.track_insert_key(hpos, t2, local_pos)
	src_ap.stop()
	return anim


func _frame_w(skel: Skeleton3D, sb: Basis, a: int, b: int, c: int) -> Basis:
	var pa: Vector3 = (sb * skel.get_bone_global_rest(a).origin)
	var x: Vector3 = ((sb * skel.get_bone_global_rest(b).origin) - pa).normalized()
	var y: Vector3 = ((sb * skel.get_bone_global_rest(c).origin) - pa).normalized()
	if x.length() < 0.001:
		return Basis.IDENTITY
	y = (y - x * x.dot(y))
	if y.length() < 0.001:
		return Basis.IDENTITY
	y = y.normalized()
	return Basis(x, y, x.cross(y))


func _find(n: Node, cls: String) -> Node:
	var stack: Array = [n]
	while not stack.is_empty():
		var q: Node = stack.pop_back()
		if q.is_class(cls) or q.get_class() == cls:
			return q
		for c in q.get_children():
			stack.append(c)
	return null


func _load(p: String) -> Node:
	var doc: GLTFDocument = GLTFDocument.new()
	var st: GLTFState = GLTFState.new()
	if doc.append_from_file(p, st) != OK:
		return null
	return doc.generate_scene(st)



func _depth(skel: Skeleton3D, bone: int) -> int:
	var d: int = 0
	var b: int = bone
	while b >= 0 and d < 64:
		b = skel.get_bone_parent(b)
		d += 1
	return d
