extends GutTest

const FieldGrid = preload("res://game/world/field_grid.gd")
const FieldMaps = preload("res://game/world/field_maps.gd")
const Ring = preload("res://game/world/map_ring.gd")
const MapShift = preload("res://game/world/map_shift.gd")
const StopGround = preload("res://game/world/stop_ground.gd")
const SidePath = preload("res://game/world/side_path.gd")
const FieldGame = preload("res://game/field_game.gd")
const FieldSave = preload("res://game/sim/field_save.gd")
const BareLine = preload("res://tests/game/fixtures/bare_line_map.gd")
const S = FieldGrid.Solid
# 실제 지도는 세 종류만 짓고 읽기 전용으로 공유한다. 나머지는 작은 손 지도다.
static var _built: Dictionary = {}


func after_all() -> void:
	_built.clear()


func _map(place: String) -> Dictionary:
	if not _built.has(place):
		_built[place] = FieldMaps.build(place)
	return _built[place]


func _small(width: int = 5, height: int = 5) -> Dictionary:
	var g := FieldGrid.new(width, height)
	g.refresh_paths()
	return {"grid": g, "levels": {0: g}, "place_id": "flee_fixture"}


func _label(data: Dictionary) -> String:
	var g: FieldGrid = data["grid"]
	return "%s flee_exit=%s size=%dx%d" % [data.get("place_id", "fixture"),
		data.get("anchors", {}).get("flee_exit"), g.width, g.height]


func _assert_edge(data: Dictionary) -> void:
	var g: FieldGrid = data["grid"]
	var cell: Variant = data.get("anchors", {}).get("flee_exit")
	assert_true(cell is Vector2i, _label(data) + ": 출구 존재")
	if not cell is Vector2i:
		return
	assert_true(g.inside(cell) and (cell.x == 0 or cell.x == g.width - 1
		or cell.y == 0 or cell.y == g.height - 1), _label(data) + ": 최종 경계")
	assert_true(g.people_can_walk(cell), _label(data) + ": 보행 가능")


func test_source_flag_is_recorded_before_anchor_merge() -> void:
	assert_eq(_map("lodge_01").get("flee_exit_set"), false, "lodge_01: 원본에 출구 없음")
	for place: String in ["church_01", "houses_01"]:
		assert_eq(_map(place).get("flee_exit_set"), true, place + ": 원본이 출구 지정")


func test_ring_only_translates_the_other_named_anchors() -> void:
	var script: Script = load(FieldMaps.path_of("church_01"))
	var raw: Dictionary = script.build()
	var data: Dictionary = _map("church_01")
	var inner: Rect2i = data["map_ring"]["inner"]
	for key: String in ["whistle", "engine", "horde_home"]:
		assert_eq(data["anchors"][key], raw["anchors"][key] + inner.position, key + ": 기존 평행이동")
	_assert_edge(data)


func test_own_corners_follow_the_same_side_priority_as_entries() -> void:
	var inner := Rect2i(2, 2, 5, 4)
	for pair: Array in [[Vector2i(2, 2), Vector2i(0, 2)], [Vector2i(6, 2), Vector2i(8, 2)],
		[Vector2i(2, 5), Vector2i(0, 5)], [Vector2i(6, 5), Vector2i(8, 5)],
		[Vector2i(4, 2), Vector2i(4, 0)], [Vector2i(4, 5), Vector2i(4, 7)]]:
		var data: Dictionary = _small(9, 8)
		data["anchors"] = {"flee_exit": pair[0], "whistle": Vector2i(4, 4)}
		data["flee_exit_set"] = true
		Ring.finish_flee_exit(data, inner)
		assert_eq(data["anchors"]["flee_exit"], pair[1], _label(data))
		assert_eq(data["anchors"]["whistle"], Vector2i(4, 4))
		_assert_edge(data)


func test_calculated_and_unmarked_exits_are_recomputed_on_the_final_grid() -> void:
	for marked: bool in [false, true]:
		var data: Dictionary = _small()
		data["anchors"] = {"flee_exit": Vector2i(0, 2)}
		if marked:
			data["flee_exit_set"] = false
		var expected: Vector2i = FieldMaps.anchors(data)["flee_exit"]
		assert_ne(expected, data["anchors"]["flee_exit"], "입력은 재계산과 다른 경계 칸")
		Ring.finish_flee_exit(data)
		assert_eq(data["anchors"]["flee_exit"], expected, _label(data))
		_assert_edge(data)


func test_own_walkable_exit_is_kept_even_when_not_the_farthest() -> void:
	var data: Dictionary = _small()
	data["anchors"] = {"flee_exit": Vector2i(0, 2)}
	data["flee_exit_set"] = true
	Ring.finish_flee_exit(data)
	assert_eq(data["anchors"]["flee_exit"], Vector2i(0, 2), _label(data))
	_assert_edge(data)


func test_blocked_projection_falls_back_to_an_open_final_edge() -> void:
	var data: Dictionary = _small(9, 8)
	var g: FieldGrid = data["grid"]
	data["anchors"] = {"flee_exit": Vector2i(2, 3)}
	data["flee_exit_set"] = true
	g.set_solid(Vector2i(0, 3), S.BLOCK)
	# 2차 규칙: 원래 칸도 막혔을 때에만 새 경계에서 다시 고른다.
	g.set_solid(Vector2i(2, 3), S.BLOCK)
	g.refresh_paths()
	Ring.finish_flee_exit(data, Rect2i(2, 2, 5, 4))
	assert_ne(data["anchors"]["flee_exit"], Vector2i(0, 3))
	_assert_edge(data)


func _block_edge(data: Dictionary) -> void:
	var g: FieldGrid = data["grid"]
	for y in range(g.height):
		for x in range(g.width):
			if x == 0 or x == g.width - 1 or y == 0 or y == g.height - 1:
				g.set_solid(Vector2i(x, y), S.BLOCK)
	g.refresh_paths()


