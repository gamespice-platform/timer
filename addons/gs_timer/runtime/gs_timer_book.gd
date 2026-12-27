class_name GSTimerBook
extends RefCounted
## Runs every player's tick in one call into gs-sim, for [method GSTimerManager.tick_movers].
##
## Most ticks only count: nobody crosses a line, dies or teleports. Those are taken whole in Rust, replay frame
## included. A tick that would announce anything is left untouched there and run by [method GSTimerManager.tick_player]
## as ever, and the player is handed back to Rust after it. [method GSTimer.take_back] brings the numbers home whenever
## script code changes a timer, so nothing outside has to know who holds them.

const NATIVE_CLASS := &"GSSimRunBook"
const ROWS_CLASS := &"GSSimRunRows"

const NO_KEYS: Dictionary[StringName, StringName] = {}

const GROUNDED := 1
const ALIVE := 2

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


## One tick of everybody in [member movers]. False when it belongs to the script: nobody attached, no gs-sim, no zones,
## another movement, or a manager of the game's own.
func tick_movers(manager: GSTimerManager) -> bool:
	if movers.is_empty() or not _ready_for(manager) or not _rows.gather(movers, NO_KEYS):
		return false
	return tick(
		manager, _rows.ids(), _rows.positions(), _rows.velocities(), _rows.angles(), _rows.states(), _rows.buttons(),
		_rows.replay_flags())


## One tick of many players: element n of every array is player n; angles are yaw and pitch pairs, [param states] is
## [constant GROUNDED] and [constant ALIVE] bits. False as [method tick_movers] answers it.
func tick(
	manager: GSTimerManager, ids: Array[StringName], positions: PackedVector3Array, velocities: PackedVector3Array,
	angles: PackedFloat64Array, states: PackedByteArray, buttons: PackedInt64Array, replay_flags: PackedInt64Array
) -> bool:
	if not _ready_for(manager):
		return false
	_find_slots(ids)
	var loud: PackedInt64Array = _native.tick(
		_slots, positions, velocities, angles, states, replay_flags, buttons, manager.record_replays)
	var fed: PackedInt64Array = _native.fed()
	for at in range(0, fed.size(), 2):
		var player := manager.player(ids[fed[at]])
		player.recorder.note_fed(fed[at + 1])
		if player.recorder.take_trail_done():
			manager.write_pending_replay(player)

	for at in loud:
		manager.tick_player(
			ids[at], positions[at], velocities[at], states[at] & GROUNDED != 0, states[at] & ALIVE != 0,
			angles[at * 2], angles[at * 2 + 1], buttons[at], replay_flags[at])
		_attach(manager, ids[at], at)
	return true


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


func _ready_for(manager: GSTimerManager) -> bool:
	if (
		manager.zones == null or manager.get_script() != GSTimerManager
		or not GSTimerZoneIndex.native_enabled or not ClassDB.class_exists(ROWS_CLASS)
	):
		return false
	if _zones != manager.zones:
		_build(manager)
	return true


func _find_slots(ids: Array[StringName]) -> void:
	if ids == _ids:
		return
	_ids.assign(ids)
	_slots.resize(ids.size())
	for at in ids.size():
		_slots[at] = _slot_of.get(ids[at], -1)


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


## Hands a player to Rust after a tick the script ran. Not done for one whose timer, run, recorder or zones are the
## game's own: those tick in script every time.
func _attach(manager: GSTimerManager, id: StringName, at: int) -> void:
	var player := manager.player(id)
	# A handler may have removed the player, or changed the map, inside the tick.
	if player == null or _zones != manager.zones or at >= _slots.size():
		return
	var timer := player.timer
	var feed := player.recorder.native_feed()
	if (
		feed == null or timer.get_script() != GSTimer or timer.run.get_script() != GSTimerRun
		or timer.zones != _zones or timer.index == null or not timer.index.is_native()
		or player.sample.get_script() != GSTimerSample or player.sample.noclip
	):
		return
	if not _slot_of.has(id):
		_slot_of[id] = _native.open()
	_slots[at] = _slot_of[id]

	var best := INF
	# Asked again every second: a best can change, and so can a style's pause allowance.
	var refresh := timer.tick_rate if player.auto_restart or timer.run.status == GSTimerRun.Status.PAUSED else 0
	if player.auto_restart and manager.store != null:
		var record: Variant = manager.store.peek_best(_zones.map_id, timer.track, timer.run.style_id, id)
		if record is GSTimerRecord:
			best = (record as GSTimerRecord).time
	_native.set_feed(_slots[at], feed)
	timer.attach_row(_native, _slots[at], player.sample, best, refresh)
