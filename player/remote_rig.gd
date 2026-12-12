extends Node

# Runtime retargeting for third-party rigged characters.
#
# Downloaded glTF humans never share our 145-bone robot names, so nothing lines up
# by itself. This node copies the *motion* instead of the skeleton: for every
# mapped bone it takes our animated pose relative to our rest pose, re-expresses
# that rotation in the downloaded rig's rest frame, and writes it as a local pose.
# Bone lengths stay the downloaded character's own, only the joint rotations are
# borrowed.

var src: Skeleton3D            # the player's animated skeleton
var dst: Skeleton3D            # the downloaded character's skeleton
var pairs: Array = []          # [[dst_bone, src_bone], ...] in parent-first order
var corr: Dictionary = {}      # dst_bone -> Basis, rest-pose correction
var _cache: Dictionary = {}


func setup(motion: Skeleton3D, target: Skeleton3D) -> void:
	src = motion
	dst = target
	pairs = build_pairs(motion, target)
	corr = build_rest_correction(motion, target, pairs)
	# Run late in the frame so the AnimationTree has already posed the source.
	process_priority = 900


func _process(_delta: float) -> void:
	if src == null or dst == null:
		return
	if not is_instance_valid(src) or not is_instance_valid(dst):
		return
	_cache.clear()
	for pair in pairs:
		var dj: int = int(pair[0])
		var sj: int = int(pair[1])
		var s_rest: Basis = src.get_bone_global_rest(sj).basis
		var s_now: Basis = src.get_bone_global_pose(sj).basis
		var delta: Basis = (s_rest.inverse() * s_now).orthonormalized()
		var d_rest: Basis = dst.get_bone_global_rest(dj).basis
		var base: Basis = d_rest
		if corr.has(dj):
			base = (corr[dj] * d_rest).orthonormalized()
		var want: Basis = (base * delta).orthonormalized()
		var pj: int = dst.get_bone_parent(dj)
		var parent_basis: Basis = Basis.IDENTITY
		if pj >= 0:
			if _cache.has(pj):
				parent_basis = _cache[pj]
			else:
				parent_basis = dst.get_bone_global_rest(pj).basis
		var local: Basis = (parent_basis.inverse() * want).orthonormalized()
		_cache[dj] = want
		dst.set_bone_pose_rotation(dj, local.get_rotation_quaternion())
	if OS.has_environment("SKIN_DEBUG") and Engine.get_process_frames() % 20 == 0 and pairs.size() > 0:
		var sj0: int = int(pairs[0][1])
		var dj0: int = int(pairs[0][0])
		var ia: int = src.find_bone("upper_arm.R")
		var ib: int = dst.find_bone("upper_arm.R")
		# also verify the bone we drove in the imported rig
		var imp: int = dst.find_bone("Skeleton_arm_joint_R__2_")
		print("RT hips delta=", (src.get_bone_global_rest(sj0).basis.inverse() * src.get_bone_global_pose(sj0).basis).get_rotation_quaternion(),
			" arm delta=", (src.get_bone_global_rest(ia).basis.inverse() * src.get_bone_global_pose(ia).basis).get_rotation_quaternion(),
			" arm dstpose=", dst.get_bone_pose_rotation(ib),
			" imported_arm pose=", dst.get_bone_pose_rotation(imp) if imp >= 0 else "n/a",
			" pairs=", pairs.size())


# ---------------------------------------------------------------- name mapping

static func build_pairs(motion: Skeleton3D, target: Skeleton3D) -> Array:
	var out: Array = []
	# Our rig has canonical names (hips / thigh.L / upper_arm.R); downloaded ones do
	# not. Whichever side is non-canonical gets role-guessed, then mapped across.
	if motion.find_bone("hips") >= 0 and motion.find_bone("upper_arm.L") >= 0:
		for ti in _role_of(target).keys():
			var role: String = str(_role_of(target)[ti])
			var mi: int = motion.find_bone(role)
			if mi >= 0:
				out.append([int(ti), mi])
	else:
		for mi in _role_of(motion).keys():
			var role: String = str(_role_of(motion)[mi])
			var ti: int = target.find_bone(role)
			if ti >= 0:
				out.append([ti, int(mi)])
	# Writer order must be parent-first so a child reads its parent's new pose.
	out.sort_custom(func(a, b): return _depth(target, int(a[0])) < _depth(target, int(b[0])))
	return out


# Downloaded humans rest in a T-pose, our rig rests with the arms hanging, so
# copying motion alone leaves the body starched. Rotate each limb root so the limb
# points where our rig's own rest pose points, and carry the same rotation down the
# whole limb (shoulder/elbow/wrist must turn together or the arm folds).
static func build_rest_correction(motion: Skeleton3D, target: Skeleton3D, pair_list: Array) -> Dictionary:
	var out: Dictionary = {}
	for side in ["L", "R"]:
		for root_role in ["upper_arm.%s", "thigh.%s"]:
			var role: String = str(root_role) % side
			# motion is our rig (canonical names), target is the download
			var sj: int = motion.find_bone(role)
			if sj < 0:
				continue
			var dj: int = -1
			for p in pair_list:
				if int(p[1]) == sj:
					dj = int(p[0])
					break
			if dj < 0:
				continue
			var rot: Basis = _limb_rotation(motion, target, sj, dj, pair_list)
			if rot == Basis.IDENTITY:
				continue
			var prefixes: Array = ["upper_arm", "forearm", "hand"] if "upper_arm" in role else ["thigh", "shin", "foot", "toe"]
			for p in pair_list:
				var bone_name: String = motion.get_bone_name(int(p[1]))
				for pre in prefixes:
					if bone_name.begins_with(str(pre)) and bone_name.ends_with(".%s" % side):
						out[int(p[0])] = rot
						break
	return out