func test_no_walkable_border_warns_and_preserves_the_existing_value() -> void:
	var data: Dictionary = _small()
	data["anchors"] = {"flee_exit": Vector2i(2, 2), "engine": Vector2i(1, 1)}
	data["flee_exit_set"] = true
	_block_edge(data)
	var before: Dictionary = data["anchors"].duplicate()
	Ring.finish_flee_exit(data, Rect2i(2, 2, 1, 1))
	assert_eq(data["anchors"], before, _label(data) + ": 실패 때 옛 출구 보존")
	assert_push_warning_count(1)


func test_missing_exit_is_created_only_if_a_walkable_edge_exists() -> void:
	var data: Dictionary = _small()
	Ring.finish_flee_exit(data)
	_assert_edge(data)
	var blocked: Dictionary = _small()
	_block_edge(blocked)
	Ring.finish_flee_exit(blocked)
	assert_false(blocked.has("anchors"), "막힌 지도에 집결지를 출구로 만들어 넣지 않음")
	assert_push_warning_count(1)


func test_edge_scan_keeps_row_order_ties_and_handles_single_cell_grids() -> void:
	var data: Dictionary = _small(3, 3)
	Ring.finish_flee_exit(data)
	assert_eq(data["anchors"]["flee_exit"], Vector2i.ZERO, "같은 거리면 위에서 아래, 왼쪽에서 오른쪽")
	var first: Vector2i = data["anchors"]["flee_exit"]
	Ring.finish_flee_exit(data)
	assert_eq(data["anchors"]["flee_exit"], first, "다시 확정해도 같음")
	for size: Vector2i in [Vector2i.ONE, Vector2i(1, 4), Vector2i(4, 1)]:
		var narrow: Dictionary = _small(size.x, size.y)
		Ring.finish_flee_exit(narrow)
		_assert_edge(narrow)


func test_edge_choice_uses_door_precedence_and_the_farthest_open_noncorner() -> void:
	var data: Dictionary = _small(7, 5)
	var g: FieldGrid = data["grid"]
	g.set_solid(Vector2i.ZERO, S.BLOCK)
	g.refresh_paths()
	data["anchors"] = {"horde_home": Vector2i.ZERO}
	data["train_doors"] = {"lower": [Vector2i(5, 3)], "upper": [Vector2i(1, 1)]}
	data["spawns"] = {"train_door": [Vector2i(6, 1)], "squad": [Vector2i(0, 4)]}
	# (5,3)에서 가장 먼 (0,0)은 막혔다. 남은 최댓값은 (0,1)의 거리 제곱 29.
	Ring.finish_flee_exit(data)
	assert_eq(data["anchors"]["flee_exit"], Vector2i(0, 1), _label(data))
	assert_eq(data["anchors"]["horde_home"], Vector2i.ZERO, "지도 고유 집결지를 바꾸지 않음")
	data["train_doors"]["lower"].clear()
	Ring.finish_flee_exit(data)
	assert_eq(data["anchors"]["flee_exit"], Vector2i(6, 4), "다음 우선순위는 위쪽 문")
	data["train_doors"]["upper"].clear()
	Ring.finish_flee_exit(data)
	assert_eq(data["anchors"]["flee_exit"], Vector2i(0, 4), "그다음은 spawns.train_door")
	data["spawns"]["train_door"].clear()
	Ring.finish_flee_exit(data)
	assert_eq(data["anchors"]["flee_exit"], Vector2i(6, 0), "마지막은 spawns.squad")
	_assert_edge(data)


# test_stop_ground.gd의 _small_map과 같은 열차/문/승강장 규약.
func _stop(to_right: bool) -> Dictionary:
	var data: Dictionary = _small(80, 40)
	var g: FieldGrid = data["grid"]
	var train := Rect2i(36, 20, 8, 3)
	for y in range(train.position.y, train.end.y):
		for x in range(g.width):
			g.floor[g.index(Vector2i(x, y))] = FieldGrid.Floor.RAIL
			if train.has_point(Vector2i(x, y)):
				g.set_solid(Vector2i(x, y), S.BLOCK)
	data.merge({"train": train, "train_cars": FieldMaps.cars_of(train),
		"train_doors": {"upper": [Vector2i(39, 19)], "lower": [Vector2i(39, 23)]},
		"spawns": {"train_door": [Vector2i(39, 23)], "squad": [Vector2i(39, 25)]},
		"buildings": [{"id": 0, "rect": Rect2i(10 if to_right else 66, 10, 4, 4)}],
		"platform": Rect2i(36, 23, 8, 4), "unload": Rect2i(36, 23, 8, 2),
		"entries": {"west": [Vector2i(0, 5)], "east": [Vector2i(79, 5)]},
		"anchors": {"flee_exit": Vector2i(79 if to_right else 0, 5),
			"whistle": Vector2i(42, 22), "engine": Vector2i(41, 21), "horde_home": Vector2i(39, 27)},
		"trees": [], "props": [], "lights": []})
	g.refresh_paths()
	return data


func test_stop_uses_false_source_flag_even_when_old_value_looks_owned() -> void:
	for to_right: bool in [false, true]:
		var was: Dictionary = _stop(to_right)
		was["flee_exit_set"] = false
		var now: Dictionary = StopGround.apply(was, "edge", 71, 200.0)
		assert_eq(now.get("stop_form"), "edge")
		assert_eq(now["anchors"]["flee_exit"], FieldMaps.anchors(now)["flee_exit"], _label(now))
		_assert_edge(now)


