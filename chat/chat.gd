extends Node3D

# Robot chat room: a lit stage with one robot and a chat box.
# Speech input uses the browser speech recogniser through JavaScriptBridge
# (Safari/Chrome ship one); replies come from a small on-device rule table so
# the scene works with no server and no key. Swap CHAT_ENDPOINT + key to route
# the same text to a real model.

signal replace_main_scene(resource: PackedScene)
signal quit

const FONT_PATH: String = "res://chat/cjk.ttf"
const ENDPOINT: String = ""  # e.g. https://api.deepseek.com/chat/completions
const API_KEY: String = ""
const MODEL: String = "deepseek-chat"

const JS_INSTALL: String = """
window.__gstt = { text: "", done: 0, err: "", active: 0 };
window.__gsttStart = function () {
	var R = window.SpeechRecognition || window.webkitSpeechRecognition;
	if (!R) { window.__gstt.err = "unsupported"; return 0; }
	try {
		var r = new R();
		r.lang = "zh-CN";
		r.interimResults = true;
		r.continuous = true;
		r.onresult = function (e) {
			var t = "";
			for (var i = e.resultIndex; i < e.results.length; i++) { t += e.results[i][0].transcript; }
			window.__gstt.text = t;
		};
		r.onerror = function (e) { window.__gstt.err = e.error; window.__gstt.active = 0; };
		r.onend = function () { window.__gstt.active = 0; window.__gstt.done = 1; };
		window.__grec = r;
		window.__gstt.text = "";
		window.__gstt.done = 0;
		window.__gstt.err = "";
		window.__gstt.active = 1;
		r.start();
		return 1;
	} catch (err) { window.__gstt.err = "" + err; return 0; }
};
window.__gsttStop = function () { try { window.__grec.stop(); } catch (e) {} };
"""

const JS_LLM: String = """
window.__llm = { state: "absent", prog: "", err: "", out: "", busy: 0, id: "" };
window.__llmTiers = [
	{ id: "Qwen2.5-0.5B-Instruct-q4f16_1-MLC", label: "Q0.5B" },
	{ id: "Qwen2.5-1.5B-Instruct-q4f16_1-MLC", label: "Q1.5B" },
	{ id: "Qwen2.5-3B-Instruct-q4f16_1-MLC", label: "Q3B" }
];
window.__llmLoad = async function (index) {
	if (window.__llm.state === "loading") { return; }
	if (!navigator.gpu) { window.__llm.err = "这个浏览器没有 WebGPU"; window.__llm.state = "error"; return; }
	window.__llm.state = "loading"; window.__llm.err = ""; window.__llm.prog = "加载运行时…";
	try {
		if (!window.__webllm) { window.__webllm = await import("https://esm.run/@mlc-ai/web-llm"); }
		var mlc = window.__webllm;
		var opts = { initProgressCallback: function (r) { window.__llm.prog = (r && (r.text || "")) || ""; } };
		try {
			if (mlc.prebuiltAppConfig && mlc.prebuiltAppConfig.model_list) {
				opts.appConfig = { model_list: mlc.prebuiltAppConfig.model_list.map(function (m) {
					var c = Object.assign({}, m);
					if (c.model_url) { c.model_url = c.model_url.replace("https://huggingface.co", "https://hf-mirror.com"); }
					return c;
				}) };
			}
		} catch (e) {}
		var id = window.__llmTiers[index].id;
		window.__llmEngine = await mlc.CreateMLCEngine(id, opts);
		window.__llm.id = id; window.__llm.state = "ready"; window.__llm.prog = "就绪";
	} catch (e) {
		window.__llm.err = (e && e.message) ? e.message : ("" + e);
		window.__llm.state = "error";
	}
};
window.__llmAsk = async function (text) {
	var eng = window.__llmEngine;
	if (!eng) { window.__llm.err = "模型没有加载"; return; }
	window.__llm.out = ""; window.__llm.busy = 1; window.__llm.err = "";
	try {
		var stream = await eng.chat.completions.create({
			messages: [
				{ role: "system", content: "你是一台性格冷淡、话少的机器人，用中文回答，最多两句。" },
				{ role: "user", content: text }
			],
			stream: true, temperature: 0.6, max_tokens: 200
		});
		var acc = "";
		for await (var chunk of stream) {
			var d = chunk.choices[0].delta;
			if (d && d.content) { acc += d.content; window.__llm.out = acc; }
		}
	} catch (e) { window.__llm.err = (e && e.message) ? e.message : ("" + e); }
	window.__llm.busy = 0;
};
"""

