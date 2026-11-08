extends GutTest
const Brain = preload("res://game/sim/wide_bot_brain.gd")
const Record = preload("res://game/sim/wide_proto_record.gd")
const Game = preload("res://game/field_game.gd")
const Drive = preload("res://tools/_wide_proto_drive.gd")
const Bot = preload("res://tools/_wide_bot.gd")


class DeadWorld:
	extends RefCounted
	var rng := RandomNumberGenerator.new()
	func level_of(_at: Vector3) -> int:
		return 0
	func level_y(_level: int) -> float:
		return 0.0


func test_pick_house_empty_ties_visited_and_unreachable() -> void:
	assert_eq(Brain.pick_next_house([], {}), -1)
	assert_eq(Brain.pick_next_house([null, {}, {"id": 3, "path_m": "bad", "boxes_left": 2}], {}), -1)
	var rows := [{"id": 5, "path_m": 9.0, "boxes_left": 1}, {"id": 2, "path_m": 9.0, "boxes_left": 2},
		{"id": 1, "path_m": INF, "boxes_left": 3}, {"id": 0, "path_m": 0.0, "boxes_left": 0}]
	assert_eq(Brain.pick_next_house(rows, {}), 2)
	assert_eq(Brain.pick_next_house(rows, {2: true}), 5)
	assert_eq(Brain.pick_next_house(rows, {2: true, 5: true}), -1)


func test_back_exact_capacity_exact_time_and_next_item() -> void:
	assert_true(Brain.should_go_back(8, 8, 100, 20, 30))
	assert_false(Brain.should_go_back(7, 8, 50, 20, 30))
	assert_true(Brain.should_go_back(7, 8, 49.9, 20, 30))
	assert_false(Brain.should_go_back(7, 8, 100, 20, 30, 1))
	assert_true(Brain.should_go_back(7.1, 8, 100, 20, 30, 1))
	assert_true(Brain.should_go_back(0, 8, 100, INF, 30))


func test_take_keeps_order_and_never_exceeds_capacity() -> void:
	var items := ["plank", "symbol_bell", "cloth", "plank"]
	assert_eq(Brain.take_items(items, 2.2), ["plank", "cloth", "plank"])
	assert_eq(Brain.take_items(items, 1.0), ["plank"])
	assert_eq(Brain.take_items([], 8), [])
	assert_eq(Brain.take_items(items, -1), [])
	assert_eq(items, ["plank", "symbol_bell", "cloth", "plank"])


## 열차 왕복 번(코디 12): 하역 번 + (마지막 하역·정차 시작 뒤 집에 들어갔으면 1). 하역으로 끝난 정차는 하역 번 그대로.
func test_round_trips_count_the_open_last_leg_only_when_it_left_the_train() -> void:
	var start := Record.begin("houses_03", [1, 2], Vector3.ZERO, {"playtest_record": true, "driver": "bot"})
	assert_eq(Record.summary(start)["train_round_trips"], 0, "아무 데도 안 감")
	assert_true(Record.summary(start)["ended_at_train"])
	var s := Record.reduce(start, {"kind": "enter", "building": 1})
	assert_eq(Record.summary(s)["train_round_trips"], 1, "열차 -> 집, 끝 토막 열림 = 왕복 하나")
	assert_false(Record.summary(s)["ended_at_train"])
	s = Record.reduce(s, {"kind": "unload", "items": 3})
	assert_eq(Record.summary(s)["train_round_trips"], 1, "하역으로 끝남 = 하역 번")
	assert_true(Record.summary(s)["ended_at_train"])
	s = Record.reduce(s, {"kind": "enter", "building": 2})
	assert_eq(Record.summary(s)["train_round_trips"], 2, "하역 뒤 다시 집 = 하역 번 + 1")
	s = Record.reduce(s, {"kind": "unload", "items": 0})
	assert_eq(Record.summary(s)["train_round_trips"], 2, "빈 하역은 하역이 아님")
	s = Record.reduce(s, {"kind": "enter", "building": 99})
	s = Record.reduce(Record.reduce(s, {"kind": "unload", "items": 1}), {"kind": "enter", "building": 99})
	assert_eq(Record.summary(s)["train_round_trips"], 2, "지도 집 목록 밖 건물은 집에 든 것으로 안 셈")
	assert_eq(Record.summary(s)["unload_trips"], 2)