func test_stop_uses_true_flag_even_when_old_exit_equals_calculated_value() -> void:
	var was: Dictionary = _stop(true)
	was["anchors"]["flee_exit"] = FieldMaps.anchors(was)["flee_exit"]
	was["flee_exit_set"] = true
	var old_exit: Vector2i = was["anchors"]["flee_exit"]
	var now: Dictionary = StopGround.apply(was, "edge", 71, 200.0)
	var g: FieldGrid = now["grid"]
	assert_eq(now["anchors"]["flee_exit"], Vector2i(g.width - 1, old_exit.y), _label(now))
	assert_ne(now["anchors"]["flee_exit"], FieldMaps.anchors(now)["flee_exit"], "같은 옛 값이어도 출처로 구별")
	_assert_edge(now)


func test_legacy_stop_uses_value_fallback_without_changing_other_anchor_rules() -> void:
	for to_right: bool in [false, true]:
		var was: Dictionary = _stop(to_right)
		var now: Dictionary = StopGround.apply(was, "edge", 71, 200.0)
		var g: FieldGrid = now["grid"]
		assert_eq(now["anchors"]["flee_exit"], Vector2i(g.width - 1 if to_right else 0, 5), _label(now))
		var travel: Vector2i = now["train"].position - was["train"].position
		for key: String in ["whistle", "engine", "horde_home"]:
			assert_eq(now["anchors"][key], was["anchors"][key] + travel, key + ": 기존 열차 이동")
		_assert_edge(now)
		# 5차(4차 검토 Medium): 출처 표시 없는 옛 자료도 값 비교로 정한 출구에 그 자리에서 출처 표시를
		# 남겨, 정차 흐름의 뒤 무인수 확정(stop_ground.gd·field_game.gd)이 셈한 칸으로 바꾸지 않는다.
		assert_eq(now.get("flee_exit_set"), true, _label(now) + ": 옛 값 비교로 정한 출구에 출처 표시")
		var decided: Vector2i = now["anchors"]["flee_exit"]
		for pass_no in range(2):
			Ring.finish_flee_exit(now)
			assert_eq(now["anchors"]["flee_exit"], decided, "%s: 무인수 확정 %d번째도 그대로" % [_label(now), pass_no + 1])


func test_missing_legacy_stop_exit_is_computed() -> void:
	var was: Dictionary = _stop(true)
	was["anchors"].erase("flee_exit")
	var now: Dictionary = StopGround.apply(was, "edge", 71, 200.0)
	assert_eq(now["anchors"]["flee_exit"], FieldMaps.anchors(now)["flee_exit"])
	_assert_edge(now)


func test_side_path_on_a_ringed_map_finishes_exit_and_only_shifts_other_anchors() -> void:
	var base: Dictionary = _map("houses_01")
	var result: Dictionary = {}
	for run_seed in range(1, 200):
		if not SidePath.rolls("houses_01", run_seed):
			continue
		# _grow는 levels 사전을 바꾸므로 사전/배열은 깊게 복사한다.
		var candidate: Dictionary = SidePath.add(base.duplicate(true), run_seed)
		if candidate.has("side_path"):
			result = candidate
			break
	assert_false(result.is_empty(), "houses_01: 유한한 씨앗 범위에서 실제 샛길이 있어야 함")
	if result.is_empty():
		return
	var side: int = result["side_path"]["side"]
	var offset: Vector2i = Vector2i(SidePath.STRIP, 0) if side == 3 else (Vector2i(0, SidePath.STRIP) if side == 0 else Vector2i.ZERO)
	for key: String in ["whistle", "engine", "horde_home"]:
		assert_eq(result["anchors"][key], base["anchors"][key] + offset, key + ": 샛길 평행이동")
	assert_eq(result.get("flee_exit_set"), true)
	_assert_edge(result)


func test_side_strip_all_four_directions_recompute_after_building_walk_data() -> void:
	for side in range(4):
		var data: Dictionary = _small(100, 100)
		data.merge({"train": Rect2i(46, 48, 8, 3), "buildings": [], "entries": {},
			"props": [], "containers": {}, "spawns": {"train_door": [Vector2i(50, 51)]},
			"anchors": {"flee_exit": SidePath._at(data["grid"], side, 50, 0)}, "flee_exit_set": false})
		if side == 0 or side == 3:
			data = MapShift.grow(data, SidePath.STRIP if side == 3 else 0,
				SidePath.STRIP if side == 0 else 0, 0, 0, false)
		else:
			data = SidePath._grow(data, side)
		var rng := RandomNumberGenerator.new()
		rng.seed = 71
		SidePath._build(data, {"side": side, "along": 40}, rng, 71)
		assert_eq(data["anchors"]["flee_exit"], FieldMaps.anchors(data)["flee_exit"], "샛길 방향 %d" % side)
		_assert_edge(data)


# 저장 시험은 test_field_save.gd와 같은 작은 fixture를 쓰며 파일 I/O를 하지 않는다.
func _game(extra: Dictionary = {}):
	var game = FieldGame.new()
	game.map_script = BareLine
	game.opts = {"seed": 4, "auto_pause": false, "raiders": false, "arrival_horde": false}
	game.opts.merge(extra, true)
	add_child_autofree(game)
	game.set_process(false)
	return game


func test_handed_map_without_source_flag_is_finalized_by_field_start() -> void:
	var handed: Dictionary = FieldMaps.build_from(BareLine)
	handed.erase("flee_exit_set")
	var g: FieldGrid = handed["grid"]
	handed["anchors"]["flee_exit"] = Vector2i(g.width / 2, g.height / 2)
	var game = _game({"map_data": handed})
	assert_eq(game.data["anchors"]["flee_exit"], FieldMaps.anchors(game.data)["flee_exit"])
	_assert_edge(game.data)


func test_exact_save_keeps_exit_after_restoring_grid_obstacles() -> void:
	var original = _game()
	var blocked: Vector2i = original.data["anchors"]["flee_exit"]
	original.data["grid"].set_solid(blocked, S.BLOCK)
	original.data["grid"].refresh_paths()
	var saved: Dictionary = FieldSave.capture(original)
	assert_true(FieldSave.exact(saved), "격자를 복원하는 저장 경로")
	var restored = _game()
	assert_eq(restored.data["anchors"]["flee_exit"], blocked, "새 정차에서 정한 출구가 같음")
	FieldSave.apply(restored, saved)
	assert_false(restored.data["grid"].people_can_walk(blocked), "저장된 장애물이 실제 복원됨")
	assert_eq(restored.data["anchors"]["flee_exit"], blocked, "저장 직전과 같은 목적지를 유지")


