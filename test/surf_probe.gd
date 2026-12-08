extends Node
func _ready():
	var o = load("res://roll/roll.gd").new()
	for z in [0.0,0.09,0.5,1.5,2.2993,4.0,8.0,16.0,24.0,32.0,41.0,41.359,45.0]:
		print("z=%8.3f y=%8.3f" % [z, o._surface_y(z)])
	get_tree().quit()
