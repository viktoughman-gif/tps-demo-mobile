extends Node3D

# Laser impact effect. Instances are recycled instead of freed, so a robot
# shooting at the player does not allocate five particle systems per hit — that
# allocation was what made enemy attacks hitch on a phone.

static var POOL: Array = []
const MAX_POOL: int = 3

@onready var light_rays: CPUParticles3D = $LightRays
@onready var animation_player: AnimationPlayer = $AnimationPlayer

var _camera: Camera3D = null
var _running: bool = false


# Instances stay parented to the scene and are only hidden, so a shot never
# touches the scene tree and the ten particle materials never have to be rebuilt.
static func take() -> Node3D:
	for candidate in POOL:
		if is_instance_valid(candidate) and not candidate._running and not candidate.visible:
			return candidate
	return null


func _ready() -> void:
	_camera = get_viewport().get_camera_3d()
	if not POOL.has(self):
		POOL.append(self)
	visible = false
	process_mode = Node.PROCESS_MODE_DISABLED


func start() -> void:
	if _running:
		return
	_running = true
	visible = true
	process_mode = Node.PROCESS_MODE_INHERIT
	animation_player.play(&"blast")
	# Timer-based instead of awaiting animation_finished: the signal is not
	# reliable when the frame rate collapses, which left the effect visible
	# forever and piled up particle systems.
	var anim: Animation = animation_player.get_animation(&"blast")
	var dur: float = anim.length if anim != null else 1.0
	await get_tree().create_timer(maxf(dur, 0.75)).timeout
	_running = false
	_recycle()


func _process(_delta: float) -> void:
	if is_instance_valid(_camera):
		light_rays.look_at(_camera.global_transform.origin)


func _anim_len() -> float:
	var anim: Animation = animation_player.get_animation(&"blast")
	return anim.length if anim != null else -1.0


func _recycle() -> void:
	visible = false
	process_mode = Node.PROCESS_MODE_DISABLED