func test_legacy_save_keeps_version_and_start_exit() -> void:
	var game = _game()
	var before: Vector2i = game.data["anchors"]["flee_exit"]
	var saved: Dictionary = FieldSave.capture(game)
	saved["version"] = 1
	saved.erase("runtime")
	game.data.erase("flee_exit_set")
	var g: FieldGrid = game.data["grid"]
	g.set_solid(before, S.BLOCK)
	g.refresh_paths()
	FieldSave.apply(game, saved)
	assert_eq(saved["version"], 1, "옛 저장 판을 올리지 않음")
	assert_eq(game.data["anchors"]["flee_exit"], before, "옛 저장도 시작 때 정한 목적지 유지")
	assert_false(g.people_can_walk(before), "복원은 출구의 동적 장애물을 이유로 재선택하지 않음")


func test_owned_forest_strip_keeps_walkable_original() -> void:
	for marked: bool in [false, true]:
		var data: Dictionary = _small(9, 8)
		var g: FieldGrid = data["grid"]
		var original := Vector2i(2, 3)
		data["anchors"] = {"flee_exit": original, "whistle": Vector2i(4, 4)}
		# 실제 외진 정차가 남기는 옛 땅 범위로 무인수 최종 확정도 같은 줄을 확인한다.
		data["stop_old_ground"] = Rect2i(2, 2, 5, 4)
		if marked:
			data["flee_exit_set"] = true
		for x in range(original.x):
			g.set_solid(Vector2i(x, original.y), S.BLOCK)
		g.refresh_paths()
		Ring.finish_flee_exit(data, Rect2i(2, 2, 5, 4), not marked)
		assert_eq(data["anchors"]["flee_exit"], original, _label(data) + ": 숲 앞의 걸을 수 있는 칸 보존")
		assert_true(g.people_can_walk(original))
		assert_eq(data["anchors"]["whistle"], Vector2i(4, 4))
		if marked:
			# 최종 지도 인수에서 같은 확정 함수를 다시 불러도 예외를 잃지 않는다.
			Ring.finish_flee_exit(data)
			assert_eq(data["anchors"]["flee_exit"], original, "출처가 남은 출구는 재확정에도 보존")


func test_owned_blocked_projection_and_original_recompute() -> void:
	var data: Dictionary = _small(9, 8)
	var g: FieldGrid = data["grid"]
	data["anchors"] = {"flee_exit": Vector2i(2, 3)}
	data["flee_exit_set"] = true
	for cell: Vector2i in [Vector2i(0, 3), Vector2i(2, 3)]:
		g.set_solid(cell, S.BLOCK)
	g.refresh_paths()
	Ring.finish_flee_exit(data, Rect2i(2, 2, 5, 4))
	assert_eq(data["anchors"]["flee_exit"], FieldMaps.anchors(data)["flee_exit"], _label(data))
	_assert_edge(data)


# 지도 스크립트를 짓지 않고 작은 손 격자에 띠 변환만 적용한다.
func _legacy_ring_fixture() -> Dictionary:
	var data: Dictionary = _small(7, 6)
	data.merge({"place_kind": "lodge", "buildings": [], "containers": {}, "props": [],
		"trees": [], "low_blocks": [], "stairs": [],
		"entries": {"west": [Vector2i(0, 2)]},
		"anchors": {"flee_exit": Vector2i(0, 2), "whistle": Vector2i(3, 3)}})
	return data


func test_unmarked_exit_shared_with_ground_entry_follows_entry() -> void:
	var raw: Dictionary = _legacy_ring_fixture()
	var data: Dictionary = Ring.add(raw)
	var inner: Rect2i = data["map_ring"]["inner"]
	assert_eq(data["anchors"]["flee_exit"], data["entries"]["west"][0], _label(data))
	assert_eq(data["anchors"]["flee_exit"], Vector2i(0, inner.position.y + 2))
	assert_eq(data["anchors"]["whistle"], raw["anchors"]["whistle"] + inner.position)
	assert_eq(data.get("flee_exit_set"), true, "옛 입구 겹침 보존 의도를 다음 확정에도 전달")
	assert_eq(raw["anchors"]["flee_exit"], Vector2i(0, 2), "원본 보존")
	assert_false(raw.has("flee_exit_set"), "입력 원본에는 표시를 덧쓰지 않음")
	var kept: Vector2i = data["anchors"]["flee_exit"]
	for stage: String in ["빌드 끝", "정차 흐름 끝", "반복 인수"]:
		Ring.finish_flee_exit(data)
		assert_eq(data["anchors"]["flee_exit"], kept, stage + ": 무인수 재확정에도 입구 따라간 칸")
	_assert_edge(data)


func test_unmarked_exit_without_ground_entry_overlap_recomputes() -> void:
	# 맨홀·다른 층 입구는 이동 대상이 아니며, 명시적 false는 겹침보다 우선한다.
	for mode: String in ["different_cell", "manhole", "upper_level", "marked_false"]:
		var raw: Dictionary = _legacy_ring_fixture()
		match mode:
			"different_cell":
				raw["entries"]["west"] = [Vector2i(0, 1)]
			"manhole":
				raw["manholes"] = {"west": true}
			"upper_level":
				raw["entry_levels"] = {"west": 1}
			"marked_false":
				raw["flee_exit_set"] = false
		var data: Dictionary = Ring.add(raw)
		assert_eq(data["anchors"]["flee_exit"], FieldMaps.anchors(data)["flee_exit"], mode + ": 재계산")
		var inner: Rect2i = data["map_ring"]["inner"]
		assert_ne(data["anchors"]["flee_exit"], Vector2i(0, inner.position.y + 2), mode + ": 입구 겹침 예외 아님")
		_assert_edge(data)