const JS_TTS: String = """
window.__ttsOn = true;
window.__ttsVoices = [];
window.__ttsDiag = "init";
window.__ttsRefresh = function () {
	try {
		window.__ttsVoices = window.speechSynthesis.getVoices() || [];
	} catch (e) {
		window.__ttsVoices = [];
	}
	try {
		window.speechSynthesis.onvoiceschanged = function () {
			window.__ttsVoices = window.speechSynthesis.getVoices() || [];
		};
	} catch (e) {}
};
window.__ttsLan = function () {
	window.__ttsRefresh();
	var n = (window.__ttsVoices || []).length;
	window.__ttsDiag = ('speechSynthesis' in window) ? ("synth voices=" + n) : "no-speechSynthesis";
	return window.__ttsDiag;
};
window.__ttsSpeak = function (text) {
	if (!window.__ttsOn) {
		window.__ttsDiag = "muted";
		return window.__ttsDiag;
	}
	if (!('speechSynthesis' in window)) {
		window.__ttsDiag = "no-speechSynthesis";
		return window.__ttsDiag;
	}
	try {
		window.__ttsRefresh();
		var synth = window.speechSynthesis;
		synth.cancel();
		var u = new SpeechSynthesisUtterance(String(text));
		u.lang = "zh-CN";
		u.rate = 1.0;
		u.pitch = 0.95;
		u.volume = 1.0;
		var vs = window.__ttsVoices || [];
		var picked = "";
		for (var i = 0; i < vs.length; i++) {
			var lg = (vs[i].lang || "").toLowerCase();
			if (lg.indexOf("zh") === 0 || lg.indexOf("cmn") === 0) {
				u.voice = vs[i];
				picked = vs[i].name;
				break;
			}
		}
		synth.speak(u);
		window.__ttsDiag = "ok voices=" + vs.length + " voice=" + picked;
		return window.__ttsDiag;
	} catch (e) {
		window.__ttsDiag = "err " + (e && e.message ? e.message : e);
		return window.__ttsDiag;
	}
};
window.__ttsToggle = function (on) {
	window.__ttsOn = !!on;
	try {
		if (!window.__ttsOn) { window.speechSynthesis.cancel(); }
	} catch (e) {}
};
"""

var _scroll: ScrollContainer
var _log: VBoxContainer
var _entry: LineEdit
var _mic: Button
var _send: Button
var _tts: Button
var _tts_on: bool = true
var _status: Label
var _panel: PanelContainer
var _back: Button
var _cam: Camera3D
var _llm_btn: Button
var _model_layer: CanvasLayer
var _model_box: VBoxContainer
var _model_status: Label
var _typing_label: Label
var _follow_bottom: bool = true
var _ui_theme: Theme
var _pending_ask: String = ""
var _history: Array = []
var _bubble_font: Font
var _last_k: float = -1.0
var _model_holder: Control
var _pan_touch: int = -1
var _pan_last: Vector2 = Vector2.ZERO
var _auto_poll: float = 0.0
var _tier_labels: Array = []
var _robot: Node3D
var _listening: bool = false
var _poll: float = 0.0
var _spoke: String = ""
var _stt_ready: bool = false
var _request: HTTPRequest


func _ready() -> void:
	Net.register_stage(self)
	add_to_group(&"chat_scene")
	_build_world()
	_build_ui()
	if OS.has_feature("web"):
		JavaScriptBridge.eval(JS_INSTALL, true)
		JavaScriptBridge.eval(JS_LLM, true)
		JavaScriptBridge.eval(JS_TTS, true)
		_stt_ready = true
	_say("robot", "你好，我是这台机器。按住说话，或者直接打字，我们聊聊。")


# --- world -------------------------------------------------------------------

func _build_world() -> void:
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.05, 0.06, 0.09)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.62, 0.75)
	env.ambient_light_energy = 0.9
	var we: WorldEnvironment = WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var key_light: DirectionalLight3D = DirectionalLight3D.new()
	key_light.rotation_degrees = Vector3(-42.0, 38.0, 0.0)
	key_light.light_energy = 1.1
	add_child(key_light)

	var rim: DirectionalLight3D = DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-20.0, -150.0, 0.0)
	rim.light_energy = 0.6
	rim.light_color = Color(0.6, 0.75, 1.0)
	add_child(rim)

	var floor_mesh: PlaneMesh = PlaneMesh.new()
	floor_mesh.size = Vector2(60.0, 60.0)
	var floor_mat: StandardMaterial3D = StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.13, 0.15, 0.19)
	floor_mat.roughness = 0.85
	floor_mesh.material = floor_mat
	var ground: MeshInstance3D = MeshInstance3D.new()
	ground.mesh = floor_mesh
	add_child(ground)

	var cam: Camera3D = Camera3D.new()
	cam.position = Vector3(0.0, 1.15, 6.6)
	add_child(cam)
	cam.look_at(Vector3(0.0, 0.55, 0.0), Vector3.UP)
	cam.fov = 42.0
	_cam = cam

	_robot = _make_robot()
	add_child(_robot)


func _make_robot() -> Node3D:
	var scene: PackedScene = load("res://player/model/player.glb") as PackedScene
	if scene == null:
		return Node3D.new()
	var root: Node3D = Node3D.new()
	var model: Node3D = scene.instantiate() as Node3D
	root.add_child(model)

	# normalise to a believable 2.0 m height, feet on the floor
	var aabb: AABB = _aabb(model)
	var h: float = maxf(aabb.size.y, 0.01)
	model.scale = Vector3.ONE * (2.0 / h)
	model.position = Vector3(-aabb.get_center().x * model.scale.x, -aabb.position.y * model.scale.y, -aabb.get_center().z * model.scale.z)
	model.rotate_y(0.0)
	var ap: AnimationPlayer = _find_anim(model)
	if ap != null:
		var idle: String = ""
		for name in ap.get_animation_list():
			if str(name).to_lower().begins_with("idle"):
				idle = str(name)
				break
		if idle != "":
			ap.play(idle)
	return root


