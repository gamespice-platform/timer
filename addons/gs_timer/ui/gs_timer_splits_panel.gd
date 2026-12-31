@tool
class_name GSTimerSplitsPanel
extends GSSimTimerSplitsNode

## A stage-splits sidebar for a staged map: one row per section, the delta against a comparison, the time, and a footer of sum of best and possible time save.
## Fed, not polled: the host calls [method set_reference] on change and [method show_run] once per frame. Give it a full-rect Control.

## What a section was compared with, for the colour of a finished row.
const _NONE := -1.0

## Gold: this run's section beat the player's best segment.
@export var gold_colour: Color = Color(1.0, 0.82, 0.25)
@export var ahead_colour: Color = Color(0.35, 0.9, 0.4)
@export var behind_colour: Color = Color(0.95, 0.4, 0.35)
@export var neutral_colour: Color = Color(0.92, 0.92, 0.92)

## Rows not yet reached, and the footer's labels.
@export var dim_colour: Color = Color(0.92, 0.92, 0.92, 0.62)

## The plate behind the block. Alpha 0 draws none. Translucent so a map shows through,
## and as dark as the clock block's: lighter, and the dim rows vanish against a bright sky.
@export var panel_colour: Color = Color(0.0, 0.0, 0.0, 0.45)
@export_range(0.0, 32.0, 1.0) var panel_radius: float = 5.0

## Subtle band behind the section being run.
@export var current_row_colour: Color = Color(1.0, 1.0, 1.0, 0.08)

@export_group("Layout")

## Width of the block at a UI scale of 1. About 220 px at 1080p.
@export_range(120.0, 480.0, 1.0) var panel_width: float = 220.0

## Font size at a UI scale of 1. Multiplied by the theme's base scale, so the block grows
## with the rest of the UI instead of staying a fixed size on a 4K screen.
@export_range(8, 32, 1) var font_size: int = 12

## Distance from the left edge of the rect.
@export_range(0.0, 128.0, 1.0) var margin_left: float = 8.0

## Padding inside the plate and between rows, at a UI scale of 1.
@export var padding: Vector2 = Vector2(8.0, 6.0)
@export_range(0.0, 16.0, 1.0) var row_spacing: float = 2.0

## The most section rows drawn, the pinned finish row included. A map with more sections
## shows a window of them that follows the current one.
@export_range(2, 40, 1) var max_rows: int = 8

@export_group("Footer")

## Each footer line can be hidden on its own.
@export var show_comparison: bool = true
@export var show_sum_of_best: bool = true
@export var show_possible_save: bool = true
@export var show_segment: bool = true

## Sections in the map (stage lines + 1), or 0 when the map has no stages.
var section_count: int = 0

## Label for the comparison total in the footer: "PB", "WR".
var comparison_name: String = "PB"

## The comparison's total time, or 0 when there is none.
var comparison_total: float = 0.0

## What is on screen. Written by [method show_run].
var run: GSTimerRun = null

# Per-section caches, index = section number (index 0 unused). Built in set_reference
# so show_run does array reads and no dictionary lookups, and so the panel never holds the
# caller's dictionaries.
var _cmp := PackedFloat64Array()
var _best := PackedFloat64Array()

# The reference in effect for the run on screen: a copy of _cmp/_best taken when that run started, so a refresh after filing does not compare a run with itself (see _take_snapshot).
var _snap_cmp := PackedFloat64Array()
var _snap_best := PackedFloat64Array()

# What each section row shows, rebuilt when the signature below changes.
var _delta_text := PackedStringArray()
var _time_text := PackedStringArray()
var _delta_col: Array[Color] = []
var _time_col: Array[Color] = []
var _footer_left := PackedStringArray()
var _footer_right := PackedStringArray()
var _footer_col: Array[Color] = []

var _current: int = 1
var _font: Font = null
var _plate: StyleBoxFlat = null

# The signature of the last rebuild.
var _sig_run: int = 0
var _sig_stage: int = -1
var _sig_status: int = -1
var _sig_live: int = -1
var _sig_splits: int = 0
var _sig_version: int = 0
var _version: int = 0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = get_theme_default_font()
	set_process(false)