func test_owned_single_blocked_projection_recomputes() -> void:
	var data: Dictionary = _small(9, 8)
	var g: FieldGrid = data["grid"]
	data["anchors"] = {"flee_exit": Vector2i(2, 3)}
	data["flee_exit_set"] = true
	g.set_solid(Vector2i(0, 3), S.BLOCK)
	g.refresh_paths()
	assert_true(g.people_can_walk(Vector2i(1, 3)), "투영 줄 중간에 걸을 수 있는 칸")
	Ring.finish_flee_exit(data, Rect2i(2, 2, 5, 4))
	assert_eq(data["anchors"]["flee_exit"], Vector2i.ZERO, "한 칸 장애물은 깊은 숲 띠 예외가 아님")
	_assert_edge(data)


func test_reachable_edge_stays_on_the_home_side_of_a_wall() -> void:
	var data: Dictionary = _small(7, 5)
	var g: FieldGrid = data["grid"]
	var home := Vector2i(4, 2)
	for y in range(g.height):
		g.set_solid(Vector2i(2, y), S.WALL)
	g.refresh_paths()
	data["spawns"] = {"squad": [home]}
	data["anchors"] = {"flee_exit": Vector2i.ZERO}
	assert_true(g.people_can_walk(Vector2i.ZERO), "반대편 경계 자체는 걸을 수 있음")
	assert_eq(Ring.farthest_reachable_edge(g, home), Vector2i(6, 0), "오른쪽 연결 영역의 가장 먼 경계")
	assert_eq(FieldMaps.anchors(data)["flee_exit"], Vector2i(6, 0))
	Ring.finish_flee_exit(data)
	assert_eq(data["anchors"]["flee_exit"], Vector2i(6, 0))
	_assert_edge(data)


func test_unreachable_outer_cells_keep_original_exit_and_warn() -> void:
	var data: Dictionary = _small()
	var g: FieldGrid = data["grid"]
	var home := Vector2i(2, 2)
	for step: Vector2i in [Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN]:
		g.set_solid(home + step, S.WALL)
	g.refresh_paths()
	data["spawns"] = {"squad": [home]}
	data["anchors"] = {"flee_exit": home}
	assert_true(g.people_can_walk(Vector2i.ZERO), "바깥 칸이 열려 있어도 집결지와 단절")
	assert_null(Ring.farthest_reachable_edge(g, home))
	Ring.finish_flee_exit(data)
	assert_eq(data["anchors"]["flee_exit"], home, "닿는 경계가 없으면 원래 값 유지")
	assert_push_warning_count(1)


func test_blocked_home_starts_at_the_nearest_walkable_cell() -> void:
	var data: Dictionary = _small(7, 5)
	var g: FieldGrid = data["grid"]
	g.solid.fill(S.BLOCK)
	g.set_solid(Vector2i.ZERO, S.NONE)  # 먼저 보이는 칸이지만 집결지에서 더 먼 별도 영역.
	for y in range(3):
		g.set_solid(Vector2i(3, y), S.NONE)
	g.refresh_paths()
	assert_false(g.people_can_walk(Vector2i(4, 2)))
	assert_eq(Ring.farthest_reachable_edge(g, Vector2i(4, 2)), Vector2i(3, 0), "가장 가까운 (3,2)에서 연결된 경계")


func test_reachable_edge_handles_one_cell_and_no_walkable_start() -> void:
	var g := FieldGrid.new(1, 1)
	assert_eq(Ring.farthest_reachable_edge(g, Vector2i.ZERO), Vector2i.ZERO, "캐시 없는 한 칸")
	g.set_solid(Vector2i.ZERO, S.BLOCK)
	g.refresh_paths()
	assert_null(Ring.farthest_reachable_edge(g, Vector2i.ZERO), "시작 가능한 칸 자체가 없음")


func test_reachable_edge_cache_and_direct_walk_agree_without_mutating_grid() -> void:
	var g := FieldGrid.new(7, 5)
	var home := Vector2i(4, 2)
	for y in range(g.height):
		g.set_solid(Vector2i(2, y), S.WALL)
	assert_false(g.paths_ready())
	assert_eq(Ring.farthest_reachable_edge(g, home), Vector2i(6, 0), "준비 전 직접 보행 판정")
	g.refresh_paths()
	var solid: PackedByteArray = g.solid.duplicate()
	var walk: PackedByteArray = g.walk_people.duplicate()
	var revision: int = g.revision
	assert_eq(Ring.farthest_reachable_edge(g, home), Vector2i(6, 0), "준비된 보행 배열")
	assert_eq(g.solid, solid)
	assert_eq(g.walk_people, walk)
	assert_eq(g.revision, revision)
	# paths_ready는 한 번 갱신됐다는 뜻이다. 후처리 중인 호출자는 캐시 사용을 끈다.
	for y in range(g.height):
		g.set_solid(Vector2i(2, y), S.NONE)
	assert_eq(Ring.farthest_reachable_edge(g, home, false), Vector2i.ZERO, "낡은 캐시 대신 실제 칸")
	assert_eq(FieldMaps.anchors({"grid": g, "spawns": {"squad": [home]}})["flee_exit"], Vector2i.ZERO)


func test_widen_view_finishes_exit_on_the_final_outer_edge() -> void:
	var raw: Dictionary = _stop(true)
	raw["place_id"] = StopGround.VIEW_PLACES[0]
	raw["flee_exit_set"] = false
	raw["anchors"]["flee_exit"] = Vector2i(0, 5)
	var old: FieldGrid = raw["grid"]
	var rows: int = 20
	var cols: int = 12
	var data: Dictionary = StopGround.widen_view(raw, rows, cols)
	var g: FieldGrid = data["grid"]
	assert_eq(Vector2i(g.width, g.height), Vector2i(old.width + cols, old.height + rows))
	assert_ne(data["anchors"]["flee_exit"], Vector2i(cols, rows + 5), "평행이동만 한 안쪽 칸을 벗어남")
	assert_eq(data["anchors"]["flee_exit"], FieldMaps.anchors(data)["flee_exit"])
	_assert_edge(data)


