extends Node

# Numeric check of the arrow orientation rule from seats around the deck. Mirrors
# roll.gd: _row_point / _row_axis / _arrow_point, then the same sign decision, and
# reports whether each arrow ends up pointing away from the row's centre on screen.

const TOP_Y: float = 21.0

func _row_point(d: float) -> Vector3:
	var centre: Vector3 = Vector3(0.0, TOP_Y + 1.35, 0.35)
	var ang: float = d * 0.40
	return centre + Vector3(-4.2 * sin(ang), 0.06 * d * d, 0.92 * d * d)

func _row_axis() -> Vector3:
	return (_row_point(0.35) - _row_point(-0.35)).normalized()

func _arrow_point(dir: int) -> Vector3:
	var n: int = 5
	var p: Vector3 = _row_point(float(dir) * maxf(1.6, float(n) * 0.5 - 0.5))
	p.x -= float(dir) * 2.05
	p.y -= 0.10
	return p

func _screen_x(cam_pos: Vector3, cb: Basis, p: Vector3) -> float:
	var fwd: Vector3 = -cb.z
	var depth: float = (p - cam_pos).dot(fwd)
	if absf(depth) < 0.001:
		return 0.0
	return (p - cam_pos).dot(cb.x) / depth

func _pose(name: String, from: Vector3, at: Vector3) -> void:
	var cb: Basis = Basis.looking_at(at - from, Vector3.UP)
	var axis: Vector3 = _row_axis()
	var ctr: Vector3 = _row_point(0.0)
	var cl: Vector3 = _arrow_point(-1)
	var cr: Vector3 = _arrow_point(1)
	var sx_l: float = axis.dot(cb.x) * -1.0
	var sx_r: float = axis.dot(cb.x) * 1.0
	var fb_l: bool = absf(sx_l) < 0.06
	var fb_r: bool = absf(sx_r) < 0.06
	if fb_l:
		sx_l = _screen_x(from, cb, cl) - _screen_x(from, cb, ctr)
	if fb_r:
		sx_r = _screen_x(from, cb, cr) - _screen_x(from, cb, ctr)
	var tl: float = 0.0 if sx_l >= 0.0 else PI
	var tr: float = 0.0 if sx_r >= 0.0 else PI
	var px_l: float = _screen_x(from, cb, cl) - _screen_x(from, cb, ctr)
	var px_r: float = _screen_x(from, cb, cr) - _screen_x(from, cb, ctr)
	print("%-13s L sx=%+.3f%s turn=%s px=%+.2f | R sx=%+.3f%s turn=%s px=%+.2f" % [
		name, sx_l, " fb" if fb_l else "   ", "LEFT " if tl > 0.1 else "RIGHT",
		px_l, sx_r, " fb" if fb_r else "   ", "LEFT " if tr > 0.1 else "RIGHT", px_r])

func _ready() -> void:
	var at: Vector3 = _row_point(0.0)
	_pose("chase", Vector3(0.0, TOP_Y + 3.4, -5.7), at)
	_pose("under_front", Vector3(0.0, TOP_Y - 6.0, 8.0), at)
	_pose("under_left", Vector3(-11.0, TOP_Y - 6.5, 3.2), at)
	_pose("under_right", Vector3(11.0, TOP_Y - 6.5, 3.2), at)
	_pose("under_back", Vector3(0.0, TOP_Y - 6.5, -7.0), at)
	_pose("under_centre", at + Vector3(0.0, -7.0, 0.0), at)
	_pose("above", Vector3(0.0, TOP_Y + 8.0, 13.0), at)
	_pose("left_high", Vector3(-15.0, TOP_Y + 3.0, 9.0), at)
	_pose("right_high", Vector3(15.0, TOP_Y + 3.0, 9.0), at)
	print("done")
	get_tree().quit()
