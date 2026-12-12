extends Node

# Procedural locomotion for a humanoid body that ships no animation at all.
#
# Why not retarget the robot rig: the two skeletons disagree about rest orientation
# everywhere (her arms rest in a T-pose, rotate the other way round on the same axis,
# and the whole skeleton sits under a VRM root rotation), and every matrix-level
# transfer I tried either folded her in half or played her inside out.
#
# Why this works: nothing is copied. Each frame the limb is rotated about a WORLD
# axis (X = forward swing, Y = twist) by an angle driven by the movement state, and
# the resulting world orientation is converted back to a local bone pose. World axes
# are unambiguous no matter which way the bone's own frame points, so there is no
# mirrored-limb class of bug left to fix.

const AXIS_X := Vector3(1, 0, 0)

var skel: Skeleton3D = null
var speed: float = 0.0
var on_floor: bool = true
var vy: float = 0.0

var _t: float = 0.0
var _sb: Basis = Basis.IDENTITY          # skeleton -> model space
var _rest_l: Dictionary = {}             # bone idx -> local rest basis
var _rest_g: Dictionary = {}             # bone idx -> global rest basis
var _desired: Dictionary = {}            # bone idx -> global basis written this frame
var _b: Dictionary = {}                  # role -> bone idx


func bind(s: Skeleton3D) -> void:
	skel = s
	_sb = s.global_transform.basis.orthonormalized()
	_b.clear()
	# Bone names differ per rig family: a Mixamo export says "LeftArm", a humanoid
	# profile would say "LeftUpperArm". Both spellings are tried, so the same driver
	# works on either.
	var aliases: Dictionary = {
		"Hips": ["Hips", "hips"],
		"Spine": ["Spine", "spine", "Spine1"],
		"Neck": ["Neck", "neck"],
		"Head": ["Head", "head"],
		"LeftUpperArm": ["LeftUpperArm", "LeftArm", "upper_arm.L"],
		"LeftLowerArm": ["LeftLowerArm", "LeftForeArm", "forearm.L"],
		"LeftHand": ["LeftHand", "hand.L"],
		"RightUpperArm": ["RightUpperArm", "RightArm", "upper_arm.R"],
		"RightLowerArm": ["RightLowerArm", "RightForeArm", "forearm.R"],
		"RightHand": ["RightHand", "hand.R"],
		"LeftUpperLeg": ["LeftUpperLeg", "LeftUpLeg", "thigh.L"],
		"LeftLowerLeg": ["LeftLowerLeg", "LeftLeg", "shin.L"],
		"LeftFoot": ["LeftFoot", "foot.L"],
		"RightUpperLeg": ["RightUpperLeg", "RightUpLeg", "thigh.R"],
		"RightLowerLeg": ["RightLowerLeg", "RightLeg", "shin.R"],
		"RightFoot": ["RightFoot", "foot.R"],
	}
	for role in aliases.keys():
		for nm in aliases[role]:
			var i: int = s.find_bone(str(nm))
			if i >= 0:
				_b[role] = i
				_rest_l[i] = s.get_bone_rest(i).basis
				_rest_g[i] = s.get_bone_global_rest(i).basis
				break
	process_priority = 900
	set_process(true)


