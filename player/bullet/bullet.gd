class_name Bullet
extends CharacterBody3D


const BULLET_VELOCITY: float = 20.0

# Recycling keeps the whole round alive between shots, so firing no longer has to
# allocate mesh/particle buffers in the exact frame the player taps FIRE.
static var POOL: Array = []
const MAX_POOL: int = 6

var time_alive: float = 5.0
var shooter_id: int = 0
var fx_mode: bool = false
var hit: bool = false

@onready var animation_player: AnimationPlayer = $AnimationPlayer
@onready var collision_shape: CollisionShape3D = $CollisionShape3D
@onready var omni_light: OmniLight3D = $OmniLight3D


static func take() -> CharacterBody3D:
	while POOL.size() > 0:
		var candidate = POOL.pop_back()
		if is_instance_valid(candidate) and candidate.get_parent() == null:
			return candidate
	return null


func _is_server() -> bool:
	# A pooled round is armed while it is still outside the tree (it is added right
	# after), and `multiplayer` is null there. Calling multiplayer.is_server() at
	# that moment raised "Cannot call method 'is_server' on a null value", which
	# aborted arm() halfway: the round stayed at the muzzle with its physics tick
	# off, and the shot looked like it never happened. Worse, that error fired inside
	# the first FIRE press, which is the frame the page died on.
	if not is_inside_tree():
		return true
	var api: MultiplayerAPI = multiplayer
	return api != null and api.is_server()


func _ready() -> void:
	# Everything the original demo had: the round's own blue OmniLight, the trail,
	# the six GPU emitters of the blast and the explosion animation. None of it is
	# muted; the freeze was the arm() null-multiplayer error above, not the light.
	# A guest is not the server, and the old gate here switched the round's physics
	# off entirely: the round never travelled, never timed out and never exploded,
	# so its blast stayed frozen in the air where it was fired. Each peer simulates
	# the rounds it fired itself; the peers that did not fire see the tracer and the
	# impact sent over the network instead.
	set_physics_process(true)
	collision_shape.disabled = false


func arm() -> void:
	hit = false
	time_alive = 5.0
	visible = true
	# The prewarmed couple of rounds start at 2% size so their first frame is
	# invisible; every real shot gets the full scale back.
	scale = Vector3.ONE
	if animation_player != null:
		animation_player.play(&"RESET")
	# The prewarmed rounds keep their light off while they are parked, so nothing
	# flashes in front of the lens during loading; every real shot lights up again.
	if omni_light != null:
		omni_light.visible = true
	set_physics_process(true)
	if collision_shape != null:
		collision_shape.disabled = false


func _physics_process(delta: float) -> void:
	if hit:
		return
	time_alive -= delta
	if time_alive < 0.0:
		hit = true
		explode.rpc()
	var displacement: Vector3 = -delta * BULLET_VELOCITY * transform.basis.z
	var col: KinematicCollision3D = move_and_collide(displacement)
	if col:
		var collider: Node3D = col.get_collider() as Node3D
		if collider != null and collider.has_method(&"hit_by"):
			# Damage goes through Net, which broadcasts it; calling hit_by locally on
			# the shooter's peer means the health change is decided in one place.
			collider.call(&"hit_by", shooter_id)
		elif collider and collider.has_method(&"hit"):
			collider.hit.rpc()
		collision_shape.disabled = true
		explode.rpc()
		hit = true


@rpc("call_local")
func explode() -> void:
	animation_player.play(&"explode")
	if not fx_mode:
		var net: Node = get_tree().get_root().get_node_or_null("Net")
		if net != null and net.has_method("send_impact"):
			net.send_impact(global_position)


func destroy() -> void:
	# Pooling used to be server-only, so a guest's finished blast never went away.
	# It is now local: each peer recycles the rounds it simulated itself.
	if POOL.size() >= MAX_POOL:
		queue_free()
		return
	hit = true
	set_physics_process(false)
	if collision_shape != null:
		collision_shape.disabled = true
	if animation_player != null:
		animation_player.play(&"RESET")
	visible = false
	var parent: Node = get_parent()
	if parent != null:
		parent.remove_child(self)
	POOL.append(self)