func test_record_opt_in_and_human_bot_use_identical_fields() -> void:
	assert_eq(Record.begin("houses_03", [], Vector3.ZERO), {})
	assert_eq(Record.begin("houses_03", [], Vector3.ZERO, {"playtest_record": false}), {})
	assert_false(Record.begin(Record.PLACE_ID, [], Vector3.ZERO).is_empty())
	assert_false(Record.begin(Record.PLACE_ID, [], Vector3.ZERO, {"playtest_record": false}).is_empty())
	var human := Record.begin("houses_03", [1], Vector3.ZERO, {"playtest_record": true, "seed": 575, "driver": "human"})
	var bot := Record.begin("houses_03", [1], Vector3.ZERO, {"playtest_record": true, "seed": 575, "driver": "bot"})
	var a := Record.summary(human)
	var b := Record.summary(bot)
	assert_eq(a.keys(), b.keys())
	assert_eq(a["place_id"], "houses_03")
	assert_eq(a["seed"], 575)
	assert_eq(a["driver"], "human")
	assert_eq(b["driver"], "bot")
	a.erase("driver")
	b.erase("driver")
	assert_eq(a, b)
	assert_eq(Drive.menu_settings("houses_03", {"driver": "bot"})["place_no"], 3)
	assert_eq(Drive.menu_settings(Record.PLACE_ID)["driver"], "human")
	var menu := Drive.menu_settings(Record.PLACE_ID)
	var human_record := Record.new()
	human_record.start({"place_id": Record.PLACE_ID, "buildings": []}, menu, 975)
	assert_eq(Record.summary(human_record.state)["seed"], 975)
	assert_eq(Record.summary(human_record.state)["driver"], "human")
	var off_record := Record.new()
	off_record.start({"place_id": "houses_03", "buildings": []}, {}, 975)
	assert_eq(off_record.state, {})


func test_record_time_end_and_write_guard() -> void:
	var initial := Record.begin("houses_03", [1], Vector3.ZERO, {"playtest_record": true, "seed": 4})
	var state := Record.reduce(initial, {"kind": "time", "walk_s": 2.0, "search_s": 3.0})
	state = Record.reduce(state, {"kind": "tick", "elapsed": 10.0})
	state = Record.reduce(state, {"kind": "end", "elapsed": 11.0, "late": true})
	var summary := Record.summary(state)
	assert_eq(summary["walk_s"], 2.0)
	assert_eq(summary["search_s"], 3.0)
	assert_eq(summary["stop_s"], 11.0)
	assert_true(summary["late"])
	assert_eq(Record.summary(initial)["stop_s"], 0.0)
	var writes: Array = []
	var writer := func(path: String, body: Dictionary) -> Error:
		writes.append([path, body])
		return OK
	var clock := func() -> String: return "test"
	assert_eq(Record.finish({}, clock, writer), OK)
	assert_eq(writes.size(), 0)
	assert_eq(Record.finish(state, clock, writer), OK)
	assert_eq(writes[0][1], summary)


func test_dead_off_is_explicit_and_all_spawn_paths_stay_empty() -> void:
	var world := DeadWorld.new()
	var normal = Game.make_playtest_zombies({})
	var off = Game.make_playtest_zombies({"playtest_no_dead": true})
	normal.game = world
	off.game = world
	normal.spawn("dead", Vector3.ZERO)
	assert_eq(normal.list.size(), 1)
	off.spawn("dead", Vector3.ZERO)
	off.spawn("dead", Vector3.ZERO, {"target": Vector3.ONE})
	off.add_rising(Vector3.ZERO, "test")
	assert_eq(off.list.size(), 0)
	normal.free()
	off.free()


func test_bot_arguments_and_failures_are_explicit() -> void:
	var good := PackedStringArray(["--map=houses_03", "--seed=7", "--dead=off", "--out=C:/시험 폴더"])
	var options := Bot.arguments(good)
	assert_eq(options["limit-s"], 900.0)
	assert_eq(options["seed"], 7)
	assert_eq(options["out"], "C:/시험 폴더")
	assert_true(Bot.arguments(PackedStringArray()).has("error"))
	for bad in ["--limit-s=0", "--limit-s=-1", "--limit-s=NaN", "--unknown=x"]:
		var args := good.duplicate()
		args.append(bad)
		assert_true(Bot.arguments(args).has("error"))


