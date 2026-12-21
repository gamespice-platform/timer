class_name GSTimerZoneEditSession
extends RefCounted

## The authority's side of zone editing: applies one op Dictionary at a time to the manager's zone set, keeps undo, saves.
## Solo, the editor calls [method apply] directly; on a server the host decodes a client's op ([GSTimerZoneSync]) and calls it
## [b]after checking that the caller is an admin[/b]. Every change goes through [method GSTimerManager.set_zones], so
## [signal GSTimerManager.zones_changed] is the one signal a host broadcasts from. No UI here.
##
## Ops: [code]{"op": "add", "zone": {...}}[/code], [code]replace[/code] (by the zone's id), [code]remove[/code] ([code]id[/code]),
## [code]undo[/code], [code]redo[/code], [code]revert[/code] (to the set as editing found it), [code]save[/code].

signal saved(path: String)

const CHANNEL := "timer.zone_edit"

var manager: GSTimerManager = null

## Undo steps kept. 0 is no limit.
var history_limit: int = 128

var save_dir: String = "user://zones"

## Where a map's set is saved, when the host has its own rule: [code]func(map_id: StringName) -> String[/code].
var save_path_fn: Callable = Callable()

## The map id a set drawn from nothing takes: [code]func() -> StringName[/code].
var map_id_fn: Callable = Callable()

var _bound: GSTimerZoneSet = null
var _undo: PackedStringArray = PackedStringArray()
var _redo: PackedStringArray = PackedStringArray()
var _original: String = ""


func _init(p_manager: GSTimerManager = null) -> void:
	manager = p_manager


func can_undo() -> bool:
	return not _undo.is_empty()


func can_redo() -> bool:
	return not _redo.is_empty()


## Applies one op. The value is the zone added, replaced or removed, the saved path, or null.
func apply(op: Dictionary) -> GSResult:
	if manager == null:
		return GSResult.fail(GSError.CODE_STATE, "There is no timer to edit.")
	var set := _ensure_set()
	var name: String = str(op.get("op", ""))
	match name:
		"add":
			return _put(set, op.get("zone"), false)
		"replace":
			return _put(set, op.get("zone"), true)
		"remove":
			var id_value: Variant = op.get("id")
			var id: int = int(id_value) if id_value is int or id_value is float else 0
			var zone := set.get_zone(id)
			if zone == null:
				return GSResult.fail(GSError.CODE_INVALID, "There is no zone #%d." % id)
			var before := set.to_json(false)
			set.remove_id(id)
			return _commit(set, before, zone)
		"undo":
			return _step(set, _undo, _redo, "undo")
		"redo":
			return _step(set, _redo, _undo, "redo")
		"revert":
			var now := set.to_json(false)
			_restore(set, _original)
			return _commit(set, now, null)
		"save":
			return save()
	return GSResult.fail(GSError.CODE_INVALID, "Unknown zone edit.", name)


## Writes the set, refused while [method GSTimerZoneSet.problems] reports anything.
func save() -> GSResult:
	if manager == null or manager.zones == null:
		return GSResult.fail(GSError.CODE_STATE, "There are no zones to save.")
	var set := _ensure_set()
	var problems := set.problems()
	if not problems.is_empty():
		return GSResult.fail(GSError.CODE_INVALID, "Not saved: %s" % problems[0])
	var path := path_for(set.map_id)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var wrote := set.save_json(path)
	if not wrote.ok:
		return wrote
	GSLog.info(CHANNEL, "zones saved", {"path": path, "zones": set.zones.size()})
	saved.emit(path)
	return GSResult.success(path)


func path_for(map_id: StringName) -> String:
	if save_path_fn.is_valid():
		return str(save_path_fn.call(map_id))
	return save_dir.path_join("%s.json" % String(map_id).validate_filename())


func _ensure_set() -> GSTimerZoneSet:
	var set := manager.zones
	if set == null:
		set = GSTimerZoneSet.new()
		set.map_id = StringName(str(map_id_fn.call())) if map_id_fn.is_valid() else &"map"
		manager.set_zones(set)
	if set != _bound:
		# Another map's set: its history is not this one's.
		_bound = set
		_undo.clear()
		_redo.clear()
		_original = set.to_json(false)
	return set


func _put(set: GSTimerZoneSet, data: Variant, replacing: bool) -> GSResult:
	var read := read_zone(data)
	if not read.ok:
		return read
	var zone: GSTimerZone = read.value
	var valid := zone.validate()
	if not valid.ok:
		return valid
	var before := set.to_json(false)
	if replacing:
		var old := set.get_zone(zone.id)
		if old == null:
			return GSResult.fail(GSError.CODE_INVALID, "There is no zone #%d." % zone.id)
		set.zones[set.zones.find(old)] = zone
	else:
		zone.id = 0
		if zone.is_point_kind():
			# A track has one spawn: marking it again means "here instead".
			for existing in set.of_kind(zone.kind, zone.track):
				set.remove_id(existing.id)
		set.add(zone)
	return _commit(set, before, zone)


func _commit(set: GSTimerZoneSet, before: String, value: Variant) -> GSResult:
	var bound := manager.set_zones(set)
	if not bound.ok:
		_restore(set, before)
		manager.set_zones(set)
		return bound
	_undo.append(before)
	if history_limit > 0 and _undo.size() > history_limit:
		_undo.remove_at(0)
	_redo.clear()
	return GSResult.success(value)


func _step(set: GSTimerZoneSet, from: PackedStringArray, onto: PackedStringArray, what: String) -> GSResult:
	if from.is_empty():
		return GSResult.fail(GSError.CODE_STATE, "There is nothing to %s." % what)
	onto.append(set.to_json(false))
	_restore(set, from[from.size() - 1])
	from.remove_at(from.size() - 1)
	return manager.set_zones(set)


## Puts a snapshot back into the same set object, which others hold. Ids are never handed out again.
func _restore(set: GSTimerZoneSet, json: String) -> void:
	var read := GSTimerZoneSet.from_json(json)
	if not read.ok:
		GSLog.error(CHANNEL, "a zone snapshot could not be read back", {"why": read.error.message})
		return
	var old: GSTimerZoneSet = read.value
	set.zones = old.zones
	set.meta = old.meta
	set.next_id = maxi(set.next_id, old.next_id)


## A zone out of untrusted data: [method GSTimerZone.from_dictionary] casts whatever it is handed.
static func read_zone(data: Variant) -> GSResult:
	if not data is Dictionary:
		return GSResult.fail(GSError.CODE_INVALID, "That is not a zone.")
	var d: Dictionary = data
	for key: String in ["id", "kind", "track", "shape", "number", "destination_yaw"]:
		if d.has(key) and not _finite(d[key]):
			return GSResult.fail(GSError.CODE_INVALID, "The zone's %s is not a number." % key)
	for key: String in ["from", "to", "destination", "direction"]:
		if not d.has(key):
			continue
		var v: Variant = d[key]
		if not (v is Array and (v as Array).size() == 3 and (v as Array).all(_finite)):
			return GSResult.fail(GSError.CODE_INVALID, "The zone's %s is not a point." % key)
	var kind: int = int(d.get("kind", 0))
	if kind < 0 or kind >= GSTimerZone.Kind.size():
		return GSResult.fail(GSError.CODE_INVALID, "This build has no zone kind %d." % kind)
	return GSResult.success(GSTimerZone.from_dictionary(d))


static func _finite(value: Variant) -> bool:
	return value is int or (value is float and is_finite(value as float))
