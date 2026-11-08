extends "res://addons/gut/test.gd"
## The field's one save slot (S3 spec 4, user decision 296): what a stop came
## to goes to JSON and back whole, a broken slot falls back to the one before,
## and with the switch off the field writes nothing.

const FieldGame = preload("res://game/field_game.gd")
const FieldSave = preload("res://game/sim/field_save.gd")
const RouteState = preload("res://game/train/route_state.gd")
const FieldWork = preload("res://game/field_work.gd")
const LungerRules = preload("res://game/sim/lunger_rules.gd")
const Pose = preload("res://game/actors/person_pose.gd")
const Visual = preload("res://game/actors/person_visual.gd")
const Person = preload("res://game/actors/person.gd")
const Stamina = preload("res://game/sim/stamina.gd")
const BareLine = preload("res://tests/game/fixtures/bare_line_map.gd")

## A folder of this run's own: another run of the trials at the same time (another
## working copy) shares the user folder and would write over the same slot.
static var DIR: String = "user://test_field_save_%d" % OS.get_process_id()
static var AT: String = DIR + "/field_save.json"


func before_each() -> void:
	FieldSave._test_fail_step = ""
	DirAccess.make_dir_recursive_absolute(DIR)
	FieldSave.clear(AT)


func after_each() -> void:
	FieldSave._test_fail_step = ""
	FieldSave.clear(AT)


func after_all() -> void:
	DirAccess.remove_absolute(DIR)


func _game(extra: Dictionary = {}):
	var game = FieldGame.new()
	var opts := {"seed": 4, "auto_pause": false}
	opts.merge(extra, true)
	game.opts = opts
	game.map_script = BareLine
	add_child_autofree(game)
	game.set_process(false)
	return game


func _sample() -> Dictionary:
	return {
		"version": FieldSave.VERSION, "kind": FieldSave.KIND, "stop_id": "stop-1", "place": "bare", "mission": "", "seed": 4,
		"phase": "field", "end_reason": "", "saved_at": "D1 10:30", "clock": {"elapsed": 12.5, "speed": 1.0}, "player_pid": "p1",
		"people": [{"pid": "p1", "team": "squad", "pos": Vector3(1.5, 0, -2.25), "level": 0, "alive": true, "bag": "pack", "items": {"food": 2}, "hands": [], "body": {"wounds": [], "infection": "", "infected": false, "exhaustion": 0.1, "downed": false, "dead": false}}],
		"ammo": {"pistol": 7, "shell": 4, "craft": 8}, "containers": {"c1": {"searched": true, "locked": false, "items": []}}, "spots": {},
		"ground_items": [{"pos": Vector3(3, 0, 4), "id": "ammo_craft", "n": 1}], "unloaded": {"food": 3},
		"coal": {"delivered": 0.0, "spent": 0.0},
		"zombies": [{"id": 3, "kind": "walker", "pos": Vector3(5, 0, 6), "state": "wander", "loot": [], "searched": false, "horde": -1, "name": ""}],
		"decisions": [{"id": "d1", "choice": "a"}], "receipt_id": "ret_1", "departure": {"version": 1.0, "departureId": "dep_1", "stopId": "stop-1", "roster": [{"id": "p1", "comm": "guard"}], "promises": []},
	}


func test_581_heat_optional_keys_validate_and_preserve_types() -> void:
	var saved := _sample()
	var heat := {"heat": 90.0, "wet": 0.8, "cold_stage": 2, "hand_risk": 50.0,
		"fire_warm_stacks": 2, "fire_charge_s": 12.5, "fire_decay_s": 42.0,
		"cold_frozen_s": 120.0, "cold_risk_units": 0.5,
		"frozen_risk_block_s": 120.0, "frozen_block_weighted_s": 60.0,
		"wet_risk_block_s": 30.0, "wet_block_weighted_s": 15.0, "wet_risk_given": false}
	saved["people"][0]["heat"] = heat
	var back: Dictionary = FieldSave.from_json(FieldSave.to_json(saved))
	assert_false(back.is_empty())
	if not back.is_empty():
		assert_eq(back["people"][0]["heat"], heat)
	for bad in [{"cold_stage": 4}, {"cold_stage": 1.5}, {"cold_stage": true}, {"cold_stage": "2"},
		{"hand_risk": -1.0}, {"hand_risk": 101.0}, {"hand_risk": NAN}, {"hand_risk": INF},
		{"fire_warm_stacks": 4}, {"fire_warm_stacks": 1.5}, {"fire_charge_s": 60.0}, {"fire_decay_s": -1.0},
		{"cold_frozen_s": -1.0}, {"cold_risk_units": INF}, {"frozen_risk_block_s": 180.0},
		{"frozen_block_weighted_s": 121.0}, {"wet_risk_block_s": 180.0},
		{"wet_block_weighted_s": 31.0}, {"wet_risk_given": 1}, {"heat": NAN}, {"wet": 1.1}]:
		var invalid: Dictionary = heat.duplicate()
		invalid.merge(bad, true)
		saved["people"][0]["heat"] = invalid
		assert_eq(FieldSave.from_json(FieldSave.to_json(saved)), {}, str(bad))
	for key: String in heat:
		if key == "wet_risk_given":
			continue
		for value: Variant in [NAN, INF, -INF, "0", true, null, [], {}]:
			var invalid: Dictionary = heat.duplicate()
			invalid[key] = value
			saved["people"][0]["heat"] = invalid
			assert_eq(FieldSave.from_json(FieldSave.to_json(saved)), {}, key + "=" + str(value))
	saved["people"][0]["heat"] = {"heat": 90.0, "wet": 0.0}
	assert_false(FieldSave.from_json(FieldSave.to_json(saved)).is_empty(), "새 키 없는 옛 저장")
	saved["people"][0].erase("heat")
	assert_false(FieldSave.from_json(FieldSave.to_json(saved)).is_empty(), "heat 자체가 없는 옛 저장")


func test_a_save_goes_to_json_and_back_whole() -> void:
	var d := _sample()
	var back := FieldSave.from_json(FieldSave.to_json(d))
	assert_eq(back, d, "the same save, places as places and counts as whole numbers")
	assert_true(back["people"][0]["pos"] is Vector3)
	assert_eq(typeof(back["zombies"][0]["id"]), TYPE_INT)
	assert_eq(back["departure"], d["departure"], "the departure order passes through untouched")


func _dig_save(parts: Array, wagon_index: int = -1) -> Dictionary:
	var saved: Dictionary = _sample()
	var site: Dictionary = {"dig_parts": parts}
	if wagon_index >= 0:
		site["dig_wagon"] = wagon_index
	# The other runtime fields an exact save must carry (FieldSave._whole_runtime), empty here.
	saved["runtime"] = {"spots": {}, "levels": {}, "mission": {}, "holdout_doors": [], "game": {},
		"components": {"work": {"sites": {"work_site": site}}}}
	return saved


