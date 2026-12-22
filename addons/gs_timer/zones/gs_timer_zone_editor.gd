class_name GSTimerZoneEditor
extends Node

## The whole in-game zone editor for a game to add: the tool, the outlines and, without a host editor, its own menu.
##
## Solo or listen server: set [member manager] and edits go straight into it. A client of a dedicated server: set
## [member send_fn], feed [method receive_chunk] what the server sends, and have the server apply each op with a
## [GSTimerZoneEditSession] after it has checked the sender is an admin. The editor never checks that itself.
##
## With a host map editor in the tree (GameSpice Game's) the zones are also a tab of it, and [method toggle] and
## [method show_zones] open that instead of this editor's menu.

signal opened
signal closed
signal message(text: String, ok: bool)
## The set being shown changed (an edit, or one arrived from the server).
signal zones_changed(zones: GSTimerZoneSet)

const MapTab := preload("gs_timer_zone_map_tab.gd")

var tool: GSTimerZoneTool = GSTimerZoneTool.new()
var outlines: GSTimerZoneOutlines = null
var menu: GSTimerZoneMenu = null
## The authoritative timer, when this process has it.
var manager: GSTimerManager = null:
	set(value):
		manager = value
		if value != null:
			value.zones_changed.connect(_on_zones)
## One op to the server: [code]func(bytes: PackedByteArray)[/code].
var send_fn: Callable = Callable()
## Where the outlines go. The editor's own parent when unset.
var world_parent: Node = null
## Draw the zones a player is shown while the editor is closed.
var show_when_closed: bool = false
## A host theme. GameSpice UI's Console theme when unset and present.
var theme: Theme = null
## Offer the zones to a host map editor as a tab. Set before adding the editor; false keeps its own menu only.
var join_host: bool = true

var is_open: bool = false
## A host editor is showing the zones: every one is drawn, its selection highlighted.
var is_hosted: bool = false

var _remote: GSTimerZoneSet = null
var _sync: GSTimerZoneSync = GSTimerZoneSync.new()
var _last_aim: Vector3 = Vector3.INF
var _dirty: bool = true
var _tab: MapTab = null


func _ready() -> void:
	if manager != null and tool.session == null:
		tool.session = GSTimerZoneEditSession.new(manager)
	if send_fn.is_valid():
		tool.submit_fn = func(op: Dictionary) -> void: send_fn.call(GSTimerZoneSync.encode_op(op))
	tool.zones_fn = zones
	if not tool.view_fn.is_valid():
		tool.view_fn = camera_view
	tool.changed.connect(_on_tool_changed)
	tool.message.connect(func(text: String, ok: bool) -> void: message.emit(text, ok))
	outlines = GSTimerZoneOutlines.new()
	outlines.name = "ZoneOutlines"
	outlines.unit_metres = tool.unit_metres
	(world_parent if world_parent != null else get_parent()).add_child.call_deferred(outlines)
	outlines.ready.connect(_refresh)
	set_process(false)
	if join_host:
		_join()


func _join() -> void:
	_tab = MapTab.new(self)
	add_to_group(MapTab.SOURCE_GROUP)
	for node in get_tree().get_nodes_in_group(MapTab.HOST_GROUP):
		_tab.offer(node)


## A host map editor that arrived after this one calls this through the group.
func offer_to_map_editor(host: Node) -> void:
	if _tab != null:
		_tab.offer(host)


func _exit_tree() -> void:
	if _tab != null:
		_tab.leave()
	if is_instance_valid(outlines):
		outlines.queue_free()


func zones() -> GSTimerZoneSet:
	return manager.zones if manager != null else _remote


## A piece of the server's set. True when it completed one.
func receive_chunk(bytes: PackedByteArray) -> bool:
	var fed := _sync.feed(bytes)
	if not fed.ok:
		message.emit(fed.error.message, false)
		return false
	if fed.value == null:
		return false
	_on_zones(fed.value as GSTimerZoneSet)
	return true


## Asks the server for its set, now and after every change. Nothing to do without [member send_fn].
func request_sync() -> void:
	if send_fn.is_valid():
		send_fn.call(GSTimerZoneSync.encode_op({"op": "sync"}))


## What a client shows until the server answers (a server without a [GSTimerZoneHost] never does): its map's own set.
func adopt(set_: GSTimerZoneSet) -> void:
	_on_zones(set_)


func open() -> void:
	if is_open:
		return
	is_open = true
	if menu == null:
		menu = GSTimerZoneMenu.new()
		menu.tool = tool
		menu.theme_override = theme
		menu.close_requested.connect(close)
		message.connect(menu.show_message)
		add_child(menu)
	menu.open()
	_dirty = true
	set_process(true)
	_refresh()
	opened.emit()


func close() -> void:
	if not is_open:
		return
	is_open = false
	tool.cancel()
	menu.close()
	set_process(false)
	_refresh()
	closed.emit()


## Draws the zones for a host editor over [GSTimerZoneCatalog], without this editor's own menu or input.
func show_hosted(on: bool) -> void:
	is_hosted = on
	if on:
		close()
	_refresh()


## A menu row: the host editor on the zones, else this editor's own menu.
func show_zones() -> void:
	if _tab == null or not _tab.show():
		open()


## The zones key: opens or closes [method show_zones]'s editor.
func toggle() -> void:
	if not is_open and _tab != null and _tab.toggle():
		return
	if is_open:
		close()
	else:
		open()


## Keys and clicks while open. A host calls it before its own bindings; true when the event was used.
func handle_input(event: InputEvent) -> bool:
	return is_open and menu.handle_input(event)


## The default view: the viewport's current camera.
func camera_view(view: Dictionary) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		view["world"] = null
		return
	view["origin"] = camera.global_position
	view["direction"] = -camera.global_basis.z
	view["yaw"] = rad_to_deg(camera.global_rotation.y)
	view["world"] = camera.get_world_3d()


func _process(_delta: float) -> void:
	tool.update()
	var at := tool.aim if tool.aim_ok else Vector3.INF
	if not _dirty and at == _last_aim:
		return
	var moved_only := not _dirty
	_dirty = false
	_last_aim = at
	if outlines == null or not outlines.is_inside_tree():
		return
	# The aim moving matters to a drawing only when one is half done; otherwise it moves the marker.
	outlines.preview = tool.preview_zone()
	var half := 4.0 * tool.unit_metres
	outlines.marker = AABB(tool.aim - Vector3.ONE * half, Vector3.ONE * half * 2.0) if tool.aim_ok else AABB()
	outlines.redraw()
	if not moved_only:
		menu.refresh()


func _on_zones(set_: GSTimerZoneSet) -> void:
	if manager == null:
		_remote = set_
	_dirty = true
	_refresh()
	zones_changed.emit(set_)


func _on_tool_changed() -> void:
	_dirty = true
	if is_hosted:
		_refresh()
	elif is_open:
		outlines.selected_id = tool.selected_id


func _refresh() -> void:
	if outlines == null or not outlines.is_inside_tree():
		return
	var all := is_open or is_hosted
	outlines.show_all = all
	outlines.visible = all or show_when_closed
	outlines.selected_id = tool.selected_id if all else 0
	outlines.preview = null
	outlines.marker = AABB()
	outlines.refresh(zones())
	if is_open:
		menu.refresh()
