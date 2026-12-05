extends Control

# Full-screen hand-off between menu and play. Switching scenes compiles shaders
# and builds the whole level, which used to lock the frame: the button stayed
# pressed and the last rendered image froze with no hint that anything was
# happening. This paints a spinner first, then lets the scene load behind it.

const SPIN_PERIOD: float = 1.15

var title: String = "LOADING"
var note: String = ""
var ratio: float = -1.0
var _angle: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	z_index = 90
	visible = false
	set_process(false)


func open(with_title: String) -> void:
	title = with_title
	note = ""
	ratio = -1.0
	visible = true
	_angle = 0.0
	set_process(true)
	move_to_front()
	queue_redraw()


func set_title(with_title: String) -> void:
	title = with_title
	queue_redraw()


func set_note(text: String) -> void:
	note = text
	queue_redraw()


func set_progress(value: float) -> void:
	ratio = clampf(value, 0.0, 1.0)
	queue_redraw()


func close() -> void:
	visible = false
	set_process(false)


func _process(delta: float) -> void:
	_angle = fmod(_angle + delta * TAU / SPIN_PERIOD, TAU)
	queue_redraw()


func _draw() -> void:
	var size: Vector2 = get_viewport_rect().size
	var center: Vector2 = size * 0.5
	var s: float = clampf(minf(size.x, size.y) / 540.0, 0.75, 1.65)
	var font: Font = ThemeDB.fallback_font

	draw_rect(Rect2(Vector2.ZERO, size), Color(0.022, 0.030, 0.045, 0.94))

	# Three arcs offset by 120 degrees: reads as a spinner even at 2 fps, where a
	# single rotating arc would just blink.
	var radius: float = 42.0 * s
	for i in range(3):
		var start: float = _angle + float(i) * TAU / 3.0
		draw_arc(center, radius, start, start + TAU / 6.0, 24, Color(0.95, 0.55, 0.24, 0.95), 4.0 * s, true)
	draw_arc(center, radius * 0.55, 0.0, TAU, 40, Color(1, 1, 1, 0.10), 2.0 * s, true)

	var title_size: int = int(34.0 * s)
	var title_w: float = font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, title_size).x
	draw_string(font, Vector2(center.x - title_w * 0.5, center.y - radius - 46.0 * s), title, HORIZONTAL_ALIGNMENT_LEFT, -1, title_size, Color(0.95, 0.96, 1.0, 0.95))

	if ratio >= 0.0:
		var bar_w: float = 260.0 * s
		var bar_h: float = 8.0 * s
		var bar: Rect2 = Rect2(Vector2(center.x - bar_w * 0.5, center.y + radius + 26.0 * s), Vector2(bar_w, bar_h))
		draw_rect(bar, Color(1, 1, 1, 0.14))
		draw_rect(Rect2(bar.position, Vector2(bar_w * ratio, bar_h)), Color(0.95, 0.55, 0.24, 0.95))
		var pct: String = "%d%%" % int(ratio * 100.0)
		var pct_size: int = int(24.0 * s)
		var pct_w: float = font.get_string_size(pct, HORIZONTAL_ALIGNMENT_LEFT, -1, pct_size).x
		draw_string(font, Vector2(center.x - pct_w * 0.5, center.y + radius + 68.0 * s), pct, HORIZONTAL_ALIGNMENT_LEFT, -1, pct_size, Color(0.85, 0.89, 0.96, 0.9))

	if note != "":
		var note_size: int = int(22.0 * s)
		var note_w: float = font.get_string_size(note, HORIZONTAL_ALIGNMENT_LEFT, -1, note_size).x
		draw_string(font, Vector2(center.x - note_w * 0.5, center.y + radius + (86.0 if ratio < 0.0 else 104.0) * s), note, HORIZONTAL_ALIGNMENT_LEFT, -1, note_size, Color(0.70, 0.75, 0.85, 0.9))