func test_wagon_indices_and_pick_seconds_survive_json() -> void:
	var parts: Array = [{"wagon": 0, "seconds": 60.0}, {"wagon": 1, "seconds": 30.0}]
	var saved: Dictionary = _dig_save(parts, 1)
	var back: Dictionary = FieldSave.from_json(FieldSave.to_json(saved))
	var site: Dictionary = back["runtime"]["components"]["work"]["sites"]["work_site"]
	assert_eq(site["dig_parts"], parts)
	assert_eq(int(site["dig_wagon"]), 1)
	assert_eq(typeof(site["dig_parts"][0]["wagon"]), TYPE_INT)
	assert_eq(FieldSave.from_json(FieldSave.to_json(back)), back)


func test_writing_dig_parts_clamps_finite_seconds_and_discards_nonfinite_seconds() -> void:
	var saved: Dictionary = _dig_save([135.0, -15.0, NAN, INF, -INF,
		{"wagon": 1, "seconds": INF}, {"wagon": 1, "seconds": 45.0}], 0)
	var back: Dictionary = FieldSave.from_json(FieldSave.to_json(saved))
	var parts: Array = back["runtime"]["components"]["work"]["sites"]["work_site"]["dig_parts"]
	assert_eq(parts, [{"wagon": 0, "seconds": 90.0}, {"wagon": 0, "seconds": 0.0},
		{"wagon": 1, "seconds": 45.0}])


func test_reading_dig_parts_clamps_seconds_before_they_can_be_resumed() -> void:
	var encoded: Dictionary = JSON.parse_string(FieldSave.to_json(_dig_save([], 0)))
	encoded["runtime"]["components"]["work"]["sites"]["work_site"]["dig_parts"] = [135.0, -15.0,
		{"wagon": 1, "seconds": {"$type": "float", "value": "inf"}},
		{"wagon": 1, "seconds": {"$type": "float", "value": "-inf"}}]
	var back: Dictionary = FieldSave.from_json(JSON.stringify(encoded))
	assert_eq(back["runtime"]["components"]["work"]["sites"]["work_site"]["dig_parts"],
		[{"wagon": 0, "seconds": 90.0}, {"wagon": 0, "seconds": 0.0}])


func test_legacy_numeric_dig_parts_wait_for_the_current_map_wagon() -> void:
	var saved: Dictionary = _dig_save([60.0, 135.0, -15.0, NAN, INF])
	var back: Dictionary = FieldSave.from_json(FieldSave.to_json(saved))
	var site: Dictionary = back["runtime"]["components"]["work"]["sites"]["work_site"]
	assert_eq(site["dig_parts"], [60.0, 90.0, 0.0], "no map index invented by JSON conversion")
	assert_eq(FieldWork.clean_dig_parts(site["dig_parts"], 1),
		[{"wagon": 1, "seconds": 60.0}, {"wagon": 1, "seconds": 90.0}, {"wagon": 1, "seconds": 0.0}])


func test_what_is_not_a_whole_save_of_this_kind_reads_as_none() -> void:
	assert_eq(FieldSave.from_json("{not json"), {})
	var other := _sample()
	other["kind"] = "s1_train"
	assert_eq(FieldSave.from_json(FieldSave.to_json(other)), {}, "another kind")
	var old := _sample()
	old["version"] = FieldSave.VERSION + 1
	assert_eq(FieldSave.from_json(FieldSave.to_json(old)), {}, "another version")


func test_fractional_or_non_numeric_versions_are_not_whole_saves() -> void:
	# to_json writes an integer envelope, so edit the JSON data without that coercion.
	var data: Dictionary = JSON.parse_string(FieldSave.to_json(_sample()))
	for version in [2.5, "2", true, null, [], {}]:
		data["version"] = version
		assert_eq(FieldSave.from_json(JSON.stringify(data)), {}, "invalid version: " + str(version))
	for version in [1.0, 2.0]:
		data["version"] = version
		assert_false(FieldSave.from_json(JSON.stringify(data)).is_empty(), "an integral JSON number is allowed")


func test_bounds_rule_accepts_only_nonnegative_whole_numbers_or_absence() -> void:
	var saved: Dictionary = _sample()
	assert_eq(FieldSave.resume_opts(FieldSave.from_json(FieldSave.to_json(saved)))["bounds_rule"], 0)
	for rule: Variant in [0, 1, 99, 0.0, 1.0, 99.0]:
		saved["bounds_rule"] = rule
		assert_true(FieldSave._whole(saved), str(rule))
		var restored: Dictionary = FieldSave.from_json(FieldSave.to_json(saved))
		assert_false(restored.is_empty(), str(rule))
		assert_eq(FieldSave.resume_opts(restored)["bounds_rule"], int(rule))
	for rule: Variant in [-1, -1.0, 1.5, "1", true, false, null, [], {}, INF, -INF, NAN, 1.0e30]:
		saved["bounds_rule"] = rule
		assert_false(FieldSave._whole(saved), str(rule))
		assert_eq(FieldSave.from_json(FieldSave.to_json(saved)), {}, str(rule))


func test_side_path_rule_round_trips_and_absence_resumes_legacy() -> void:
	var saved: Dictionary = _sample()
	saved["start_opts"] = {"side_path_rule": 1}  # 전용 칸이 없던 저장은 시작 옵션보다 0을 우선한다.
	var legacy: Dictionary = FieldSave.from_json(FieldSave.to_json(saved))
	assert_false(legacy.is_empty())
	assert_eq(int(FieldSave.resume_opts(legacy).get("side_path_rule", -1)), 0)
	for rule: Variant in [0, 1, 0.0, 1.0]:
		saved["side_path_rule"] = rule
		assert_true(FieldSave._whole(saved), str(rule))
		var restored: Dictionary = FieldSave.from_json(FieldSave.to_json(saved))
		assert_false(restored.is_empty())
		assert_eq(int(restored.get("side_path_rule", -1)), int(rule))
		assert_eq(int(FieldSave.resume_opts(restored).get("side_path_rule", -1)), int(rule))


func test_side_path_rule_capture_keeps_new_and_resumed_rules() -> void:
	var fresh: FieldGame = _game()
	var fresh_save: Dictionary = FieldSave.capture(fresh)
	assert_eq(int(fresh_save.get("side_path_rule", -1)), 1)
	assert_false(fresh_save.get("start_opts", {}).has("side_path_rule"))
	var old: FieldGame = _game({"side_path_rule": 0})
	var saved: Dictionary = FieldSave.from_json(FieldSave.to_json(FieldSave.capture(old)))
	assert_eq(int(saved.get("side_path_rule", -1)), 0)
	assert_false(saved.get("start_opts", {}).has("side_path_rule"))
	var resumed: FieldGame = _game(FieldSave.resume_opts(saved))
	assert_eq(int(FieldSave.capture(resumed).get("side_path_rule", -1)), 0)


func test_side_path_rule_rejects_unknown_fractional_and_non_numeric_values() -> void:
	var saved: Dictionary = _sample()
	for rule: Variant in [-1, -1.0, 2, 99, 2.0, 0.5, 1.5, "1", true, false, null, [], {}, INF, -INF, NAN, 1.0e30]:
		saved["side_path_rule"] = rule
		assert_false(FieldSave._whole(saved), str(rule))
		assert_eq(FieldSave.from_json(FieldSave.to_json(saved)), {}, str(rule))