func _aabb(node: Node3D) -> AABB:
	var box: AABB = AABB()
	var first: bool = true
	for child in node.get_children():
		if child is VisualInstance3D:
			var b: AABB = (child as VisualInstance3D).get_aabb()
			if first:
				box = b
				first = false
			else:
				box = box.merge(b)
		if child is Node3D:
			var sub: AABB = _aabb(child as Node3D)
			if sub.size != Vector3.ZERO:
				if first:
					box = sub
					first = false
				else:
					box = box.merge(sub)
	return box


func _find_anim(node: Node) -> AnimationPlayer:
	for child in node.get_children():
		if child is AnimationPlayer:
			return child as AnimationPlayer
		var r: AnimationPlayer = _find_anim(child)
		if r != null:
			return r
	return null


# --- ui ----------------------------------------------------------------------

func _build_ui() -> void:
	var layer: CanvasLayer = CanvasLayer.new()
	layer.layer = 40
	add_child(layer)

	var theme: Theme = Theme.new()
	var font: Font = load(FONT_PATH) as Font
	_bubble_font = font
	if font != null:
		var sf: SystemFont = SystemFont.new()
		sf.font_names = PackedStringArray(["PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", "Noto Sans CJK SC", "sans-serif"])
		if font is FontFile:
			(font as FontFile).fallbacks = [sf]
		theme.default_font = font
	theme.default_font_size = 22

	_ui_theme = theme
	var root: Control = Control.new()
	root.theme = theme
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(root)

	var back: Button = _mk_button("MENU", 108, 46)
	_back = back
	back.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	back.position = Vector2(22, 20)
	back.pressed.connect(func() -> void:
		replace_main_scene.emit(load("res://menu/main_menu.tscn") as PackedScene))
	root.add_child(back)

	_llm_btn = _mk_button("本地模型", 110, 44)
	_llm_btn.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_llm_btn.offset_left = -130
	_llm_btn.offset_top = 20
	_llm_btn.offset_right = -22
	_llm_btn.offset_bottom = 64
	_llm_btn.pressed.connect(_open_model_panel)
	root.add_child(_llm_btn)

	var panel: PanelContainer = PanelContainer.new()
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = Color(0.03, 0.04, 0.06, 0.86)
	sb.set_corner_radius_all(16)
	sb.set_border_width_all(1)
	sb.border_color = Color(1, 1, 1, 0.14)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 12
	sb.content_margin_bottom = 12
	panel.add_theme_stylebox_override("panel", sb)
	panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	panel.offset_left = 18
	panel.offset_right = -18
	panel.offset_top = -300
	panel.offset_bottom = -16
	_panel = panel
	root.add_child(panel)

	var col: VBoxContainer = VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	panel.add_child(col)

	_scroll = ScrollContainer.new()
	_scroll.custom_minimum_size = Vector2(0, 180)
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.gui_input.connect(func(ev: InputEvent) -> void:
		# Any manual flick of the log stops the auto-follow, so an old message can
		# be read while the robot is still streaming a reply.
		if ev is InputEventScreenDrag or ev is InputEventScreenTouch or ev is InputEventMouseButton:
			_follow_bottom = false)
	col.add_child(_scroll)

	_log = VBoxContainer.new()
	_log.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log.add_theme_constant_override("separation", 8)
	_scroll.add_child(_log)

	var act_row: HBoxContainer = HBoxContainer.new()
	act_row.add_theme_constant_override("separation", 8)
	col.add_child(act_row)

	_entry = LineEdit.new()
	_entry.placeholder_text = "打字也行…"
	_entry.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_entry.text_submitted.connect(_on_submit)
	act_row.add_child(_entry)

	_mic = _mk_button("按住说话", 120, 60)
	_mic.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mic.size_flags_stretch_ratio = 0.9
	_mic.button_down.connect(_stt_start)
	_mic.button_up.connect(_stt_stop)
	act_row.add_child(_mic)

	_send = _mk_button("发送", 76, 60)
	_send.pressed.connect(func() -> void: _on_submit(_entry.text))
	act_row.add_child(_send)

	_tts = _mk_button("🔊", 60, 60)
	_tts.pressed.connect(_toggle_tts)
	act_row.add_child(_tts)

	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 17)
	_status.add_theme_color_override("font_color", Color(0.6, 0.66, 0.76))
	_status.text = "按住“按住说话”开始，说完松开"
	col.add_child(_status)

	_apply_sizes()
	if not get_viewport().size_changed.is_connected(_apply_sizes):
		get_viewport().size_changed.connect(_apply_sizes)