func _shut(cells: Dictionary) -> Callable:
	return func(lv: int, c: Vector2i) -> bool: return cells.has(Vector3i(c.x, lv, c.y))


func _floor_of(at: Vector3) -> int:
	return int(floorf(at.y / 3.0 + 0.01))


func test_first_blocked_finds_the_shut_door_between_two_path_points() -> void:
	var brain = preload("res://game/sim/wide_bot_brain.gd")
	# houses_03 씨앗 575: 위층 (57,94)에서 (57,92)로 가는 길이 닫힌 문 (57,93)을 지난다.
	var path := PackedVector3Array([Vector3(57.5, 3.0, 92.5), Vector3(56.5, 3.0, 91.5), Vector3(56.5, 3.0, 88.5)])
	var shut := _shut({Vector3i(57, 1, 93): true})
	assert_eq(brain.first_blocked(Vector3(57.5, 3.0, 94.0), path, shut, _floor_of), {"cell": Vector2i(57, 93), "level": 1})
	var ground := PackedVector3Array([Vector3(57.5, 0.0, 92.5)])
	assert_eq(brain.first_blocked(Vector3(57.5, 0.0, 94.0), ground, shut, _floor_of), {}, "the same cell on another floor is not shut")
	assert_eq(brain.first_blocked(Vector3(57.5, 3.0, 94.0), PackedVector3Array(), shut, _floor_of), {}, "no path, nothing crossed")


func test_first_blocked_takes_the_stair_hop_without_crossing_cells() -> void:
	var brain = preload("res://game/sim/wide_bot_brain.gd")
	# 땅층 (10,8)에서 계단 (10,10)까지, 같은 자리 위층으로 한 번, 위층에서 (10,12)까지.
	var path := PackedVector3Array([Vector3(10.5, 0.0, 10.5), Vector3(10.5, 3.0, 10.5), Vector3(10.5, 3.0, 12.5)])
	var start := Vector3(10.5, 0.0, 8.5)
	assert_eq(brain.first_blocked(start, path, _shut({Vector3i(10, 0, 11): true}), _floor_of), {}, "a shut ground cell under the upstairs leg is not on the way")
	assert_eq(brain.first_blocked(start, path, _shut({Vector3i(10, 1, 11): true}), _floor_of), {"cell": Vector2i(10, 11), "level": 1})
	assert_eq(brain.first_blocked(start, path, _shut({Vector3i(10, 0, 9): true}), _floor_of), {"cell": Vector2i(10, 9), "level": 0})
	assert_eq(brain.first_blocked(start, PackedVector3Array([Vector3(INF, 0.0, 1.0)]), _shut({}), _floor_of).get("error"), "point")
	assert_eq(brain.first_blocked(start, path, Callable(), _floor_of).get("error"), "callable")

## 층 칸: 땅층 아닌 층(위층·지하)의 뒤진 시간·방·상자는 upper_ 칸에, 땅층 몫과 더하면 전체 칸과 같다.
func test_record_upper_floor_fields_add_up_with_ground() -> void:
	var state := Record.begin("houses_03", [4, 8], Vector3.ZERO, {"playtest_record": true})
	for e: Dictionary in [
		{"kind": "time", "search_s": 2.0, "level": 0},
		{"kind": "time", "search_s": 3.0, "level": 1},
		{"kind": "time", "search_s": 4.0, "level": -1},
		{"kind": "time", "search_s": 1.5},
		{"kind": "time", "walk_s": 9.0, "level": 2},
		{"kind": "search", "id": "a", "level": 0},
		{"kind": "search", "id": "b", "level": 1},
		{"kind": "search", "id": "b", "level": 1},
		{"kind": "search", "id": "c", "level": 2},
		{"kind": "search", "id": "d"},
		{"kind": "move", "position": Vector3(1, 0, 1), "building": 4, "level": 0, "room": 3},
		{"kind": "move", "position": Vector3(1, 3, 1), "building": 4, "level": 1, "room": 3},
		{"kind": "enter", "position": Vector3(2, 3, 1), "building": 4, "level": 1, "room": 3},
		{"kind": "move", "position": Vector3(1, 3, 2), "building": 4, "level": 1, "room": -1},
		{"kind": "move", "position": Vector3(1, 6, 1), "building": 4, "level": 2, "room": 3},
		{"kind": "move", "position": Vector3(1, -3, 1), "building": 8, "level": -1, "room": 7},
		{"kind": "move", "position": Vector3(5, 3, 5), "building": 99, "level": 1, "room": 9},
	]:
		state = Record.reduce(state, e)
	var out := Record.summary(state)
	assert_almost_eq(float(out["search_s"]), 10.5, 0.0001)
	assert_almost_eq(float(out["upper_search_s"]), 7.0, 0.0001)
	assert_almost_eq(float(out["search_s"]) - float(out["upper_search_s"]), 3.5, 0.0001, "땅층 몫 2.0 + 층 없는 옛 이벤트 1.5")
	assert_eq(out["opened_boxes"], 4)
	assert_eq(out["upper_boxes_opened"], 2, "b는 한 번만, 층 없는 d는 땅층")
	assert_eq(out["opened_boxes"] - out["upper_boxes_opened"], 2)
	assert_eq(out["upper_rooms_entered"], 3, "1:3·2:3·-1:7, 땅층 방·문턱(-1)·센 집 밖(99)은 빼고 같은 방은 한 번")
	assert_eq(Record.summary(Record.begin("houses_03", [4], Vector3.ZERO, {"playtest_record": true}))["upper_rooms_entered"], 0)


