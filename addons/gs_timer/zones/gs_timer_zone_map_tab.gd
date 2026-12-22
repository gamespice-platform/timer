extends RefCounted

## Puts [GSTimerZoneCatalog] in a host's map editor as a tab, with no code in the game. A host is a node in the
## [code]gs_map_edit[/code] group with [code]register_provider[/code] (GameSpice Game's, from api 91), found by group
## and method so neither addon names the other. Without one this does nothing and the editor keeps its own menu.

## A host already in the tree is looked up here.
const HOST_GROUP := &"gs_map_edit"
## A host that arrives later calls [method GSTimerZoneEditor.offer_to_map_editor] on this group.
const SOURCE_GROUP := &"gs_map_edit_source"

var editor: GSTimerZoneEditor = null
var host: Node = null


func _init(p_editor: GSTimerZoneEditor) -> void:
	editor = p_editor


## Registers the tab with [param node]. The first host to take it keeps it.
func offer(node: Node) -> void:
	if is_instance_valid(host) or editor.is_queued_for_deletion() or not node.has_method(&"register_provider"):
		return
	if node.call(&"find_provider", GSTimerZoneCatalog.ID) != null:
		return
	var catalog := GSTimerZoneCatalog.new(editor)
	# Only a client of a server has someone to ask; offline the zones are the player's own.
	if editor.send_fn.is_valid() and node.has_method(&"may_edit"):
		catalog.may_edit_fn = Callable(node, &"may_edit")
	if bool(node.call(&"register_provider", catalog)):
		host = node


func leave() -> void:
	if is_instance_valid(host) and not host.is_queued_for_deletion():
		host.call(&"unregister_provider", GSTimerZoneCatalog.ID)
	host = null


## Opens the host on the zones. False when there is none or it cannot show them here.
func show() -> bool:
	if not is_instance_valid(host):
		return false
	if not bool(host.call(&"is_open")):
		var started: GSResult = host.call(&"start")
		if not started.ok:
			return false
	var model: Object = host.get(&"shell").get(&"model")
	model.call(&"open_tab", GSTimerZoneCatalog.ID)
	return _is_active()


## [method show], or closes the host when it is already on the zones.
func toggle() -> bool:
	if is_instance_valid(host) and bool(host.call(&"is_open")) and _is_active():
		host.call(&"close")
		return true
	return show()


func _is_active() -> bool:
	var model: Object = host.get(&"shell").get(&"model")
	return model.get(&"active") == host.call(&"find_provider", GSTimerZoneCatalog.ID)
