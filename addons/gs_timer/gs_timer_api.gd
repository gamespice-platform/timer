extends RefCounted

## GameSpice Timer's API level. The rule for bumping it is on [GSAddonApi].

# 1: before this file (absent reads as 1).
# 2: the in-game zone editor (GSTimerZoneEditor, ZoneTool, ZoneEditSession, ZoneSync, ZoneHost, ZoneOutlines, ZoneMenu).
# 4: GSTimerZoneEditor registers its zones with a host map editor; show_zones, join_host, GSTimerZoneCatalog.may_edit_fn.
# 5: GSTimerBook, GSTimerState; GSTimerManager.tick_movers runs every player's tick in one call into gs-sim.
# 6: Gone with the move into GameSpice Sim (needs 1129): GSTimerRun.count_in, GSTimerReplayRecorder.native_feed,
#    GSTimerState.attach_row, GSTimerZoneIndex.is_native, GSTimerZoneVolume3D.colour_for.
const LEVEL := 6
const OLDEST := 6
