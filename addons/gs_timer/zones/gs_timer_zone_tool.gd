class_name GSTimerZoneTool
extends RefCounted

## Zone editing from the player's view, with no UI of its own: what is aimed at, what is being drawn, moved or resized, which
## zone is selected and what its parameters are. A panel ([GSTimerZoneMenu], or a host's map editor) reads [method parameters],
## [method items] and [method preview_zone] and calls the verbs; every change leaves as one [GSTimerZoneEditSession] op.

## The state a panel draws has moved: mode, selection, a template value.
signal changed
signal message(text: String, ok: bool)

enum Mode { IDLE, DRAW, MOVE, RESIZE }

const NUMBERED: Array[int] = [
	GSTimerZone.Kind.STAGE, GSTimerZone.Kind.CHECKPOINT, GSTimerZone.Kind.VALIDATOR, GSTimerZone.Kind.CHECKER,
]

## What [member GSTimerZone.number] means for a kind, and what a new zone of it starts with.
const NUMBER_LABELS := {
	GSTimerZone.Kind.STAGE: "Stage", GSTimerZone.Kind.CHECKPOINT: "Checkpoint",
	GSTimerZone.Kind.VALIDATOR: "Pair number", GSTimerZone.Kind.CHECKER: "Pair number",
	GSTimerZone.Kind.SPEED_LIMIT: "Speed cap (m/s)", GSTimerZone.Kind.AIR_ACCELERATE: "Air accelerate",
	GSTimerZone.Kind.GRAVITY: "Gravity multiplier",
}
const NUMBER_DEFAULTS := {
	GSTimerZone.Kind.SPEED_LIMIT: 5.5, GSTimerZone.Kind.AIR_ACCELERATE: 150.0, GSTimerZone.Kind.GRAVITY: 0.5,
}
## Kinds whose [member GSTimerZone.destination] a panel offers.
const WITH_DESTINATION: Array[int] = [
	GSTimerZone.Kind.TELEPORT, GSTimerZone.Kind.SPAWN, GSTimerZone.Kind.START, GSTimerZone.Kind.STAGE,
]

## The set being edited: [code]func() -> GSTimerZoneSet[/code]. A client's is the one the server last sent.
var zones_fn: Callable = Callable()
## Fills the dictionary it is given with [code]origin[/code], [code]direction[/code], [code]yaw[/code] (degrees),
## [code]world[/code] ([World3D]), [code]mask[/code] and [code]exclude[/code]: [code]func(view: Dictionary)[/code].
var view_fn: Callable = Callable()
## Where ops go when not straight into [member session]: [code]func(op: Dictionary)[/code].
var submit_fn: Callable = Callable()
var session: GSTimerZoneEditSession = null

## Metres per grid unit. The default is the genre's unit.
var unit_metres: float = 0.01905
## Corners and moves snap to this many units across. 0 is off.
var snap_units: float = 16.0
var reach_units: float = 8192.0
## Limits on what is typed or stepped. 0 is no limit.
var max_height_units: float = 0.0
var max_number: int = 0

var kind: GSTimerZone.Kind = GSTimerZone.Kind.START
var track: int = GSTimerTrack.MAIN
## The number a new zone takes. 0 is the next free one (or the kind's default).
var number: float = 0.0
var shape: GSTimerZone.Shape = GSTimerZone.Shape.BOX
var height_units: float = 128.0

var mode: Mode = Mode.IDLE
var selected_id: int = 0
var aim: Vector3 = Vector3.ZERO
var aim_ok: bool = false

var _view: Dictionary = {}
var _query: PhysicsRayQueryParameters3D = null
var _first: Vector3 = Vector3.ZERO
var _lift: float = 0.0
var _preview: GSTimerZone = GSTimerZone.new()


func zones() -> GSTimerZoneSet:
	return zones_fn.call() as GSTimerZoneSet if zones_fn.is_valid() else null


func selected() -> GSTimerZone:
	var set := zones()
	return set.get_zone(selected_id) if set != null and selected_id > 0 else null