func test_invalid_side_path_rule_falls_back_to_the_previous_save() -> void:
	var previous: Dictionary = _sample()
	previous["side_path_rule"] = 0
	assert_true(FieldSave.write(previous, AT))
	var current: Dictionary = _sample()
	current["side_path_rule"] = 1
	current["clock"]["elapsed"] = 99.0
	assert_true(FieldSave.write(current, AT))
	for rule: Variant in [-1, 2, 1.5, "1", true, null, [], {}]:
		current["side_path_rule"] = rule
		var file := FileAccess.open(AT, FileAccess.WRITE)
		file.store_string(FieldSave.to_json(current))
		file.close()
		assert_eq(FieldSave.read(AT), previous, str(rule))


func test_furnish_seed_start_options_validate_whole_save() -> void:
	var saved: Dictionary = _sample()
	saved["start_opts"] = {"world_seed": "-9223372036854775808", "furnish_rule": 0}
	assert_true(FieldSave._whole(saved))
	assert_eq(FieldSave.from_json(FieldSave.to_json(saved)), saved)
	for rule: Variant in [-1, 1, 0.5, "0", true, null, INF, NAN]:
		var bad: Dictionary = saved.duplicate(true)
		bad["start_opts"]["furnish_rule"] = rule
		assert_false(FieldSave._whole(bad), "furnish_rule: %s" % str(rule))
		assert_eq(FieldSave.from_json(FieldSave.to_json(bad)), {}, "furnish_rule: %s" % str(rule))
	for seed: Variant in ["garbage", "", "+1", "01", "-0", "9223372036854775808", 1, 1.0]:
		var bad: Dictionary = saved.duplicate(true)
		bad["start_opts"]["world_seed"] = seed
		assert_false(FieldSave._whole(bad), "world_seed: %s" % str(seed))
		assert_eq(FieldSave.from_json(FieldSave.to_json(bad)), {}, "world_seed: %s" % str(seed))
	var missing: Dictionary = saved.duplicate(true)
	missing["start_opts"].erase("world_seed")
	missing["start_opts"]["furnish_rule"] = 1
	assert_false(FieldSave._whole_start(missing["start_opts"], 1), "supported rule 1 still requires a seed")
	missing["start_opts"]["world_seed"] = "0"
	assert_true(FieldSave._whole_start(missing["start_opts"], 1), "supported rule 1 with seed")
	var integral_float: Dictionary = saved.duplicate(true)
	integral_float["start_opts"]["furnish_rule"] = 0.0
	assert_true(FieldSave._whole(integral_float), "legacy integral JSON number")


## The seed check takes text only (_int_of_text): a field that wrote the seed as a number would send
## every real save to the backup. So the route's own seed text goes through a real field game,
## capture, the slot and back, and is still text the whole check takes.
func test_a_real_field_with_the_routes_seed_saves_and_reads_back_whole() -> void:
	var route_seed: String = RouteState.world_seed_for_run("run_1a")
	var a = _game({"world_seed": route_seed, "furnish_rule": RouteState.FURNISH_RULE})
	var saved: Dictionary = FieldSave.capture(a)
	assert_eq(saved.get("start_opts", {}).get("world_seed"), route_seed)
	assert_true(FieldSave.write(saved, AT))
	var back: Dictionary = FieldSave.read(AT)
	assert_false(back.is_empty(), "the slot reads whole, not nothing")
	var opts: Dictionary = back.get("start_opts", {})
	assert_true(opts.get("world_seed") is String)
	assert_eq(opts.get("world_seed"), route_seed)
	assert_eq(int(opts.get("furnish_rule", -1)), RouteState.FURNISH_RULE)
	assert_eq(FieldSave.resume_opts(back).get("world_seed"), route_seed)


func test_broken_furnish_seed_fields_fall_back_to_backup() -> void:
	var previous: Dictionary = _sample()
	previous["start_opts"] = {"world_seed": "-1", "furnish_rule": 0}
	assert_true(FieldSave.write(previous, AT))
	var current: Dictionary = previous.duplicate(true)
	current["clock"]["elapsed"] = 99.0
	assert_true(FieldSave.write(current, AT))
	for invalid_opts: Dictionary in [{"world_seed": "-1", "furnish_rule": 1},
			{"world_seed": "garbage", "furnish_rule": 0}]:
		current["start_opts"] = invalid_opts
		var file := FileAccess.open(AT, FileAccess.WRITE)
		assert_not_null(file)
		if file == null:
			return
		file.store_string(FieldSave.to_json(current))
		file.close()
		assert_eq(FieldSave.from_json(FieldSave.to_json(current)), {})
		assert_eq(FieldSave.read(AT), previous)


func test_legacy_field_save_without_furnish_seed_options_reads() -> void:
	var old: Dictionary = _sample()
	assert_true(FieldSave._whole(old))
	assert_true(FieldSave.write(old, AT))
	assert_eq(FieldSave.read(AT), old)
	old["start_opts"] = {}
	assert_true(FieldSave._whole(old))
	assert_eq(FieldSave.from_json(FieldSave.to_json(old)), old)


func test_invalid_bounds_rule_falls_back_to_the_previous_save() -> void:
	var previous: Dictionary = _sample()
	previous["bounds_rule"] = 1
	assert_true(FieldSave.write(previous, AT))
	var current: Dictionary = _sample()
	current["clock"]["elapsed"] = 99.0
	assert_true(FieldSave.write(current, AT))
	for rule: Variant in [-1, 1.5, "1", true, null, [], {}]:
		current["bounds_rule"] = rule
		var file := FileAccess.open(AT, FileAccess.WRITE)
		file.store_string(FieldSave.to_json(current))
		file.close()
		assert_eq(FieldSave.read(AT), previous, str(rule))


func test_required_nested_fields_must_have_the_expected_types() -> void:
	var cases: Array = [
		[["clock"], []], [["clock", "elapsed"], "12.5"], [["clock", "speed"], null],
		[["coal"], []], [["coal", "delivered"], {}], [["coal", "spent"], "0"],
		[["people"], {}], [["people", 0], []], [["people", 0, "pid"], null],
		[["people", 0, "pos"], "here"], [["people", 0, "level"], "0"],
		[["people", 0, "items"], []], [["people", 0, "items", "food"], "2"],
		[["people", 0, "hands"], {}], [["people", 0, "hands"], [null]], [["people", 0, "body"], []],
		[["zombies"], {}], [["zombies", 0, "id"], "3"], [["zombies", 0, "horde"], []],
		[["containers", "c1"], []], [["containers", "c1", "items"], {}],
		[["ground_items", 0, "n"], "1"], [["ammo", "pistol"], "7"],
		[["start_opts"], []], [["departure"], []],
	]
	for version in [1, 2]:
		for trial in cases:
			var d := _sample()
			d["version"] = version
			var path: Array = trial[0]
			var parent: Variant = d
			for key in path.slice(0, path.size() - 1):
				parent = parent[key]
			parent[path.back()] = trial[1]
			assert_eq(FieldSave.from_json(FieldSave.to_json(d)), {}, "v%d %s" % [version, str(path)])


func test_optional_legacy_fields_and_body_defaults_can_be_absent() -> void:
	for version in [1, 2]:
		var d := _sample()
		d["version"] = version
		d["people"][0]["body"] = {}
		assert_eq(FieldSave.from_json(FieldSave.to_json(d)), d, "body readers supply their old defaults")
		for key in ["people", "zombies", "containers", "spots", "ammo", "unloaded", "ground_items", "decisions", "departure"]:
			d.erase(key)
		assert_eq(FieldSave.from_json(FieldSave.to_json(d)), d, "defaulted collections and runtime stay optional")


