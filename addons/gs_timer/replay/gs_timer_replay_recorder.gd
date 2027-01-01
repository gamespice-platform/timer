class_name GSTimerReplayRecorder
extends RefCounted

## Records a run into a [GSTimerReplay], one frame per simulated tick, with a bounded cost.
## Affordable only because of a hard frame cap and [method discard] on every run that beat nothing.

const CHANNEL := "timer.replay"

## Longest run that can be recorded, in seconds; recording stops beyond it.
## Twenty minutes bounds memory: at 128 Hz that is 154,000 frames, about 900 KB packed.
const MAX_SECONDS := 1200.0

## The ceiling in force. [member GSTimerConfig.max_replay_seconds] lands here
## through the manager; the constant is only the default. It was the only value
## for a while, and the config's knob was documented and read by nothing.
var max_seconds: float = MAX_SECONDS:
	set(value):
		max_seconds = value
		_send_limits()

var replay: GSTimerReplay = null

## Whether frames are being taken.
var recording: bool = false:
	set(value):
		recording = value
		_feed.set_recording(value)

## Frames dropped because the cap was reached. Non-zero means a truncated replay.
var overflowed: int = 0:
	get:
		return _feed.overflowed()

## Seconds kept from BEFORE the timer started: the run-up in the start zone, so a ghost or a
## bot following the replay starts at the player's speed rather than at zero. 0 for none.
var pre_roll_seconds: float = 2.0:
	set(value):
		pre_roll_seconds = value
		_send_limits()

## Seconds kept AFTER the finish, so a ghost does not stop dead on the line. 0 for none.
var post_roll_seconds: float = 1.0

## A move further than this in one tick is a teleport, not motion, in metres. Far above any
## legitimate speed at a server tick rate (4 m a tick is 512 m/s at 128 Hz, 256 at 64), and
## the game can always say so itself with [constant GSTimerReplay.FLAG_TELEPORT].
var teleport_distance: float = 4.0:
	set(value):
		teleport_distance = value
		_send_limits()

## Set when a run-out has ended, until [method take_trail_done] takes it.
var _trail_done: bool = false

## What gs-sim answers a frame with.
const FED_TRAIL_DONE := 1
const FED_OVERFLOWED := 2

## The run-up, the frames and the run-out, in gs-sim.
var _feed: GSSimRunFeed = GSSimRunFeed.new()


func _init() -> void:
	_send_limits()


## Takes note of what gs-sim answered a frame with.
func note_fed(told: int) -> void:
	if told & FED_TRAIL_DONE:
		_trail_done = true
	if told & FED_OVERFLOWED:
		_warn_full()


func _send_limits() -> void:
	var rate := maxi(_rate(), 1)
	_feed.limits(
		teleport_distance, int(maxf(pre_roll_seconds, 0.0) * float(rate)),
		int(maxf(max_seconds, 0.1) * float(rate)))


func _warn_full() -> void:
	GSLog.warn(CHANNEL, "replay reached its frame cap; the rest is not recorded", describe())


## Starts a new recording, discarding anything in progress.
# hot-script: rules runs on a zone or record event, for the zone editor, or for an overridden run. Per-tick work here: WRITE IT IN RUST.
func begin(
	map_id: StringName,
	track: int,
	style_id: StringName,
	player_name: String,
	tick_rate: int
) -> void:
	# A new run ends the last one's run-out: its replay is written now, shorter.
	end_trail()
	replay = GSTimerReplay.new()
	replay.map_id = map_id
	replay.track = track
	replay.style_id = style_id
	replay.player_name = player_name
	replay.tick_rate = maxi(tick_rate, 1)
	replay.recorded_at = int(Time.get_unix_time_from_system())

	# The run-up, so the run starts at the speed the player had when the timer did.
	_send_limits()
	replay.record_to(_feed.begin())
	replay.start_frame = replay.frame_count()

	recording = true


## Takes one frame. Call once per simulated tick while a run is in progress.
# hot-script: rules runs on a zone or record event, for the zone editor, or for an overridden run. Per-tick work here: WRITE IT IN RUST.
func capture(
	position: Vector3,
	yaw: float,
	pitch: float,
	flags: int = 0,
	buttons: int = 0
) -> void:
	if not recording or replay == null:
		return

	note_fed(_feed.capture(position, yaw, pitch, flags, buttons))


## Every tick, whether or not a run is going: a run takes the frame, a finished replay takes
## its run-out, and otherwise the frame goes into the rolling run-up. A move further than
## [member teleport_distance] since the last tick is marked as a teleport.
func feed(position: Vector3, yaw: float, pitch: float, flags: int = 0, buttons: int = 0) -> void:
	note_fed(_feed.feed(position, yaw, pitch, flags, buttons))


## Whether a finished replay has just taken the last of its run-out. True once, then false:
## the manager writes the replay to disk at that moment, so the file has the run-out too.
func take_trail_done() -> bool:
	var done := _trail_done
	_trail_done = false
	return done


## Whether a finished replay is still taking its run-out.
func is_trailing() -> bool:
	return _feed.is_trailing()


## Stops the run-out where it is: a new run, a player leaving, a map change.
func end_trail() -> void:
	if _feed.is_trailing():
		_feed.end_trail()
		_trail_done = true


## The tick rate for the run-up's cap, before any replay exists to say it.
var tick_rate: int = 128:
	set(value):
		tick_rate = value
		_send_limits()


func _rate() -> int:
	return replay.tick_rate if replay != null else tick_rate


## Finishes and hands back the replay. Null if nothing was recorded.
## [param time] is the run's own time, not frames over rate: the two differ by the sub-tick offsets.
func finish(time: float) -> GSTimerReplay:
	recording = false

	if replay == null or replay.frame_count() == 0:
		return null

	replay.time = time
	replay.end_frame = replay.frame_count() - 1

	var out := replay
	replay = null

	# The run-out: the same replay object keeps taking frames for post_roll_seconds.
	_feed.finish(int(maxf(post_roll_seconds, 0.0) * float(out.tick_rate)))
	_send_limits()

	return out


## Throws away the recording. For every run that did not beat anything.
func discard() -> void:
	recording = false
	replay = null
	_feed.discard()
	_send_limits()


func frame_count() -> int:
	return replay.frame_count() if replay != null else 0


func describe() -> Dictionary:
	return {
		"recording": recording,
		"map": String(replay.map_id) if replay != null else "",
		"frames": frame_count(),
		"overflowed": overflowed,
	}
