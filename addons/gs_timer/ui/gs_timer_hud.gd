@tool
class_name GSTimerHud
extends GSSimTimerHudNode

## The timer's own HUD: the clock, the split against a comparison, the speedometer, the stage and the strafe statistics, as a compact card with one chip per field.
## No art; fed by [method show_run] once per frame. The card's edge, accent and chips come from the theme this Control inherits (type [code]GSHudPiece[/code],
## which GameSpice UI and Menu themes fill), read by name so neither addon is a dependency; without one it draws in the Console theme's dark and blue. Give it a full-rect Control: the block is placed in [member corner] inside the rect.

## What the clock shows.
enum Comparison {
	## Nothing. Just the running time.
	NONE,
	## The player's own best on this map, track and style.
	PERSONAL_BEST,
	## The board's record.
	WORLD_RECORD,
}

## Where in this Control's rect the block sits.
## Not named [code]Corner[/code]: that shadows a Godot global enum and every assignment becomes a misleading parse error.
enum Placement {
	TOP_LEFT,
	TOP_CENTRE,
	TOP_RIGHT,
	BOTTOM_LEFT,
	BOTTOM_CENTRE,
	BOTTOM_RIGHT,
}

@export_group("Content")

## Which lines are drawn. A server that only wants a clock turns the rest off.
@export var show_time: bool = true
@export var show_speed: bool = true
@export var show_split: bool = true
@export var show_stats: bool = true
@export var show_track: bool = true

## Whether the stage line is drawn on a map that has stages, as [code]Stage 2 / 5[/code]. A map without stages draws nothing regardless.
@export var show_stage: bool = true

## The standing line: the record, the player's best, and their place on the board.
## Drawn only with something to say — a map nobody has finished shows no "WR —".
@export var show_standing: bool = true

## Marks a run that used a practice checkpoint, on the clock itself. The one thing a
## player must not misread is whether the time they are watching can be filed.
@export var show_practice: bool = true

## Which comparison the split line is against.
@export var comparison: Comparison = Comparison.PERSONAL_BEST

@export_group("Layout")

## Where the block sits in this Control's rect. Bottom centre by default, under the crosshair, where this genre puts its clock.
## A top-left HUD competes with the scoreboard, chat and kill feed of the host game.
@export var corner: Placement = Placement.BOTTOM_CENTRE

## How far the block is kept from the edge of the rect, in pixels.
@export var margin: Vector2 = Vector2(24.0, 24.0)

## Space between the panel's edge and the text inside it.
@export var padding: Vector2 = Vector2(14.0, 8.0)

## Gap between lines. Small on purpose: the block is one thing to glance at.
@export_range(0.0, 32.0, 1.0) var line_spacing: float = 4.0

## Gap between the fields packed onto one detail line.
@export_range(0.0, 64.0, 1.0) var field_spacing: float = 6.0

## Whether the track, style, stage and statistics share one line.
## On by default, and most of why this reads as an overlay: four short fields as four lines are a paragraph.
@export var compact: bool = true

@export_group("Appearance")

## Colour for a split that is ahead of the comparison.
@export var ahead_colour: Color = Color(0.4, 0.88, 0.55)

## Colour for a split that is behind it.
@export var behind_colour: Color = Color(0.96, 0.45, 0.42)

@export var neutral_colour: Color = Color(0.93, 0.95, 0.98)

## The detail line's colour. Dimmer than the clock, because it is reference rather
## than the thing being watched.
@export var detail_colour: Color = Color(0.64, 0.69, 0.77)

## The card drawn behind the block. Alpha 0 draws none, and no accent line with it.
## Not art: bare text over a mostly-sky map is unreadable, and a translucent plate is the cheapest fix; a host with its own panel sets alpha to zero.
@export var panel_colour: Color = Color(0.055, 0.062, 0.078, 0.8)

@export_range(0.0, 32.0, 1.0) var panel_radius: float = 12.0

## Font size for the clock. The rest scale from it.
@export_range(8, 128, 1) var clock_size: int = 30

## Font size for everything that is not the clock. 0 derives it from [member
## clock_size], which is what keeps one exported number in charge of the whole block.
@export_range(0, 64, 1) var detail_size: int = 0