func _css_scale() -> float:
	# The project renders at a fixed 1920x1080 canvas, so on a phone every UI
	# pixel is shrunk. Convert real CSS pixels into canvas units so touch targets
	# stay finger-sized everywhere.
	if not OS.has_feature("web"):
		return get_viewport().get_visible_rect().size.x / 1920.0
	var css_w: float = float(JavaScriptBridge.eval("window.innerWidth || 1920", true))
	if css_w <= 40.0:
		css_w = 390.0
	return get_viewport().get_visible_rect().size.x / css_w


func _apply_sizes() -> void:
	var size: Vector2 = get_viewport().get_visible_rect().size
	var min_dim: float = minf(size.x, size.y)
	var k: float = _css_scale()
	var h: float = minf(62.0 * k, size.y * 0.19)
	var f: float = h * 0.40
	if _mic != null:
		_mic.custom_minimum_size = Vector2(0, h)
		_mic.add_theme_font_size_override("font_size", int(f))
	if _back != null:
		_back.custom_minimum_size = Vector2(120.0 * k, 52.0 * k)
		_back.add_theme_font_size_override("font_size", int(22.0 * k))
	if _llm_btn != null:
		_llm_btn.offset_left = -150.0 * k
		_llm_btn.offset_top = 20.0 * k
		_llm_btn.offset_right = -22.0 * k
		_llm_btn.offset_bottom = 72.0 * k
		_llm_btn.add_theme_font_size_override("font_size", int(22.0 * k))
	if _send != null:
		_send.custom_minimum_size = Vector2(h * 1.25, h)
		_send.add_theme_font_size_override("font_size", int(f))
	if _tts != null:
		_tts.custom_minimum_size = Vector2(h, h)
		_tts.add_theme_font_size_override("font_size", int(h * 0.5))
		_tts.text = "语音" if _tts_on else "静音"
	if _entry != null:
		_entry.custom_minimum_size = Vector2(0, h)
		_entry.add_theme_font_size_override("font_size", int(f * 0.78))
	if _status != null:
		_status.add_theme_font_size_override("font_size", int(15.0 * k))
	if _panel != null:
		# Keep the whole bar inside the safe area: tab bars / home indicator on a
		# phone otherwise eat the row and the buttons become untappable.
		var margin: float = 16.0 * k
		var css_h: float = size.y / maxf(k, 0.2)
		var landscape: bool = size.x >= size.y
		var ratio: float = 0.80 if landscape else 0.68
		var want_css: float = 156.0 + (210.0 if landscape else 300.0)
		var ph: float = minf(css_h * ratio, want_css) * k
		_panel.offset_top = -maxf(ph, h + 96.0 * k) - margin
		_panel.offset_bottom = -margin
	if _scroll != null:
		_scroll.custom_minimum_size = Vector2(0, 60.0 * k)
	if _cam != null:
		_cam.fov = 42.0 if size.x >= size.y else 55.0
	if absf(k - _last_k) > 0.02:
		_last_k = k
		_rescale_bubbles()
	_sync_model_panel()
	if _entry != null:
		_entry.custom_minimum_size = Vector2(0, h)


func _mk_button(text: String, w: int, h: int) -> Button:
	var b: Button = Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(w, h)
	b.add_theme_font_size_override("font_size", 20)
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = Color(0.14, 0.17, 0.23, 0.95)
	sb.set_corner_radius_all(12)
	sb.set_border_width_all(1)
	sb.border_color = Color(1, 1, 1, 0.22)
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	b.add_theme_stylebox_override("normal", sb)
	var hov: StyleBoxFlat = sb.duplicate() as StyleBoxFlat
	hov.bg_color = Color(0.95, 0.55, 0.24, 0.9)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("pressed", hov)
	b.add_theme_stylebox_override("focus", hov)
	return b


# --- chat --------------------------------------------------------------------

func _max_bubble_width() -> float:
	return minf(get_viewport().get_visible_rect().size.x * 0.56, 620.0 * _css_scale())


func _make_bubble(who: String, text: String) -> Label:
	var k: float = _css_scale()
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", int(10.0 * k))
	_log.add_child(row)

	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.content_margin_left = 16.0 * k
	sb.content_margin_right = 16.0 * k
	sb.content_margin_top = 9.0 * k
	sb.content_margin_bottom = 9.0 * k
	sb.set_corner_radius_all(int(14.0 * k))
	if who == "you":
		sb.bg_color = Color(0.36, 0.70, 0.40, 0.97)
		sb.corner_radius_bottom_right = int(3.0 * k)
	else:
		sb.bg_color = Color(0.95, 0.95, 0.96, 0.98)
		sb.corner_radius_bottom_left = int(3.0 * k)

	var label: Label = Label.new()
	label.text = text
	label.add_theme_stylebox_override("normal", sb)
	label.add_theme_color_override("font_color", Color(0.05, 0.06, 0.08) if who == "you" else Color(0.10, 0.11, 0.14))
	label.size_flags_horizontal = Control.SIZE_SHRINK_END if who == "you" else Control.SIZE_SHRINK_BEGIN
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER


	if who == "you":
		var pad: Control = Control.new()
		pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pad.custom_minimum_size = Vector2(get_viewport().get_visible_rect().size.x * 0.30, 0)
		row.add_child(pad)
		row.add_child(label)
	else:
		var avatar: Label = Label.new()
		avatar.text = "机"
		avatar.custom_minimum_size = Vector2(44.0 * k, 44.0 * k)
		avatar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		avatar.add_theme_font_size_override("font_size", int(22.0 * k))
		avatar.add_theme_color_override("font_color", Color(0.55, 0.62, 0.72))
		row.add_child(avatar)
		row.add_child(label)
		var pad2: Control = Control.new()
		pad2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pad2.custom_minimum_size = Vector2(get_viewport().get_visible_rect().size.x * 0.24, 0)
		row.add_child(pad2)

	_fit_bubble(label, k)

	return label