static func _limb_rotation(motion: Skeleton3D, target: Skeleton3D, sj: int, dj: int, pair_list: Array) -> Basis:
	var child_pair: Array = []
	for q in pair_list:
		if motion.get_bone_parent(int(q[1])) == sj:
			child_pair = q
			break
	if child_pair.is_empty():
		return Basis.IDENTITY
	var dm: Vector3 = (motion.get_bone_global_rest(int(child_pair[1])).origin - motion.get_bone_global_rest(sj).origin).normalized()
	var dt: Vector3 = (target.get_bone_global_rest(int(child_pair[0])).origin - target.get_bone_global_rest(dj).origin).normalized()
	if dm.length() < 0.001 or dt.length() < 0.001:
		return Basis.IDENTITY
	if dm.dot(dt) > 0.98:
		return Basis.IDENTITY
	return Basis(Quaternion(dt, dm))


static func _depth(skel: Skeleton3D, bone: int) -> int:
	var d: int = 0
	var b: int = bone
	while b >= 0 and d < 64:
		b = skel.get_bone_parent(b)
		d += 1
	return d


# Walk the downloaded skeleton from its root and name joints by their role in the
# body, ignoring whatever the exporter called them.
static func _role_of(skel: Skeleton3D) -> Dictionary:
	var order: Array = _dfs_order(skel)
	var plan: Dictionary = {}
	var torso: Array = []
	var neck: Array = []
	var arms: Dictionary = {"L": [], "R": []}
	var legs: Dictionary = {"L": [], "R": []}
	for b in order:
		var n: String = skel.get_bone_name(int(b)).to_lower()
		# Side has to be read before anything else: VRM/Mixamo rigs spell it out as
		# a word ("leftarm", "rightupleg"), our own rig as a suffix ("upper_arm.l").
		# Guessing from the last letter alone put every right arm in the left list,
		# because "leftarm" and "rightarm" both end in "m".
		var side: String = ""
		if n.begins_with("left") or n.contains("_l") or n.contains(".l") or n.ends_with("_left"):
			side = "L"
		elif n.begins_with("right") or n.contains("_r") or n.contains(".r") or n.ends_with("_right"):
			side = "R"
		var side_key: String = side if side != "" else "L"
		# Fingers are part of the arm chain by name but not one of the three joints
		# the motion transfer has a slot for; collecting them pushed the whole
		# right arm out of the three-slot window and left it frozen.
		var finger: bool = false
		for k in ["finger", "thumb", "index", "middle", "ring", "pinky"]:
			if k in n:
				finger = true
				break
		if "torso" in n or "spine" in n or "hip" in n:
			torso.append(int(b))
		elif "neck" in n or "head" in n:
			neck.append(int(b))
		elif finger:
			continue
		elif "arm" in n or "hand" in n:
			arms[side_key].append(int(b))
		elif "leg" in n or "foot" in n or "toe" in n:
			legs[side_key].append(int(b))
	# torso chain: hips -> spine1 -> spine2 -> chest
	var torso_roles: Array = ["hips", "spine1", "spine2", "chest"]
	for i in mini(torso.size(), torso_roles.size()):
		plan[torso[i]] = torso_roles[i]
	# neck chain: neck -> head
	var neck_roles: Array = ["neck", "head.001"]
	for i in mini(neck.size(), neck_roles.size()):
		plan[neck[i]] = neck_roles[i]
	for side in ["L", "R"]:
		var arm_roles: Array = ["upper_arm.%s", "forearm.%s", "hand.%s"]
		var a: Array = arms[side]
		for i in mini(a.size(), arm_roles.size()):
			plan[a[i]] = str(arm_roles[i]) % side
		var leg_roles: Array = ["thigh.%s", "shin.%s", "foot.%s", "toe.%s"]
		var l: Array = legs[side]
		for i in mini(l.size(), leg_roles.size()):
			plan[l[i]] = str(leg_roles[i]) % side
	return plan


static func _dfs_order(skel: Skeleton3D) -> Array:
	var out: Array = []
	var roots: Array = []
	for b in range(skel.get_bone_count()):
		if skel.get_bone_parent(b) < 0:
			roots.append(b)
	for r in roots:
		_walk(skel, int(r), out)
	return out


static func _walk(skel: Skeleton3D, bone: int, out: Array) -> void:
	out.append(bone)
	for b in range(skel.get_bone_count()):
		if skel.get_bone_parent(b) == bone:
			_walk(skel, b, out)
