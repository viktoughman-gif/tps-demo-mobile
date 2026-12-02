extends Label

# Frame budget readout shared by every scene. The four numbers separate the two
# very different kinds of "it got slow": PROC means our own code is burning the
# frame, PHYS means the solver is, and DC climbing with a steady PROC means the
# phone is being asked to draw too much.

var _t: float = 0.0
var _show_dc: bool = true


func _ready() -> void:
	add_theme_font_size_override("font_size", 20)
	add_theme_color_override("font_color", Color(0.72, 0.86, 1.0, 0.80))
	add_theme_color_override("font_outline_color", Color(0.02, 0.03, 0.05, 0.88))
	add_theme_constant_override("outline_size", 5)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	text = ""


func _process(delta: float) -> void:
	_t += delta
	if _t < 0.5:
		return
	_t = 0.0
	var proc_ms: int = int(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
	var phys_ms: int = int(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
	var calls: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var prims: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
	text = "FPS %d  PROC %dms  PHYS %dms  DC %d  PR %d" % [
		int(Engine.get_frames_per_second()), proc_ms, phys_ms, calls, prims
	]
