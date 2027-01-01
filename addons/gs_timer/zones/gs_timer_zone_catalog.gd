class_name GSTimerZoneCatalog
extends RefCounted

## The zones as one family of objects for a host's map editor: rows, placement, outline, properties, verbs, history and
## storage, with no UI. Its methods are GameSpice Game's map edit provider interface, which that editor takes as they
## are (api 91): [GSTimerZoneEditor] registers one itself, and this addon depends on neither.
##
## Every edit is one [GSTimerZoneEditSession] op, so it is live at once. A client of a server shows its own edit straight
## away; the set the server sends back replaces it.

## Rows, values or history changed.
signal changed
signal status(text: String)
## The editor should select these.
signal selection_wanted(ids: PackedStringArray)

const ID := "timer_zones"
## The footprint a new box gets, in grid units. The host's size handles change it.
const NEW_BOX_UNITS := 256.0

var editor: GSTimerZoneEditor = null
## What the host is open on: [code]camera[/code] and [code]ray_fn[/code] are used.
var context: Dictionary = {}
## [code]func() -> bool[/code]: whether this player may edit, for a client of a server (which checks each edit again).
## Unset means yes.
var may_edit_fn: Callable = Callable()

var _done: int = 0
var _undone: int = 0
var _saved_at: int = 0


func _init(p_editor: GSTimerZoneEditor = null) -> void:
	editor = p_editor


func id() -> String:
	return ID


func title() -> String:
	return "Zones"


## These are the map's zones, so the host's plain zone tab has nothing to add beside this one.
func replaces() -> PackedStringArray:
	return PackedStringArray(["map_zone"])


## A box zone is drawn corner to corner; a teleport target or a restart point is one click.
func draws_area(kind: String) -> bool:
	var k := int(kind)
	if not kind.is_valid_int() or k < 0 or k >= GSTimerZone.Kind.size():
		return false
	return not GSTimerZone.make(k as GSTimerZone.Kind, _tool().track).is_point_kind()


func area_height(_kind: String) -> float:
	return _tool().height_units * _tool().unit_metres


func refuse_reason() -> String:
	if editor == null or (_tool().session == null and not _tool().submit_fn.is_valid()):
		return "Timer zones cannot be edited here."
	if may_edit_fn.is_valid() and not bool(may_edit_fn.call()):
		return "Zone editing needs an admin account on this server."
	return ""


func attach(with: Dictionary) -> void:
	context = with
	_done = 0
	_undone = 0
	_saved_at = 0
	editor.zones_changed.connect(_on_zones)
	editor.message.connect(_on_message)


func detach() -> void:
	context = {}
	editor.zones_changed.disconnect(_on_zones)
	editor.message.disconnect(_on_message)
	editor.show_hosted(false)


func set_shown(on: bool) -> void:
	editor.show_hosted(on)


func kinds() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for k in GSTimerZone.Kind.size():
		out.append({"id": str(k), "label": GSTimerZoneTool.kind_label(k)})
	return out


func rows() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for item in _tool().items():
		var zone := _zone(str(item["id"]))
		var spot := placement(str(item["id"]))
		out.append({"id": str(item["id"]), "name": item["label"], "kind": GSTimerZoneTool.kind_label(zone.kind),
			"team": GSTimerTrack.short_name_of(zone.track), "pos": spot["pos"], "disabled": false})
	return out


## [code]pos[/code] is the middle of the base. A spawn or teleport target turns; a zone with a size resizes.
func placement(object_id: String) -> Dictionary:
	var zone := _zone(object_id)
	if zone == null:
		return {}
	var box := _tool().bounds(zone)
	var point := zone.is_point_kind()
	return {
		"pos": Vector3(box.get_center().x, box.position.y, box.get_center().z),
		"yaw": zone.destination_yaw if point else 0.0,
		"size": box.size, "turns": point, "resizes": not point,
	}


func outline(object_id: String) -> AABB:
	var size: Vector3 = placement(object_id).get("size", Vector3.ZERO)
	return AABB(Vector3(-size.x * 0.5, 0.0, -size.z * 0.5), size)


func place(object_id: String, to: Dictionary) -> bool:
	var zone := _zone(object_id)
	if zone == null:
		return false
	var now := placement(object_id)
	var base: Vector3 = to.get("pos", now["pos"])
	var copy := zone.duplicate_zone()
	if copy.is_point_kind():
		copy.destination = base
		copy.destination_yaw = float(to.get("yaw", copy.destination_yaw))
	else:
		var size: Vector3 = (to.get("size", now["size"]) as Vector3).abs().max(Vector3.ONE * _tool().unit_metres)
		# The restart point of a start or stage goes with its box; a teleport's target stays where it is.
		if copy.destination != Vector3.ZERO and copy.kind != GSTimerZone.Kind.TELEPORT:
			copy.destination += base - (now["pos"] as Vector3)
		if copy.shape == GSTimerZone.Shape.SPHERE:
			var radius := copy.number
			if to.has("size"):
				# The one axis the handle moved says the radius; the others still hold the old diameter.
				var diameter := 2.0 * radius
				var grown := size - Vector3.ONE * diameter
				var by := grown[grown.abs().max_axis_index()]
				radius = maxf((diameter + by) * 0.5, _tool().unit_metres)
			copy.set_sphere(base + Vector3(0.0, radius, 0.0), radius)
		else:
			copy.set_box(base - Vector3(size.x, 0.0, size.z) * 0.5, base + Vector3(size.x * 0.5, size.y, size.z * 0.5))
	return _edit({"op": "replace", "zone": copy.to_dictionary()}) >= 0


