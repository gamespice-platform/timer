class_name GSTimerZoneOutlines
extends Node3D

## Every zone drawn as glowing edges in its kind's colour: a zone a runner cannot see is a line they find by failing.
##
## Two layers per edge, one [MultiMesh] each, so a map with two hundred pits is two draw calls: a bright core and a soft
## additive halo, drawn rather than left to bloom, which a browser or a server's render settings may not have. Client only and
## reads nothing but what it is handed: [method refresh] on a map change and whenever the set changes.

const COLOURS := {
	GSTimerZone.Kind.START: Color(0.25, 1.0, 0.45),
	GSTimerZone.Kind.END: Color(1.0, 0.28, 0.28),
	GSTimerZone.Kind.STAGE: Color(1.0, 0.72, 0.18),
	GSTimerZone.Kind.CHECKPOINT: Color(1.0, 0.9, 0.3),
	GSTimerZone.Kind.TELEPORT: Color(0.35, 0.55, 1.0),
	GSTimerZone.Kind.RESPAWN: Color(0.75, 0.25, 0.95),
	GSTimerZone.Kind.STOP: Color(1.0, 0.5, 0.15),
	GSTimerZone.Kind.SLAY: Color(0.8, 0.0, 0.1),
	GSTimerZone.Kind.SPEED_LIMIT: Color(0.5, 0.85, 1.0),
	GSTimerZone.Kind.SPAWN: Color(0.6, 1.0, 0.8),
	GSTimerZone.Kind.PUSH: Color(1.0, 0.55, 0.75),
	GSTimerZone.Kind.GRAVITY: Color(0.6, 0.55, 1.0),
	GSTimerZone.Kind.VALIDATOR: Color(0.55, 0.9, 0.55),
	GSTimerZone.Kind.CHECKER: Color(0.9, 0.55, 0.4),
}
const OTHER := Color(0.75, 0.8, 0.85)
## A bonus track's start and finish are drawn cooler, to tell it from the main line beside it.
const BONUS_START := Color(0.2, 0.9, 1.0)
const BONUS_END := Color(1.0, 0.3, 0.85)
const SELECTED := Color(1.0, 1.0, 1.0)
const RING := 24

## The kinds a player is shown. [member show_all] (an editor) shows every one.
var drawn_kinds: Array[int] = [
	GSTimerZone.Kind.START, GSTimerZone.Kind.END, GSTimerZone.Kind.STAGE,
	GSTimerZone.Kind.CHECKPOINT, GSTimerZone.Kind.STOP, GSTimerZone.Kind.SPEED_LIMIT,
]

## Metres per unit, for the edge widths.
var unit_metres: float = 0.01905
var core_units: float = 1.6
var halo_units: float = 7.0
var energy: float = 2.4

var show_all: bool = false
var selected_id: int = 0
## A zone being drawn or moved, and the aim marker. Null and empty for none.
var preview: GSTimerZone = null
var marker: AABB = AABB()

var _core: MultiMeshInstance3D = null
var _halo: MultiMeshInstance3D = null
var _zones: GSTimerZoneSet = null
## Segment ends in pairs, and one colour per segment.
var _points: PackedVector3Array = PackedVector3Array()
var _colours: PackedColorArray = PackedColorArray()


func _ready() -> void:
	_core = _layer("Core", _material(false))
	_halo = _layer("Halo", _material(true))


## Rebuilds every outline from [param zones] (null draws nothing).
func refresh(zones: GSTimerZoneSet) -> void:
	_zones = zones
	redraw()


## Redraws the last set, after the preview or selection moved.
func redraw() -> void:
	_points.clear()
	_colours.clear()
	if _zones != null:
		for zone in _zones.zones:
			if not show_all and (not zone.kind in drawn_kinds or zone.is_point_kind()):
				continue
			if preview != null and preview.id == zone.id:
				continue
			var chosen := zone.id == selected_id
			_add(zone, SELECTED if chosen else colour_for(zone))
	if preview != null:
		_add(preview, SELECTED if preview.id > 0 else colour_for(preview))
	if marker.size != Vector3.ZERO:
		_box(marker, SELECTED)
	_fill(_core.multimesh, core_units * unit_metres, 1.0)
	_fill(_halo.multimesh, halo_units * unit_metres, 0.28)


