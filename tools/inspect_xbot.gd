extends SceneTree
func _init():
	var ps = load("res://assets/anime/xbot_source.glb")
	if ps == null:
		print("NO PS"); quit(); return
	var inst = ps.instantiate()
	var sk: Skeleton3D = null
	for n in inst.find_children("*", "Skeleton3D", true, false):
		sk = n
	print("SKEL=", sk.name, " bones=", sk.get_bone_count())
	var ap: AnimationPlayer = null
	for n in inst.find_children("*", "AnimationPlayer", true, false):
		ap = n
	print("AP=", ap.name)
	for c in ap.get_animation_list():
		var a: Animation = ap.get_animation(c)
		print("clip ", c, " len=", a.length, " tracks=", a.get_track_count())
		for i in range(min(3, a.get_track_count())):
			print("   path=", a.track_get_path(i), " type=", a.track_get_type(i))
	for i in sk.get_bone_count():
		if i < 8:
			print("bone ", i, " ", sk.get_bone_name(i), " pos=", sk.get_bone_rest(i).origin)
	quit()