## Casts the aim onto the world. Once a frame while editing.
func update() -> void:
	aim_ok = false
	if not view_fn.is_valid():
		return
	view_fn.call(_view)
	var world: World3D = _view.get("world")
	if world == null:
		return
	if _query == null:
		_query = PhysicsRayQueryParameters3D.new()
		_query.collide_with_areas = false
	var origin: Vector3 = _view["origin"]
	var direction: Vector3 = _view["direction"]
	_query.from = origin
	_query.to = origin + direction * (reach_units * unit_metres)
	_query.collision_mask = _view.get("mask", 0xFFFFFFFF)
	_query.exclude = _view.get("exclude", _query.exclude)
	var hit := world.direct_space_state.intersect_ray(_query)
	if hit.is_empty():
		return
	var at: Vector3 = hit["position"]
	aim = snap(at)
	aim_ok = true


func snap(at: Vector3) -> Vector3:
	var step := snap_units * unit_metres
	return Vector3(snappedf(at.x, step), at.y, snappedf(at.z, step)) if step > 0.0 else at


# --- Placing, moving, resizing -----------------------------------------------

## The one click: a corner while drawing, the drop while moving or resizing.
func primary() -> void:
	if not aim_ok:
		_tell("Aim at a surface.", false)
		return
	match mode:
		Mode.MOVE, Mode.RESIZE:
			var zone := preview_zone()
			if zone != null:
				_replace(zone.duplicate_zone())
			_set_mode(Mode.IDLE)
		Mode.DRAW:
			var drawn := preview_zone().duplicate_zone()
			if drawn.shape == GSTimerZone.Shape.BOX and (
					drawn.size().x < 8.0 * unit_metres or drawn.size().z < 8.0 * unit_metres):
				_tell("Too small: move the corners apart.", false)
				return
			if drawn.kind == GSTimerZone.Kind.START or drawn.kind == GSTimerZone.Kind.STAGE:
				# Where a restart puts you: the middle of the floor, facing as you are.
				drawn.destination = Vector3(drawn.centre().x, _first.y + 8.0 * unit_metres, drawn.centre().z)
				drawn.destination_yaw = _view.get("yaw", 0.0)
			_set_mode(Mode.IDLE)
			_submit({"op": "add", "zone": drawn.to_dictionary()})
		Mode.IDLE:
			if kind in GSTimerZone.POINT_KINDS:
				var point := GSTimerZone.make(kind, track)
				point.destination = aim
				point.destination_yaw = _view.get("yaw", 0.0)
				_submit({"op": "add", "zone": point.to_dictionary()})
				return
			_first = aim
			selected_id = 0
			_set_mode(Mode.DRAW)


func begin_move() -> void:
	if selected() == null:
		_tell("Select a zone first.", false)
		return
	_lift = 0.0
	_set_mode(Mode.MOVE)


## The corner nearest the aim follows it; the opposite one stays.
func begin_resize() -> void:
	var zone := selected()
	if zone == null or zone.is_point_kind():
		_tell("Select a zone with a size first.", false)
		return
	var far := Vector3(
		zone.to.x if aim.x < zone.centre().x else zone.from.x, zone.from.y,
		zone.to.z if aim.z < zone.centre().z else zone.from.z)
	_first = far
	_lift = 0.0
	_set_mode(Mode.RESIZE)


## Escape: abandons what is half done, then the selection. False when there was neither.
func cancel() -> bool:
	if mode != Mode.IDLE:
		_set_mode(Mode.IDLE)
		return true
	if selected_id != 0:
		select(0)
		return true
	return false


## The zone as it would be if clicked now, or null. One reused object: duplicate to keep it.
func preview_zone() -> GSTimerZone:
	if mode == Mode.IDLE or not aim_ok:
		return null
	if mode == Mode.DRAW:
		_preview.id = 0
		_preview.kind = kind
		_preview.track = track
		_preview.number = _new_number()
		_preview.destination = Vector3.ZERO
		_preview.destination_yaw = 0.0
		_preview.direction = Vector3(0.0, 10.0, 0.0) if kind == GSTimerZone.Kind.PUSH else Vector3.ZERO
		_preview.comment = ""
		_preview.payload = {}
		if shape == GSTimerZone.Shape.SPHERE:
			_preview.set_sphere(_first, maxf(Vector2(aim.x - _first.x, aim.z - _first.z).length(), 8.0 * unit_metres))
		else:
			_box(_preview, _first, aim)
		return _preview
	var zone := selected()
	if zone == null:
		return null
	_preview = zone.duplicate_zone()
	var lift := Vector3(0.0, _lift * unit_metres, 0.0)
	if mode == Mode.MOVE:
		if zone.is_point_kind():
			_preview.destination = aim + lift
			return _preview
		var bottom := zone.centre() - Vector3(0.0, zone.size().y * 0.5, 0.0)
		var by := aim + lift - bottom
		_preview.from += by
		_preview.to += by
		if zone.destination != Vector3.ZERO and zone.kind != GSTimerZone.Kind.TELEPORT:
			_preview.destination += by
	elif zone.shape == GSTimerZone.Shape.SPHERE:
		_preview.number = maxf(Vector2(aim.x - zone.from.x, aim.z - zone.from.z).length(), 8.0 * unit_metres)
	else:
		var low := Vector3(minf(_first.x, aim.x), zone.from.y, minf(_first.z, aim.z))
		var high := Vector3(maxf(_first.x, aim.x), maxf(zone.to.y + lift.y, zone.from.y + unit_metres), maxf(_first.z, aim.z))
		_preview.from = low
		_preview.to = high
	return _preview


