extends Node

# One place for button feel: a short tick and a press-down bounce, applied to every
# BaseButton that appears in the tree, and exposed so hand-built panels (the row
# scene draws its keys itself) can play the same sound.

const CLICK: String = "res://ui/click.wav"

static var _instance: Node = null

var _players: Array[AudioStreamPlayer] = []
var _next: int = 0
var _hooked: Dictionary = {}


func _ready() -> void:
	_instance = self
	var stream: AudioStream = null
	if ResourceLoader.exists(CLICK):
		stream = load(CLICK)
	for i in 4:
		var p: AudioStreamPlayer = AudioStreamPlayer.new()
		p.stream = stream
		p.bus = "Master"
		p.volume_db = -6.0
		add_child(p)
		_players.append(p)
	get_tree().node_added.connect(_on_node_added)
	_scan(get_tree().root)


static func tick() -> void:
	if _instance == null or _instance._players.is_empty():
		return
	var p: AudioStreamPlayer = _instance._players[_instance._next]
	_instance._next = (_instance._next + 1) % _instance._players.size()
	if p.stream != null:
		# A little pitch scatter so a row of taps does not sound like one clone.
		p.pitch_scale = randf_range(0.93, 1.07)
		p.volume_db = -6.0 + randf_range(-2.0, 1.0)
		p.play()


func bounce(control: Control, amount: float = 0.94) -> Tween:
	# Down fast, back with a slight overshoot: a straight tween reads as dead.
	if control == null or not is_instance_valid(control):
		return null
	var base: Vector2 = control.scale if control.has_meta(&"fx_base") == false else (control.get_meta(&"fx_base") as Vector2)
	if not control.has_meta(&"fx_base"):
		control.set_meta(&"fx_base", control.scale)
	control.pivot_offset = control.size * 0.5
	var t: Tween = control.create_tween()
	t.tween_property(control, "scale", base * amount, 0.06).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_property(control, "scale", base * 1.04, 0.08).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_property(control, "scale", base, 0.10).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
	return t


func _scan(node: Node) -> void:
	_hook(node)
	for c in node.get_children():
		_scan(c)


func _on_node_added(node: Node) -> void:
	_hook(node)


func _hook(node: Node) -> void:
	if not (node is BaseButton):
		return
	var id: int = node.get_instance_id()
	if _hooked.has(id):
		return
	_hooked[id] = true
	var button: BaseButton = node
	button.pressed.connect(func() -> void:
		tick()
		)
	button.button_down.connect(func() -> void:
		bounce(button as Control, 0.95)
		)
