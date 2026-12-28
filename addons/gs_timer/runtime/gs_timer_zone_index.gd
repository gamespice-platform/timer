class_name GSTimerZoneIndex
extends RefCounted

## Answers "which zones is this point in" fast enough to ask thirty times a tick, in gs-sim's
## [code]GSSimZoneIndex[/code].
## Rebuilt whenever the set changes, never mutated in place.

# No log channel: a derived lookup, rebuilt from a zone set and asked thirty times a
# tick. It cannot fail, and what is wrong with the zones it indexes is reported by
# GSTimerZoneSet.problems(), which the manager logs on load.

var zone_set: GSTimerZoneSet = null

## Point-kind zones, which are never "contained" and are indexed separately.
var _points: Array[GSTimerZone] = []


## Tests every volume in one call; reached by name.
const NATIVE_CLASS := &"GSSimZoneIndex"

## The volumes in gs-sim, or null when a script of the game's own decides what a zone holds.
var _native: RefCounted = null

## The volumes by id, the order [method zones_at] answers in; a native row is a place here.
var _rows: Array[GSTimerZone] = []


static func of(set: GSTimerZoneSet) -> GSTimerZoneIndex:
	var index := GSTimerZoneIndex.new()
	index.rebuild(set)
	return index


func rebuild(set: GSTimerZoneSet) -> void:
	zone_set = set
	_points.clear()
	_native = null
	_rows.clear()

	if set == null:
		return

	for zone in set.zones:
		if zone.is_point_kind():
			_points.append(zone)
		else:
			_rows.append(zone)
	_rows.sort_custom(func(a: GSTimerZone, b: GSTimerZone) -> bool: return a.id < b.id)
	_build_native()


## Whether lookups go to gs-sim: only for this script itself and plain zones.
func is_native() -> bool:
	return _native != null


## Leaves [member _native] null when a script of the game's own decides what a zone or this index holds: that rule is kept.
func _build_native() -> void:
	if get_script() != GSTimerZoneIndex or not ClassDB.class_exists(NATIVE_CLASS):
		return
	for zone in _rows:
		if zone.get_script() != GSTimerZone:
			return
	_native = ClassDB.instantiate(NATIVE_CLASS) as RefCounted
	for zone in _rows:
		if zone.shape == GSTimerZone.Shape.SPHERE:
			_native.call(&"add_sphere", zone.from, zone.number)
		else:
			_native.call(&"add_box", zone.from, zone.to)


## Every zone containing [param point], in the set's own order.
## By id, so overlapping zones resolve identically on client and server.
func zones_at(point: Vector3, out: Array[GSTimerZone]) -> void:
	out.clear()

	if zone_set == null:
		return

	if _native != null:
		var found: PackedInt32Array = _native.call(&"zones_at", point)  # perf-lint: allow dynamic_call gs-sim is reached by name
		for row in found:
			out.append(_rows[row])
		return

	# A zone script of the game's own: its [method GSTimerZone.contains] is the rule.
	for zone in _rows:
		if zone.contains(point):
			out.append(zone)


## The first zone of a kind containing [param point], or null.
func first_at(point: Vector3, kind: GSTimerZone.Kind) -> GSTimerZone:
	var found := _first_at_found
	found.clear()
	zones_at(point, found)

	for zone in found:
		if zone.kind == kind:
			return zone

	return null


## Scratch for [method first_at], reused so a per-tick query allocates nothing.
var _first_at_found: Array[GSTimerZone] = []


## The spawn point for a track, or null.
func spawn_for(track: int) -> GSTimerZone:
	for zone in _points:
		if zone.kind == GSTimerZone.Kind.SPAWN and zone.track == track:
			return zone
	return null


func describe() -> Dictionary:
	return {
		"zones": zone_set.zones.size() if zone_set != null else 0,
		"volumes": _rows.size(),
		"points": _points.size(),
	}