func _box(zone: GSTimerZone, a: Vector3, b: Vector3) -> void:
	var low := minf(a.y, b.y)
	zone.set_box(Vector3(a.x, low, a.z), Vector3(b.x, low + height_units * unit_metres, b.z))


## Taller or shorter: the half-drawn box, the zone being moved (raised), or the selected one.
func step_height(steps: int) -> void:
	var by := steps * (snap_units if snap_units > 0.0 else 1.0)
	if mode == Mode.MOVE or mode == Mode.RESIZE:
		_lift += by
		return
	var zone := selected()
	var now := zone.size().y / unit_metres if zone != null and not zone.is_point_kind() else height_units
	var stepped := step_limited(now, by, max_height_units, "zone height")
	if not stepped.ok:
		_tell(stepped.message, false)
		return
	set_param(&"height", maxf(stepped.value, 1.0))


## Moves the selected zone one snap step in the grid direction nearest the view; [param grow] moves only that face.
func nudge(forward: int, right: int, grow: bool = false) -> void:
	var zone := selected()
	if zone == null:
		return
	var yaw: float = deg_to_rad(snappedf(_view.get("yaw", 0.0), 90.0))
	var step := (snap_units if snap_units > 0.0 else 1.0) * unit_metres
	var by := (Vector3(-sin(yaw), 0.0, -cos(yaw)) * forward + Vector3(cos(yaw), 0.0, -sin(yaw)) * right) * step
	by = Vector3(snappedf(by.x, step), 0.0, snappedf(by.z, step))
	var copy := zone.duplicate_zone()
	if copy.is_point_kind():
		copy.destination += by
	elif grow and copy.shape == GSTimerZone.Shape.BOX:
		copy.to += by.max(Vector3.ZERO)
		copy.from += by.min(Vector3.ZERO)
	else:
		copy.from += by
		if copy.shape == GSTimerZone.Shape.BOX:
			copy.to += by
	_replace(copy)


# --- Selecting ----------------------------------------------------------------

func select(id: int) -> void:
	selected_id = id
	mode = Mode.IDLE
	var zone := selected()
	if zone != null:
		track = zone.track
	changed.emit()


## The zone under the crosshair, smallest first; asking again takes the next one behind it.
func pick() -> void:
	var set := zones()
	if set == null or not view_fn.is_valid():
		return
	view_fn.call(_view)
	var origin: Vector3 = _view.get("origin", Vector3.ZERO)
	var direction: Vector3 = _view.get("direction", Vector3.FORWARD)
	var hits: Array[GSTimerZone] = []
	for zone in set.zones:
		var box := bounds(zone)
		if box.has_point(origin) or box.intersects_ray(origin, direction) != null:
			hits.append(zone)
	if hits.is_empty():
		select(0)
		return
	hits.sort_custom(func(a: GSTimerZone, b: GSTimerZone) -> bool:
		return bounds(a).get_volume() < bounds(b).get_volume())
	var at := -1
	for i in hits.size():
		if hits[i].id == selected_id:
			at = i
	select(hits[(at + 1) % hits.size()].id)


func bounds(zone: GSTimerZone) -> AABB:
	if zone.is_point_kind():
		var half := 16.0 * unit_metres
		return AABB(zone.destination - Vector3(half, 0.0, half), Vector3(half * 2.0, half * 4.0, half * 2.0))
	if zone.shape == GSTimerZone.Shape.SPHERE:
		return AABB(zone.from - Vector3.ONE * zone.number, zone.size())
	return AABB(zone.from, zone.to - zone.from)


