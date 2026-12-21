class_name GSTimerZoneMenu
extends CanvasLayer

## The zone editor's own panel, for a game with no map editor to host the zone kinds: the zone list, the selected zone's
## (or the next zone's) properties and the verbs, over a [GSTimerZoneTool].
##
## Two input modes. Aiming (mouse captured): keys and clicks edit what the crosshair is on. Tab frees the cursor for the
## list and the fields.

signal close_requested

const THEME_SCRIPT := "res://addons/gs_ui/core/gs_ui_theme.gd"
const HINTS := "E/click place   RMB/G select   M move   V resize   X destination   B shape
F kind   T track   [ ] number   wheel height   arrows nudge (Shift grow)
Del delete   Backspace undo   Y redo   Enter save   Tab cursor   Esc cancel   Z close"
const WIDTH := 380.0

var tool: GSTimerZoneTool = null
var theme_override: Theme = null

var _root: Control = null
var _mode_line: Label = null
var _status: Label = null
var _problems: Label = null
var _list: ItemList = null
var _fields: GridContainer = null
var _shown_parameters: String = ""
var _ids: PackedInt32Array = PackedInt32Array()
var _cursor: bool = false
var _mouse_before: Input.MouseMode = Input.MOUSE_MODE_CAPTURED


func _ready() -> void:
	layer = 20
	_root = PanelContainer.new()
	_root.theme = theme_override if theme_override != null else console_theme()
	_root.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	_root.offset_left = 16.0
	_root.offset_top = 96.0
	_root.offset_bottom = -96.0
	_root.custom_minimum_size.x = WIDTH
	add_child(_root)
	var column := VBoxContainer.new()
	_root.add_child(column)
	_mode_line = _label(column, "Zone editor")
	var buttons := HFlowContainer.new()
	column.add_child(buttons)
	for entry: Array in [
		["Place", func() -> void: tool.primary()], ["Move", func() -> void: tool.begin_move()],
		["Resize", func() -> void: tool.begin_resize()], ["Delete", func() -> void: tool.delete_selected()],
		["New", func() -> void: tool.select(0)], ["Undo", func() -> void: tool.undo()],
		["Redo", func() -> void: tool.redo()], ["Revert", func() -> void: tool.revert()],
		["Save", func() -> void: tool.save()], ["Close", func() -> void: close_requested.emit()],
	]:
		var button := Button.new()
		button.text = entry[0]
		button.focus_mode = Control.FOCUS_NONE
		if entry[0] == "Save":
			button.theme_type_variation = &"GSPrimary"
		button.pressed.connect(entry[1])
		buttons.add_child(button)
	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(func(index: int) -> void: tool.select(_ids[index]))
	column.add_child(_list)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	_fields = GridContainer.new()
	_fields.columns = 2
	_fields.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_fields)
	_problems = _label(column, "")
	_status = _label(column, "")
	_label(column, HINTS).add_theme_font_size_override(&"font_size", 12)
	visible = false


static func console_theme() -> Theme:
	if not ResourceLoader.exists(THEME_SCRIPT):
		return null
	var made: Object = (load(THEME_SCRIPT) as Script).call("console")
	return made.call("build") as Theme if made != null else null


func open() -> void:
	_mouse_before = Input.mouse_mode
	_cursor = false
	visible = true
	_shown_parameters = ""
	refresh()


func close() -> void:
	if _cursor:
		Input.mouse_mode = _mouse_before
		_cursor = false
	visible = false


func show_message(text: String, ok: bool) -> void:
	if _status == null:
		return
	_status.text = text
	_status.modulate = Color.WHITE if ok else Color(1.0, 0.55, 0.5)


func refresh() -> void:
	if not visible or tool == null:
		return
	var chosen := tool.selected()
	var names: Array[String] = ["draw the first corner", "click the opposite corner", "click to drop", "click to set the corner"]
	_mode_line.text = "ZONE EDITOR  |  %s %s  |  %s" % [
		"zone #%d" % chosen.id if chosen != null else "new " + GSTimerZoneTool.kind_label(tool.kind),
		GSTimerTrack.short_name_of(chosen.track if chosen != null else tool.track), names[tool.mode]]
	var rows := tool.items()
	_list.clear()
	_ids.clear()
	for row in rows:
		var index := _list.add_item(row["label"])
		_ids.append(row["id"])
		if row["id"] == tool.selected_id:
			_list.select(index)
	var set_ := tool.zones()
	_problems.text = "\n".join(set_.problems()) if set_ != null else "Waiting for the server's zones."
	_build_fields()


## Rebuilt only when a value changed, so a field being typed into is left alone.
func _build_fields() -> void:
	var parameters := tool.parameters()
	var key := str(tool.selected_id) + str(parameters)
	if key == _shown_parameters:
		return
	_shown_parameters = key
	for child in _fields.get_children():
		_fields.remove_child(child)
		child.queue_free()
	for parameter in parameters:
		var name_: StringName = parameter["key"]
		var label := _label(_fields, "" if parameter["type"] == "action" else str(parameter["label"]))
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_fields.add_child(_field(name_, parameter))