func _process(delta: float) -> void:
	if skel == null or not is_instance_valid(skel):
		return
	var run: float = clampf((speed - 4.4) / 1.6, 0.0, 1.0)
	var walk: float = clampf(speed / 2.0, 0.0, 1.0)
	var amp: float = lerpf(0.0, 1.0, walk)
	var stride: float = lerpf(0.9, 1.45, run)
	_t += delta * (0.55 + stride * 1.25) * (1.0 if on_floor else 0.6)
	var p: float = _t * TAU
	_desired.clear()

	# Hips: bob twice per stride, plus the slight rise when running.
	var bob: float = (0.018 + 0.022 * run) * sin(p * 2.0) * amp
	if not on_floor:
		bob = 0.02
	var hips: int = int(_b.get("Hips", -1))
	if hips >= 0:
		var up: Vector3 = (_sb.inverse() * Vector3(0, 1, 0)).normalized()
		skel.set_bone_pose_position(hips, skel.get_bone_rest(hips).origin + up * bob)

	# Legs: thigh swings about world X, knee only folds backwards.
	_limb("LeftUpperLeg", "LeftLowerLeg", sin(p) * (0.42 + 0.22 * run) * amp, maxf(0.0, sin(p + 1.4)) * (0.55 + 0.25 * run) * amp)
	_limb("RightUpperLeg", "RightLowerLeg", sin(p + PI) * (0.42 + 0.22 * run) * amp, maxf(0.0, sin(p + PI + 1.4)) * (0.55 + 0.25 * run) * amp)
	# Feet: a small counter-rotation so the sole stays flat-ish.
	_limb("LeftFoot", "", -sin(p) * 0.12 * amp, 0.0)
	_limb("RightFoot", "", -sin(p + PI) * 0.12 * amp, 0.0)

	# Arms. Her rest pose is a T-pose (arms straight out), so an idle that only
	# "sways" leaves her standing like a scarecrow. A constant drop about the world
	# forward axis brings the arms to an A-pose first; the walk swing rides on top.
	var fwd: Vector3 = (_sb.inverse() * Vector3(0, 0, 1)).normalized()
	_limb("LeftUpperArm", "LeftLowerArm", sin(p + PI) * (0.30 + 0.16 * run) * amp + 0.055 * sin(_t * 1.1), 0.22 * amp + 0.05, fwd, 1.18)
	_limb("RightUpperArm", "RightLowerArm", sin(p) * (0.30 + 0.16 * run) * amp + 0.055 * sin(_t * 1.1 + 1.0), 0.22 * amp + 0.05, fwd, -1.18)

	# Torso/neck: two degrees of counter-sway while walking.
	_limb("Spine", "", sin(p) * 0.045 * amp, 0.0)
	_limb("Neck", "", sin(p) * 0.05 * amp + 0.02 * sin(_t * 2.2), 0.0)


func _limb(upper: String, lower: String, swing: float, fold: float, base_axis: Vector3 = Vector3.ZERO, base_angle: float = 0.0) -> void:
	var ui: int = int(_b.get(upper, -1))
	if ui < 0 or not _rest_g.has(ui):
		return
	var axis: Vector3 = (_sb.inverse() * AXIS_X).normalized()
	# The bone is turned from its own rest orientation about a world axis; the axis
	# sign is flipped for the right side so both legs stride the same way.
	var dir: float = 1.0
	if upper.begins_with("Right"):
		dir = -1.0
	var base: Basis = Basis.IDENTITY
	if base_axis != Vector3.ZERO and not is_zero_approx(base_angle):
		base = Basis(Quaternion(base_axis.normalized(), base_angle))
	var g_up: Basis = (Basis(Quaternion(axis, swing * dir)) * base * _rest_g[ui]).orthonormalized()
	var pj: int = skel.get_bone_parent(ui)
	var pg: Basis = _desired.get(pj, _rest_g.get(pj, Basis.IDENTITY))
	skel.set_bone_pose_rotation(ui, (pg.inverse() * g_up).orthonormalized().get_rotation_quaternion())
	_desired[ui] = g_up
	if lower != "":
		var li: int = int(_b.get(lower, -1))
		if li < 0 or not _rest_g.has(li):
			return
		# Knee/elbow folds about the same world axis but always in one direction, so
		# the joint can never hyper-extend the wrong way.
		var g_lo: Basis = (Basis(Quaternion(axis, (swing + fold) * dir)) * base * _rest_g[li]).orthonormalized()
		skel.set_bone_pose_rotation(li, (g_up.inverse() * g_lo).orthonormalized().get_rotation_quaternion())
		_desired[li] = g_lo
