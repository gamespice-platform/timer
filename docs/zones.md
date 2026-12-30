<p align="right"><a href="README.md">← Back to docs</a></p>

# Zones, stages and practice

## Zones are data

**A zone is data, not a node.** It survives JSON, is comparable between a client and a server, and can be drawn by an admin standing in the map with a console open. That last one is not a nice-to-have: surf and hop maps are made by people who are not the server operators, ship as geometry, and get their zones added afterwards, which is what the genre's community zone editors have always done. A timer without an in-game painter can only be used on maps whose author happened to zone them.

Zones are AABBs in `Vector3`. Both authoring routes write the same `GSTimerZoneSet`:

| Route | For |
| --- | --- |
| `GSTimerZoneVolume3D` / `2D` in a scene, then `collect()` | A mapper building the level in Godot |
| `GSTimerZonePainter`, two marks per zone | An admin adding a bonus to somebody else's map |

Three details in the painter are each a bug that would otherwise be found in production:

- **It adds height above the marked corners.** Both marks are taken at the player's feet, so without it every hand-drawn zone is a flat sheet nothing ever enters.
- **Zone ids are never reused.** A deleted zone's id going to the next one drawn silently repoints every replay crossing mark and every "zone 12 is wrong" report.
- **`mark_point` replaces rather than adds.** A track has one spawn; re-marking means "here instead".

`GSTimerTrack` is 0 for the main route and 1 and up for bonuses, with no upper limit (1..8 is only the community numbering, `BONUS_LAST`/`COUNT`; on the wire tracks 0..14 keep the 4-bit field and larger ones escape to a 31-bit one). `GSTimerTrack.parse` returns -1 for an unknown track rather than falling back to the main one.

## The in-game zone editor

`GSTimerZoneEditor` is a node a game adds for an admin: the player's own view aims, a key marks, the zone is drawn live, and every `GSTimerZone` kind is edited with its parameters. It is split so another editor can drive the same edits without this UI:

| Class | What |
| --- | --- |
| `GSTimerZoneEditSession` | the set being edited: add, replace, remove, undo, redo, revert, save (`save_dir` / `save_path_fn`), and `read_zone`, which clamps a zone that came from a client |
| `GSTimerZoneTool` | no UI: crosshair placement on a 16-unit snap, draw, move, resize, nudge, pick, per-kind `parameters()` / `set_param` |
| `GSTimerZoneOutlines` | the boxes in the world, colour per kind |
| `GSTimerZoneSync` | a set and single operations as bytes, chunked for a game's own transport |
| `GSTimerZoneHost` | the server's half: permission, apply, send the set to whoever asked, again on each change |
| `GSTimerZoneEditor`, `ui/GSTimerZoneMenu` | the facade and the standalone menu |
| `GSTimerZoneCatalog` | no UI: the zones as rows, placements, properties, create/remove, undo and save for a host's map editor. Its methods are GameSpice Game's map edit provider interface (GameSpice Timer depends on neither) |

**With GameSpice Game's map editor in the tree (its api 91) the zones are a tab of it, with no code in the game.** The editor registers a `GSTimerZoneCatalog` with the node in the `gs_map_edit` group, whichever of the two arrives first, and unregisters it on leaving the tree. `toggle()` (the game's zones key) and `show_zones()` (a menu row) then open that tab, and fall back to the editor's own menu. On a client of a server the tab is refused to a player the host's `may_edit()` refuses. `join_host = false` keeps the standalone menu only.

A game gives it `manager` (the `GSTimerManager`, whose `set_zones` applies a change live). Online it gives the client's editor a `send_fn(bytes)`, passes what arrives to `receive_chunk`, and calls `request_sync()` once the map is loaded (`adopt(zones)` first, so there is something to see). The server keeps a `GSTimerZoneHost`, sets its `may_edit_fn(peer_id)` and `send_fn(peer_id, bytes)`, and passes it each client's bytes (`receive`, `forget`). Without `may_edit_fn` nobody may edit; the addon has no transport and no idea who an admin is. Nothing needs a republish.

## Checking a zone file

