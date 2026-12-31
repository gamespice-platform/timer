class_name GSTimerBook
extends GSSimTimerBookHost
## Runs every player's tick in one call into gs-sim, for [method GSTimerManager.tick_movers].
##
## Most ticks only count: nobody crosses a line, dies or teleports. Those are taken whole in Rust, replay frame
## included. A tick that would announce anything is left untouched there and run by [method GSTimerManager.tick_player]
## as ever, and the player is handed back to Rust after it. [method GSTimer.take_back] brings the numbers home whenever
## script code changes a timer, so nothing outside has to know who holds them.
##
## [code]tick[/code], [code]tick_movers[/code], [code]_ready_for[/code] and [code]_attach[/code] are GameSpice Sim's; a subclass may define its own.

const NATIVE_CLASS := &"GSSimRunBook"
const ROWS_CLASS := &"GSSimRunRows"

## Timer id to the game's player: moved by gs-player-controller's [code]GSFpsState[/code] on
## [code]controller.state[/code], with a [code]timer[/code] and a [code]replay[/code]. See [method GSTimerManager.attach_mover].
var movers: Dictionary[StringName, Node] = {}

var _native: RefCounted = null
var _rows: RefCounted = null
## The set the native zones were built from; null asks for a rebuild.
var _zones: GSTimerZoneSet = null
var _slot_of: Dictionary[StringName, int] = {}
## The last batch's ids and their slots, so a tick with the same players looks nobody up.
var _ids: Array[StringName] = []
var _slots: PackedInt64Array = PackedInt64Array()


## Forgets the zones: call after they changed, in place or not.
func renew() -> void:
	_zones = null


## Gives up a leaving player's slot. Their timer must have been taken back.
func forget(id: StringName) -> void:
	movers.erase(id)
	if _slot_of.has(id):
		_native.close(_slot_of[id])
		_slot_of.erase(id)
	_ids.clear()
	_slots = PackedInt64Array()


func _build(manager: GSTimerManager) -> void:
	for id: StringName in manager.player_ids():
		manager.timer_for(id).take_back()
	if _native == null:
		_native = ClassDB.instantiate(NATIVE_CLASS) as RefCounted
		_rows = ClassDB.instantiate(ROWS_CLASS) as RefCounted
	_native.reset()
	_zones = manager.zones
	var rows := _zones.zones.filter(func(zone: GSTimerZone) -> bool: return not zone.is_point_kind())
	rows.sort_custom(func(a: GSTimerZone, b: GSTimerZone) -> bool: return a.id < b.id)
	for zone: GSTimerZone in rows:
		if zone.shape == GSTimerZone.Shape.SPHERE:
			_native.add_sphere(zone.id, _role(zone), zone.track, int(zone.number), zone.from, zone.number)
		else:
			_native.add_box(zone.id, _role(zone), zone.track, int(zone.number), zone.from, zone.to)


static func _role(zone: GSTimerZone) -> int:
	match zone.kind:
		GSTimerZone.Kind.START:
			return 1
		GSTimerZone.Kind.END:
			return 2
		GSTimerZone.Kind.STAGE:
			return 3
		GSTimerZone.Kind.STOP:
			return 4
		GSTimerZone.Kind.VALIDATOR:
			return 5
	return 0
