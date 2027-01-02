extends "thin_zone_checks.gd"

## The in-game zone editor's logic (session, sync, tool, outlines), a section of timer_selftest.gd, which extends this.


func _test_zone_edit() -> void:
	_section("zone editing: session, sync, tool and outlines")

	var manager := GSTimerManager.new()
	manager.authoritative = true
	manager.tick_rate = 128
	manager.store = GSTimerStoreMemory.new()
	add_child(manager)
	var zones := GSTimerZoneSet.new()
	zones.map_id = &"edited"
	manager.set_zones(zones)

	var session := _check_zone_session(manager)
	_check_zone_sync(manager)
	_check_zone_tool(manager, session)
	_check_zone_editor(manager)
	_check_zone_host(manager)
	_check_zone_catalog(manager)
	_check_zone_map_tab(manager)
	DirAccess.remove_absolute(session.path_for(&"edited"))
	manager.queue_free()
	_done()


func _check_zone_session(manager: GSTimerManager) -> GSTimerZoneEditSession:
	var session := GSTimerZoneEditSession.new(manager)
	session.save_dir = "user://selftest_zone_edit"

	var start := GSTimerZone.make(GSTimerZone.Kind.START).set_box(Vector3.ZERO, Vector3(4.0, 3.0, 4.0))
	var added := session.apply({"op": "add", "zone": start.to_dictionary()})
	_check(added.ok and manager.zones.zones.size() == 1, "an added zone is live at once")
	var start_id := (added.value as GSTimerZone).id

	_check(not session.apply({"op": "save"}).ok, "a set with a START and no END is not saved")
	var end := GSTimerZone.make(GSTimerZone.Kind.END).set_box(Vector3(20.0, 0.0, 0.0), Vector3(24.0, 3.0, 4.0))
	_check(session.apply({"op": "add", "zone": end.to_dictionary()}).ok, "the END is added")
	var saved := session.apply({"op": "save"})
	_check(saved.ok, "and then it saves")
	var loaded := GSTimerZoneSet.load_json(str(saved.value)) if saved.ok else null
	_check(loaded != null and loaded.ok and (loaded.value as GSTimerZoneSet).zones.size() == 2,
		"and the file reads back")

	var bad := session.apply({"op": "add", "zone": {"kind": 999, "from": [0, 0, 0], "to": [1, 1, 1]}})
	_check(not bad.ok, "a kind that does not exist is refused")
	_check(not session.apply({"op": "add", "zone": {"kind": 0, "from": [INF, 0, 0], "to": [1, 1, 1]}}).ok,
		"and a corner that is not finite")

	_check(session.apply({"op": "remove", "id": start_id}).ok and manager.zones.zones.size() == 1,
		"a zone is removed")
	_check(session.apply({"op": "undo"}).ok and manager.zones.get_zone(start_id) != null, "undo brings it back")
	_check(session.apply({"op": "redo"}).ok and manager.zones.get_zone(start_id) == null, "redo takes it again")
	session.apply({"op": "undo"})
	return session


func _check_zone_sync(manager: GSTimerManager) -> void:
	var chunks := GSTimerZoneSync.encode(manager.zones, 64)
	var receiver := GSTimerZoneSync.new()
	var last: GSResult = null
	for chunk in chunks:
		last = receiver.feed(chunk)
	_check(chunks.size() > 1 and last.ok and (last.value as GSTimerZoneSet).zones.size() == 2,
		"the set crosses in chunks and arrives whole")
	var op := {"op": "remove", "id": 7}
	_check(GSTimerZoneSync.decode_op(GSTimerZoneSync.encode_op(op)).get("id") == 7, "an op crosses")
	_check(GSTimerZoneSync.decode_op(PackedByteArray([1, 2, 3])).is_empty(), "and junk is nothing")


func _check_zone_tool(manager: GSTimerManager, session: GSTimerZoneEditSession) -> void:
	var tool := GSTimerZoneTool.new()
	tool.session = session
	tool.zones_fn = func() -> GSTimerZoneSet: return manager.zones
	tool.kind = GSTimerZone.Kind.STAGE
	tool.aim_ok = true
	tool.aim = Vector3(8.0, 0.0, 0.0)
	tool.primary()
	_check(tool.mode == GSTimerZoneTool.Mode.DRAW, "the first click starts a box")
	tool.aim = Vector3(10.0, 0.0, 2.0)
	tool.primary()
	var stage := tool.selected()
	_check(stage != null and stage.kind == GSTimerZone.Kind.STAGE and int(stage.number) == 1,
		"the second adds it, numbered and selected")
	_check(stage != null and stage.destination.is_equal_approx(Vector3(9.0, 8.0 * tool.unit_metres, 1.0)),
		"with a destination on its floor")

	var keys: Array[StringName] = []
	for parameter in tool.parameters():
		keys.append(parameter["key"])
	_check(keys.has(&"height") and keys.has(&"number") and keys.has(&"destination"),
		"its parameters are listed")
	tool.set_param(&"number", 3)
	_check(int(tool.selected().number) == 3, "and set")

	tool.begin_move()
	tool.aim = Vector3(14.0, 0.0, 0.0)
	tool.primary()
	var moved := tool.selected()
	_check(moved.centre().x == 14.0 and moved.size().x == 2.0, "a move keeps the size and follows the aim")
	tool.begin_resize()
	tool.aim = Vector3(18.0, 0.0, 4.0)
	tool.primary()
	_check(tool.selected().size().x > moved.size().x, "a resize drags the near corner")
	tool.duplicate_to(1)
	_check(manager.zones.of_kind(GSTimerZone.Kind.STAGE, 1).size() == 1, "and it copies to a bonus track")
	_check(tool.items().size() == manager.zones.zones.size(), "every zone is a list row")
	tool.delete_selected()
	_check(manager.zones.zones.size() == 3, "delete removes the selection")

	_check(not GSTimerZoneTool.step_limited(10.0, 5.0, 12.0, "height").ok, "a step past a limit is refused")

	var outlines := GSTimerZoneOutlines.new()
	outlines.show_all = true
	add_child(outlines)
	outlines.refresh(manager.zones)
	_check(outlines.edge_count() > 24, "every zone is outlined")

	outlines.queue_free()


