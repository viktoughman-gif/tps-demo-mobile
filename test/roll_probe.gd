extends Node

const SCENE: PackedScene = preload("res://roll/roll.tscn")


func _ready() -> void:
	await _run("coping  walls ON ", false)
	await _run("coping  walls OFF", true)
	await _run("basket  walls ON ", false)
	await _run("basket  walls OFF", true)
	print("probe done")
	get_tree().quit()


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _run(tag: String, off: bool) -> void:
	var scene: Node = SCENE.instantiate()
	add_child(scene)
	await _frames(20)
	if off:
		for b in scene.get_children():
			var co: CollisionShape3D = null
			for c in b.get_children():
				if c is CollisionShape3D:
					co = c
			if co != null and co.shape is ConcavePolygonShape3D:
				(b as CollisionObject3D).collision_layer = 0
	var player: Node3D = scene.get("player") as Node3D
	var at: Vector3 = Vector3(-5.15, 9.2 + 0.9, -8.0) if tag.begins_with("coping") else Vector3(-4.5, 9.2 + 1.2, -1.6)
	if player != null:
		player.global_position = at
		player.velocity = Vector3.ZERO
	await _frames(45)
	var total: float = 0.0
	for i in 40:
		await get_tree().process_frame
		total += Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	print("PROBE %s phys %.2f ms" % [tag, total / 40.0])
	scene.queue_free()
	await _frames(10)