# 4차: 반복 확정은 같은 결과, 남기는 출구는 집결지에서 걸어서 닿는 칸.
# 표시 이름은 Ring 상수 대신 글자로 쓴다. 고치기 전 코드에서도 이 파일이 파싱되어 시험마다 실패를 본다.
const KEPT: String = "flee_exit_kept"


func _kept_of(data: Dictionary) -> Variant:
	var kept: Variant = data.get(KEPT)
	return kept.duplicate(true) if kept is Dictionary else kept


## 넓히기마다 한 번(inner) 확정한 뒤, 무인수 확정을 세 번 더 불러도 출구와 숲 표시가 그대로여야 한다.
## 같은 inner를 거듭 넘기는 것은 계약 밖이라 여기서 주장하지 않는다(4차 검토 Low 1).
func _assert_refinish_stable(data: Dictionary, label: String) -> void:
	var exit: Variant = data["anchors"]["flee_exit"]
	var kept: Variant = _kept_of(data)
	for pass_no in range(3):
		Ring.finish_flee_exit(data)
		assert_eq(data["anchors"]["flee_exit"], exit, "%s / 무인수 %d: 출구 그대로" % [label, pass_no + 1])
		assert_eq(_kept_of(data), kept, "%s / 무인수 %d: 숲 표시 그대로" % [label, pass_no + 1])


## 구현과 따로 세는 4방향 보행 연결(보행 가능한 집결지에서 시작): 출구가 그 영역 안인지 본다.
func _assert_reaches(data: Dictionary) -> void:
	var g: FieldGrid = data["grid"]
	var exit: Variant = data.get("anchors", {}).get("flee_exit")
	var home: Vector2i = Ring.anchor_home(data)
	assert_true(g.people_can_walk(home), _label(data) + ": 시험 전제 — 집결지 보행 가능")
	var seen: Dictionary = {home: true}
	var queue: Array[Vector2i] = [home]
	while not queue.is_empty():
		var at: Vector2i = queue.pop_back()
		for step: Vector2i in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			var next: Vector2i = at + step
			if not seen.has(next) and g.people_can_walk(next):
				seen[next] = true
				queue.append(next)
	assert_true(exit is Vector2i and seen.has(exit), _label(data) + ": 집결지에서 걸어서 닿음")


# Sol 6.1 재확인 ①(a): 외진 정차 범위 없이 숲 예외로 지킨 칸을 다음 무인수 확정이 (0,0)으로 바꾸던 것.
func test_forest_kept_exit_survives_bare_refinish_without_old_ground() -> void:
	var data: Dictionary = _small(9, 8)
	var g: FieldGrid = data["grid"]
	var original := Vector2i(2, 3)
	var inner := Rect2i(2, 2, 5, 4)
	data["anchors"] = {"flee_exit": original, "whistle": Vector2i(4, 4)}
	data["flee_exit_set"] = true
	for x in range(original.x):
		g.set_solid(Vector2i(x, original.y), S.BLOCK)
	g.refresh_paths()
	assert_false(data.has("stop_old_ground"), "시험 전제: 외진 정차 범위 없음")
	Ring.finish_flee_exit(data, inner)
	assert_eq(data["anchors"]["flee_exit"], original, _label(data) + ": 숲 앞의 원래 칸")
	assert_eq(data.get(KEPT), {"cell": original, "toward": Vector2i(0, original.y)}, "숲 예외 표시")
	_assert_refinish_stable(data, "숲 보존")
	assert_eq(data["anchors"]["whistle"], Vector2i(4, 4), "다른 기준점 그대로")
	_assert_reaches(data)


# ①(b): 이미 최종 윗변인 정한 출구 (2,0)을 무인수 확정이 옛 경계로 다시 투영해 (0,0)으로 옮기던 것.
func test_owned_exit_on_final_edge_is_not_reprojected_through_old_ground() -> void:
	var data: Dictionary = _small(9, 8)
	data["anchors"] = {"flee_exit": Vector2i(2, 0)}
	data["flee_exit_set"] = true
	data["stop_old_ground"] = Rect2i(2, 0, 5, 8)
	assert_true((data["grid"] as FieldGrid).people_can_walk(Vector2i.ZERO), "시험 전제: 옛 경계 투영 칸도 열림")
	Ring.finish_flee_exit(data)
	assert_eq(data["anchors"]["flee_exit"], Vector2i(2, 0), _label(data) + ": 이미 최종 바깥 줄")
	assert_false(data.has(KEPT), "바깥 줄 칸에는 숲 표시가 없음")
	_assert_refinish_stable(data, "최종 윗변")
	_assert_reaches(data)


# 숲 표시는 맹신하지 않는다: 줄이 열리면 다시 고르고 표시를 지운다(고치기 전에도 통과하는 지킴 시험).
func test_kept_marker_is_dropped_when_the_forest_line_opens() -> void:
	var data: Dictionary = _small(9, 8)
	var g: FieldGrid = data["grid"]
	data["anchors"] = {"flee_exit": Vector2i(2, 3)}
	data["flee_exit_set"] = true
	for x in range(2):
		g.set_solid(Vector2i(x, 3), S.BLOCK)
	g.refresh_paths()
	Ring.finish_flee_exit(data, Rect2i(2, 2, 5, 4))
	assert_eq(data["anchors"]["flee_exit"], Vector2i(2, 3), "먼저 숲 앞 칸을 지킴")
	g.set_solid(Vector2i(0, 3), S.NONE)
	g.refresh_paths()
	Ring.finish_flee_exit(data)
	assert_eq(data["anchors"]["flee_exit"], Vector2i.ZERO, _label(data) + ": 열린 줄은 셈한 출구로")
	assert_false(data.has(KEPT), "바뀐 출구에는 표시를 남기지 않음")
	_assert_edge(data)