## 상자 앞 칸: 열린 옆 칸(DOWN·LEFT·RIGHT·UP 차례) 가운데 지금 자리에서 걷는 길(route)이 닿는 첫 칸을 고른다.
## houses_03 씨앗 575에서 아래 칸이 가구·벽에 갇힌 주머니라 건너뛴 상자 6개(_wide_proto_result.md 「봇 건너뜀·층 칸」).
func test_pick_reachable_side_keeps_order_and_skips_pockets() -> void:
	var brain: Variant = Brain
	var down := Vector3(5.5, 0.0, 6.5)
	var left := Vector3(4.5, 0.0, 5.5)
	var right := Vector3(6.5, 0.0, 5.5)
	var asked: Array = []
	var pocket := func(at: Vector3) -> Dictionary:
		asked.append(at)
		return {"ok": at != down, "path": PackedVector3Array([at]), "m": 3.0 if at != down else INF}
	var out: Dictionary = brain.pick_reachable([down, left, right], pocket)
	assert_eq(out.get("at"), left, "갇힌 아래 칸 대신 닿는 왼 칸")
	assert_eq(out.get("route", {}).get("m"), 3.0)
	assert_eq(asked, [down, left], "닿는 칸을 찾으면 뒤 칸은 길을 묻지 않는다")
	var all_ok := func(at: Vector3) -> Dictionary: return {"ok": true, "path": PackedVector3Array([at]), "m": 1.0}
	assert_eq(brain.pick_reachable([down, left, right], all_ok).get("at"), down, "모두 닿으면 아래 칸 먼저(옛 차례)")
	var none := func(_at: Vector3) -> Dictionary: return {"ok": false, "path": PackedVector3Array(), "m": INF, "blocked": Vector2i(1, 2), "level": 1}
	var miss: Dictionary = brain.pick_reachable([down, left], none)
	assert_false(miss.has("at"))
	assert_eq(miss.get("route", {}).get("blocked"), Vector2i(1, 2), "건너뛸 때 까닭은 마지막 실패 길에서")
	assert_eq(brain.pick_reachable([], all_ok), {})
	assert_eq(brain.pick_reachable([down], Callable()).get("error"), "callable")
	assert_eq(brain.pick_reachable([down], func(_at: Vector3): return null), {}, "사전이 아닌 답은 못 닿음")