## Every zone as a list row: [code]{id, kind, track, label}[/code], by track then kind.
func items() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var set := zones()
	if set == null:
		return out
	var sorted := set.zones.duplicate()
	sorted.sort_custom(func(a: GSTimerZone, b: GSTimerZone) -> bool:
		if a.track != b.track:
			return a.track < b.track
		return a.kind < b.kind if a.kind != b.kind else a.number < b.number)
	for zone: GSTimerZone in sorted:
		var label := "%s  %s" % [GSTimerTrack.short_name_of(zone.track), kind_label(zone.kind)]
		if zone.kind in NUMBERED:
			label += " %d" % int(zone.number)
		out.append({"id": zone.id, "kind": zone.kind, "track": zone.track, "label": "%s  #%d" % [label, zone.id]})
	return out


static func kind_label(k: int) -> String:
	return GSTimerZone.kind_name(k).capitalize()


# --- Verbs on the selection ---------------------------------------------------

func delete_selected() -> void:
	if selected() == null:
		_tell("Select a zone first.", false)
		return
	var id := selected_id
	select(0)
	_submit({"op": "remove", "id": id})


func duplicate_to(p_track: int) -> void:
	var zone := selected()
	if zone == null:
		_tell("Select a zone first.", false)
		return
	var copy := zone.duplicate_zone()
	copy.track = p_track
	_submit({"op": "add", "zone": copy.to_dictionary()})


func undo() -> void:
	_submit({"op": "undo"})


func redo() -> void:
	_submit({"op": "redo"})


func revert() -> void:
	_submit({"op": "revert"})


func save() -> void:
	_submit({"op": "save"})


# --- Parameters ---------------------------------------------------------------

## The properties of the selected zone, or of the next one drawn: [code]{key, label, type, value}[/code] with
## [code]options[/code] for an enum. Types: enum, int, float, vector, json, string, action.
func parameters() -> Array[Dictionary]:
	var zone := selected()
	var k: int = zone.kind if zone != null else kind
	var s: int = zone.shape if zone != null else shape
	var point := k in GSTimerZone.POINT_KINDS
	var names: Array[String] = []
	for i in GSTimerZone.Kind.size():
		names.append(kind_label(i))
	var out: Array[Dictionary] = [
		{"key": &"kind", "label": "Kind", "type": "enum", "value": k, "options": names},
		{"key": &"track", "label": "Track (0 main)", "type": "int", "value": zone.track if zone != null else track},
	]
	if not point:
		out.append({"key": &"shape", "label": "Shape", "type": "enum", "value": s, "options": ["Box", "Sphere"]})
		if s == GSTimerZone.Shape.SPHERE:
			if zone != null:
				out.append({"key": &"radius", "label": "Radius (units)", "type": "float", "value": zone.number / unit_metres})
		else:
			var h := zone.size().y / unit_metres if zone != null else height_units
			out.append({"key": &"height", "label": "Height (units)", "type": "float", "value": h})
			if NUMBER_LABELS.has(k):
				out.append({"key": &"number", "label": NUMBER_LABELS[k] + ("" if zone != null else " (0 auto)"),
					"type": "float", "value": zone.number if zone != null else number})
	if zone == null:
		return out
	if k in WITH_DESTINATION:
		out.append({"key": &"destination", "label": "Destination", "type": "vector", "value": zone.destination})
		out.append({"key": &"destination_here", "label": "Set destination to where I stand or aim", "type": "action", "value": null})
		out.append({"key": &"destination_yaw", "label": "Facing (degrees)", "type": "float", "value": zone.destination_yaw})
	if k == GSTimerZone.Kind.PUSH:
		out.append({"key": &"direction", "label": "Push (m/s2)", "type": "vector", "value": zone.direction})
	if k == GSTimerZone.Kind.CUSTOM:
		out.append({"key": &"payload", "label": "Payload (JSON)", "type": "json", "value": JSON.stringify(zone.payload)})
	out.append({"key": &"comment", "label": "Comment", "type": "string", "value": zone.comment})
	return out