func test_exact_saves_require_their_directly_read_runtime_fields() -> void:
	var saved := FieldSave.capture(_game())
	assert_false(FieldSave.from_json(FieldSave.to_json(saved)).is_empty())
	for key in ["spots", "levels", "mission", "components", "holdout_doors", "game"]:
		var broken := saved.duplicate(true)
		broken["runtime"].erase(key)
		assert_eq(FieldSave.from_json(FieldSave.to_json(broken)), {}, "runtime." + key)
	# zombie_system is read with a fallback (_restore_zombie_system): optional, but typed when there.
	var without_system := saved.duplicate(true)
	without_system["runtime"].erase("zombie_system")
	assert_false(FieldSave.from_json(FieldSave.to_json(without_system)).is_empty(), "runtime.zombie_system optional")
	var odd_system := saved.duplicate(true)
	odd_system["runtime"]["zombie_system"] = []
	assert_eq(FieldSave.from_json(FieldSave.to_json(odd_system)), {}, "runtime.zombie_system typed")
	for key in ["containers", "people", "zombies"]:
		var broken := saved.duplicate(true)
		broken.erase(key)
		assert_eq(FieldSave.from_json(FieldSave.to_json(broken)), {}, "exact save: " + key)


func test_a_v2_departure_requires_the_fields_used_to_build_the_stop() -> void:
	var d := _sample()
	d["departure"] = {
		"version": 2, "placeId": "bare", "departureId": "dep_1", "stopId": "stop-1",
		"roster": [{"id": "p1", "name": "Chief", "role": "chief", "comm": "guard", "rel": 0.0,
			"body": {}, "gear": {"hands": [], "items": {}, "bag": "pack", "wear": {}}, "hunger": 0, "sore": 0, "rest": 0}],
	}
	assert_false(FieldSave.from_json(FieldSave.to_json(d)).is_empty())
	for key in ["placeId", "departureId", "stopId", "roster"]:
		var broken := d.duplicate(true)
		broken["departure"].erase(key)
		assert_eq(FieldSave.from_json(FieldSave.to_json(broken)), {}, "departure." + key)
	var broken_gear := d.duplicate(true)
	broken_gear["departure"]["roster"][0]["gear"]["hands"] = {}
	assert_eq(FieldSave.from_json(FieldSave.to_json(broken_gear)), {}, "nested contract gear")


func test_the_slot_is_written_over_and_a_broken_one_falls_back() -> void:
	var first := _sample()
	assert_true(FieldSave.write(first, AT))
	var second := _sample()
	second["clock"]["elapsed"] = 99.0
	second["stop_id"] = "정차-2"
	assert_true(FieldSave.write(second, AT))
	assert_eq(FileAccess.get_file_as_string(AT), FieldSave.to_json(second))
	assert_eq(FieldSave.from_json(FileAccess.get_file_as_string(AT + ".bak")), first)
	assert_eq(FieldSave.read(AT)["clock"]["elapsed"], 99.0, "the last save is the one read")
	assert_false(FileAccess.file_exists(AT + ".tmp"))
	var f := FileAccess.open(AT, FileAccess.WRITE)
	f.store_string("{\"version\": 1, \"kind\": \"s2_fi")
	f.close()
	assert_eq(FieldSave.read(AT)["clock"]["elapsed"], 12.5, "a broken slot: the last whole one")
	FieldSave.clear(AT)
	assert_eq(FieldSave.read(AT), {}, "no save at all")


func test_a_cut_off_write_keeps_the_slot_and_its_backup_whole() -> void:
	assert_true(FieldSave.write(_sample(), AT))
	var previous := _sample()
	previous["clock"]["elapsed"] = 99.0
	assert_true(FieldSave.write(previous, AT))
	var slot_text := FileAccess.get_file_as_string(AT)
	var backup_text := FileAccess.get_file_as_string(AT + ".bak")
	var next := _sample()
	next["clock"]["elapsed"] = 150.0
	FieldSave._test_fail_step = "short"
	assert_false(FieldSave.write(next, AT), "a cut-off temporary file is not a save")
	assert_eq(FieldSave._test_fail_step, "", "the failure switches itself off")
	assert_eq(FileAccess.get_file_as_string(AT), slot_text, "the slot is untouched")
	assert_eq(FileAccess.get_file_as_string(AT + ".bak"), backup_text, "the backup is untouched")
	assert_false(FileAccess.file_exists(AT + ".tmp"))
	assert_eq(FieldSave.read(AT), previous, "the last whole save is still read")
	assert_true(FieldSave.write(next, AT), "the next write is whole without resetting the failure")
	assert_eq(FieldSave.read(AT), next)


func _assert_write_failure_preserves_slot(step: String) -> void:
	assert_true(FieldSave.write(_sample(), AT))
	var previous := _sample()
	previous["clock"]["elapsed"] = 99.0
	assert_true(FieldSave.write(previous, AT))
	var slot_bytes := FileAccess.get_file_as_bytes(AT)
	var backup_bytes := FileAccess.get_file_as_bytes(AT + ".bak")
	var next := _sample()
	next["clock"]["elapsed"] = 150.0
	FieldSave._test_fail_step = step
	assert_false(FieldSave.write(next, AT), step)
	assert_eq(FieldSave._test_fail_step, "", "one write only")
	assert_eq(FileAccess.get_file_as_bytes(AT), slot_bytes, "the latest slot stays in place")
	assert_eq(FileAccess.get_file_as_bytes(AT + ".bak"), backup_bytes, "the older backup is untouched")
	assert_false(FileAccess.file_exists(AT + ".broken"), "a read error does not quarantine a whole save")
	assert_false(FileAccess.file_exists(AT + ".tmp"))
	assert_eq(FieldSave.read(AT), previous, "read still picks the latest whole save after " + step)
	assert_true(FieldSave.write(next, AT), "the next write has no injected failure")
	assert_eq(FieldSave.read(AT), next)


func test_a_write_error_keeps_the_slot_and_its_backup_whole() -> void:
	_assert_write_failure_preserves_slot("write_error")


func test_same_length_tampering_keeps_the_previous_save() -> void:
	var changed := FieldSave.to_json(_sample()).to_utf8_buffer()
	var at := changed.find(46)
	assert_gte(at, 0, "the sample has a decimal point")
	changed[at] = 48
	assert_eq(changed.size(), FieldSave.to_json(_sample()).to_utf8_buffer().size())
	assert_false(FieldSave.from_json(changed.get_string_from_utf8()).is_empty(), "tampering remains parseable and structurally whole")
	_assert_write_failure_preserves_slot("tamper")


func test_a_previous_read_error_keeps_the_latest_slot_in_place() -> void:
	_assert_write_failure_preserves_slot("read_previous")


