@tool
class_name GSTimerHud
extends Control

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

## The theme type GameSpice UI and Menu put their HUD colours under.
const THEME_TYPE := &"GSHudPiece"

## The Console theme's values, for a tree no theme has been set on.
const ACCENT := Color(0.36, 0.78, 1.0)
const CHIP := Color(0.11, 0.125, 0.16, 0.96)

## Space between a chip's edge and its text.
const CHIP_PAD := Vector2(8.0, 2.0)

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


## The theme's default font, whatever the host set. Cached because
## get_theme_default_font walks the theme chain and this draws every frame.
func _fonts() -> bool:
	if _font == null:
		_font = get_theme_default_font()
	if _font != null and _bold == null:
		_bold = FontVariation.new()
		_bold.base_font = _font
		_bold.variation_embolden = 0.8
	return _font != null


func _theme_colour(key: StringName, fallback: Color) -> Color:
	if has_theme_color(key, THEME_TYPE):
		return get_theme_color(key, THEME_TYPE)
	return fallback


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


# Built as data first and drawn afterwards: the block has to be MEASURED before it can be placed, and the plate needs its size.
# Each entry is one row, an Array of [text, size, colour] fragments sharing a baseline, packed left to right with field_spacing.
# A fragment with a fourth element true is drawn in a chip of its own.


func _rows() -> Array:
	var rows: Array = []
	var small := detail_font_size()

	if notice != "":
		rows.append([[notice, small, neutral_colour]])

	if show_time:
		var clock: Array = []
		if show_practice and run != null and run.used_checkpoints:
			# Before the time, in the "behind" colour: a practised run is not a run
			# that counts, and the clock reading as one is how a player wastes the
			# best attempt of their evening believing it will be filed.
			clock.append(["PRACTICE", small, behind_colour, true])
		clock.append(
			[run.formatted_time() if run != null else "0:00.000", clock_size, _clock_colour()]
		)

		# The split rides ON the clock line rather than under it. It is the same
		# number in two forms and a player reads them together; two lines is two
		# glances for one fact.
		if show_split and run != null and run.is_running():
			var against := comparison_time()

			if against > 0.0:
				var delta := run.time() - against
				clock.append([
					GSTimerRun.format_time(delta, true),
					small,
					ahead_colour if delta < 0.0 else behind_colour,
					true
				])

		rows.append(clock)

	var details: Array = []

	if show_speed:
		details.append(["%.0f u/s" % (speed * 100.0), small, neutral_colour])

	if show_stage and stage_count > 0:
		details.append(_stage_fragment(small))

	if show_track and run != null:
		var label := GSTimerTrack.name_of(run.track)

		if style_name != "":
			label += " · " + style_name

		details.append([label, small, detail_colour])

	if show_stats and not stats.is_empty():
		details.append([_stats_line(), small, detail_colour])

	for field: Array in details:
		field.append(true)

	if compact:
		if not details.is_empty():
			rows.append(details)
	else:
		for field: Array in details:
			rows.append([field])

	var standing := _standing_fragments(small)
	if not standing.is_empty():
		for field: Array in standing:
			field.append(true)
		rows.append(standing)

	return rows


## The standing line, as fragments. Empty when there is nothing to stand on.
func _standing_fragments(small: int) -> Array:
	if not show_standing:
		return []
	var out: Array = []
	if world_record > 0.0:
		out.append(["WR " + GSTimerRun.format_time(world_record), small, detail_colour])
	if personal_best > 0.0:
		out.append(["PB " + GSTimerRun.format_time(personal_best), small, detail_colour])
	if rank > 0 and rank_total > 0:
		out.append(["#%d / %d" % [rank, rank_total], small, ahead_colour if rank == 1 else detail_colour])
	return out


## The stage field: how far through a staged map the run is, and the gap there.
## Coloured against the comparison's split: it is the only feedback between start and finish.
func _stage_fragment(small: int) -> Array:
	var reached := run.stage if run != null else 0
	var text := "Stage %d / %d" % [reached, stage_count]

	if run == null or reached <= 0:
		return [text, small, detail_colour]

	var against := float(stage_comparison.get(reached, stage_comparison.get(str(reached), 0.0)))
	var split := run.split_time(reached)

	if against <= 0.0 or split < 0.0:
		return [text, small, detail_colour]

	var delta := split - against

	return [
		"%s  %s" % [text, GSTimerRun.format_time(delta, true)],
		small,
		ahead_colour if delta < 0.0 else behind_colour,
	]


func _draw() -> void:
	if not _fonts():
		return

	var rows := _rows()

	if rows.is_empty():
		return

	var sizes := _row_sizes(rows)
	var plate := _plate_size(sizes)
	var origin := _plate_origin(plate)
	var block := plate - padding * 2.0

	if panel_colour.a > 0.0:
		_draw_card(Rect2(origin, plate))

	_draw_rows(rows, sizes, block, origin + padding)


func _is_chip(fragment: Array[Variant]) -> bool:
	return fragment.size() > 3 and bool(fragment[3])


func _face(fragment: Array[Variant]) -> Font:
	return _bold if int(fragment[1]) >= clock_size else _font