## What is currently on screen. Written by [method show_run].
var run: GSTimerRun = null
var speed: float = 0.0
var personal_best: float = 0.0
var world_record: float = 0.0
var stats: Dictionary = {}
var style_name: String = ""

## How many stages the track being run has, or 0 for a map without stages. Set by the host from [method GSTimerZoneSet.stage_count].
## A split with no denominator does not say how much of the map is left.
var stage_count: int = 0

## The comparison's split at each stage, by stage number, as [method GSTimerRecord.splits] stores them; set from the same record as [member personal_best].
## It lets the stage line show the gap at the last stage reached.
var stage_comparison: Dictionary = {}

## A message shown instead of the clock ("finished", "not ranked", a refusal).
## Cleared by the next [method show_run] that passes an empty one.
var notice: String = ""

## The player's place on this board, and how many are on it. 0 = not ranked here.
var rank: int = 0
var rank_total: int = 0

## Cached theme face.
var _font: Font = null
## The clock's face: the theme's font, emboldened.
var _bold: FontVariation = null

## The card, the chips and the accent line, built once and recoloured: `_draw` runs every
## frame and a StyleBoxFlat per frame is a resource allocation per frame.
var _plate: StyleBoxFlat = null
var _chip: StyleBoxFlat = null
var _accent_line: StyleBoxFlat = null


func _ready() -> void:
	set_process(false)


func _notification(what: int) -> void:
	# A theme changed in the menu: the cached faces are the old theme's.
	if what == NOTIFICATION_THEME_CHANGED:
		_font = null
		_bold = null
		queue_redraw()


## Puts a run on screen. Call once per frame with whatever should be shown.
func show_run(
	p_run: GSTimerRun,
	p_speed: float = 0.0,
	p_stats: Dictionary = {}
) -> void:
	run = p_run
	speed = p_speed
	stats = p_stats
	queue_redraw()


## Sets the comparison times. Call when they change, not every frame.
func set_comparisons(p_personal_best: float, p_world_record: float) -> void:
	personal_best = p_personal_best
	world_record = p_world_record
	queue_redraw()


## Sets what the stage line compares and counts against. Call when the map or the
## comparison record changes, not every frame.
func set_stage_reference(p_stage_count: int, p_splits: Dictionary = {}) -> void:
	stage_count = maxi(p_stage_count, 0)
	# Copied, not adopted: a Dictionary is a reference, so sharing a record's splits would make the HUD and the record one object.
	stage_comparison = p_splits.duplicate(true)
	queue_redraw()


## Sets the player's place on the board. Call when it changes — after a finish — not
## every frame.
func set_standing(p_rank: int, p_total: int) -> void:
	rank = maxi(p_rank, 0)
	rank_total = maxi(p_total, 0)
	queue_redraw()


func set_notice(text: String) -> void:
	notice = text
	queue_redraw()


## The time the split is measured against, or 0 for none.
func comparison_time() -> float:
	match comparison:
		Comparison.PERSONAL_BEST:
			return personal_best
		Comparison.WORLD_RECORD:
			return world_record
		_:
			return 0.0


## The font size everything that is not the clock is drawn at.
func detail_font_size() -> int:
	if detail_size > 0:
		return detail_size
	return maxi(int(round(float(clock_size) * 0.52)), 9)


## Speed shown in the genre's units per second, not metres: [code]speed * 100[/code]. A game whose scale differs overrides this.
## Bhop and surf players know what 3500 means and not what 35 m/s means.
func _stats_line() -> String:
	var parts := PackedStringArray()

	if stats.has("jumps"):
		parts.append("%d jumps" % int(stats["jumps"]))

	if stats.has("strafes"):
		parts.append("%d strafes" % int(stats["strafes"]))

	if stats.has("sync"):
		parts.append("%.0f%% sync" % (float(stats["sync"]) * 100.0))

	return "  ".join(parts)


func describe() -> Dictionary:
	return {
		"run": str(run) if run != null else "-",
		"speed": "%.1f m/s" % speed,
		"comparison": Comparison.keys()[comparison],
		"corner": Placement.keys()[corner],
		"block": "%.0f x %.0f" % [block_size().x, block_size().y],
		"stages": stage_count,
		"pb": GSTimerRun.format_time(personal_best),
		"wr": GSTimerRun.format_time(world_record),
	}