func _text_width(text: String, fs: int) -> float:
	var measured: float = 0.0
	if _bubble_font != null:
		measured = _bubble_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	# Belt and braces: on the web build font measuring can fall back to zero,
	# which used to squeeze every bubble to one character per line. Estimate
	# from the character mix and always take the wider of the two.
	var estimate: float = 0.0
	for ch in text:
		var code: int = ch.unicode_at(0)
		estimate += float(fs) * (1.0 if code > 0x2E80 else 0.56)
	return maxf(measured, estimate)


func _fit_bubble(label: Label, k: float) -> void:
	var fs: int = int(20.0 * k)
	label.add_theme_font_override("font", _bubble_font)
	label.add_theme_font_size_override("font_size", fs)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var sb: StyleBoxFlat = label.get_theme_stylebox("normal") as StyleBoxFlat
	var ml: float = 16.0 * k
	var mr: float = 16.0 * k
	if sb != null:
		sb.content_margin_left = ml
		sb.content_margin_right = mr
		sb.content_margin_top = 9.0 * k
		sb.content_margin_bottom = 9.0 * k
		ml = sb.content_margin_left
		mr = sb.content_margin_right
	var inner: float = _text_width(label.text, fs)
	var cap: float = maxf(_max_bubble_width() - ml - mr, 40.0 * k)
	var w: float = minf(inner, cap) + 2.0
	label.custom_minimum_size = Vector2(w, 0)
	# Labels with autowrap measure their height against the width they currently
	# have, so after a rotation the old width could leave a bubble one or two
	# lines too short. Pin the width first and re-measure, then lock the height.
	if label.is_inside_tree():
		label.size = Vector2(w, 0.0)
		label.update_minimum_size()
		var need: float = label.get_combined_minimum_size().y
		if need > 0.0:
			label.custom_minimum_size = Vector2(w, need)


func _stick_bottom() -> void:
	if _scroll == null:
		return
	# A very large value is clamped by the container, so it also works when the
	# content is still growing (streaming tokens) and max_value is stale.
	_scroll.scroll_vertical = 2000000


func _say(who: String, text: String, speak_line: bool = true) -> void:
	var label: Label = _make_bubble(who, text)
	label.text = text
	_history.append({"who": who, "text": text})
	_follow_bottom = true
	await get_tree().process_frame
	await get_tree().process_frame
	_stick_bottom()
	if who != "you" and speak_line:
		_speak(text)


func _rescale_bubbles() -> void:
	# Rotation only changes the CSS->canvas scale: re-fit every bubble in place
	# so no message is ever dropped (an earlier version rebuilt the log here and
	# the history vanished on rotate).
	if _log == null:
		return
	var k: float = _css_scale()
	var bar: VScrollBar = _scroll.get_v_scroll_bar() if _scroll != null else null
	var from_bottom: float = 0.0
	if bar != null:
		from_bottom = maxf(bar.max_value - bar.page - float(_scroll.scroll_vertical), 0.0)
	for row in _log.get_children():
		for c in row.get_children():
			if not (c is Label):
				continue
			var l: Label = c as Label
			if l.text == "机":
				l.custom_minimum_size = Vector2(44.0 * k, 44.0 * k)
				l.add_theme_font_size_override("font_size", int(22.0 * k))
				continue
			_fit_bubble(l, k)
	# Keep the reader anchored where they were (measured from the bottom) instead
	# of snapping to the end: on a rotation the reflowed log gets a new height and
	# the old scroll value would clamp, silently hiding the lines in view.
	if _follow_bottom:
		_stick_bottom()
	else:
		_restore_anchor(from_bottom)


func _restore_anchor(from_bottom: float) -> void:
	for i in 3:
		await get_tree().process_frame
		if _scroll == null or not is_instance_valid(_scroll):
			return
		var bar: VScrollBar = _scroll.get_v_scroll_bar()
		_scroll.scroll_vertical = int(maxf(bar.max_value - bar.page - from_bottom, 0.0))