func test_a_temporary_rename_failure_still_reads_the_previous_save() -> void:
	assert_true(FieldSave.write(_sample(), AT))
	var previous := _sample()
	previous["clock"]["elapsed"] = 99.0
	assert_true(FieldSave.write(previous, AT))
	var next := _sample()
	next["clock"]["elapsed"] = 150.0
	FieldSave._test_fail_step = "rename_tmp"
	assert_false(FieldSave.write(next, AT))
	assert_eq(FieldSave._test_fail_step, "")
	assert_eq(FileAccess.get_file_as_string(AT), FieldSave.to_json(previous))
	assert_false(FileAccess.file_exists(AT + ".tmp"))
	assert_eq(FieldSave.read(AT), previous, "the whole slot moved to backup is restored/readable")
	assert_true(FieldSave.write(next, AT))
	assert_eq(FieldSave.read(AT), next)


func test_a_write_with_only_a_whole_backup_preserves_that_backup() -> void:
	var first := _sample()
	assert_true(FieldSave.write(first, AT))
	assert_eq(DirAccess.rename_absolute(AT, AT + ".bak"), OK)
	var backup_bytes := FileAccess.get_file_as_bytes(AT + ".bak")
	assert_eq(FieldSave.read(AT), first)
	var next := _sample()
	next["clock"]["elapsed"] = 150.0
	assert_true(FieldSave.write(next, AT))
	assert_eq(FileAccess.get_file_as_string(AT), FieldSave.to_json(next))
	assert_eq(FileAccess.get_file_as_bytes(AT + ".bak"), backup_bytes)
	assert_false(FileAccess.file_exists(AT + ".tmp"))
	assert_eq(FieldSave.read(AT), next)


func test_a_structurally_broken_slot_falls_back_and_preserves_the_backup_on_write() -> void:
	var first := _sample()
	assert_true(FieldSave.write(first, AT))
	var previous := _sample()
	previous["clock"]["elapsed"] = 99.0
	assert_true(FieldSave.write(previous, AT))
	var backup_bytes := FileAccess.get_file_as_bytes(AT + ".bak")
	var broken := _sample()
	broken.erase("clock")
	var broken_text := FieldSave.to_json(broken)
	var file := FileAccess.open(AT, FileAccess.WRITE)
	file.store_string(broken_text)
	file.close()
	assert_eq(FieldSave.from_json(broken_text), {})
	assert_eq(FieldSave.read(AT), first, "valid JSON with a missing clock must not hide the backup")
	var next := _sample()
	next["clock"]["elapsed"] = 150.0
	assert_true(FieldSave.write(next, AT))
	assert_eq(FileAccess.get_file_as_string(AT + ".broken"), broken_text)
	assert_eq(FileAccess.get_file_as_bytes(AT + ".bak"), backup_bytes)
	assert_false(FileAccess.file_exists(AT + ".tmp"))
	assert_eq(FieldSave.read(AT), next)


func test_writing_over_a_broken_slot_keeps_the_whole_backup() -> void:
	var first := _sample()
	assert_true(FieldSave.write(first, AT))
	var second := _sample()
	second["clock"]["elapsed"] = 99.0
	assert_true(FieldSave.write(second, AT))
	var backup_text := FileAccess.get_file_as_string(AT + ".bak")
	var f := FileAccess.open(AT + ".broken", FileAccess.WRITE)
	f.store_string("an older broken slot")
	f.close()
	var broken_text := "{\"version\": 1, \"kind\": \"s2_fi"
	f = FileAccess.open(AT, FileAccess.WRITE)
	f.store_string(broken_text)
	f.close()
	var next := _sample()
	next["clock"]["elapsed"] = 150.0
	assert_true(FieldSave.write(next, AT))
	assert_eq(FileAccess.get_file_as_string(AT + ".bak"), backup_text, "the whole backup is kept")
	assert_eq(FieldSave.from_json(backup_text), first)
	assert_eq(FileAccess.get_file_as_string(AT + ".broken"), broken_text, "the broken slot replaces the older one")
	assert_eq(FileAccess.get_file_as_string(AT), FieldSave.to_json(next))
	assert_eq(FieldSave.read(AT), next)
	assert_false(FileAccess.file_exists(AT + ".tmp"))


func test_clearing_the_slot_removes_its_broken_file_too() -> void:
	assert_true(FieldSave.write(_sample(), AT))
	assert_true(FieldSave.write(_sample(), AT))
	for suffix in [".tmp", ".broken"]:
		var f := FileAccess.open(AT + suffix, FileAccess.WRITE)
		f.store_string("left over")
		f.close()
		assert_true(FileAccess.file_exists(AT + suffix))
	FieldSave.clear(AT)
	for at in [AT, AT + ".tmp", AT + ".bak", AT + ".broken"]:
		assert_false(FileAccess.file_exists(at), "every file belonging to the slot is cleared")
	assert_eq(FieldSave.read(AT), {})


func test_a_field_is_captured_and_comes_back_the_same() -> void:
	var game = _game()
	var d := FieldSave.capture(game)
	assert_eq(d["kind"], FieldSave.KIND)
	assert_eq(d["seed"], 4)
	assert_eq(d["people"].size(), game.people.size())
	assert_eq(d["player_pid"], game.player.pid)
	assert_eq(d["people"][0]["pos"], game.people[0].position)
	assert_eq(FieldSave.from_json(FieldSave.to_json(d)), FieldSave.from_json(FieldSave.to_json(FieldSave.from_json(FieldSave.to_json(d)))), "a second trip changes nothing")


func test_with_the_switch_off_an_interrupt_writes_nothing() -> void:
	var game = _game({"field_save_path": AT})
	game.interrupt()
	assert_true(game.paused, "the field still stops")
	assert_false(FileAccess.file_exists(AT), "and nothing is saved")


func test_with_the_switch_on_an_interrupt_saves_the_field() -> void:
	var game = _game({"field_save": true, "field_save_path": AT})
	game.paused = true  # a pause the player chose: the app going away still saves
	game.interrupt()
	var d := FieldSave.read(AT)
	assert_eq(d["seed"], 4)
	assert_eq(d["people"].size(), game.people.size())


func test_the_departure_order_is_kept_whole_and_names_the_stop() -> void:
	var order = JSON.parse_string(FileAccess.get_file_as_string("res://tests/game/fixtures/field_v4/departure_skip_kept.json"))
	var game = _game({"departure": order, "receipt_id": "ret_test"})
	var d := FieldSave.from_json(FieldSave.to_json(FieldSave.capture(game)))
	assert_eq(d["departure"], order, "camelCase inside, nothing renamed or dropped")
	assert_eq(d["stop_id"], String(order["stopId"]))
	assert_eq(d["receipt_id"], "ret_test")
	assert_false(d.has("promises"), "promises live inside the departure order")


func test_the_field_is_resumed_only_while_its_return_is_not_taken_in() -> void:
	var d := _sample()
	assert_true(FieldSave.should_resume(d, {}), "a stop still being played")
	assert_false(FieldSave.should_resume({}, {}), "no save")
	assert_false(FieldSave.should_resume(d, {"ret_1": true}), "the train already took this return in")
	assert_false(FieldSave.should_resume(d, ["ret_1"]), "a list of ids reads the same")
	var ended := _sample()
	ended["phase"] = "ended"
	assert_false(FieldSave.should_resume(ended, {}), "a stop that ended goes back to the train")


