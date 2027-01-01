class_name GSTimerReplayPlayer
extends RefCounted

## Plays a [GSTimerReplay] back: seek, scrub, and sample smoothly between frames.
## Sampled at a time, not stepped per rendered frame; yaw is interpolated the short way round.

## The replay being played. Null until [method load_replay].
var replay: GSTimerReplay = null

## Where playback is, in seconds.
var time: float = 0.0

## Playback rate. 0.5 is half speed; negative runs backwards.
var speed: float = 1.0

var playing: bool = false

## Whether playback restarts at the end rather than stopping.
var looping: bool = true

## The frames and the playback arithmetic, gs-sim's `GSSimGhost`.
var _ghost: Object = GSNativeHooks.make(&"GSSimGhost", "ghosts do not play")


func load_replay(p_replay: GSTimerReplay) -> GSResult:
	if p_replay == null or p_replay.frames.is_empty():
		return GSResult.fail(
			GSError.CODE_INVALID, "That replay has no frames."
		)

	replay = p_replay
	time = 0.0
	playing = false

	return GSResult.success(null)


func duration() -> float:
	return replay.duration() if replay != null else 0.0


func play() -> void:
	playing = replay != null


func pause() -> void:
	playing = false


func seek(seconds: float) -> void:
	time = clampf(seconds, 0.0, duration())


## Advances playback. [param delta] is a frame time, not a tick.
## The one place that takes a frame delta: playback is presentation, not simulation.
## A ghost on a course is not stepped here: gs-sim moves it on, samples it and rewinds it itself
## (`GSSimCourseTick.walk`), and asks a class that overrides one of these methods.
func advance(delta: float) -> void:
	if not playing or replay == null or _ghost == null:
		return

	var moved: PackedFloat64Array = _ghost.advance(time, delta * speed, duration(), looping)  # perf-lint: allow dynamic_call one call a ghost a frame
	time = moved[0]
	playing = moved[1] > 0.0


## The pose at the current time, interpolated between frames.
## Null when nothing is loaded, so a caller checks once.
func sample() -> GSTimerReplay.Frame:
	return sample_at(time)


func sample_at(seconds: float) -> GSTimerReplay.Frame:
	if replay == null or _ghost == null:
		return null

	var out := GSTimerReplay.Frame.new()
	var found: bool = _ghost.sample(replay, replay.tick_rate, seconds, out)  # perf-lint: allow dynamic_call one call a ghost a frame
	return out if found else null


## How fast the replayed player was going at [param seconds], in m/s, from the frames on
## either side, and never across a teleport (0 on the tick of one): a ghost's speed readout
## derived across a 30 m teleport read thousands of metres a second.
func speed_at(seconds: float) -> float:
	if replay == null or replay.frames.size() < 2:
		return 0.0
	var index := clampi(int(floor(seconds * float(replay.tick_rate))), 0, replay.frames.size() - 2)
	var a := replay.frames[index]
	var b := replay.frames[index + 1]
	if b.flags & GSTimerReplay.FLAG_TELEPORT:
		return 0.0
	return a.position.distance_to(b.position) * float(replay.tick_rate)


## The frame index at the current time. For a scrub bar.
func frame_index() -> int:
	if replay == null:
		return 0

	return clampi(
		int(time * float(replay.tick_rate)), 0, maxi(replay.frames.size() - 1, 0)
	)


## How far through, 0..1. For a progress bar.
func progress() -> float:
	var total := duration()
	return clampf(time / total, 0.0, 1.0) if total > 0.0 else 0.0


func describe() -> Dictionary:
	return {
		"loaded": replay != null,
		"playing": playing,
		"time": "%.2f / %.2f s" % [time, duration()],
		"speed": "x%.2f" % speed,
		"frame": frame_index(),
	}