func _rebuild_log() -> void:
	# Rotation changes the CSS->canvas scale, so every bubble is re-laid out
	# instead of keeping the old (too small / too big) metrics.
	if _log == null:
		return
	_typing_label = null
	for c in _log.get_children():
		_log.remove_child(c)
		c.queue_free()
	var items: Array = _history.duplicate()
	_history.clear()
	for it in items:
		_say(str(it["who"]), str(it["text"]), false)


func _on_submit(text: String) -> void:
	var clean: String = text.strip_edges()
	if clean == "":
		return
	_entry.text = ""
	_say("you", clean)
	_respond(clean)


func _speak(text: String) -> void:
	if not OS.has_feature("web") or not _tts_on:
		return
	var clean: String = text.strip_edges()
	if clean == "":
		return
	var res: Variant = JavaScriptBridge.eval("window.__ttsSpeak(%s)" % JSON.stringify(clean), true)
	if _status != null and res != null:
		_status.text = "TTS " + str(res)


func _toggle_tts() -> void:
	_tts_on = not _tts_on
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__ttsToggle(%s)" % ("true" if _tts_on else "false"), true)
	if _tts != null:
		_tts.text = "语音" if _tts_on else "静音"
	# Tapping the button is a real user gesture: it is the only moment iOS
	# Safari lets us kick off speech, so say something short right now.
	if _tts_on and OS.has_feature("web"):
		_speak("语音已经打开")


func _js_llm_state() -> String:
	if not OS.has_feature("web"):
		return "absent"
	return str(JavaScriptBridge.eval("window.__llm.state", true))


func _respond(text: String) -> void:
	_status.text = "机器人思考中…"
	var state: String = _js_llm_state()
	if state == "ready":
		_ask_local(text)
		return
	if ENDPOINT != "":
		_request_llm(text)
		return
	if OS.has_feature("web"):
		# Talking to it should not require opening the model panel first: start
		# the smallest tier in the background and answer this line when it lands.
		if _pending_ask == "":
			_pending_ask = text
		if state == "loading":
			_status.text = "本地模型下载中，好了就回答你…"
			return
		if state == "error":
			_pending_ask = ""
		elif state != "ready":
			_load_tier(0)
			_say("robot", "本地模型还没加载，我先在后台下最小的 0.5B（约 400 MB），下好就回答你这句。")
			_status.text = "本地模型 0.5B 下载中…"
			return
	await get_tree().create_timer(0.9).timeout
	_say("robot", _local_reply(text))
	_status.text = "按住“按住说话”开始，说完松开"


func _local_reply(text: String) -> String:
	# Offline fallback: tiny rule table so the loop is demonstrable without a key.
	var t: String = text.to_lower()
	if t.contains("你好") or t.contains("hi") or t.contains("hello"):
		return "你好。我在这里站着不动，就等有人开口。"
	if t.contains("名字") or t.contains("name"):
		return "这台机器没有出厂名字。你替我起一个？"
	if t.contains("干什么") or t.contains("干什么的") or t.contains("做什么"):
		return "我原本是射击场里的靶子，现在被搬到这间屋子里，只剩下聊天这一个功能。"
	if t.contains("天气"):
		return "我看不见窗户，也连不上天气服务。你出门看一眼比问我准。"
	if t.contains("测试") or t.contains("test"):
		return "测试收到：「" + text + "」。识别和回声都通了。"
	if t.contains("再见") or t.contains("bye"):
		return "好，我继续站着。"
	if t.contains("?"):
		return "这问题我答不上来。现在只有本地规则话术，接上模型才能真正回答。"
	return "听到你说：「" + text + "」。目前是离线占位回复，接上模型接口后才会真的回答。"


func _request_llm(text: String) -> void:
	if _request == null:
		_request = HTTPRequest.new()
		add_child(_request)
		_request.request_completed.connect(_on_llm_done)
	var body: Dictionary = {
		"model": MODEL,
		"messages": [
			{"role": "system", "content": "你是一台性格冷淡、说话简短的机器人，回答控制在两句以内。"},
			{"role": "user", "content": text},
		],
	}
	var headers: PackedStringArray = PackedStringArray(["Content-Type: application/json"])
	if API_KEY != "":
		headers.append("Authorization: Bearer " + API_KEY)
	var err: int = _request.request(ENDPOINT, headers, HTTPClient.METHOD_POST, JSON.stringify(body))
	if err != OK:
		_status.text = "接口请求失败"
		_say("robot", "请求没发出去（错误码 %d）。" % err)


func _on_llm_done(_r: int, code: int, _h: PackedStringArray, body: PackedByteArray) -> void:
	var data: Variant = JSON.parse_string(body.get_string_from_utf8())
	if code != 200 or not (data is Dictionary):
		_say("robot", "接口返回 %d，这次没接上。" % code)
		_status.text = "按住“按住说话”开始，说完松开"
		return
	var choices: Variant = (data as Dictionary).get("choices", [])
	if not (choices is Array) or (choices as Array).is_empty():
		_say("robot", "接口回来了，但没给内容。")
	else:
		var msg: Dictionary = ((choices as Array)[0] as Dictionary).get("message", {})
		_say("robot", str(msg.get("content", "…")))
	_status.text = "按住“按住说话”开始，说完松开"