func _check_zone_editor(manager: GSTimerManager) -> void:
	var editor := GSTimerZoneEditor.new()
	editor.manager = manager
	add_child(editor)
	editor.open()
	_check(editor.is_open and editor.menu.visible, "the editor opens its own panel")
	var key := InputEventKey.new()
	key.pressed = true
	key.physical_keycode = KEY_F
	var before := editor.tool.kind
	_check(editor.handle_input(key) and editor.tool.kind != before, "F takes the next kind")
	key.physical_keycode = KEY_Z
	_check(editor.handle_input(key) and not editor.is_open, "and Z closes it")
	_check(not editor.handle_input(key), "a closed editor takes no keys")
	editor.queue_free()


func _check_zone_host(manager: GSTimerManager) -> void:
	var host := GSTimerZoneHost.new(manager)
	var sent: Array[PackedByteArray] = []
	var replies: Array[String] = []
	host.send_fn = func(_peer: int, bytes: PackedByteArray) -> void: sent.append(bytes)
	host.replied.connect(func(_peer: int, text: String, _ok: bool) -> void: replies.append(text))
	host.may_edit_fn = func(peer: int) -> bool: return peer == 2
	var count := manager.zones.zones.size()
	host.receive(5, GSTimerZoneSync.encode_op({"op": "sync"}))
	_check(not sent.is_empty(), "a client that asks is sent the server's set")
	var answered := sent.size()
	host.receive(5, GSTimerZoneSync.encode_op({"op": "sync"}))
	_check(sent.size() == answered, "asking again at once is not answered")
	host.clock_fn = func() -> int: return Time.get_ticks_msec() + host.sync_interval_ms
	host.receive(5, GSTimerZoneSync.encode_op({"op": "sync"}))
	_check(sent.size() == answered * 2, "and is once the interval has passed")
	var drop := GSTimerZoneSync.encode_op({"op": "remove", "id": manager.zones.zones[0].id})
	host.receive(5, drop)
	_check(manager.zones.zones.size() == count and replies.size() == 1, "a player without the right is refused")
	sent.clear()
	host.receive(2, drop)
	_check(manager.zones.zones.size() == count - 1 and not sent.is_empty(), "an admin's edit is applied and sent on")
	host.forget(5)
	sent.clear()
	manager.set_zones(manager.zones)
	_check(sent.is_empty(), "a peer that left is sent nothing")


## The least of a host map editor the zones register with: the group, the provider list and a tabbed window.
class TabModel extends RefCounted:
	var active: RefCounted = null
	var host: TabHost = null

	func open_tab(id: String) -> void:
		active = host.find_provider(id)


class TabShell extends RefCounted:
	var model: TabModel = TabModel.new()


class TabHost extends Node:
	var providers: Array[RefCounted] = []
	var shell: TabShell = null
	var admin: bool = true

	func _ready() -> void:
		add_to_group(&"gs_map_edit")
		get_tree().call_group(&"gs_map_edit_source", &"offer_to_map_editor", self)

	func register_provider(provider: RefCounted) -> bool:
		providers.append(provider)
		return true

	func unregister_provider(id: String) -> bool:
		providers.erase(find_provider(id))
		return true

	func find_provider(id: String) -> RefCounted:
		for p in providers:
			if String(p.call(&"id")) == id:
				return p
		return null

	func may_edit() -> bool:
		return admin

	func is_open() -> bool:
		return shell != null

	func start() -> GSResult:
		shell = TabShell.new()
		shell.model.host = self
		return GSResult.success(true)

	func close() -> void:
		shell = null


