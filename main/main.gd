extends Node

# The loading overlay lives here, not in the menu, because it has to survive the
# moment the menu is torn down: the freeze happens while the next scene is being
# instantiated and its first frame is drawn. Owned by the menu it would vanish
# right when it is needed most.
const LoadingOverlay = preload("res://menu/loading_overlay.gd")

const WhereHud = preload("res://ui/where_hud.gd")

var where_layer: CanvasLayer = null
var loading_layer: CanvasLayer = null
var loading: Control = null


func _ready() -> void:
	loading_layer = CanvasLayer.new()
	loading_layer.layer = 100
	loading_layer.name = "LoadingLayer"
	add_child(loading_layer)
	loading = LoadingOverlay.new()
	loading_layer.add_child(loading)
	# Always-on, above every scene, readable in a phone screenshot.
	where_layer = CanvasLayer.new()
	where_layer.layer = 120
	where_layer.name = "WhereLayer"
	add_child(where_layer)
	where_layer.add_child(WhereHud.new())
	multiplayer.server_relay = false
	if DisplayServer.get_name() == "headless":
		Engine.max_fps = 60
	randomize()
	if OS.has_feature("web"):
		# Web/mobile build: skip the desktop menu and start playing immediately,
		# the touch layer provides the controls.
		multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
		replace_main_scene(ResourceLoader.load("res://menu/main_menu.tscn"))
	else:
		get_window().mode = Settings.config_file.get_value("video", "display_mode")
		go_to_main_menu()


func go_to_main_menu() -> void:
	var menu: PackedScene = ResourceLoader.load("res://menu/main_menu.tscn")
	multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	change_scene_to_packed(menu)


func replace_main_scene(resource: PackedScene) -> void:
	call_deferred("change_scene_to_packed", resource)


func change_scene_to_packed(resource: PackedScene) -> void:
	var node: Node = resource.instantiate()
	for child in get_children():
		# Both overlays must survive the swap: the readout was being freed right
		# here, which is why the panel never appeared on the phones.
		if child == loading_layer or child == where_layer:
			continue
		remove_child(child)
		child.queue_free()
	add_child(node)
	if loading != null and loading.visible:
		# Keep the wheel over the new scene until it has actually been drawn once,
		# so the hand-off never flashes an empty frame.
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		loading.close()
	if node.has_signal(&"quit"):
		node.quit.connect(go_to_main_menu)
	if node.has_signal(&"replace_main_scene"):
		node.replace_main_scene.connect(replace_main_scene)