## 걷기 세 갈래(코디 12 확정): 건물 칸 안 = ③ inside, 바깥 토막(건물을 나와 다음 건물에 들 때까지)은
## 정차 첫 토막·끝 토막·하역이 낀 토막 = ① train, 그 밖 = ② between. 셋의 합 = walk_s.
func test_record_walk_split_by_place_and_events() -> void:
	var state := Record.begin("houses_03", [4, 8], Vector3.ZERO, {"playtest_record": true, "driver": "human"})
	var empty := Record.summary(state)
	for key in ["train_walk_s", "between_walk_s", "inside_walk_s"]:
		assert_eq(empty.get(key), 0.0, key)
	for e: Dictionary in [
		{"kind": "move", "position": Vector3(0, 0, 0), "building": -1, "level": 0},
		{"kind": "time", "walk_s": 5.0},
		{"kind": "move", "position": Vector3(10, 0, 0), "building": 4, "level": 0},
		{"kind": "time", "walk_s": 2.0},
		{"kind": "time", "search_s": 30.0, "level": 0},
		{"kind": "move", "position": Vector3(12, 3, 0), "building": 4, "level": 1, "room": 2},
		{"kind": "time", "walk_s": 1.0},
		{"kind": "move", "position": Vector3(14, 0, 0), "building": -1, "level": 0},
		{"kind": "enter", "position": Vector3(13, 0, 0), "building": 4, "level": 0},
		{"kind": "time", "walk_s": 3.0},
		{"kind": "time", "walk_s": -1.0},
		{"kind": "time", "walk_s": INF},
		{"kind": "unload", "items": 0},
		{"kind": "move", "position": Vector3(15, 0, 0), "building": 99, "level": 0},
		{"kind": "time", "walk_s": 0.25},
		{"kind": "move", "position": Vector3(20, 0, 0), "building": 8, "level": 0},
		{"kind": "time", "walk_s": 1.5},
		{"kind": "move", "position": Vector3(INF, 0, 0), "building": -1, "level": 0},
		{"kind": "time", "walk_s": 0.5},
		{"kind": "move", "position": Vector3(22, 0, 0), "building": -1, "level": 0},
		{"kind": "time", "walk_s": 4.0},
		{"kind": "unload", "items": 3},
		{"kind": "time", "walk_s": 6.0},
		{"kind": "move", "position": Vector3(11, 0, 0), "building": 4, "level": 0},
		{"kind": "time", "walk_s": 0.5},
		{"kind": "move", "position": Vector3(9, 0, 0), "building": -1, "level": 0},
		{"kind": "time", "walk_s": 2.0},
	]:
		state = Record.reduce(state, e)
	var mid := Record.summary(state)
	assert_almost_eq(float(mid["walk_s"]), 25.75, 1e-9)
	assert_almost_eq(float(mid["inside_walk_s"]), 5.5, 1e-9, "집 4 땅층 2 + 위층 1 + 집 8 1.5 + 깨진 위치(무시) 뒤 0.5 + 집 4 0.5")
	assert_almost_eq(float(mid["between_walk_s"]), 3.25, 1e-9, "하역 없는(물건 0 하역은 안 셈) 집 4 -> 집 8, 센 집 밖 건물 99 칸은 바깥")
	assert_almost_eq(float(mid["train_walk_s"]), 17.0, 1e-9, "첫 토막 5 + 하역 낀 토막 10 + 아직 열린 끝 토막 2")
	assert_almost_eq(float(mid["train_walk_s"]) + float(mid["between_walk_s"]) + float(mid["inside_walk_s"]), float(mid["walk_s"]), 1e-6)
	for e: Dictionary in [
		{"kind": "move", "position": Vector3(20, 0, 0), "building": 8, "level": 0},
		{"kind": "time", "walk_s": 1.0},
		{"kind": "move", "position": Vector3(9, 0, 0), "building": -1, "level": 0},
		{"kind": "time", "walk_s": 7.0},
		{"kind": "end", "elapsed": 100.0, "late": false},
	]:
		state = Record.reduce(state, e)
	var end := Record.summary(state)
	assert_almost_eq(float(end["between_walk_s"]), 5.25, 1e-9, "열려 있던 2초는 하역 없이 집 8에 들어 ②로 닫힘")
	assert_almost_eq(float(end["inside_walk_s"]), 6.5, 1e-9)
	assert_almost_eq(float(end["train_walk_s"]), 22.0, 1e-9, "열차로 가는 마지막 토막 7은 ①")
	assert_almost_eq(float(end["train_walk_s"]) + float(end["between_walk_s"]) + float(end["inside_walk_s"]), float(end["walk_s"]), 1e-6)
	var outside := Record.begin("houses_03", [4], Vector3.ZERO, {"playtest_record": true})
	outside = Record.reduce(outside, {"kind": "time", "walk_s": 4.0})
	assert_eq(Record.summary(outside)["train_walk_s"], 4.0, "집에 하나도 안 든 판은 첫 토막이자 끝 토막")
	assert_eq(Record.summary(outside)["between_walk_s"], 0.0)