func _full_game(extra: Dictionary = {}):
	var game = FieldGame.new()
	var opts := {"seed": 5, "raiders": false, "auto_pause": false}
	opts.merge(extra, true)
	game.opts = opts
	add_child_autofree(game)
	game.set_process(false)
	return game


func test_a_stop_left_mid_play_comes_back_as_it_was() -> void:
	var a = _full_game({"receipt_id": "ret_a"})
	var p = a.player
	p.position += Vector3(2.0, 0, 1.0)
	p.add_item("bandage", 3)
	var box_id := ""
	for key in a.data["containers"]:
		if not a.data["containers"][key]["locked"]:
			box_id = key
			break
	assert_ne(box_id, "")
	a.data["containers"][box_id]["searched"] = true
	a.data["containers"][box_id]["items"] = []
	var z: Dictionary = a.zombies.spawn("dead", p.position + Vector3(3.0, 0, 0))
	a.zombies.kill(z)
	a.clock.elapsed = 123.0
	a.ammo["pistol"] = 2
	a.receipt.place_note("manholeBlocked", true)
	a.receipt.person("bitten", p.pid)
	var d := FieldSave.from_json(FieldSave.to_json(FieldSave.capture(a)))
	assert_true(FieldSave.should_resume(d, {}))
	var b = _full_game(FieldSave.resume_opts(d))
	assert_eq(b.rng.seed, a.rng.seed)
	assert_almost_eq(b.clock.elapsed, 123.0, 0.001)
	assert_true(b.player.position.is_equal_approx(p.position), "where the player stood")
	assert_eq(int(b.player.items.get("bandage", 0)), int(p.items.get("bandage", 0)))
	assert_true(b.data["containers"][box_id]["searched"], "a searched box stays searched")
	assert_eq(int(b.ammo["pistol"]), 2)
	var back: Dictionary = b.zombies.find(int(z["id"]))
	assert_false(back.is_empty(), "the same body, the same id")
	assert_eq(back["state"], "dead")
	assert_gt(b.zombies.next_id, int(z["id"]), "new bodies get new ids")
	var said: Dictionary = b.receipt.to_dict()
	assert_true(bool(said["placeState"].get("manholeBlocked", false)), "what the receipt gathered comes back")
	assert_true((said["people"]["bitten"] as Array).has(p.pid))
	assert_eq(b.arrive_t, -1.0, "the train is already in")
	assert_eq(String(b.opts.get("receipt_id", "")), "ret_a")


func test_without_a_save_handed_over_the_field_starts_fresh() -> void:
	var a = _game()
	a.clock.elapsed = 50.0
	assert_true(FieldSave.write(FieldSave.capture(a), AT))
	var b = _game({"field_save_path": AT})
	assert_almost_eq(b.clock.elapsed, 0.0, 0.001, "a file on disk alone changes nothing")


func test_new_lunger_share_round_trips_with_assignments_clocks_and_dice() -> void:
	var a = _game({"act": "act1", "act_progress": 9.0 / 12.0})
	var z: Dictionary = a.zombies.spawn("dead", a.player.position + Vector3(3, 0, 0))
	z["lunger"] = true
	z["lunged"] = true
	z["state"] = "chase"
	z["dash_t"] = 0.7
	z["dash_dir"] = Vector3.RIGHT
	z["spent_t"] = 0.25
	var risen: Dictionary = a.zombies.add_rising(a.player.position + Vector3(4, 0, 0), "")
	var saved: Dictionary = FieldSave.from_json(FieldSave.to_json(FieldSave.capture(a)))
	var system: Dictionary = saved["runtime"]["zombie_system"]
	assert_almost_eq(float(system["lunger_share"]), 0.05, 0.000000001)
	assert_false(system.has("lungers_on"), "new saves store only the share")
	var opts: Dictionary = FieldSave.resume_opts(saved)
	opts[LungerRules.OPTION] = true  # Saved share wins over the rebuilt field (383, 387, 134).
	var b = _game(opts)
	assert_eq(b.zombies.lunger_share, a.zombies.lunger_share)
	assert_eq(b.zombies.lunge_rng.state, a.zombies.lunge_rng.state)
	assert_eq(b.rng.state, a.rng.state)
	var back: Dictionary = b.zombies.find(int(z["id"]))
	assert_true(back["lunger"])
	assert_true(back["lunged"])
	assert_eq(back["dash_t"], z["dash_t"])
	assert_eq(back["dash_dir"], z["dash_dir"])
	assert_eq(back["spent_t"], z["spent_t"])
	var risen_back: Dictionary = b.zombies.find(int(risen["id"]))
	assert_eq(risen_back["lunger"], risen["lunger"])
	assert_eq(risen_back["rise_t"], risen["rise_t"])
	var next_a: Dictionary = a.zombies.spawn("dead", a.player.position)
	var next_b: Dictionary = b.zombies.spawn("dead", b.player.position)
	assert_eq(next_b["id"], next_a["id"])
	assert_eq(next_b["lunger"], next_a["lunger"])
	var rising_a: Dictionary = a.zombies.add_rising(a.player.position, "")
	var rising_b: Dictionary = b.zombies.add_rising(b.player.position, "")
	assert_eq(rising_b["lunger"], rising_a["lunger"])
	assert_eq(b.zombies.lunge_rng.state, a.zombies.lunge_rng.state)
	assert_eq(b.rng.state, a.rng.state)


func test_old_loud_sound_pace_is_restored_only_in_the_prologue() -> void:
	# Old saves can hold the old loud pace while the clue's clock is still running.
	var cases: Array = [
		["investigate", "sound", 1.35, 1.05],
		["chase", "sound", 1.35, 1.35],
		["attack", "sound", 1.35, 1.35],
		["investigate", "scent", 1.35, 1.35],
		["investigate", "sound", 1.05, 1.05],
		["horde", "sound", 1.35, 1.35],
		["investigate", "sound", 1.2, 1.2],
	]
	for act: String in ["prologue", "act1", "act2", "act3"]:
		var a = _game({"act": act})
		a.zombies.list.clear()
		for row: Array in cases:
			var z: Dictionary = a.zombies.spawn("dead", a.player.position + Vector3(3, 0, 0))
			z["state"] = row[0]
			z["clue_kind"] = row[1]
			z["speed"] = float(row[2])
			z["target"] = z["pos"] + Vector3(10, 0, 0)
			z["clue_left"] = 90.0
		var saved: Dictionary = FieldSave.from_json(FieldSave.to_json(FieldSave.capture(a)))
		assert_true(FieldSave.exact(saved), "the whole running state is restored")
		var b = _game(FieldSave.resume_opts(saved))
		for i in cases.size():
			var row: Array = cases[i]
			var before: Dictionary = saved["zombies"][i]
			var back: Dictionary = b.zombies.find(int(before["id"]))
			var want: float = float(row[3] if act == "prologue" else row[2])
			assert_eq(float(back["speed"]), want, "%s %s %s at %s" % [act, row[0], row[1], row[2]])
			assert_eq(back["state"], row[0], "the saved state stays")
			assert_eq(back["clue_kind"], row[1], "the saved clue stays")
			assert_eq(float(back["clue_left"]), 90.0, "the saved clue's clock stays")
			assert_eq(float(before["speed"]), float(row[2]), "migration leaves the input untouched")