## Sets one of [method parameters] on the selected zone, or on the template for the next.
func set_param(key: StringName, value: Variant) -> void:
	var zone := selected()
	if zone == null:
		_set_template(key, value)
		changed.emit()
		return
	var copy := zone.duplicate_zone()
	match key:
		&"kind":
			copy.kind = int(value) as GSTimerZone.Kind
			if copy.shape == GSTimerZone.Shape.BOX:
				copy.number = _default_number(copy.kind, copy.track)
		&"track":
			copy.track = maxi(int(value), 0)
		&"shape":
			var box := bounds(zone)
			if int(value) == GSTimerZone.Shape.SPHERE:
				copy.set_sphere(box.get_center(), maxf(box.size.x, box.size.z) * 0.5)
			elif zone.shape == GSTimerZone.Shape.SPHERE:
				copy.shape = GSTimerZone.Shape.BOX
				copy.set_box(box.position, box.end)
				copy.number = _default_number(copy.kind, copy.track)
		&"radius":
			copy.number = maxf(float(value), 1.0) * unit_metres
		&"height":
			copy.to.y = copy.from.y + maxf(float(value), 1.0) * unit_metres
		&"number":
			if max_number > 0 and copy.kind in NUMBERED and float(value) > max_number:
				_tell("The number is at its limit (%d)." % max_number, false)
				return
			copy.number = float(value)
		&"destination":
			copy.destination = value
		&"destination_here":
			if not aim_ok:
				_tell("Aim at a surface.", false)
				return
			copy.destination = aim
			copy.destination_yaw = _view.get("yaw", 0.0)
		&"destination_yaw":
			copy.destination_yaw = float(value)
		&"direction":
			copy.direction = value
		&"payload":
			var json := JSON.new()
			if json.parse(str(value)) != OK or not json.data is Dictionary:
				_tell("The payload must be a JSON object.", false)
				return
			copy.payload = json.data
		&"comment":
			copy.comment = str(value)
	_replace(copy)


func _set_template(key: StringName, value: Variant) -> void:
	match key:
		&"kind":
			kind = int(value) as GSTimerZone.Kind
			number = 0.0
			mode = Mode.IDLE
		&"track":
			track = maxi(int(value), 0)
		&"shape":
			shape = GSTimerZone.Shape.SPHERE if int(value) == GSTimerZone.Shape.SPHERE else GSTimerZone.Shape.BOX
		&"height":
			height_units = maxf(float(value), 1.0)
		&"number":
			number = maxf(float(value), 0.0)
			if max_number > 0 and kind in NUMBERED:
				number = minf(number, max_number)


## One step of [param delta] from [param value] toward [param limit] (0 is no limit). Past the
## limit nothing changes and the result says why: a refused key, never a silent clamp.
static func step_limited(value: float, delta: float, limit: float, what: String) -> Dictionary:
	var next := value + delta
	if limit > 0.0 and next > limit:
		return {"ok": false, "value": value,
			"message": "The %s is at its limit (%s); raise the limit or set it to 0." % [what, limit]}
	return {"ok": true, "value": next, "message": ""}


func _new_number() -> float:
	return number if number > 0.0 else _default_number(kind, track)


## The number a new zone of [param k] on [param p_track] takes.
func default_number(k: int, p_track: int) -> float:
	return _default_number(k, p_track)


func _default_number(k: int, p_track: int) -> float:
	if not k in NUMBERED:
		return NUMBER_DEFAULTS.get(k, 0.0)
	var set := zones()
	var highest := 0
	if set != null:
		# A checker pairs with the last validator; the rest take the next free number.
		var counted := GSTimerZone.Kind.VALIDATOR if k == GSTimerZone.Kind.CHECKER else k
		for zone in set.of_kind(counted, p_track):
			highest = maxi(highest, int(zone.number))
	return maxf(highest, 1) if k == GSTimerZone.Kind.CHECKER else highest + 1.0


func _replace(zone: GSTimerZone) -> void:
	_submit({"op": "replace", "zone": zone.to_dictionary()})


func _submit(op: Dictionary) -> void:
	if submit_fn.is_valid():
		submit_fn.call(op)
	elif session != null:
		var done := session.apply(op)
		if not done.ok:
			_tell(done.error.message, false)
		elif op["op"] == "save":
			_tell("Saved %s." % done.value, true)
		else:
			if op["op"] == "add" and done.value is GSTimerZone:
				selected_id = (done.value as GSTimerZone).id
			_tell("Zone %s done." % op["op"], true)
	changed.emit()


func _set_mode(to: Mode) -> void:
	mode = to
	changed.emit()


func _tell(text: String, ok: bool) -> void:
	message.emit(text, ok)
