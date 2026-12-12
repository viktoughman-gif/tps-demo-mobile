extends SceneTree
# 世界空间重定向烘焙：把 Xbot 的 Mixamo 动画按“每帧世界旋转”拷贝到她身上。
# 她的骨架静止旋转全是单位四元数，但骨骼布局本身处在一个旋转过的坐标系里，
# 所以先求一个全局对齐 R（她 -> Xbot 的静止坐标系差），逐帧做 FK 后写回局部。

const SRC := "res://assets/anime/xbot_source.glb"
const ALI := "res://assets/toon/alicia.glb"
const DST := "res://assets/skins/alicia_lib.res"
const KEEP := ["idle", "walk", "run"]
const NFRAME := 24

var xs: Skeleton3D
var sk: Skeleton3D
var ap: AnimationPlayer
var xorder: Array[int] = []
var aorder: Array[int] = []

func _init() -> void:
	var x: Node = load(SRC).instantiate()
	xs = x.find_child("Skeleton3D", true, false)
	ap = x.find_child("AnimationPlayer", true, false)
	var al: Node = load(ALI).instantiate()
	sk = al.find_child("Skeleton3D", true, false)
	_order(xs, xorder)
	_order(sk, aorder)

	var R: Basis = _frame_align()
	print("R=", R.get_rotation_quaternion())
	for probe in ["LeftArm", "RightArm", "LeftUpLeg", "Spine"]:
		print("  check ", probe, " her_rest_dir=", _dir(sk, sk.find_bone(probe)), " -> R*dir=", (R * _dir(sk, sk.find_bone(probe))).snapped(Vector3(0.01,0.01,0.01)), "  xbot=", _dir(xs, xs.find_bone("mixamorig_" + probe)))

	var lib := AnimationLibrary.new()
	for clip in KEEP:
		if not ap.has_animation(clip):
			continue
		var src: Animation = ap.get_animation(clip)
		var keys := {}
		for i in src.get_track_count():
			if src.track_get_type(i) != Animation.TYPE_ROTATION_3D:
				continue
			var bn: String = str(src.track_get_path(i)).get_slice(":", 1).replace("mixamorig_", "")
			if sk.find_bone(bn) < 0:
				continue
			var arr := []
			for k in src.track_get_key_count(i):
				arr.append([src.track_get_key_time(i, k), src.track_get_key_value(i, k)])
			keys[bn] = arr
		var out := Animation.new()
		out.length = src.length
		# 逐帧采样
		var frames: int = max(6, int(src.length * NFRAME))
		var samples := {}   # bone -> [[t, quat]]
		for fi in frames + 1:
			var t: float = src.length * float(fi) / float(frames)
			# Xbot 世界旋转
			var xw := {}
			for bi in xorder:
				var nm: String = xs.get_bone_name(bi)
				var short: String = nm.replace("mixamorig_", "")
				var q: Quaternion = _eval(keys.get(short, []), t)
				var rest_q: Quaternion = xs.get_bone_rest(bi).basis.get_rotation_quaternion()
				var p: int = xs.get_bone_parent(bi)
				var pw: Basis = xw[xs.get_bone_name(p)] if p >= 0 else Basis.IDENTITY
				xw[nm] = pw * Basis(rest_q * q)
			# 她：世界 = R * xw * R^-1
			var aw := {}
			for bi in aorder:
				var nm: String = sk.get_bone_name(bi)
				var target: Basis = R * xw.get("mixamorig_" + nm, Basis.IDENTITY) * R.inverse()
				var p: int = sk.get_bone_parent(bi)
				var pw: Basis = aw[sk.get_bone_name(p)] if p >= 0 else Basis.IDENTITY
				var local: Basis = pw.inverse() * target
				aw[nm] = target
				var nq: Quaternion = local.get_rotation_quaternion()
				if not samples.has(nm):
					samples[nm] = []
				samples[nm].append([t, nq])
		# 写入轨道
		var bind := {}
		for bn in samples:
			if sk.find_bone(bn) < 0:
				continue
			var tr2: int = out.add_track(Animation.TYPE_ROTATION_3D)
			out.track_set_path(tr2, NodePath("Root/Skeleton3D:" + bn))
			bind[bn] = tr2
			for s in samples[bn]:
				out.track_insert_key(tr2, s[0], s[1])
		print(clip, " -> tracks=", out.get_track_count(), " len=", out.length)
		lib.add_animation(clip, out)
	var err: int = ResourceSaver.save(lib, DST)
	print("saved err=", err, " size=", FileAccess.get_file_as_bytes(DST).size())
	quit()

func _order(s: Skeleton3D, out: Array[int]) -> void:
	var seen := {}
	var guard: int = 0
	while out.size() < s.get_bone_count() and guard < 200:
		guard += 1
		for i in s.get_bone_count():
			if seen.has(i):
				continue
			var p: int = s.get_bone_parent(i)
			if p < 0 or seen.has(p):
				seen[i] = true
				out.append(i)

func _eval(keys: Array, t: float) -> Quaternion:
	if keys.is_empty():
		return Quaternion.IDENTITY
	if t <= keys[0][0]:
		return keys[0][1]
	for i in range(1, keys.size()):
		if t <= keys[i][0]:
			var a: Quaternion = keys[i - 1][1]
			var b: Quaternion = keys[i][1]
			var w: float = (t - keys[i - 1][0]) / max(0.0001, keys[i][0] - keys[i - 1][0])
			return a.slerp(b, w)
	return keys[keys.size() - 1][1]

func _dir(s: Skeleton3D, b: int) -> Vector3:
	var p: int = s.get_bone_parent(b)
	var own: Vector3 = s.get_bone_rest(b).origin
	if p < 0:
		return own.normalized()
	return (own - s.get_bone_rest(p).origin).normalized()

func _frame_align() -> Basis:
	var a1: Vector3 = _dir(sk, sk.find_bone("Spine"))
	var a2: Vector3 = _dir(sk, sk.find_bone("LeftUpLeg"))
	var b1: Vector3 = _dir(xs, xs.find_bone("mixamorig_Spine"))
	var b2: Vector3 = _dir(xs, xs.find_bone("mixamorig_LeftUpLeg"))
	var fa := Basis(a1, (a2 - a1 * a1.dot(a2)).normalized(), a1.cross((a2 - a1 * a1.dot(a2)).normalized()))
	var fb := Basis(b1, (b2 - b1 * b1.dot(b2)).normalized(), b1.cross((b2 - b1 * b1.dot(b2)).normalized()))
	return fb * fa.transposed()
