extends "zone_edit_checks.gd"

## [method GSTimerBook.tick] against the script it replaces, a section of timer_selftest.gd, which extends this.

const BATCH_IDS: Array[StringName] = [&"steady", &"faller", &"pauser", &"restarter", &"jumper", &"idle"]


## The same players through the batch and one at a time in plain script must agree on every announcement, number and replay byte.
func _test_batch() -> void:
	_section("a batch in gs-sim agrees with the script")
	if not ClassDB.class_exists(GSTimerBook.ROWS_CLASS):
		print("  gs-sim is not installed: the script ran every tick, nothing to compare")
		_passed += 4
		_done()
		return
	var plain := _batch_manager(false)
	var batched := _batch_manager(true)
	var heard: Array[PackedStringArray] = [PackedStringArray(), PackedStringArray()]
	_batch_listen(plain, heard, 0)
	_batch_listen(batched, heard, 1)

	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var at := PackedVector3Array()
	at.resize(BATCH_IDS.size())
	at.fill(Vector3(-2.0, 0.0, 0.0))
	var differs := ""
	for tick in 9000:
		var velocities := PackedVector3Array()
		var angles := PackedFloat64Array()
		var states := PackedByteArray()
		var buttons := PackedInt64Array()
		var flags := PackedInt64Array()
		for n in BATCH_IDS.size():
			var speed := 0.0 if BATCH_IDS[n] == &"idle" else 9.0 + rng.randf() * 3.0
			at[n] += Vector3(speed / 128.0, 0.0, 0.0)
			if at[n].x > 108.0:
				at[n].x = -2.0
			velocities.append(Vector3(speed, rng.randf(), 0.0))
			angles.append_array([rng.randf(), rng.randf()])
			var alive := BATCH_IDS[n] != &"faller" or tick % 1500 > 3
			states.append((1 if rng.randf() > 0.2 else 0) | (2 if alive else 0))
			buttons.append(rng.randi() & 0xFF)
			flags.append(GSTimerReplay.FLAG_JUMPED if BATCH_IDS[n] == &"jumper" and tick % 50 == 0 else 0)
		GSTimerZoneIndex.native_enabled = false
		for n in BATCH_IDS.size():
			plain.tick_player(BATCH_IDS[n], at[n], velocities[n], states[n] & 1 != 0, states[n] & 2 != 0,
				angles[n * 2], angles[n * 2 + 1], buttons[n], flags[n])
		GSTimerZoneIndex.native_enabled = true
		batched._book.tick(batched, BATCH_IDS, at, velocities, angles, states, buttons, flags)
		for manager: GSTimerManager in [plain, batched]:
			if tick % 700 == 400:
				manager.pause_player(&"pauser")
			elif tick % 700 == 450:
				manager.resume_player(&"pauser")
			elif tick == 5000:
				manager.set_auto_restart(&"restarter", true)
		if differs == "" and tick % 7 == 0:
			for id in BATCH_IDS:
				var one := _batch_state(plain, id)
				var two := _batch_state(batched, id)
				if one != two:
					differs = "tick %d %s: %s / %s" % [tick, id, one, two]
					break

	_check(differs == "", "every number agrees throughout", differs)
	_check(heard[0].size() > 30 and heard[0] == heard[1], "the same is announced in the same order",
		"%d and %d" % [heard[0].size(), heard[1].size()])
	var replays := 0
	var agree := 0
	for id in BATCH_IDS:
		var one := plain.player(id).last_replay
		var two := batched.player(id).last_replay
		if one != null and two != null:
			two.recorded_at = one.recorded_at
			replays += 1
			agree += int(one.to_bytes() == two.to_bytes() and one.frames.size() == two.frames.size())
		else:
			agree += int(one == null and two == null)
	_check(replays > 1 and agree == BATCH_IDS.size(), "and the replays are the same bytes", "%d of %d" % [agree, replays])
	_check(batched.timer_for(&"idle")._book != null, "with the counting done in gs-sim")
	plain.free()
	batched.free()
	_done()


func _batch_manager(native: bool) -> GSTimerManager:
	GSTimerZoneIndex.native_enabled = native
	var manager := GSTimerManager.new()
	manager.authoritative = true
	manager.tick_rate = 128
	manager.store = GSTimerStoreMemory.new()
	manager.record_replays = true
	add_child(manager)
	manager.set_zones(_corridor())
	var styles := GSTimerStyle.defaults()
	styles[0].minimum_time = 0.0
	manager.set_styles(styles)
	manager.pause_rules = false
	for id in BATCH_IDS:
		manager.add_player(id, String(id))
	GSTimerZoneIndex.native_enabled = true
	return manager


func _batch_listen(manager: GSTimerManager, heard: Array[PackedStringArray], into: int) -> void:
	for id in BATCH_IDS:
		var timer := manager.timer_for(id)
		timer.run_started.connect(func(_run: GSTimerRun) -> void: heard[into].append("%s starts" % id))
		timer.run_finished.connect(func(run: GSTimerRun) -> void: heard[into].append("%s ends %s" % [id, run.time()]))
		timer.run_stopped.connect(
			func(run: GSTimerRun, why: StringName) -> void: heard[into].append("%s stops %s %s" % [id, why, run.ticks]))
		timer.stage_reached.connect(
			func(number: int, split: float) -> void: heard[into].append("%s stage %d %s" % [id, number, split]))


func _batch_state(manager: GSTimerManager, id: StringName) -> String:
	var timer := manager.timer_for(id)
	var run := timer.run
	return str([run.status, run.ticks, run.paused_ticks, run.max_speed, run._speed_sum, run.stage, timer.ticks_processed,
		manager.player(id).recorder.frame_count()])