# ④: 지도가 정한 출구·투영 칸·숲 앞 원래 칸 모두 집결지 연결 영역 밖이면 다시 고른다.
func test_owned_projected_and_kept_cells_must_be_reachable_from_home() -> void:
	var walled: Dictionary = _small(7, 5)
	var g: FieldGrid = walled["grid"]
	for y in range(g.height):
		g.set_solid(Vector2i(2, y), S.WALL)
	g.refresh_paths()
	walled["spawns"] = {"squad": [Vector2i(4, 2)]}
	walled["anchors"] = {"flee_exit": Vector2i.ZERO}
	walled["flee_exit_set"] = true
	assert_true(g.people_can_walk(Vector2i.ZERO), "시험 전제: 벽 너머 정한 출구 자체는 걸을 수 있음")
	Ring.finish_flee_exit(walled)
	assert_eq(walled["anchors"]["flee_exit"], Vector2i(6, 0), _label(walled) + ": 벽 너머 정한 출구")
	_assert_reaches(walled)
	# 투영 칸 (0,3)은 걸을 수 있지만 사방이 막혀 닿지 않는다.
	var boxed: Dictionary = _small(9, 8)
	g = boxed["grid"]
	for cell: Vector2i in [Vector2i(0, 2), Vector2i(0, 4), Vector2i(1, 3)]:
		g.set_solid(cell, S.BLOCK)
	g.refresh_paths()
	boxed["anchors"] = {"flee_exit": Vector2i(2, 3)}
	boxed["flee_exit_set"] = true
	Ring.finish_flee_exit(boxed, Rect2i(2, 2, 5, 4))
	assert_ne(boxed["anchors"]["flee_exit"], Vector2i(0, 3), _label(boxed) + ": 고립된 투영 칸")
	_assert_edge(boxed)
	_assert_reaches(boxed)
	# 숲 앞 원래 칸 (2,3)도 사방이 막혀 닿지 않으면 지키지 않는다.
	var island: Dictionary = _small(9, 8)
	g = island["grid"]
	for cell: Vector2i in [Vector2i(0, 3), Vector2i(1, 3), Vector2i(2, 2), Vector2i(2, 4), Vector2i(3, 3)]:
		g.set_solid(cell, S.BLOCK)
	g.refresh_paths()
	island["anchors"] = {"flee_exit": Vector2i(2, 3)}
	island["flee_exit_set"] = true
	Ring.finish_flee_exit(island, Rect2i(2, 2, 5, 4))
	assert_ne(island["anchors"]["flee_exit"], Vector2i(2, 3), _label(island) + ": 닿지 않는 숲 앞 칸")
	assert_false(island.has(KEPT), "지키지 않은 칸에는 표시 없음")
	_assert_edge(island)
	_assert_reaches(island)


# ④ 문: 잠긴 문·판자 댄 문은 영역을 가르고, 잠기지 않은 닫힌 문은 지나간다(field_grid.gd people_can_walk).
func test_locked_or_planked_door_splits_the_region_but_a_closed_door_does_not() -> void:
	var door := Vector2i(2, 2)
	var home := Vector2i(4, 2)
	for kind: String in ["closed", "locked", "planked"]:
		var data: Dictionary = _small(7, 5)
		var g: FieldGrid = data["grid"]
		for y in range(g.height):
			g.set_solid(Vector2i(2, y), S.WALL)
		g.set_solid(door, S.DOOR)
		g.doors[door] = {"state": "locked" if kind == "locked" else "closed", "hp": 8, "building": 0}
		if kind == "planked":
			g.doors[door]["planks"] = [1, 0]
		g.refresh_paths()
		data["spawns"] = {"squad": [home]}
		data["anchors"] = {"flee_exit": Vector2i.ZERO}
		data["flee_exit_set"] = true
		var through: bool = kind == "closed"
		assert_eq(g.people_can_walk(door), through, kind + ": 문 보행 판정")
		var expected: Vector2i = Vector2i.ZERO if through else Vector2i(6, 0)
		assert_eq(Ring.farthest_reachable_edge(g, home), expected, kind + ": 셈한 출구도 같은 영역")
		Ring.finish_flee_exit(data)
		assert_eq(data["anchors"]["flee_exit"], expected, kind + ": " + _label(data))
		_assert_reaches(data)


# ②: 셈한 값과 우연히 같은 정한 출구도 시야 넓히기 뒤 자기 줄을 지키고, 다시 확정해도 같다(지킴 시험).
func test_owned_exit_equal_to_computed_keeps_its_line_through_widen_view() -> void:
	var raw: Dictionary = _stop(true)
	raw["place_id"] = StopGround.VIEW_PLACES[0]
	raw["anchors"]["flee_exit"] = FieldMaps.anchors(raw)["flee_exit"]
	raw["flee_exit_set"] = true
	var old_exit: Vector2i = raw["anchors"]["flee_exit"]
	assert_eq(old_exit, Vector2i(79, 0), "시험 전제: 셈한 출구가 오른쪽 위 구석")
	var rows: int = 20
	var cols: int = 12
	var data: Dictionary = StopGround.widen_view(raw, rows, cols)
	assert_eq(data.get("flee_exit_set"), true, "넓히기 뒤에도 출처 표시")
	assert_eq(data["anchors"]["flee_exit"], old_exit + Vector2i(cols, rows), _label(data) + ": 정한 출구의 줄")
	_assert_edge(data)
	_assert_reaches(data)
	_assert_refinish_stable(data, "시야 넓히기 뒤")