# --- speech ------------------------------------------------------------------

func _stt_start() -> void:
	if not _stt_ready:
		_status.text = "这个浏览器没有语音识别，直接打字吧"
		return
	_listening = true
	_spoke = ""
	_mic.text = "松开结束"
	_status.text = "正在听…"
	var ok: Variant = JavaScriptBridge.eval("window.__gsttStart()", true)
	if int(ok) != 1:
		var why: String = str(JavaScriptBridge.eval("window.__gstt.err", true))
		_status.text = "语音识别不可用：" + why
		_listening = false
		_mic.text = "按住说话"


func _stt_stop() -> void:
	if not _listening:
		return
	_listening = false
	_mic.text = "按住说话"
	if _stt_ready:
		JavaScriptBridge.eval("window.__gsttStop()", true)
	var heard: String = _spoke.strip_edges()
	if heard == "":
		_status.text = "没听清，再说一次或直接打字"
	else:
		_status.text = "按住“按住说话”开始，说完松开"
		_say("you", heard)
		_respond(heard)


func _poll_auto_model(delta: float) -> void:
	if not OS.has_feature("web") or _pending_ask == "":
		return
	_auto_poll += delta
	if _auto_poll < 0.5:
		return
	_auto_poll = 0.0
	var state: String = _js_llm_state()
	if state == "ready":
		var q: String = _pending_ask
		_pending_ask = ""
		_status.text = "本地模型已就绪"
		_ask_local(q)
		return
	if state == "error":
		_pending_ask = ""
		var err: String = str(JavaScriptBridge.eval("window.__llm.err", true))
		_say("robot", "本地模型加载失败：" + err)
		_status.text = "按住“按住说话”开始，说完松开"
		return
	var prog: String = str(JavaScriptBridge.eval("window.__llm.prog", true))
	_status.text = "本地模型 " + prog


func _input(event: InputEvent) -> void:
	# Godot's ScrollContainer does not pan on touch drag, so the log gets a
	# manual finger-scroll: WeChat-style, drag anywhere in the log to move it.
	if _scroll == null:
		return
	var log_rect: Rect2 = (_scroll as Control).get_global_rect()
	if event is InputEventScreenTouch:
		var touch: InputEventScreenTouch = event as InputEventScreenTouch
		if touch.pressed and log_rect.has_point(touch.position):
			_pan_touch = touch.index
			_pan_last = touch.position
			_follow_bottom = false
			get_viewport().set_input_as_handled()
		elif not touch.pressed and touch.index == _pan_touch:
			_pan_touch = -1
	elif event is InputEventScreenDrag:
		var drag: InputEventScreenDrag = event as InputEventScreenDrag
		if drag.index == _pan_touch:
			_scroll.scroll_vertical -= int(drag.position.y - _pan_last.y)
			_pan_last = drag.position
			get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	_poll_local_model(delta)
	_poll_auto_model(delta)
	if _follow_bottom and _scroll != null:
		_stick_bottom()
	if not _listening or not _stt_ready:
		return
	_poll += delta
	if _poll < 0.25:
		return
	_poll = 0.0
	var part: String = str(JavaScriptBridge.eval("window.__gstt.text", true)).strip_edges()
	if part != "" and part != _spoke:
		_spoke = part
		_status.text = "正在听：" + part
	var err: String = str(JavaScriptBridge.eval("window.__gstt.err", true))
	if err != "" and err != "null":
		_status.text = "识别出错：" + err
		_listening = false
		_mic.text = "按住说话"

# --- local model -------------------------------------------------------------

var _llm_poll_t: float = 0.0
var _llm_waiting: bool = false