static func colour_for(zone: GSTimerZone) -> Color:
	if zone.track != GSTimerTrack.MAIN:
		if zone.kind == GSTimerZone.Kind.START:
			return BONUS_START
		if zone.kind == GSTimerZone.Kind.END:
			return BONUS_END
	return COLOURS.get(zone.kind, OTHER)


## Edges drawn, for a check.
func edge_count() -> int:
	return _core.multimesh.instance_count if _core != null else 0


func _add(zone: GSTimerZone, colour: Color) -> void:
	if zone.is_point_kind():
		var half := 16.0 * unit_metres
		_box(AABB(zone.destination - Vector3(half, 0.0, half), Vector3(half * 2.0, half * 4.5, half * 2.0)), colour)
		_heading(zone.destination, zone.destination_yaw, colour)
		return
	if zone.shape == GSTimerZone.Shape.SPHERE:
		for axis: int in 3:
			var last := Vector3.ZERO
			for i in RING + 1:
				var a := TAU * i / RING
				var p := Vector3(cos(a), sin(a), 0.0) * zone.number
				if axis == 1:
					p = Vector3(p.x, 0.0, p.y)
				elif axis == 2:
					p = Vector3(0.0, p.y, p.x)
				if i > 0:
					_segment(zone.from + last, zone.from + p, colour)
				last = p
	else:
		var box := AABB(zone.from, zone.to - zone.from).abs()
		if box.size != Vector3.ZERO:
			_box(box, colour)
	# Where a door leads, shown while editing.
	if show_all and zone.destination != Vector3.ZERO:
		_segment(zone.destination, zone.destination + Vector3(0.0, 32.0 * unit_metres, 0.0), colour)
		_heading(zone.destination, zone.destination_yaw, colour)


func _heading(at: Vector3, yaw: float, colour: Color) -> void:
	var up := at + Vector3(0.0, 16.0 * unit_metres, 0.0)
	var r := deg_to_rad(yaw)
	_segment(up, up + Vector3(-sin(r), 0.0, -cos(r)) * 40.0 * unit_metres, colour)


func _box(box: AABB, colour: Color) -> void:
	for i in 8:
		var a := box.get_endpoint(i)
		# Corner indices differ by one bit along each edge.
		for bit: int in [1, 2, 4]:
			if i & bit == 0:
				_segment(a, box.get_endpoint(i | bit), colour)


func _segment(a: Vector3, b: Vector3, colour: Color) -> void:
	_points.append(a)
	_points.append(b)
	_colours.append(colour)


func _fill(mm: MultiMesh, thick: float, alpha: float) -> void:
	mm.instance_count = _colours.size()
	for i in _colours.size():
		var a := _points[i * 2]
		var b := _points[i * 2 + 1]
		var along := b - a
		var length := along.length()
		var basis := Basis.IDENTITY
		if length > 0.0:
			basis = Basis(Quaternion(Vector3.RIGHT, along / length))
		var colour := _colours[i]
		colour.a = alpha
		mm.set_instance_transform(i, Transform3D(basis * Basis.from_scale(Vector3(length + thick, thick, thick)), (a + b) * 0.5))
		mm.set_instance_color(i, colour)


func _layer(name_: String, material: Material) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	mm.mesh = box
	var inst := MultiMeshInstance3D.new()
	inst.name = name_
	inst.multimesh = mm
	inst.material_override = material
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(inst)
	return inst


## The core is opaque; the halo is additive, writes no depth and fades toward the edge of its own box.
func _material(halo: bool) -> ShaderMaterial:
	var shader := Shader.new()
	if halo:
		shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, blend_add, depth_draw_never;
void fragment() {
	float edge = 1.0 - max(max(abs(UV.x - 0.5), abs(UV.y - 0.5)) * 2.0, 0.0);
	ALBEDO = COLOR.rgb;
	ALPHA = COLOR.a * smoothstep(0.0, 0.9, edge);
}
"""
	else:
		shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
uniform float energy = 2.4;
void fragment() {
	ALBEDO = COLOR.rgb * energy;
}
"""
	var m := ShaderMaterial.new()
	m.shader = shader
	if not halo:
		m.set_shader_parameter(&"energy", energy)
	return m
