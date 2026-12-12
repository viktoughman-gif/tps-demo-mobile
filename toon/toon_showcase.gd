extends Node3D
## 三渲二（cel shading）展示场景。
## - 直接拖进编辑器或从 sandbox 里跳过来都能看；
## - 命令行 `--shot=/abs/path.png` 会渲染两帧后存图并退出（给无头/CI 用）；
## - `--angle=35` 可换朝向。

const MODEL := "res://assets/toon/alicia.glb"
const TOON := "res://assets/shaders/toon.gdshader"
const OUTLINE := "res://assets/shaders/outline.gdshader"

var _shot := ""
var _angle := 180.0
var _frames := 0
var _pivot: Node3D

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shot="):
			_shot = a.substr(7)
		elif a.begins_with("--angle="):
			_angle = float(a.substr(8))

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.87, 0.89, 0.94)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.66, 0.72, 0.86)
	env.ambient_light_energy = 0.9
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(16, 16)
	ground.mesh = plane
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.80, 0.82, 0.87)
	gm.roughness = 1.0
	gm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ground.material_override = gm
	add_child(ground)

	_pivot = Node3D.new()
	_pivot.rotation_degrees.y = _angle
	add_child(_pivot)

	var model: Node3D = load(MODEL).instantiate()
	_pivot.add_child(model)
	_apply_toon(model)

	var cam := Camera3D.new()
	cam.fov = 32.0
	add_child(cam)
	cam.position = Vector3(0.0, 1.30, 3.10)
	cam.look_at(Vector3(0.0, 1.18, 0.0))

	# 没人给参数时缓慢自转，方便肉眼看描边/明暗带
	if _shot == "":
		var spin := create_tween().set_loops()
		spin.tween_property(_pivot, "rotation_degrees:y", _angle + 360.0, 18.0).from(_angle)


func _process(_d: float) -> void:
	if _shot == "":
		return
	_frames += 1
	if _frames < 12:
		return
	var img := get_viewport().get_texture().get_image()
	img.save_png(_shot)
	print("SHOT_SAVED ", _shot)
	_shot = ""
	get_tree().quit()


func _apply_toon(node: Node) -> void:
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node
		var count := mi.mesh.get_surface_count() if mi.mesh else 0
		for i in count:
			var src := mi.get_active_material(i)
			var mat := ShaderMaterial.new()
			mat.shader = load(TOON)
			var tex: Texture2D = null
			var col := Color(1, 1, 1)
			if src is BaseMaterial3D:
				tex = src.albedo_texture
				col = src.albedo_color
			if tex != null:
				mat.set_shader_parameter("albedo_tex", tex)
				mat.set_shader_parameter("use_tex", true)
			else:
				mat.set_shader_parameter("use_tex", false)
			mat.set_shader_parameter("albedo_color", col)

			var outline := ShaderMaterial.new()
			outline.shader = load(OUTLINE)
			var w := 0.0035
			if mi.name.findn("hair") >= 0 or mi.name.findn("ribbon") >= 0:
				w = 0.0016
			elif mi.name.findn("eye") >= 0 or mi.name.findn("face") >= 0:
				w = 0.0012
			outline.set_shader_parameter("width", w)
			mat.next_pass = outline

			mi.set_surface_override_material(i, mat)
	for child in node.get_children():
		_apply_toon(child)