func test_old_v2_lungers_on_true_and_false_restore_without_the_removed_property() -> void:
	var a = _game()
	for was_on: bool in [true, false]:
		var saved: Dictionary = FieldSave.from_json(FieldSave.to_json(FieldSave.capture(a)))
		var system: Dictionary = saved["runtime"]["zombie_system"]
		system.erase("lunger_share")
		system["lungers_on"] = was_on
		var opts: Dictionary = FieldSave.resume_opts(saved)
		opts["act"] = "act3"
		var b = _game(opts)
		assert_eq(float(b.zombies.lunger_share), LungerRules.SHARE if was_on else 0.0)
		assert_eq(b.zombies.lunge_rng.state, a.zombies.lunge_rng.state)
		assert_true(system.has("lungers_on"), "migration leaves the input untouched")


func test_new_share_wins_over_an_old_switch_even_when_zero() -> void:
	var a = _game()
	var saved: Dictionary = FieldSave.from_json(FieldSave.to_json(FieldSave.capture(a)))
	saved["runtime"]["zombie_system"]["lunger_share"] = 0.0
	saved["runtime"]["zombie_system"]["lungers_on"] = true
	var b = _game(FieldSave.resume_opts(saved))
	assert_eq(float(b.zombies.lunger_share), 0.0, "presence, not truthiness, chooses the new field")


func test_missing_v2_switch_or_system_keeps_the_start_share() -> void:
	var a = _game()
	for missing_system: bool in [false, true]:
		var saved: Dictionary = FieldSave.from_json(FieldSave.to_json(FieldSave.capture(a)))
		if missing_system:
			saved["runtime"].erase("zombie_system")
		else:
			saved["runtime"]["zombie_system"].erase("lunger_share")
		var opts: Dictionary = FieldSave.resume_opts(saved)
		opts[LungerRules.OPTION] = true
		var b = _game(opts)
		assert_eq(float(b.zombies.lunger_share), LungerRules.SHARE, "the start's forced share stays, as the old switch did")


func test_v1_and_grid_fallback_keep_the_start_share() -> void:
	var a = _game()
	for legacy: bool in [true, false]:
		var saved: Dictionary = FieldSave.from_json(FieldSave.to_json(FieldSave.capture(a)))
		if legacy:
			saved["version"] = 1
			saved.erase("runtime")
		else:
			saved["runtime"]["levels"][0]["width"] += 1
		var opts: Dictionary = FieldSave.resume_opts(saved)
		opts[LungerRules.OPTION] = true
		var b = _game(opts)
		assert_eq(float(b.zombies.lunger_share), LungerRules.SHARE, "the start's forced share stays, as the old switch did")


## The start's own share: the prologue's 0, act 1 slot 10's 0.05, or the forced 0.1 (383, 387, 134).
func _resume_with_start(saved: Dictionary, start: Dictionary):
	var opts: Dictionary = FieldSave.resume_opts(saved)
	opts.merge(start, true)
	return _game(opts)


const STARTS: Array = [
	[{"act": "prologue", "act_progress": 0.5, "lungers": false}, 0.0],
	[{"act": "act1", "act_progress": 0.75, "lungers": false}, 0.05],
	[{"act": "act1", "act_progress": 0.75, "lungers": true}, 0.1],
]


func test_a_saved_share_that_is_not_a_share_keeps_the_start_share() -> void:
	for bad: float in [NAN, INF, -INF, -0.1, 1.5]:
		var a = _game()
		a.zombies.lunger_share = bad
		var saved: Dictionary = FieldSave.from_json(FieldSave.to_json(FieldSave.capture(a)))
		for start: Array in STARTS:
			var b = _resume_with_start(saved, start[0])
			assert_almost_eq(float(b.zombies.lunger_share), float(start[1]), 0.000000001, "%s falls back to the start's own share" % bad)


func test_missing_share_v1_and_grid_fallback_keep_each_start_share() -> void:
	var a = _game()
	for way: String in ["missing", "v1", "grid"]:
		var saved: Dictionary = FieldSave.from_json(FieldSave.to_json(FieldSave.capture(a)))
		if way == "missing":
			saved["runtime"]["zombie_system"].erase("lunger_share")
		elif way == "v1":
			saved["version"] = 1
			saved.erase("runtime")
		else:
			saved["runtime"]["levels"][0]["width"] += 1
		for start: Array in STARTS:
			var b = _resume_with_start(saved, start[0])
			assert_almost_eq(float(b.zombies.lunger_share), float(start[1]), 0.000000001, "%s keeps the start's own share" % way)


func test_the_slice_marker_survives_capture_and_resume_options() -> void:
	var game = _game({"slice": true, "field_save": true, "field_save_path": AT})
	var saved: Dictionary = FieldSave.from_json(FieldSave.to_json(FieldSave.capture(game)))
	assert_true(bool(saved["start_opts"]["slice"]))
	var resumed: Dictionary = FieldSave.resume_opts(saved)
	assert_true(bool(resumed["slice"]))
	assert_false(saved["start_opts"].has("field_save_path"))


func test_grid_fallback_keeps_coal_totals_loads_and_wagon_progress() -> void:
	var a = _full_game()
	a.zombies.list.clear()
	a.pending_spawn.clear()
	a.player.position = a.work.position_of("work_site")
	a.work.update(1.0)
	assert_true(a.work.start())
	a.work.update(FieldWork.ESCORT_LEAD)
	var workers: Array = []
	for person in a.crew:
		if person.role == "worker":
			workers.append(person)
	var state: Dictionary = a.work._site("work_site")
	state["dig_parts"] = [{"wagon": 0, "seconds": 60.0}, {"wagon": 1, "seconds": 30.0}]
	a.work._begin_dig(workers[0], "work_site")
	workers[0].action_t = 24.0
	workers[1].brain["load"] = 0.25
	workers[1].brain["load_kind"] = "coal"
	workers[1].brain["job"] = "carry"
	a.work.dropped.append({"pos": a.player.position, "kind": "coal", "n": 0.25})
	a.data["wagons"][0]["coal"] = 9.5
	a.data["wagons"][1]["coal"] = 8.0
	a.actions.coal_delivered = 2.0
	a.actions.coal_spent = 0.5
	var saved: Dictionary = FieldSave.from_json(FieldSave.to_json(FieldSave.capture(a)))
	saved["runtime"]["levels"][0]["width"] += 1
	var b = _full_game(FieldSave.resume_opts(saved))
	assert_eq(FieldWork.wagon_coal(b.data) + b.actions.coal_delivered, 19.5)
	assert_eq(b.actions.coal_spent, 0.5)
	var carrier = b.work._person(workers[1].pid)
	assert_eq(float(carrier.brain["load"]), 0.25)
	assert_eq(carrier.brain["job"], "carry")
	assert_eq(float(b.work.dropped[0]["n"]), 0.25)
	assert_eq(FieldWork.wagon_coal(b.data) + b.actions.coal_delivered +
		float(carrier.brain["load"]) + float(b.work.dropped[0]["n"]), 20.0)
	var back: Dictionary = b.work._site("work_site")
	assert_eq(back["dig_parts"], [{"wagon": 1, "seconds": 30.0}, {"wagon": 0, "seconds": 66.0}])
	assert_true(back["dig_active"].is_empty(), "old grid callbacks become saved seconds")
	assert_eq(b.work.phase(), "working")
	var digger = b.work._person(workers[0].pid)
	b.work._begin_dig(digger, "work_site")
	assert_eq(digger.action_total, 24.0)
	assert_eq(float(digger.brain["dig_from"]), 66.0)


