extends Node

# Drops the player's sphere the same way the game does, then logs speed and spin
# once a second, so "it feels weightless" can be checked against numbers.

var scene: Node = null
var body: RigidBody3D = null
var t: float = 0.0
var tick: float = 0.0


func _ready() -> void:
	scene = load("res://roll/roll.tscn").instantiate()
	add_child(scene)
	await get_tree().process_frame
	await get_tree().process_frame
	var rec: Dictionary = scene.call("_add_racer", "TEST", "sphere", Vector3(0.0, 9.2 + 1.4, 0.35))
	body = rec["body"]
	set_physics_process(true)


func _physics_process(delta: float) -> void:
	if body == null or not is_instance_valid(body):
		return
	t += delta
	tick += delta
	if tick >= 0.5:
		tick = 0.0
		print("RACE t=%.1f z=%.1f y=%.1f vz=%.1f vy=%.1f spin=%.1f" % [
			t, body.global_position.z, body.global_position.y,
			body.linear_velocity.z, body.linear_velocity.y,
			body.angular_velocity.length()])
	if t > 6.0:
		get_tree().quit()