## A fragment's box: its text, plus the chip round it when it has one.
func _fragment_size(fragment: Array[Variant]) -> Vector2:
	var fsize := int(fragment[1])
	var face := _face(fragment)
	var out := Vector2(
		face.get_string_size(String(fragment[0]), HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x,
		face.get_ascent(fsize) + face.get_descent(fsize)
	)
	return out + CHIP_PAD * 2.0 if _is_chip(fragment) else out


# Ascent and descent rather than the string's height, so rows with a 30px clock and rows
# of 15px text share one baseline rule and the block does not jump as a notice comes and goes.
func _row_sizes(rows: Array[Variant]) -> PackedVector2Array:
	var out := PackedVector2Array()

	for row: Array in rows:
		var w := field_spacing * float(maxi(row.size() - 1, 0))
		var h := 0.0

		for fragment: Array in row:
			var at := _fragment_size(fragment)
			w += at.x
			h = maxf(h, at.y)

		out.append(Vector2(w, h))

	return out


func _plate_size(sizes: PackedVector2Array) -> Vector2:
	var block := Vector2(0.0, line_spacing * float(maxi(sizes.size() - 1, 0)))

	for row: Vector2 in sizes:
		block.x = maxf(block.x, row.x)
		block.y += row.y

	return block + padding * 2.0


func _draw_rows(rows: Array[Variant], sizes: PackedVector2Array, block: Vector2, at: Vector2) -> void:
	var y := at.y
	var edge := _theme_colour(&"keycap_edge", Color(ACCENT, 0.5))
	var fill := _theme_colour(&"keycap", CHIP)

	for i in range(rows.size()):
		var row: Array[Variant] = rows[i]
		var x := at.x

		# Centred rows under a centred corner, so a block whose widest row is the
		# details does not hang the clock off the left edge.
		if corner == Placement.TOP_CENTRE or corner == Placement.BOTTOM_CENTRE:
			x += (block.x - sizes[i].x) * 0.5
		elif corner == Placement.TOP_RIGHT or corner == Placement.BOTTOM_RIGHT:
			x += block.x - sizes[i].x

		for fragment: Array in row:
			var fsize := int(fragment[1])
			var face := _face(fragment)
			var box := _fragment_size(fragment)
			var text_at := Vector2(x, y + sizes[i].y - face.get_descent(fsize))

			if _is_chip(fragment):
				var rect := Rect2(Vector2(x, y + (sizes[i].y - box.y) * 0.5), box)
				_chip = _box(_chip, rect, 6.0, fill, Color(edge, edge.a * 0.6), 1)
				text_at = rect.position + Vector2(CHIP_PAD.x, CHIP_PAD.y + face.get_ascent(fsize))

			draw_string(
				face, text_at, String(fragment[0]),
				HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(fragment[2])
			)

			x += box.x + field_spacing

		y += sizes[i].y + line_spacing


## The card, its hairline edge and a short accent line along the top.
func _draw_card(rect: Rect2) -> void:
	var edge := _theme_colour(&"plate_edge", Color(ACCENT, 0.3))
	_plate = _box(_plate, rect, panel_radius, panel_colour, edge, 1 if edge.a > 0.0 else 0)

	var accent := _theme_colour(&"accent", ACCENT)
	var width := minf(rect.size.x * 0.35, 96.0)
	var line := Rect2(rect.position + Vector2((rect.size.x - width) * 0.5, 0.0), Vector2(width, 3.0))
	_accent_line = _box(_accent_line, line, 1.5, accent, accent, 0)


## Where the plate's top-left goes, given how big it turned out to be.
func _plate_origin(plate: Vector2) -> Vector2:
	var rect := Vector2(size.x, size.y)
	var out := Vector2(margin.x, margin.y)

	match corner:
		Placement.TOP_CENTRE, Placement.BOTTOM_CENTRE:
			out.x = (rect.x - plate.x) * 0.5
		Placement.TOP_RIGHT, Placement.BOTTOM_RIGHT:
			out.x = rect.x - plate.x - margin.x
		_:
			pass

	match corner:
		Placement.BOTTOM_LEFT, Placement.BOTTOM_CENTRE, Placement.BOTTOM_RIGHT:
			out.y = rect.y - plate.y - margin.y
		_:
			pass

	return out


## A rounded rectangle with an edge, composited ONCE, on a cached box.
## Not a rect plus four circles: overlapping translucent shapes blend twice and left dark dots at the corners.
func _box(
	cached: StyleBoxFlat, rect: Rect2, radius: float, colour: Color, edge: Color, width: int
) -> StyleBoxFlat:
	var box := cached if cached != null else StyleBoxFlat.new()

	if box.bg_color != colour:
		box.bg_color = colour
	if box.border_color != edge:
		box.border_color = edge
	if box.border_width_left != width:
		box.set_border_width_all(width)

	var r := int(round(minf(radius, minf(rect.size.x, rect.size.y) * 0.5)))

	if box.corner_radius_top_left != r:
		box.set_corner_radius_all(r)

	# Drawn here and now: the canvas item keeps the values, so one box serves every chip.
	draw_style_box(box, rect)
	return box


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


func _clock_colour() -> Color:
	if run == null:
		return neutral_colour

	match run.status:
		GSTimerRun.Status.FINISHED:
			return ahead_colour
		GSTimerRun.Status.PAUSED:
			return behind_colour
		_:
			return neutral_colour


## The block's size in pixels, for a host laying something out beside it and for a test.
## Measured as [method _draw] measures it; 0 x 0 when nothing is on screen. A suite asserting a SIZE is what catches 0 x 0 Controls.
func block_size() -> Vector2:
	if not _fonts():
		return Vector2.ZERO

	var rows := _rows()

	if rows.is_empty():
		return Vector2.ZERO

	return _plate_size(_row_sizes(rows))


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