func test_grid_fallback_with_a_different_wagon_count_uses_the_saved_coal_pool() -> void:
	var a = _full_game()
	a.data["wagons"][0]["coal"] = 3.0
	a.data["wagons"][1]["coal"] = 4.0
	a.actions.coal_delivered = 2.0
	var state: Dictionary = a.work._site("work_site")
	state["dig_wagon"] = 0
	state["dig_parts"] = [{"wagon": 0, "seconds": 60.0}]
	var saved: Dictionary = FieldSave.from_json(FieldSave.to_json(FieldSave.capture(a)))
	saved["runtime"]["levels"][0]["width"] += 1
	saved["runtime"]["wagon_coal"].pop_back()
	saved["runtime"]["wagon_ids"].pop_back()
	var b = _full_game(FieldSave.resume_opts(saved))
	assert_eq(FieldWork.wagon_coal(b.data), 7.0)
	assert_eq(FieldWork.wagon_coal(b.data) + b.actions.coal_delivered, 9.0)
	assert_true(b.work._site("work_site")["dig_parts"].is_empty())
	assert_eq(int(b.work._site("work_site")["dig_wagon"]), -1)


func test_grid_fallback_rejects_changed_wagon_ids_even_at_the_same_count() -> void:
	var a = _full_game()
	a.data["wagons"][0]["coal"] = 3.0
	a.data["wagons"][1]["coal"] = 4.0
	var state: Dictionary = a.work._site("work_site")
	state["dig_wagon"] = 0
	state["dig_parts"] = [{"wagon": 0, "seconds": 60.0}]
	var saved: Dictionary = FieldSave.from_json(FieldSave.to_json(FieldSave.capture(a)))
	saved["runtime"]["levels"][0]["width"] += 1
	saved["runtime"]["wagon_ids"][0] = "changed_wagon"
	var b = _full_game(FieldSave.resume_opts(saved))
	assert_eq(FieldWork.wagon_coal(b.data), 7.0)
	assert_eq(float(b.data["wagons"][0]["coal"]), 7.0)
	assert_eq(float(b.data["wagons"][1]["coal"]), 0.0)
	assert_true(b.work._site("work_site")["dig_parts"].is_empty())


func test_grid_fallback_without_wagon_counts_deducts_coal_already_removed() -> void:
	var a = _full_game()
	a.actions.coal_delivered = 2.0
	var saved: Dictionary = FieldSave.from_json(FieldSave.to_json(FieldSave.capture(a)))
	saved["runtime"]["levels"][0]["width"] += 1
	saved["runtime"].erase("wagon_coal")
	saved["runtime"].erase("wagon_ids")
	var b = _full_game(FieldSave.resume_opts(saved))
	assert_eq(FieldWork.wagon_coal(b.data), 18.0)
	assert_eq(FieldWork.wagon_coal(b.data) + b.actions.coal_delivered, 20.0)


func test_grid_fallback_without_work_wagons_keeps_the_saved_coal_as_a_pile() -> void:
	var a = _full_game()
	a.data["wagons"][0]["coal"] = 3.0
	a.data["wagons"][1]["coal"] = 4.0
	a.actions.coal_delivered = 2.0
	var saved: Dictionary = FieldSave.from_json(FieldSave.to_json(FieldSave.capture(a)))
	saved["runtime"]["levels"][0]["width"] += 1
	var b = _full_game()
	b.data["wagons"] = []
	FieldSave.apply(b, saved)
	assert_eq(FieldWork.wagon_coal(b.data), 0.0)
	assert_eq(b.work.dropped.size(), 1)
	assert_eq(b.work.dropped[0]["kind"], "coal")
	assert_eq(float(b.work.dropped[0]["n"]), 7.0)
	assert_eq(float(b.work.dropped[0]["n"]) + b.actions.coal_delivered, 9.0)


func test_recovery_clocks_round_trip_after_fatigue_and_ally_rest() -> void:
	for ally: bool in [false, true]:
		var game: FieldGame = _game()
		var p: Person = game.player
		if ally:
			for other: Person in game.people:
				if not is_same(other, game.player) and other.team == game.player.team:
					p = other
					break
			assert_false(is_same(p, game.player), "fixture needs a companion")
		p.hands = [{"id": "axe", "quality": "factory", "condition": 1.0, "loaded": 0}]
		p.body.exhaustion = Stamina.FATIGUE_LIGHT * p.body._stamina_share() - 0.000001
		var before_mult: float = float(p.mults()["swing"])
		var own: Array = [{"name": "p_stand"}, {"name": "p_swing_one"}, {"name": "p_swing_back"}]
		var note: Dictionary = {}
		game.combat.start_swing(p, {})
		assert_gt(p.strike_t, 0.0)
		Visual.motion_of(p, note, 0.0, [], own)
		var wind: float = p.strike_t
		game.clock.elapsed += wind
		game.combat.update(wind)
		assert_lt(float(p.mults()["swing"]), before_mult, "the attack crosses a fatigue boundary")
		Visual.motion_of(p, note, wind, [], own)
		assert_true(p.has_meta(Pose.RECOVER_WAIT))
		assert_true(p.has_meta(Pose.RECOVER_RELEASE))
		if not p.has_meta(Pose.RECOVER_WAIT) or not p.has_meta(Pose.RECOVER_RELEASE):
			continue
		var wait: float = float(p.get_meta(Pose.RECOVER_WAIT))
		var release: float = float(p.get_meta(Pose.RECOVER_RELEASE))
		if ally:
			assert_gt(p.swing_t, wait, "random rest remains in the rule wait")
		var original: Array = Pose.swing_state(p)
		var duration: float = Pose.recovery_duration(p, float(p.get_meta(Pose.SWING)))
		var saved: Dictionary = FieldSave.from_json(FieldSave.to_json(FieldSave.capture(game)))
		p.set_meta(Pose.RECOVER_WAIT, 99.0)
		p.set_meta(Pose.RECOVER_RELEASE, 99.0)
		FieldSave.apply(game, saved)
		assert_almost_eq(float(p.get_meta(Pose.RECOVER_WAIT)), wait, 0.000001)
		assert_almost_eq(float(p.get_meta(Pose.RECOVER_RELEASE)), release, 0.000001)
		assert_eq(Pose.swing_state(p), original)
		assert_almost_eq(Pose.recovery_duration(p, float(p.get_meta(Pose.SWING))), duration, 0.000001)
		for row: Dictionary in saved["people"]:
			var metadata: Dictionary = row.get("meta", {})
			metadata.erase(Pose.RECOVER_WAIT)
			metadata.erase(Pose.RECOVER_RELEASE)
		FieldSave.apply(game, saved)
		assert_false(p.has_meta(Pose.RECOVER_WAIT), "old saves clear existing clocks")
		assert_false(p.has_meta(Pose.RECOVER_RELEASE), "old saves clear existing clocks")