func create(kind: String, pos: Vector3, facing: Vector3) -> String:
	var k := int(kind)
	if not kind.is_valid_int() or k < 0 or k >= GSTimerZone.Kind.size():
		return ""
	var tool := _tool()
	var yaw := rad_to_deg(atan2(-facing.x, -facing.z)) if Vector2(facing.x, facing.z).length_squared() > 0.0 else 0.0
	var zone := GSTimerZone.make(k as GSTimerZone.Kind, tool.track)
	if zone.is_point_kind():
		zone.destination = pos
		zone.destination_yaw = yaw
	else:
		var half := NEW_BOX_UNITS * tool.unit_metres * 0.5
		var height := tool.height_units * tool.unit_metres
		zone.number = tool.default_number(k, tool.track)
		if tool.shape == GSTimerZone.Shape.SPHERE:
			zone.set_sphere(pos + Vector3(0.0, half, 0.0), half)
		else:
			zone.set_box(pos - Vector3(half, 0.0, half), pos + Vector3(half, height, half))
		if k == GSTimerZone.Kind.START or k == GSTimerZone.Kind.STAGE:
			zone.destination = pos + Vector3(0.0, 8.0 * tool.unit_metres, 0.0)
			zone.destination_yaw = yaw
	return _add(zone)


func duplicate_object(object_id: String, pos: Vector3) -> String:
	var zone := _zone(object_id)
	if zone == null:
		return ""
	var copy := zone.duplicate_zone()
	var by: Vector3 = pos - (placement(object_id)["pos"] as Vector3)
	if copy.is_point_kind():
		copy.destination = pos
	else:
		copy.from += by
		if copy.shape == GSTimerZone.Shape.BOX:
			copy.to += by
		if copy.destination != Vector3.ZERO and copy.kind != GSTimerZone.Kind.TELEPORT:
			copy.destination += by
		if copy.kind in GSTimerZoneTool.NUMBERED:
			copy.number = _tool().default_number(copy.kind, copy.track)
	return _add(copy)


func remove(object_id: String) -> bool:
	var zone := _zone(object_id)
	return zone != null and _edit({"op": "remove", "id": zone.id}) >= 0


## [GSTimerZoneTool.parameters] in the host's types; a vector is typed as three numbers.
func properties(object_id: String) -> Array[Dictionary]:
	var zone := _zone(object_id)
	if zone == null:
		return []
	var tool := _tool()
	tool.selected_id = zone.id
	var out: Array[Dictionary] = []
	for p in tool.parameters():
		var row := {"key": str(p["key"]), "label": p["label"], "value": p["value"], "type": "text"}
		match str(p["type"]):
			"enum":
				row["type"] = "choice"
				var options: Array[Dictionary] = []
				for i in (p["options"] as Array).size():
					options.append({"value": i, "label": p["options"][i]})
				row["options"] = options
			"int":
				row["type"] = "number"
				row["step"] = 1.0
				row["min"] = 0.0
			"float":
				row["type"] = "number"
			"vector":
				var v: Vector3 = p["value"]
				row["value"] = "%.3f %.3f %.3f" % [v.x, v.y, v.z]
			"action":
				row["type"] = "info"
				row["value"] = "press T"
		out.append(row)
	return out


func set_property(object_id: String, key: String, value: Variant) -> bool:
	var zone := _zone(object_id)
	if zone == null:
		return false
	if key == "destination" or key == "direction":
		var parts := str(value).replace(",", " ").split(" ", false)
		if parts.size() != 3 or not (parts[0].is_valid_float() and parts[1].is_valid_float() and parts[2].is_valid_float()):
			status.emit("Type three numbers: x y z.")
			return false
		value = Vector3(float(parts[0]), float(parts[1]), float(parts[2]))
	var tool := _tool()
	tool.selected_id = zone.id
	# The tool makes the change (it knows what each key means); it is caught here and applied like every other edit.
	var caught: Array[Dictionary] = []
	var session := tool.session
	var submit := tool.submit_fn
	tool.session = null
	tool.submit_fn = func(op: Dictionary) -> void: caught.append(op)  # hot-script: menu editor or admin tool, driven by input. Per-tick work here: WRITE IT IN RUST.
	tool.set_param(StringName(key), value)
	tool.session = session
	tool.submit_fn = submit
	return not caught.is_empty() and _edit(caught[0]) >= 0


func selection_changed(ids: PackedStringArray) -> void:
	var zone := _zone(ids[ids.size() - 1]) if not ids.is_empty() else null
	_tool().select(zone.id if zone != null else 0)