func _open_model_panel() -> void:
	if _model_layer != null:
		_model_layer.queue_free()
		_model_layer = null
		_model_holder = null
		return
	_model_layer = CanvasLayer.new()
	_model_layer.layer = 41
	add_child(_model_layer)

	var dim: ColorRect = ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton or e is InputEventScreenTouch:
			_open_model_panel())
	_model_layer.add_child(dim)

	var k: float = _css_scale()
	var scr: Vector2 = get_viewport().get_visible_rect().size
	var box_w: float = minf(330.0 * k, scr.x * 0.90)

	var holder: ScrollContainer = ScrollContainer.new()
	holder.theme = _ui_theme
	holder.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	holder.custom_minimum_size = Vector2(box_w, 0)
	holder.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	holder.size = Vector2(box_w, minf(360.0 * k, scr.y * 0.78))
	_model_holder = holder
	_model_layer.add_child(holder)

	var box: PanelContainer = PanelContainer.new()
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.07, 0.10, 0.98)
	sb.set_corner_radius_all(16)
	sb.set_border_width_all(1)
	sb.border_color = Color(1, 1, 1, 0.22)
	sb.content_margin_left = 14.0 * k
	sb.content_margin_right = 14.0 * k
	sb.content_margin_top = 12.0 * k
	sb.content_margin_bottom = 12.0 * k
	box.add_theme_stylebox_override("panel", sb)
	box.custom_minimum_size = Vector2(box_w, 0)
	holder.add_child(box)

	_model_box = VBoxContainer.new()
	_model_box.add_theme_constant_override("separation", int(8.0 * k))
	box.add_child(_model_box)

	var title: Label = Label.new()
	title.text = "本地模型"
	title.add_theme_font_size_override("font_size", int(20.0 * k))
	_model_box.add_child(title)

	var note: Label = Label.new()
	note.text = "首次要下载权重，缓存在浏览器；需要 WebGPU。聊天时会自动加载 0.5B。"
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_font_size_override("font_size", int(13.0 * k))
	note.add_theme_color_override("font_color", Color(0.66, 0.70, 0.78))
	_model_box.add_child(note)

	_tier_labels.clear()
	var tiers: Array = [
		["0.5B · 400MB · 最快（默认）", 0],
		["1.5B · 900MB · 中等", 1],
		["3B · 2GB · 最强", 2],
	]
	for t in tiers:
		var b: Button = _mk_button(str(t[0]), int(60.0 * k), int(44.0 * k))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", int(15.0 * k))
		var idx: int = int(t[1])
		b.pressed.connect(func() -> void: _load_tier(idx))
		_model_box.add_child(b)
		_tier_labels.append(b)

	_model_status = Label.new()
	_model_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_model_status.add_theme_font_size_override("font_size", int(13.0 * k))
	_model_status.add_theme_color_override("font_color", Color(0.75, 0.80, 0.88))
	_model_box.add_child(_model_status)
	_refresh_model_status()

	var close: Button = _mk_button("关闭", int(60.0 * k), int(40.0 * k))
	close.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	close.add_theme_font_size_override("font_size", int(15.0 * k))
	close.pressed.connect(func() -> void: _open_model_panel())
	_model_box.add_child(close)


func _sync_model_panel() -> void:
	if _model_holder == null or not is_instance_valid(_model_holder):
		return
	var scr: Vector2 = get_viewport().get_visible_rect().size
	var k: float = _css_scale()
	var w: float = minf(330.0 * k, scr.x * 0.90)
	_model_holder.custom_minimum_size = Vector2(w, 0)
	_model_holder.size = Vector2(w, minf(360.0 * k, scr.y * 0.78))
	for c in _model_holder.get_children():
		var ctl: Control = c as Control
		if ctl != null:
			ctl.custom_minimum_size = Vector2(w, 0)


func _load_tier(index: int) -> void:
	if not OS.has_feature("web"):
		_model_status.text = "只有网页版能跑本地模型"
		return
	JavaScriptBridge.eval("window.__llmLoad(%d)" % index, true)
	_model_status.text = "开始下载 / 加载…"
	_llm_poll_t = 0.0


func _refresh_model_status() -> void:
	if _model_status == null:
		return
	if not OS.has_feature("web"):
		_model_status.text = "本地模型只在网页构建里可用"
		return
	var st: String = str(JavaScriptBridge.eval("window.__llm.state", true))
	var prog: String = str(JavaScriptBridge.eval("window.__llm.prog", true))
	var err: String = str(JavaScriptBridge.eval("window.__llm.err", true))
	match st:
		"absent":
			_model_status.text = "还没加载模型，选一档开始"
		"loading":
			_model_status.text = "下载 / 加载中：\n" + prog
		"ready":
			_model_status.text = "已就绪：" + str(JavaScriptBridge.eval("window.__llm.id", true))
		"error":
			_model_status.text = "失败：" + err
		_:
			_model_status.text = st


func _poll_local_model(delta: float) -> void:
	if _llm_waiting:
		_llm_poll_t += delta
		if _llm_poll_t > 0.25:
			_llm_poll_t = 0.0
			var out: String = str(JavaScriptBridge.eval("window.__llm.out", true))
			var busy: int = int(JavaScriptBridge.eval("window.__llm.busy", true))
			var err: String = str(JavaScriptBridge.eval("window.__llm.err", true))
			if _typing_label != null and is_instance_valid(_typing_label):
				_typing_label.text = out if out != "" else "…"
				_fit_bubble(_typing_label, _css_scale())
			if busy == 0:
				_llm_waiting = false
				if out != "":
					_speak(out)
				if err != "" and err != "null" and (out == ""):
					if _typing_label != null and is_instance_valid(_typing_label):
						_typing_label.text = "本地模型出错：" + err
				_status.text = "按住“按住说话”开始，说完松开"
		return
	if _model_layer != null and _model_box != null:
		_llm_poll_t += delta
		if _llm_poll_t > 0.4:
			_llm_poll_t = 0.0
			_refresh_model_status()


func _ask_local(text: String) -> void:
	_llm_waiting = true
	_llm_poll_t = 0.0
	_say_stream_start()
	JavaScriptBridge.eval("window.__llmAsk(%s)" % JSON.stringify(text), true)


func _say_stream_start() -> void:
	var label: Label = _make_bubble("robot", "…")
	_typing_label = label
	_follow_bottom = true
	await get_tree().process_frame
	_stick_bottom()
