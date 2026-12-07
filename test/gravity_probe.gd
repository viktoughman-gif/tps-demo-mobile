extends Node3D

# Does the body actually fall at 9.8 m/s^2? Drop two identical spheres from 10 m,
# one with gravity_scale 1, one with 1.15, and read the speed after one second.

var a: RigidBody3D
var b: RigidBody3D
var t: float = 0.0


func _ready() -> void:
	a = _drop(1.0, Vector3(-1.5, 10.0, 0.0))
	b = _drop(1.15, Vector3(1.5, 10.0, 0.0))


func _drop(scale: float, at: Vector3) -> RigidBody3D:
	var body: RigidBody3D = RigidBody3D.new()
	body.gravity_scale = scale
	body.mass = 1.5
	body.linear_damp = 0.02
	body.angular_damp = 0.02
	body.position = at
	var cs: CollisionShape3D = CollisionShape3D.new()
	var sp: SphereShape3D = SphereShape3D.new()
	sp.radius = 0.47
	cs.shape = sp
	body.add_child(cs)
	add_child(body)
	return body


func _physics_process(delta: float) -> void:
	t += delta
	if t >= 1.0:
		print("PROBE gravity_scale 1.00 -> vy %.2f m/s (expected 9.80)" % a.linear_velocity.y)
		print("PROBE gravity_scale 1.15 -> vy %.2f m/s (expected 11.27)" % b.linear_velocity.y)
		print("PROBE physics ticks = %s  default_gravity = %s" % [
			str(ProjectSettings.get_setting("physics/common/physics_ticks_per_second")),
			str(ProjectSettings.get_setting("physics/3d/default_gravity"))])
		get_tree().quit()
