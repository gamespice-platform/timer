class_name GSTimerState
extends RefCounted
## What [GSTimer] counts from tick to tick, and the way into gs-sim and back for it.
##
## While [GSTimerBook] has a timer, the counts live in a gs-sim row. Reading them here reads the row; changing
## anything here calls [method take_back] first, so a caller never needs to know which side holds them.

var zones: GSTimerZoneSet = null:
	set(value):
		take_back()
		zones = value
var index: GSTimerZoneIndex = null:
	set(value):
		take_back()
		index = value

## Ticks per second. Must match the host's simulation rate.
var tick_rate: int = 128:
	set(value):
		take_back()
		tick_rate = value

## The ranking rules for the style in force. Null means everything is allowed.
var style: GSTimerStyle = null:
	set(value):
		take_back()
		style = value

## The current attempt. Never null; a stopped one is a run with STOPPED status.
var run: GSTimerRun = null:
	set(value):
		take_back()
		run = value

## Which track the player is attempting. Changing it stops a run in progress.
var track: int = GSTimerTrack.MAIN:
	set(value):
		take_back()
		track = value

## Metres moved in one tick that count as an unexplained teleport, stopping a run in progress. 0 = off.
## Off by default: a host moves players for reasons this timer cannot see. Asked-for teleports are expected for two ticks; see [method expect_teleport].
var teleport_stop_distance: float = 0.0:
	set(value):
		take_back()
		teleport_stop_distance = value

## Zones the player was inside on the previous tick, by id.
var _inside: Dictionary[int, GSTimerZone] = {}

## Ticks the run has been paused for, checked against the style's limit.
var _pause_ticks: int = 0

## Whether the player was inside the start zone last tick.
## The run begins when they LEAVE it, which needs the previous tick's answer.
var _was_in_start: bool = false

## Consecutive grounded ticks, and how long the last grounded stretch was when they left the ground.
## The start rule asks the second: a player who jumped out was not grounded on that tick.
var _ground_ticks: int = 0
var _last_ground_streak: int = 0

## Ticks during which a teleport is expected rather than suspicious.
var _expect_teleport_ticks: int = 0

## Ticks this timer has been advanced by.
var ticks_processed: int = 0:
	get:
		return ticks_processed if _book == null else _book.counts(_book_slot)[6]

## The gs-sim book ticking this timer and its row there, or null while this script does. See [GSTimerBook].
var _book: RefCounted = null
var _book_slot: int = -1
var _book_from: int = 0
var _book_sample: GSTimerSample = null


func tick_interval() -> float:
	return 1.0 / float(tick_rate)


## Hands the counting to a gs-sim row, from this tick's state on. [GSTimerBook] decides whether this timer may.
func attach_row(book: RefCounted, slot: int, sample: GSTimerSample, best: float, refresh: int) -> void:
	take_back()
	var pause_limit := style.maximum_pause if style != null else 0.0
	var attached: bool = book.attach(
		slot,
		PackedInt64Array([
			run.status, track, run.ticks, run.paused_ticks, _pause_ticks, _ground_ticks, _last_ground_streak,
			_expect_teleport_ticks, int(_was_in_start), ticks_processed, refresh]),
		PackedFloat64Array([
			run.max_speed, run._speed_sum, pause_limit, teleport_stop_distance, tick_interval(), run.tick_interval,
			run.time_scale, run.end_offset - run.start_offset, best]),
		PackedInt64Array(_inside.keys()), PackedInt64Array(run.splits.keys()),
		PackedInt64Array(run.validated.keys()), sample.previous_position)
	if not attached:
		return
	_book_from = ticks_processed
	_book = book
	_book_slot = slot
	_book_sample = sample
	run.count_in(book, slot)


## Brings everything back from gs-sim, the last sample too. Called by whatever changes this timer from script.
## [param ticking] when the sample already holds the tick about to run: then only where it came from is filled in.
func take_back(ticking: bool = false) -> void:
	if _book == null:
		return
	var book := _book
	_book = null
	run.release()
	var counts: PackedInt64Array = book.counts(_book_slot)
	book.detach(_book_slot)
	_pause_ticks = counts[2]
	_ground_ticks = counts[3]
	_last_ground_streak = counts[4]
	_expect_teleport_ticks = counts[5]
	ticks_processed = counts[6]
	if counts[6] == _book_from:
		return
	var motion: PackedVector3Array = book.motion(_book_slot)
	_book_sample.previous_position = motion[0]
	if ticking:
		return
	_book_sample.position = motion[0]
	_book_sample.velocity = motion[1]
	_book_sample.grounded = counts[7] != 0
	_book_sample.alive = counts[8] != 0
	_book_sample.buttons = counts[9]