func _field(key: StringName, parameter: Dictionary) -> Control:
	var value: Variant = parameter["value"]
	match parameter["type"]:
		"enum":
			var choice := OptionButton.new()
			for option: String in parameter["options"]:
				choice.add_item(option)
			choice.selected = value
			choice.item_selected.connect(func(i: int) -> void: tool.set_param(key, i))
			return choice
		"int", "float":
			var spin := SpinBox.new()
			spin.min_value = -1000000.0
			spin.max_value = 1000000.0
			spin.step = 1.0 if parameter["type"] == "int" else 0.01
			spin.value = value
			spin.value_changed.connect(func(v: float) -> void: tool.set_param(key, v))
			return spin
		"action":
			var button := Button.new()
			button.text = parameter["label"]
			button.focus_mode = Control.FOCUS_NONE
			button.pressed.connect(func() -> void: tool.set_param(key, null))
			return button
	var line := LineEdit.new()
	if parameter["type"] == "vector":
		var v: Vector3 = value
		line.text = "%.3f %.3f %.3f" % [v.x, v.y, v.z]
		line.text_submitted.connect(func(text: String) -> void:
			var parts := text.split_floats(" ", false)
			if parts.size() == 3:
				tool.set_param(key, Vector3(parts[0], parts[1], parts[2]))
			else:
				show_message("Three numbers: x y z.", false))
	else:
		line.text = str(value)
		line.text_submitted.connect(func(text: String) -> void: tool.set_param(key, text))
	return line


## True when the event was the editor's.
func handle_input(event: InputEvent) -> bool:
	if not visible:
		return false
	var key := event as InputEventKey
	if key != null:
		var focus := get_viewport().gui_get_focus_owner()
		if focus is LineEdit or focus is TextEdit:
			return false
		return key.pressed and _key(key)
	var click := event as InputEventMouseButton
	if click == null or _cursor or not click.pressed:
		return false
	match click.button_index:
		MOUSE_BUTTON_LEFT:
			tool.primary()
		MOUSE_BUTTON_RIGHT:
			tool.pick()
		MOUSE_BUTTON_WHEEL_UP:
			tool.step_height(1)
		MOUSE_BUTTON_WHEEL_DOWN:
			tool.step_height(-1)
		_:
			return false
	return true


func _key(key: InputEventKey) -> bool:
	var code := key.physical_keycode if key.physical_keycode != KEY_NONE else key.keycode
	var back := -1 if key.shift_pressed else 1
	var chosen := tool.selected()
	match code:
		KEY_TAB:
			_cursor = not _cursor
			if _cursor:
				_mouse_before = Input.mouse_mode
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			else:
				Input.mouse_mode = _mouse_before
		KEY_F:
			var kind: int = chosen.kind if chosen != null else tool.kind
			tool.set_param(&"kind", posmod(kind + back, GSTimerZone.Kind.size()))
		KEY_T:
			var track: int = chosen.track if chosen != null else tool.track
			tool.set_param(&"track", maxi(track + back, 0))
		KEY_BRACKETLEFT, KEY_BRACKETRIGHT:
			var number: float = chosen.number if chosen != null else tool.number
			tool.set_param(&"number", maxf(number + (-1.0 if code == KEY_BRACKETLEFT else 1.0), 0.0))
		KEY_B:
			var shape: int = chosen.shape if chosen != null else tool.shape
			tool.set_param(&"shape", 1 - shape)
		KEY_PAGEUP:
			tool.step_height(1)
		KEY_PAGEDOWN:
			tool.step_height(-1)
		KEY_UP:
			tool.nudge(1, 0, key.shift_pressed)
		KEY_DOWN:
			tool.nudge(-1, 0, key.shift_pressed)
		KEY_LEFT:
			tool.nudge(0, -1, key.shift_pressed)
		KEY_RIGHT:
			tool.nudge(0, 1, key.shift_pressed)
		KEY_1:
			tool.set_param(&"kind", GSTimerZone.Kind.START)
		KEY_2:
			tool.set_param(&"kind", GSTimerZone.Kind.END)
		KEY_3:
			tool.set_param(&"kind", GSTimerZone.Kind.STAGE)
		KEY_4:
			tool.set_param(&"kind", GSTimerZone.Kind.CHECKPOINT)
		KEY_5:
			tool.set_param(&"kind", GSTimerZone.Kind.STOP)
		KEY_6:
			tool.set_param(&"kind", GSTimerZone.Kind.RESPAWN)
		KEY_E:
			tool.primary()
		KEY_G:
			tool.pick()
		KEY_M:
			tool.begin_move()
		KEY_V:
			tool.begin_resize()
		KEY_X:
			tool.set_param(&"destination_here", null)
		KEY_DELETE:
			tool.delete_selected()
		KEY_BACKSPACE:
			tool.undo()
		KEY_Y:
			tool.redo()
		KEY_ENTER, KEY_KP_ENTER:
			tool.save()
		KEY_ESCAPE:
			if not tool.cancel():
				close_requested.emit()
		KEY_Z:
			close_requested.emit()
		_:
			return false
	return true


func _label(parent: Node, text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if parent is VBoxContainer else TextServer.AUTOWRAP_OFF
	parent.add_child(label)
	return label