func _check_zone_map_tab(manager: GSTimerManager) -> void:
	var host := TabHost.new()
	add_child(host)
	var editor := GSTimerZoneEditor.new()
	editor.manager = manager
	add_child(editor)
	var tab := host.find_provider(GSTimerZoneCatalog.ID) as GSTimerZoneCatalog
	_check(tab != null and tab.editor == editor, "an editor registers its zones with a host map editor")
	editor.toggle()
	_check(host.is_open() and host.shell.model.active == tab and not editor.is_open, "the zones key opens them there")
	editor.toggle()
	_check(not host.is_open(), "and closes them")
	var second := GSTimerZoneEditor.new()
	second.manager = manager
	add_child(second)
	_check(host.providers.size() == 1, "a second editor adds no second tab")
	second.free()
	editor.free()
	_check(host.providers.is_empty(), "a leaving editor takes its tab with it")
	host.free()

	var client := GSTimerZoneEditor.new()
	client.send_fn = func(_bytes: PackedByteArray) -> void: pass
	add_child(client)
	var late := TabHost.new()
	late.admin = false
	add_child(late)
	var asked := late.find_provider(GSTimerZoneCatalog.ID) as GSTimerZoneCatalog
	_check(asked != null and asked.refuse_reason().contains("admin"), "a later host is offered them, and a client without the right is told why")
	client.free()
	late.free()


func _check_zone_catalog(manager: GSTimerManager) -> void:
	var zones := GSTimerZoneSet.new()
	zones.map_id = &"edited"
	manager.set_zones(zones)
	var editor := GSTimerZoneEditor.new()
	editor.manager = manager
	add_child(editor)
	var catalog := GSTimerZoneCatalog.new(editor)
	catalog.attach({})
	_check(catalog.refuse_reason().is_empty() and catalog.kinds().size() == GSTimerZone.Kind.size(),
		"a host editor is offered every zone kind")

	var made := catalog.create(str(GSTimerZone.Kind.START), Vector3(2.0, 1.0, 3.0), Vector3(-1.0, 0.0, 0.0))
	var spot := catalog.placement(made)
	_check(made != "" and catalog.rows().size() == 1 and (spot["pos"] as Vector3).is_equal_approx(Vector3(2.0, 1.0, 3.0))
		and spot["resizes"], "a created zone stands where it was put")
	_check(is_equal_approx(manager.zones.get_zone(int(made)).destination_yaw, 90.0), "its start faces as asked")
	_check(catalog.place(made, {"pos": Vector3(10.0, 1.0, 3.0), "size": Vector3(6.0, 2.0, 4.0)})
		and (catalog.placement(made)["size"] as Vector3).is_equal_approx(Vector3(6.0, 2.0, 4.0))
		and is_equal_approx(manager.zones.get_zone(int(made)).destination.x, 10.0),
		"moving and resizing carries the restart point")
	var keys: Array = catalog.properties(made).map(func(p: Dictionary) -> String: return p["key"])
	_check(keys.has("kind") and keys.has("height") and keys.has("destination"), "its parameters are the tool's")
	_check(catalog.set_property(made, "destination", "1 2 3")
		and manager.zones.get_zone(int(made)).destination == Vector3(1.0, 2.0, 3.0), "a vector is typed as three numbers")
	_check(not catalog.set_property(made, "destination", "1 2"), "and two are refused")

	var sphere := catalog.duplicate_object(made, Vector3(30.0, 0.0, 0.0))
	_check(sphere != made and catalog.set_property(sphere, "shape", GSTimerZone.Shape.SPHERE), "a copy turns into a sphere")
	var wide: Vector3 = catalog.placement(sphere)["size"]
	_check(catalog.place(sphere, {"size": wide + Vector3(2.0, 0.0, 0.0)})
		and is_equal_approx((catalog.placement(sphere)["size"] as Vector3).x, wide.x + 2.0),
		"a sphere's one dragged axis sets its radius")

	var steps := catalog.undo_count()
	_check(steps > 0 and catalog.dirty() and catalog.undo() and catalog.redo_count() == 1 and catalog.redo()
		and catalog.undo_count() == steps, "each edit is one undo step")
	_check(catalog.save() != "", "a set with no END is not saved, and says why")
	var exported := catalog.export_text()
	_check(catalog.remove(sphere) and catalog.rows().size() == 1, "a zone is removed")
	_check(catalog.import_text(exported) == "" and catalog.rows().size() == 2, "an exported set comes back")
	_check(catalog.import_text("[]") != "" and catalog.rows().size() == 2, "junk changes nothing")
	_check(catalog.revert() == "" and catalog.rows().is_empty(), "revert returns to how it opened")
	catalog.detach()

	var sent: Array[PackedByteArray] = []
	var client := GSTimerZoneEditor.new()
	client.send_fn = func(bytes: PackedByteArray) -> void: sent.append(bytes)
	add_child(client)
	var remote := GSTimerZoneCatalog.new(client)
	remote.attach({})
	_check(remote.create("0", Vector3.ZERO, Vector3.FORWARD) == "", "a client waits for the server's zones")
	client.adopt(GSTimerZoneSet.new())
	var local := remote.create("0", Vector3.ZERO, Vector3.FORWARD)
	_check(local != "" and remote.rows().size() == 1 and sent.size() == 1
		and GSTimerZoneSync.decode_op(sent[0]).get("op") == "add", "its edit shows at once and is sent")
	client.message.emit("You may not edit zones on this server.", false)
	_check(sent.size() == 2, "a refusal asks for the server's zones again")
	remote.detach()
	editor.queue_free()
	client.queue_free()
