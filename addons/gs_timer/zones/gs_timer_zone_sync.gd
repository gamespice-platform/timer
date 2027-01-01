class_name GSTimerZoneSync
extends RefCounted

## The bytes zone editing puts on a wire, for any transport that is reliable and ordered: the set from server to client, in
## chunks no bigger than the transport's message, and one edit op from client to server. Sends nothing itself.
##
## A client asks ([code]{"op": "sync"}[/code]) once its map is loaded, the server answers with [method encode] and repeats it on
## [signal GSTimerManager.zones_changed] to the peers that asked, so the map file a client loaded never wins over the server's.

## Raw size, chunk index, chunk count.
const HEADER_BYTES := 8

## The largest set a receiver will rebuild, uncompressed. 0 is no limit.
var max_bytes: int = 4 * 1024 * 1024

var _buffer := PackedByteArray()
var _next := 0


static func encode(set: GSTimerZoneSet, chunk_bytes: int) -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	var room := chunk_bytes - HEADER_BYTES
	if set == null or room <= 0:
		return out
	var raw := set.to_json(false).to_utf8_buffer()
	var packed := raw.compress(FileAccess.COMPRESSION_DEFLATE)
	var count := ceili(float(packed.size()) / float(room))
	if count > 0xFFFF:
		return out
	for i in count:
		var header := PackedByteArray()
		header.resize(HEADER_BYTES)
		header.encode_u32(0, raw.size())
		header.encode_u16(4, i)
		header.encode_u16(6, count)
		header.append_array(packed.slice(i * room, mini((i + 1) * room, packed.size())))
		out.append(header)
	return out


## One received chunk. The value is null until the last one, then the [GSTimerZoneSet].
func feed(chunk: PackedByteArray) -> GSResult:
	if chunk.size() <= HEADER_BYTES:
		return _drop("A zone chunk was too short.")
	var size := chunk.decode_u32(0)
	var index := chunk.decode_u16(4)
	var count := chunk.decode_u16(6)
	if index == 0:
		_buffer = PackedByteArray()
		_next = 0
	if index != _next or size <= 0 or (max_bytes > 0 and (size > max_bytes or _buffer.size() > max_bytes)):
		return _drop("A zone chunk was out of order or too large.")
	_buffer.append_array(chunk.slice(HEADER_BYTES))
	_next += 1
	if _next < count:
		return GSResult.success(null)
	var raw := _buffer.decompress(size, FileAccess.COMPRESSION_DEFLATE)
	_buffer = PackedByteArray()
	_next = 0
	if raw.size() != size:
		return _drop("The zones did not unpack.")
	return GSTimerZoneSet.from_json(raw.get_string_from_utf8())


# hot-script: rules runs on a zone or record event, for the zone editor, or for an overridden run. Per-tick work here: WRITE IT IN RUST.
static func encode_op(op: Dictionary) -> PackedByteArray:
	return JSON.stringify(op).to_utf8_buffer()


## Empty when the bytes are not an op, or are longer than [param limit] (0 is no limit).
static func decode_op(bytes: PackedByteArray, limit: int = 0) -> Dictionary:
	if bytes.is_empty() or (limit > 0 and bytes.size() > limit):
		return {}
	var json := JSON.new()
	if json.parse(bytes.get_string_from_utf8()) != OK or not json.data is Dictionary:
		return {}
	return json.data


func _drop(why: String) -> GSResult:
	_buffer = PackedByteArray()
	_next = 0
	return GSResult.fail(GSError.CODE_PARSE, why)