## Sets what the panel compares against. Call when the map, the comparison or the records change, not every frame.
## [param stage_count] is the number of stage LINES (0 hides the panel); splits are cumulative by stage number; everything is copied, since a Dictionary is a reference.
func set_reference(
	stage_count: int,
	comparison_splits: Dictionary,
	comparison_total_time: float,
	best_sections: Dictionary,
	label: String = "PB"
) -> void:
	var lines := maxi(stage_count, 0)
	section_count = lines + 1 if lines > 0 else 0
	comparison_total = maxf(comparison_total_time, 0.0)
	comparison_name = label

	_cmp.resize(section_count + 1)
	_best.resize(section_count + 1)
	for k in range(section_count + 1):
		_cmp[k] = _NONE
		_best[k] = _NONE
	for k in range(1, section_count + 1):
		var split: Variant = _lookup(comparison_splits, k)
		if split != null and float(split) > 0.0 and k < section_count:
			_cmp[k] = float(split)
		var best: Variant = _lookup(best_sections, k)
		if best != null and float(best) > 0.0:
			_best[k] = float(best)
	if section_count > 0 and comparison_total > 0.0:
		_cmp[section_count] = comparison_total

	# Applies at once unless a run is under way or just finished; then the run keeps the
	# reference it started with.
	if run == null or run.status == GSTimerRun.Status.STOPPED or _snap_cmp.size() != _cmp.size():
		_take_snapshot()

	_delta_text.resize(section_count + 1)
	_time_text.resize(section_count + 1)
	_delta_col.resize(section_count + 1)
	_time_col.resize(section_count + 1)

	# Hidden rather than drawing nothing: a hidden Control costs no draw call and a host
	# that lays out beside it sees it gone.
	visible = section_count > 0
	_version += 1
	_refresh(true)


func current_section() -> int:
	return _current


## First section number of the scrolling window (1 when everything fits).
func window_start() -> int:
	var slots := _window_slots()
	if slots >= section_count - 1:
		return 1
	# One row of context above the current one, and never past the last windowed section.
	return clampi(_current - 1, 1, (section_count - 1) - slots + 1)


## How many section rows are drawn, the pinned finish row included. 0 when hidden.
func rows_shown() -> int:
	if section_count <= 0:
		return 0
	return mini(max_rows, section_count)


## The row's label: "Stage 3", or "Finish" for the last section.
func label_for(section: int) -> String:
	return "Finish" if section >= section_count else "Stage %d" % section


## The delta text and colour a row is showing, for tests and for a host that draws its own.
func row_delta(section: int) -> String:
	return _delta_text[section] if section >= 1 and section < _delta_text.size() else ""


func row_delta_colour(section: int) -> Color:
	return _delta_col[section] if section >= 1 and section < _delta_col.size() else dim_colour


func row_time(section: int) -> String:
	return _time_text[section] if section >= 1 and section < _time_text.size() else ""


func row_time_colour(section: int) -> Color:
	return _time_col[section] if section >= 1 and section < _time_col.size() else dim_colour


## The sum of the player's best sections, or -1 when any section has none: a sum with a
## hole in it is a time nobody could set, and presenting it as the ideal would be wrong.
func sum_of_best() -> float:
	if section_count <= 0:
		return _NONE
	var sum := 0.0
	for k in range(1, section_count + 1):
		if _best[k] <= 0.0:
			return _NONE
		sum += _best[k]
	return sum


## Comparison total minus the sum of best, or [code]NAN[/code] when either is unknown.
## Negative is possible against a record the player's segments already beat, and is shown
## as it is.
func possible_save() -> float:
	var sum := sum_of_best()
	if sum < 0.0 or comparison_total <= 0.0:
		return NAN
	return comparison_total - sum


## Footer lines currently drawn, as "label  value" strings.
func footer_lines() -> PackedStringArray:
	var out := PackedStringArray()
	for i in range(_footer_left.size()):
		out.append("%s  %s" % [_footer_left[i], _footer_right[i]])
	return out


## The block's size in pixels (0 x 0 when hidden); measured the way [method _draw] lays out.
func describe() -> Dictionary:
	return {
		"sections": section_count,
		"current": _current,
		"window_start": window_start() if section_count > 0 else 0,
		"rows": rows_shown(),
		"comparison": "%s %s" % [comparison_name, _fmt(comparison_total)],
		"sum_of_best": _fmt(sum_of_best()),
		"possible_save": _fmt(possible_save()),
		"block": "%.0f x %.0f" % [block_size().x, block_size().y],
	}




## Window slots for non-finish rows: max_rows minus the pinned finish.
func _window_slots() -> int:
	return clampi(max_rows - 1, 1, maxi(section_count - 1, 1))


func _take_snapshot() -> void:
	_snap_cmp = _cmp.duplicate()
	_snap_best = _best.duplicate()


var _seg_idx: int = -1


## A time, or a dash for none. Never 0:00.000 for a missing value.
func _fmt(seconds: float) -> String:
	if is_nan(seconds) or seconds <= 0.0:
		return "-"
	return GSTimerRun.format_time(seconds)


static func _lookup(data: Dictionary, k: int) -> Variant:
	if data.has(k):
		return data[k]
	if data.has(str(k)):
		return data[str(k)]
	return null