# ③: 실제 _ready에 field_resume을 넣어 되살린 뒤(정확 복원·옛 저장) 출구가 같고, 다시 확정해도 같다.
# 출구 칸 자체를 막은 복원은 확정을 다시 부르면 옮기는 것이 맞으므로 여기서는 막지 않는다.
func test_resume_in_ready_keeps_exit_and_refinish_changes_nothing() -> void:
	for legacy: bool in [false, true]:
		var label: String = "옛 저장" if legacy else "정확 복원"
		var original = _game()
		var exit: Vector2i = original.data["anchors"]["flee_exit"]
		var saved: Dictionary = FieldSave.capture(original)
		if legacy:
			saved["version"] = 1
			saved.erase("runtime")
		assert_eq(FieldSave.exact(saved), not legacy, label + ": 시험 전제 — 복원 경로")
		var restored = _game({"field_resume": saved})
		assert_false(restored.opts.has("field_resume"), label + ": _ready가 저장을 적용하고 놓음")
		assert_eq(restored.data["anchors"]["flee_exit"], exit, label + ": 시작 출구 유지")
		for pass_no in range(2):
			Ring.finish_flee_exit(restored.data)
			assert_eq(restored.data["anchors"]["flee_exit"], exit, "%s: 복원 뒤 확정 %d번째도 그대로" % [label, pass_no + 1])
		_assert_edge(restored.data)


# 5차(4차 검토 Medium): 출처 표시 없는 자료를 legacy_owned로 확정한 출구가 뒤 무인수 확정에서 (0,0)으로 바뀌던 것.
func test_unmarked_legacy_owned_exit_records_source_and_survives_bare_refinish() -> void:
	var data: Dictionary = _small(9, 8)
	data["anchors"] = {"flee_exit": Vector2i(2, 3)}
	assert_false(data.has("flee_exit_set"), "시험 전제: 출처 표시 없음")
	Ring.finish_flee_exit(data, Rect2i(2, 2, 5, 4), true)
	assert_eq(data["anchors"]["flee_exit"], Vector2i(0, 3), _label(data) + ": 옛 값 비교로 정한 출구를 새 끝에 투영")
	assert_eq(data.get("flee_exit_set"), true, "그 자리에서 출처 표시")
	_assert_refinish_stable(data, "옛 자료 legacy_owned")
	_assert_reaches(data)


## 출처 표시 없는 넘겨받은 지도에서, 옛 경계(inner 왼쪽 끝) 위 걸을 수 있는 칸을 정한 출구로 두고
## 끝 정차처럼 legacy_owned로 한 번 확정한다. 셈한 출구와 다른 칸을 고른다(그래야 바뀜이 보임).
func _legacy_handed() -> Dictionary:
	var handed: Dictionary = FieldMaps.build_from(BareLine)
	handed.erase("flee_exit_set")
	var g: FieldGrid = handed["grid"]
	var inner := Rect2i(1, 1, g.width - 2, g.height - 2)
	var computed: Vector2i = FieldMaps.anchors(handed)["flee_exit"]
	for y in range(1, g.height - 1):
		if Vector2i(0, y) == computed or not g.people_can_walk(Vector2i(1, y)) or not g.people_can_walk(Vector2i(0, y)):
			continue
		handed["anchors"]["flee_exit"] = Vector2i(1, y)
		Ring.finish_flee_exit(handed, inner, true)
		if handed["anchors"]["flee_exit"] == Vector2i(0, y):
			return handed
		return {}
	return {}


# 5차: 위 출구가 정차 시작(_ready의 무인수 확정)·저장(정확·옛)·되살리기 뒤 한 번 더 확정해도 그대로다.
func test_legacy_owned_exit_survives_field_start_save_and_refinish() -> void:
	for legacy_save: bool in [false, true]:
		var label: String = "옛 저장" if legacy_save else "정확 복원"
		var handed: Dictionary = _legacy_handed()
		assert_false(handed.is_empty(), label + ": 시험 전제 — 옛 경계에 열린 칸")
		if handed.is_empty():
			return
		var exit: Vector2i = handed["anchors"]["flee_exit"]
		assert_ne(exit, FieldMaps.anchors(handed)["flee_exit"], label + ": 시험 전제 — 셈한 칸과 다름")
		var game = _game({"map_data": handed})
		assert_eq(game.data["anchors"]["flee_exit"], exit, label + ": 정차 시작 확정 뒤에도 그대로")
		var saved: Dictionary = FieldSave.capture(game)
		if legacy_save:
			saved["version"] = 1
			saved.erase("runtime")
		var restored = _game({"map_data": _legacy_handed()})
		FieldSave.apply(restored, saved)
		assert_eq(restored.data["anchors"]["flee_exit"], exit, label + ": 되살린 뒤 그대로")
		Ring.finish_flee_exit(restored.data)
		assert_eq(restored.data["anchors"]["flee_exit"], exit, label + ": 되살린 뒤 한 번 더 확정해도 그대로")


# 5차(4차 검토 Low 2): 이미 지도 끝 줄인 칸을 숲 예외로 지킬 때는 표시를 만들지 않는다(출구는 그대로).
func test_forest_exception_on_an_outer_cell_keeps_exit_without_marker() -> void:
	var data: Dictionary = _small(9, 8)
	var g: FieldGrid = data["grid"]
	data["anchors"] = {"flee_exit": Vector2i(2, 0)}
	data["flee_exit_set"] = true
	for x in range(2):
		g.set_solid(Vector2i(x, 0), S.BLOCK)
	g.refresh_paths()
	Ring.finish_flee_exit(data, Rect2i(2, 0, 5, 8))
	assert_eq(data["anchors"]["flee_exit"], Vector2i(2, 0), _label(data) + ": 끝 줄 원래 칸")
	assert_false(data.has(KEPT), "끝 줄 칸에는 숲 표시 없음")
	_assert_refinish_stable(data, "끝 줄 숲 예외")
	_assert_reaches(data)
