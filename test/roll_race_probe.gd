extends Node

var scene: Node = null
var body: RigidBody3D = null
var t: float = 0.0
var tick: float = 0.0


func _ready() -> void:
	scene = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	await get_tree().process_frame
	await get_tree().process_frame
	scene.set("_state", "prepare")
	scene.set("_armed", 0)
	scene.set("_drop_point", Vector3(0.0, 9.2 + 2.6, 0.35))
	scene.call("_drop_all")
	var racers: Array = scene.get("_racers")
	body = racers[0]["body"]
	print("KIND = %s" % str(racers[0]["id"]))
	var n: int = 0
	for c in body.get_children():
		if c is CollisionShape3D:
			n += 1
	print("collision shapes = %d" % n)
	set_physics_process(true)


func _physics_process(delta: float) -> void:
	if body == null or not is_instance_valid(body):
		return
	t += delta
	tick += delta
	if tick >= 0.5:
		tick = 0.0
		print("RACE t=%.1f x=%.1f z=%.1f y=%.2f vz=%.1f vy=%.1f spin=%.1f" % [
			t, body.global_position.x, body.global_position.z, body.global_position.y,
			body.linear_velocity.z, body.linear_velocity.y, body.angular_velocity.length()])
	if t > 10.0:
		get_tree().quit()
