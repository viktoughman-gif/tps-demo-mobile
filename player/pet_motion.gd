extends Node

# The Kobo animals ship sixteen clips, and their Idle is not an idle in the
# Pixar sense: measured over the whole 4 s loop the feet travel 0.6 mm and only
# the head turns. Playing it is correct and looks like a statue.
#
# This layer sits on top of the AnimationPlayer and adds a real skeletal breath:
# chest, neck and head rotate by a couple of degrees on offset phases, hips shift
# their weight. It runs after the player has written its pose (process priority
# beats it), so the offsets are applied on top instead of replacing the clip.
# Nothing else moves: no bobbing of the whole body, which is what a floating
# statue looks like.

var skeleton: Skeleton3D = null
var _t: float = 0.0
var _chest: int = -1
var _neck: int = -1
var _head: int = -1
var _hips: int = -1


func _ready() -> void:
	process_priority = 20
	set_process(false)


func bind(skel: Skeleton3D) -> void:
	skeleton = skel
	if skeleton == null:
		set_process(false)
		return
	_chest = skeleton.find_bone("chest")
	_neck = skeleton.find_bone("neck")
	_head = skeleton.find_bone("head")
	_hips = skeleton.find_bone("hips")
	set_process(true)


func _process(delta: float) -> void:
	if skeleton == null:
		return
	_t += delta
	_tilt(_chest, Vector3.RIGHT, deg_to_rad(1.8) * sin(_t * 1.5))
	_tilt(_neck, Vector3.RIGHT, deg_to_rad(2.4) * sin(_t * 1.5 + 0.5))
	_tilt(_head, Vector3.UP, deg_to_rad(3.2) * sin(_t * 0.55))
	_tilt(_head, Vector3.RIGHT, deg_to_rad(1.4) * sin(_t * 1.1 + 1.2))
	_tilt(_hips, Vector3.FORWARD, deg_to_rad(1.2) * sin(_t * 1.5 + 1.7))


func _tilt(idx: int, axis: Vector3, angle: float) -> void:
	if idx < 0 or absf(angle) < 0.0001:
		return
	var q: Quaternion = skeleton.get_bone_pose_rotation(idx)
	skeleton.set_bone_pose_rotation(idx, q * Quaternion(axis, angle))