## T puts the selected zone's destination on the floor under the camera, facing as it does.
func handle_key(key: InputEventKey) -> bool:
	if key.keycode != KEY_T or key.ctrl_pressed:
		return false
	var zone := _tool().selected()
	if zone == null or not zone.kind in GSTimerZoneTool.WITH_DESTINATION:
		status.emit("Select a start, stage, teleport or spawn first.")
		return true
	var camera := context.get("camera") as Camera3D
	var ray: Callable = context.get("ray_fn", Callable())
	if camera == null or not ray.is_valid():
		return true
	var hit: Dictionary = ray.call(camera.global_position, Vector3.DOWN)
	if hit.is_empty():
		status.emit("No floor under you.")
		return true
	var copy := zone.duplicate_zone()
	var floor_at: Vector3 = hit["position"]
	copy.destination = floor_at + Vector3(0.0, 8.0 * _tool().unit_metres, 0.0)
	copy.destination_yaw = rad_to_deg(camera.global_rotation.y)
	_edit({"op": "replace", "zone": copy.to_dictionary()})
	return true


func key_hints() -> Array[PackedStringArray]:
	return [PackedStringArray(["T", "destination under the camera"])]


func undo() -> bool:
	return _done > 0 and _edit({"op": "undo"}) >= 0


func redo() -> bool:
	return _undone > 0 and _edit({"op": "redo"}) >= 0


func undo_count() -> int:
	return _done


func redo_count() -> int:
	return _undone


func dirty() -> bool:
	return _done != _saved_at


func save() -> String:
	var tool := _tool()
	if tool.session == null:
		tool.submit_fn.call({"op": "save"})
	else:
		var done := tool.session.apply({"op": "save"})
		if not done.ok:
			return done.error.message
	_saved_at = _done
	return ""


func revert() -> String:
	while _done > 0:
		if not undo():
			return "could not undo every edit"
	return ""


func export_text() -> String:
	var set_ := editor.zones()
	return set_.to_json(true) if set_ != null else ""


## Replaces every zone with those of an exported set. Each zone is one step, which the host groups.
func import_text(text: String) -> String:
	var read := GSTimerZoneSet.from_json(text)
	if not read.ok:
		return read.error.message
	var incoming: GSTimerZoneSet = read.value
	for zone in incoming.zones:
		var valid := zone.validate()
		if not valid.ok:
			return valid.error.message
	var set_ := editor.zones()
	if set_ != null:
		for zone: GSTimerZone in set_.zones.duplicate():
			_edit({"op": "remove", "id": zone.id})
	for zone in incoming.zones:
		if _add(zone.duplicate_zone()).is_empty():
			return "not every zone could be imported"
	return ""


func _tool() -> GSTimerZoneTool:
	return editor.tool


func _zone(object_id: String) -> GSTimerZone:
	var set_ := editor.zones()
	return set_.get_zone(int(object_id)) if set_ != null and object_id.is_valid_int() else null


func _add(zone: GSTimerZone) -> String:
	zone.id = 0
	var made := _edit({"op": "add", "zone": zone.to_dictionary()})
	return str(made) if made > 0 else ""


## Applies one op and counts it. The zone's id (0 for history), or -1 when refused.
func _edit(op: Dictionary) -> int:
	var name := str(op["op"])
	var zone_id := 0
	var session := _tool().session
	if session != null:
		var done := session.apply(op)
		if not done.ok:
			status.emit(done.error.message)
			return -1
		if done.value is GSTimerZone:
			zone_id = (done.value as GSTimerZone).id
	else:
		zone_id = _mirror(op)
		if zone_id < 0:
			return -1
		_tool().submit_fn.call(op)
	match name:
		"undo":
			_done -= 1
			_undone += 1
		"redo":
			_done += 1
			_undone -= 1
		_:
			_done += 1
			_undone = 0
	changed.emit()
	return zone_id


## A client's own edit, shown before the server answers. History is the server's alone.
func _mirror(op: Dictionary) -> int:
	var set_ := editor.zones()
	if set_ == null:
		status.emit("The server's zones have not arrived yet.")
		return -1
	match str(op["op"]):
		"add":
			var zone := GSTimerZone.from_dictionary(op["zone"])
			if zone.is_point_kind():
				for old in set_.of_kind(zone.kind, zone.track):
					set_.remove_id(old.id)
			zone.id = 0
			set_.add(zone)
			return zone.id
		"replace":
			var zone := GSTimerZone.from_dictionary(op["zone"])
			var old := set_.get_zone(zone.id)
			if old == null:
				return -1
			set_.zones[set_.zones.find(old)] = zone
			return zone.id
		"remove":
			set_.remove_id(int(op["id"]))
	return 0


func _on_zones(_set: GSTimerZoneSet) -> void:
	changed.emit()


## A client told no asks for the server's zones again, which takes back what it showed.
func _on_message(text: String, ok: bool) -> void:
	status.emit(text)
	if not ok and _tool().session == null:
		editor.request_sync()
