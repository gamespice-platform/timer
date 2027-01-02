class_name GSTimerZoneHost
extends RefCounted

## The server's half of the in-game editor, over any transport: it takes a client's op bytes, asks the host whether that
## peer may edit, applies them through [member session] and sends the set to every peer that asked for it, again on each
## change. The game gives it two Callables and forwards what arrives; without [member may_edit_fn] nobody may edit.

## A line for the peer that sent an op: why it was refused, or where the zones were saved.
signal replied(peer_id: int, text: String, ok: bool)

var manager: GSTimerManager = null
var session: GSTimerZoneEditSession = null
## Whether a peer may change zones: [code]func(peer_id: int) -> bool[/code]. Unset refuses everyone.
var may_edit_fn: Callable = Callable()
## One chunk of the set to a peer: [code]func(peer_id: int, bytes: PackedByteArray)[/code].
var send_fn: Callable = Callable()
## The transport's largest message body, header included.
var chunk_bytes: int = 16000
## The largest op taken from a client. 0 is no limit.
var max_op_bytes: int = 64 * 1024
## How soon a peer's repeated sync is answered again; edits are pushed to it meanwhile. 0 is no limit.
var sync_interval_ms: int = 2000
## Milliseconds for that interval: [code]func() -> int[/code]. Unset is the engine's clock.
var clock_fn: Callable = Callable()

## Peers that asked for the set, and when each was last answered.
var _peers: Dictionary = {}
## The encoded set, so a sync does not compress it again until it changes.
var _chunks: Array[PackedByteArray] = []
var _chunks_of: GSTimerZoneSet = null


func _init(p_manager: GSTimerManager) -> void:
	manager = p_manager
	session = GSTimerZoneEditSession.new(p_manager)
	manager.zones_changed.connect(_on_zones)


func receive(peer_id: int, bytes: PackedByteArray) -> void:
	var op := GSTimerZoneSync.decode_op(bytes, max_op_bytes)
	if op.is_empty():
		return
	if str(op.get("op", "")) == "sync":
		var now := int(clock_fn.call()) if clock_fn.is_valid() else Time.get_ticks_msec()
		if _peers.has(peer_id) and now - int(_peers[peer_id]) < sync_interval_ms:
			return
		_peers[peer_id] = now
		_send(peer_id, manager.zones)
		return
	if not (may_edit_fn.is_valid() and bool(may_edit_fn.call(peer_id))):
		replied.emit(peer_id, "You may not edit zones on this server.", false)
		return
	var done := session.apply(op)
	if not done.ok:
		replied.emit(peer_id, done.error.message, false)
	elif str(op["op"]) == "save":
		replied.emit(peer_id, "Saved the zones.", true)


func forget(peer_id: int) -> void:
	_peers.erase(peer_id)


func _on_zones(set_: GSTimerZoneSet) -> void:
	_chunks_of = null
	for peer_id: int in _peers:
		_send(peer_id, set_)


func _send(peer_id: int, set_: GSTimerZoneSet) -> void:
	if not send_fn.is_valid():
		return
	if set_ == null or set_ != _chunks_of:
		_chunks = GSTimerZoneSync.encode(set_ if set_ != null else GSTimerZoneSet.new(), chunk_bytes)
		_chunks_of = set_
	for chunk in _chunks:
		send_fn.call(peer_id, chunk)