- **`GSTimerZoneSet.problems()` returns every problem**, not the first: a mapper with forty zones wants the list. It refuses a painter's save.
- **`thin_zones()` is advisory, and the first thing to check when a zone "does not work".** At 128 Hz a player at 30 m/s crosses 23 cm in a tick, and a finish volume thinner than that is never sampled with the player inside it: the run never ends, for the fast players only. **It is judged per axis**: X and Z against `fastest_expected_speed`, Y against `fastest_expected_fall_speed`, which is **zero, meaning "the same number", by default**. Guessing low there silences the warning on the most common defect in an imported map: a pit volume drawn as a thin horizontal plane, which the engines those maps were built for caught with swept trigger tests and GameSpice Timer does not. Lower it only once a game knows how far its players can fall (a climbing course's height-band splits are the case that wants it). **`hull_extent`** (`GSTimerConfig.hull_extent`, metres, zero by default = unchanged) is the player's hull size: RESPAWN and TELEPORT zones fire on hull overlap, so they count as that much thicker on every axis (`GSTimerZone.fires_on_hull_overlap`). A 0.36 m pit under a 0.61 m hull is caught and no longer warned about; a START or END zone is judged by its own size whatever the hull.
- **`route_problems()` is the per-track check, and `problems()` is not one.** The timer acts only on zones of the run's own track, so a RESPAWN on the main route catches nobody on bonus 1, and there is no track-agnostic respawn. `problems()` passes a bonus with a start, an end and nothing else while every player who falls off it falls for ever. `route_problems()` asks every route (a track with any START, END or STAGE; a track with only a SPAWN is a sandbox and is asked nothing) for a START, an END, a SPAWN (or `spawn_for` falls back to the main one), a RESPAWN, and stages 1..n. A route that genuinely cannot be fallen off is declared under `meta.pitless_tracks`, and a declaration naming a track that has a pit or is not a route is itself reported, so the exemption cannot outlive its reason. It is separate from `problems()` on purpose: a half-drawn bonus is something an admin saves on the way to finishing it. `GSTimerManager` warns `incomplete route` on load, and `describe_lines()` prints `INCOMPLETE`.
- **`fingerprint()` ignores comments and ids.** Moving a finish line invalidates every record on the map; correcting a typo does not, and a records system that punished tidying up is one nobody tidies up.

## Stages

A staged map is a course divided into numbered sections with a line between each. The model: `GSTimerZone.Kind.STAGE` splits a run with a sub-tick fraction, `GSTimerRun.splits` holds a time per stage, `GSTimerZoneSet` answers `stage_count(track)` and `playable_tracks()`, and every zone has a `destination` and a `destination_yaw`. The navigation half:

| | |
| --- | --- |
| `GSTimerZoneSet.stage_zone(track, n)` | the zone "go to stage 3" resolves against |
| `GSTimerManager.stage_count(track)` / `tracks()` | how many stages, which routes |
| `GSTimerManager.request_stage(id, n)` | `!s3`. Refuses out of range rather than clamping |
| `GSTimerManager.restart_stage(id)` | `!rs`, meaning the stage you are on |
| `GSTimerManager.stage_splits_for(id)` | the player's own best split per stage |
| `stage_requested(player_id, number, zone)` | **the host moves them**, not this addon |

- **The run is stopped, not tainted.** A player teleported into the middle of a map has not run the first half; practice checkpoints are the mechanism for "keep my time while I learn this".
- **A stage out of range is refused.** A player who typed `!s9` on a five-stage map and was silently put on stage 5 has no way to tell.
- **A stage zone with no `destination` resolves to `Vector3.ZERO`**, which on most maps is a point in the sky. Nothing errors; the player is dropped out of the world. game-airdrift's `AirdriftMap.zone_stage` exists to make forgetting it hard.
- **The timer still moves nobody.**

Section records are filed as a stage's second line is crossed, from runs clean so far; sections earn no points.

## Practice checkpoints

After the timer itself this is the most-used feature on a surf or hop server: a four-minute map with one hard section is four minutes of walking back per attempt without it.

- **Saving is free; restoring is what costs the run.** Saving on the way past a section is a habit, and punishing the habit rather than the shortcut punishes the wrong thing. `load_current()` calls `GSTimer.note_checkpoint_used()`; `peek()` does not, which is what a HUD uses.
- **The taint is sticky for the whole attempt.** Clearing the checkpoint set does not launder the run, or there is a one-keypress route to filing a segmented run as a clean one.
- **Two switches, two questions.** `GSTimerManager.allow_checkpoints` (the server's): does practice mode exist? `GSTimerStyle.allow_checkpoints` (the style's): may a run that used one still be filed (flagged `extra.segmented`)? One switch for both made a ranked style one nobody could learn the map on.
- **A style change leaves the saved set alone**: confiscating somebody's checkpoints because they switched style would confiscate the reason they switched.
