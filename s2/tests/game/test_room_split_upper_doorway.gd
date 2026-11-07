extends "res://addons/gut/test.gd"
## 위층·지하 닫힌 문(2026-11-08 임시 고침, 코디 결정: 가르기 문과 지도 원본 문 둘 다): 문을 여는 코드
## (_door_step, 문 동작, 화면 누르기)는 땅층만 본다. 그래서 짓기 끝(field_maps._build_plain)에서
## room_split.open_upper_doors가 땅층이 아닌 층의 "closed" 문을 UPPER_DOOR_STATE("open")로 한 번 둔다.
## "locked"·판자 문과 땅층 문은 그대로.
## 재현(자동 놀이 봇): houses_03, 정차 씨앗 575, 집 3의 위층(level 1) 몸 칸 (57,94) -> (57,92), 문 칸 (57,93).
## 새 이름(room_split의 상수·함수, 자료의 upper_doors_opened)은 파싱 때 부르지 않는다: 고치기 전에도
## 이 파일이 읽혀 실패로 보이게(형 없는 load() 변수 + call).
##
## 고치기 전(main 6d2556d3) 떨어질 시험: test_upper_door_rule_is_one_constant,
##   test_sweep_on_fixture_levels, test_sweep_edge_maps, test_houses_no_closed_upper_door_left,
##   test_upper_split_doors_let_bodies_through_and_keep_rooms_apart, test_person_walks_through_upper_split_door,
##   test_office_box_behind_original_upper_door_is_reached.
## 지킴 시험(고치기 전·뒤 모두 통과): test_ground_split_doors_stay_closed_doors, test_repro_door_is_an_upper_split_door.

const FieldGame = preload("res://game/field_game.gd")
const FieldGrid = preload("res://game/world/field_grid.gd")
const Maps = preload("res://game/world/field_maps.gd")
const Split = preload("res://game/world/room_split.gd")
const Furnish = preload("res://game/world/room_furnish.gd")
const BuildingRules = preload("res://game/sim/building_rules.gd")
const S = FieldGrid.Solid
const PLACE := "houses_03"
const SEED := 575
const FROM := Vector2i(57, 94)
const DOOR := Vector2i(57, 93)
const TO := Vector2i(57, 92)
const FOUR: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]

var _data: Dictionary = {}


func before_all() -> void:
	_data = Maps.build(PLACE)


func after_all() -> void:
	_data.clear()


func _game():
	var game = FieldGame.new()
	game.opts = {"seed": SEED, "raiders": false, "auto_pause": false, "place": PLACE}
	add_child_autofree(game)
	game.set_process(false)
	game.zombies.list.clear()
	game.pending_spawn.clear()
	return game


## room_split 스크립트(형 없음)와 새 함수가 있는지. 없으면 실패를 남기고 null(고치기 전).
func _split_with(names: Array) -> Variant:
	var split = load("res://game/world/room_split.gd")
	var have: Array = split.get_script_method_list().map(func(m: Dictionary) -> String: return String(m["name"]))
	for fn: String in names:
		if not have.has(fn):
			fail_test("room_split.%s 없음(고치기 전)" % fn)
			return null
	return split


## 가르기가 단 문 칸(욕실·벽장·찬방 rows, 큰 방 가르기 cuts).
func _split_doors(data: Dictionary) -> Array:
	var stats: Dictionary = data.get("room_splits", {})
	var out: Array = []
	for key: String in ["rows", "cuts"]:
		for row: Dictionary in stats.get(key, []):
			out.append({"level": int(row["level"]), "door": row["door"], "kind": String(row["kind"])})
	return out


## 문을 사이에 둔 두 방 칸(벽 줄에 수직인 쪽). 없으면 빈 배열.
func _sides(g: FieldGrid, door: Vector2i) -> Array:
	for d: Vector2i in [Vector2i(1, 0), Vector2i(0, 1)]:
		var flank := Vector2i(d.y, d.x)
		if Furnish._interior(g, door - d) and Furnish._interior(g, door + d) \
				and (g.solid_at(door - flank) == S.WALL or g.solid_at(door + flank) == S.WALL):
			return [door - d, door + d]
	return []


## 시험용 한 층: 칸 -> 문 사전(state·planks)마다 S.DOOR 칸.
func _door_grid(doors: Dictionary) -> FieldGrid:
	var g := FieldGrid.new(8, 4)
	for c: Vector2i in doors:
		g.set_solid(c, S.DOOR)
		var d: Dictionary = (doors[c] as Dictionary).duplicate(true)
		d["hp"] = 8
		d["cell"] = c
		g.doors[c] = d
	return g


func _snapshot(levels: Dictionary) -> Dictionary:
	var out := {}
	for lv: int in levels:
		out[lv] = (levels[lv] as FieldGrid).doors.duplicate(true)
	return out


## 땅층이 아닌 층에 "closed"이고 판자 없는 문이 남았나: [level, cell] 목록.
func _closed_upper(data: Dictionary) -> Array:
	var out: Array = []
	var levels: Dictionary = data.get("levels", {0: data["grid"]})
	for lv: int in levels:
		if lv == 0:
			continue
		var g: FieldGrid = levels[lv]
		for c: Vector2i in g.doors:
			var door: Dictionary = g.doors[c]
			if String(door.get("state", "")) == "closed" and BuildingRules.planks_total(door) == 0:
				out.append([lv, c])
	return out


## 층 lv에서 계단·사다리(·지하 뚜껑)로 올라오는 칸부터 몸이 지나는 칸(not blocks_body)을 4방향으로 번진 칸.
## blocks_body는 문 상태를 그때그때 읽으므로 문 상태만 바꾸고 다시 부르면 된다.
func _reach(g: FieldGrid, stairs: Array, lv: int) -> Dictionary:
	var seen := {}
	var todo: Array[Vector2i] = []
	for s: Dictionary in stairs:
		if int(s.get("low", 0)) != lv and int(s.get("high", 0)) != lv:
			continue
		var c0: Vector2i = s["cell"]
		var seeds: Array[Vector2i] = [c0]
		if s.get("into") is Vector2i:
			seeds.append(c0 + (s["into"] as Vector2i))
		for c: Vector2i in seeds:
			for n: Vector2i in [c, c + FOUR[0], c + FOUR[1], c + FOUR[2], c + FOUR[3]]:
				if not seen.has(n) and not g.blocks_body(n):
					seen[n] = true
					todo.append(n)
	while not todo.is_empty():
		var c: Vector2i = todo.pop_back()
		for d: Vector2i in FOUR:
			var n := c + d
			if not seen.has(n) and not g.blocks_body(n):
				seen[n] = true
				todo.append(n)
	return seen


## 땅층이 아닌 상자 중 닿는 것(상자 칸이나 4방향 이웃이 번진 칸 안): id -> true.
func _boxes_reached(data: Dictionary) -> Dictionary:
	var levels: Dictionary = data.get("levels", {0: data["grid"]})
	var reach := {}
	var out := {}
	for id: Variant in data.get("containers", {}):
		var box: Dictionary = data["containers"][id]
		var lv := int(box.get("level", 0))
		if lv == 0 or not levels.has(lv) or not box.get("cell") is Vector2i:
			continue
		if not reach.has(lv):
			reach[lv] = _reach(levels[lv], data.get("stairs", []), lv)
		var area: Dictionary = reach[lv]
		var c: Vector2i = box["cell"]
		for n: Vector2i in [c, c + FOUR[0], c + FOUR[1], c + FOUR[2], c + FOUR[3]]:
			if area.has(n):
				out[id] = true
				break
	return out


func _set_states(levels: Dictionary, rows: Array, state: String) -> void:
	for row: Dictionary in rows:
		(levels[row["level"]] as FieldGrid).doors[row["cell"]]["state"] = state


## (d) 판단은 순수 함수 하나, 상태는 room_split의 상수 하나(field_maps에는 따로 없다).
## 고치기 전: upper_door_opens가 없어 떨어진다.
func test_upper_door_rule_is_one_constant() -> void:
	var split = _split_with(["upper_door_opens", "upper_door_changes", "open_upper_doors"])
	if split == null:
		return
	var upper := String(split.get_script_constant_map().get("UPPER_DOOR_STATE", ""))
	assert_eq(upper, "open", "위층 문 상수(층을 아는 문 열기가 오면 \"closed\"로 되살린다)")
	# preload 상수에 Script 메서드를 직접 부르면 파서가 정적 호출로 보고 막는다 — load()로 받은 값에 부른다.
	var maps_script: Script = load("res://game/world/field_maps.gd")
	assert_false(maps_script.get_script_constant_map().has("UPPER_DOOR_STATE"), "상수는 room_split 한 곳")
	var closed := {"state": "closed"}
	assert_false(split.call("upper_door_opens", 0, closed), "땅층 닫힌 문은 그대로")
	for lv: int in [-1, 1, 2, 3]:
		assert_true(split.call("upper_door_opens", lv, closed), "level %d 닫힌 문은 연다" % lv)
		assert_false(split.call("upper_door_opens", lv, closed, "closed"), "level %d: 상태가 \"closed\"면 그대로(main과 같음)" % lv)
		for state: String in ["locked", "open", "broken"]:
			assert_false(split.call("upper_door_opens", lv, {"state": state}), "level %d %s 그대로" % [lv, state])
		assert_false(split.call("upper_door_opens", lv, {"state": "closed", "planks": [1, 0]}), "level %d 판자 문 그대로" % lv)
		assert_false(split.call("upper_door_opens", lv, {"state": "closed", "planks": [0, 2]}), "level %d 판자(바깥) 그대로" % lv)
	assert_true(split.call("upper_door_opens", 1, {"state": "closed", "planks": [0, 0]}), "판자 0장은 판자 아님")


## (a)(b)(c)(d) 시험 층 묶음: 땅층·지하·위층 1·빈 2층·3층. 순수 목록, 적용, 다시 불러도 같음, 길 칸 다시 채움.
## 고치기 전: 함수가 없어 떨어진다.
func test_sweep_on_fixture_levels() -> void:
	var split = _split_with(["upper_door_changes", "open_upper_doors"])
	if split == null:
		return
	var lv0 := _door_grid({Vector2i(1, 1): {"state": "closed"}, Vector2i(2, 1): {"state": "locked"},
		Vector2i(3, 1): {"state": "closed", "planks": [1, 0]}, Vector2i(4, 1): {"state": "open"}})
	var lv1 := _door_grid({Vector2i(1, 1): {"state": "closed"}, Vector2i(2, 1): {"state": "locked"},
		Vector2i(3, 1): {"state": "closed", "planks": [0, 2]}, Vector2i(4, 1): {"state": "open"},
		Vector2i(5, 1): {"state": "broken"}, Vector2i(6, 1): {"state": "locked", "planks": [1, 1]}})
	var cellar := _door_grid({Vector2i(1, 1): {"state": "closed"}})
	var lv2 := _door_grid({})
	var lv3 := _door_grid({Vector2i(2, 2): {"state": "closed"}, Vector2i(1, 1): {"state": "closed"}})
	var levels := {0: lv0, 1: lv1, -1: cellar, 2: lv2, 3: lv3}
	var data := {"grid": lv0, "levels": levels}
	lv1.refresh_paths()
	assert_true(lv1.opaque(Vector2i(1, 1)) and lv1.dead_path.is_point_solid(Vector2i(1, 1)), "닫힌 문: 시야·좀비 막힘(채운 길 칸)")
	var before := _snapshot(levels)
	# (d) 상태를 "closed"로 넘기면 아무것도 안 바뀐다(상수를 "closed"로 되살린 지도 = main).
	assert_eq((split.call("open_upper_doors", data, "closed") as Array).size(), 0, "\"closed\"면 바꾸는 문 0")
	assert_eq_deep(_snapshot(levels), before)
	# 순수 목록: 층·칸 차례, 입력은 그대로.
	var want := [{"level": -1, "cell": Vector2i(1, 1)}, {"level": 1, "cell": Vector2i(1, 1)},
		{"level": 3, "cell": Vector2i(1, 1)}, {"level": 3, "cell": Vector2i(2, 2)}]
	assert_eq_deep(split.call("upper_door_changes", levels), want)
	assert_eq_deep(_snapshot(levels), before)
	# 적용: 바꾼 목록을 돌려준다.
	assert_eq_deep(split.call("open_upper_doors", data), want)
	for row: Dictionary in want:
		var g: FieldGrid = levels[row["level"]]
		assert_eq(String(g.doors[row["cell"]]["state"]), "open", "level %d %s 열림" % [row["level"], str(row["cell"])])
		assert_false(g.blocks_body(row["cell"]), "level %d %s 몸이 지난다" % [row["level"], str(row["cell"])])
	# (c) 땅층 문 사전은 통째로 같다.
	assert_eq_deep(lv0.doors, before[0])
	# (b) 잠긴·판자·이미 열린·부서진 문은 그대로.
	for c: Vector2i in [Vector2i(2, 1), Vector2i(3, 1), Vector2i(4, 1), Vector2i(5, 1), Vector2i(6, 1)]:
		assert_eq_deep(lv1.doors[c], before[1][c])
	assert_true(lv1.blocks_body(Vector2i(2, 1)) and lv1.blocks_body(Vector2i(3, 1)), "잠긴·판자 문은 몸을 막는다")
	# 길 칸을 채운 층은 문 칸을 다시 채운다(시야·좀비 길); 안 채운 층(3층)은 그대로 두고 오류 없음.
	assert_false(lv1.opaque(Vector2i(1, 1)), "열린 문은 시야를 막지 않는다")
	assert_false(lv1.dead_path.is_point_solid(Vector2i(1, 1)), "좀비 길 칸도 다시 채움")
	# 다시 불러도 같다: 두 번째는 빈 목록, 문 사전 그대로.
	var after := _snapshot(levels)
	assert_eq((split.call("open_upper_doors", data) as Array).size(), 0, "두 번째는 바꾸는 문 0")
	assert_eq_deep(_snapshot(levels), after)


## 경계: 문 없는 지도, 땅층만(levels 없음), 지하만. 고치기 전: 함수가 없어 떨어진다.
func test_sweep_edge_maps() -> void:
	var split = _split_with(["open_upper_doors"])
	if split == null:
		return
	var bare := _door_grid({})
	assert_eq((split.call("open_upper_doors", {"grid": bare, "levels": {0: bare, 1: _door_grid({})}}) as Array).size(), 0, "문 없는 지도")
	var ground := _door_grid({Vector2i(1, 1): {"state": "closed"}})
	assert_eq((split.call("open_upper_doors", {"grid": ground}) as Array).size(), 0, "땅층만(levels 없음)")
	assert_eq(String(ground.doors[Vector2i(1, 1)]["state"]), "closed", "땅층만: 닫힌 문 그대로")
	var g0 := _door_grid({Vector2i(1, 1): {"state": "closed"}})
	var under := _door_grid({Vector2i(2, 1): {"state": "closed"}, Vector2i(3, 1): {"state": "locked"}})
	assert_eq_deep(split.call("open_upper_doors", {"grid": g0, "levels": {0: g0, -1: under}}), [{"level": -1, "cell": Vector2i(2, 1)}])
	assert_eq(String(g0.doors[Vector2i(1, 1)]["state"]), "closed", "지하만: 땅층 그대로")
	assert_eq(String(under.doors[Vector2i(3, 1)]["state"]), "locked", "지하만: 잠긴 문 그대로")


## (a) 실제 지도: houses_03(테두리 마을까지 지은 지도)의 땅층 아닌 층에 판자 없는 닫힌 문이 하나도 없다.
## 고치기 전: 가르기 문·원본 문이 닫혀 있어 떨어진다.
func test_houses_no_closed_upper_door_left() -> void:
	assert_eq(_closed_upper(_data).size(), 0, PLACE + ": 위층·지하 닫힌 문 %s" % str(_closed_upper(_data).slice(0, 5)))


## (b) 땅층 가르기 문은 그대로 닫히는 문(S.DOOR, closed). 고치기 전·뒤 모두 통과해야 한다(지킴 시험).
func test_ground_split_doors_stay_closed_doors() -> void:
	var levels: Dictionary = _data.get("levels", {0: _data["grid"]})
	for row: Dictionary in _split_doors(_data):
		if row["level"] != 0:
			continue
		var door: Vector2i = row["door"]
		var g: FieldGrid = levels[0]
		var tag := "%s 땅층 %s (%s)" % [PLACE, str(door), row["kind"]]
		assert_eq(g.solid_at(door), S.DOOR, tag)
		assert_eq(String((g.doors.get(door, {}) as Dictionary).get("state", "")), "closed", tag)
		assert_true(g.blocks_body(door), tag + ": 닫힌 문은 몸을 막는다(땅층은 _door_step이 연다)")
	# 시험용 한 층 집(test_room_split._house와 같은 꼴): 가르기가 하나 이상 나고 모두 닫힌 문.
	var g0 := FieldGrid.new(14, 12)
	for y in range(1, 11):
		for x in range(1, 13):
			var c := Vector2i(x, y)
			g0.building[g0.index(c)] = 0
			g0.floor[g0.index(c)] = FieldGrid.Floor.WOOD
			g0.set_solid(c, S.WALL if x == 1 or y == 1 or x == 12 or y == 10 else S.NONE)
	var front := Vector2i(7, 10)
	g0.set_solid(front, S.DOOR)
	g0.doors[front] = {"state": "closed", "hp": 8, "building": 0, "cell": front}
	g0.refresh_paths()
	var d := {"grid": g0, "levels": {0: g0}, "place_id": "split_fixture", "buildings": [{"id": 0, "name": "주택", "rect": Rect2i(1, 1, 12, 10)}],
		"labels": [{"text": "침실", "cell": Vector2i(2, 2)}], "props": [], "containers": {}, "stairs": [], "low_blocks": [], "stoves": []}
	Split.apply(d)
	var made := _split_doors(d)
	assert_gt(made.size(), 0, "시험 집에 가르기 문이 난다")
	for row: Dictionary in made:
		assert_eq(String((g0.doors.get(row["door"], {}) as Dictionary).get("state", "")), "closed", "시험 집 땅층 %s" % str(row["door"]))


## (a) 위층·지하 가르기 문은 모두 몸을 막지 않고, 칸은 S.DOOR라 두 방은 갈린 채 문으로 이어진다.
## 고치기 전: closed라 blocks_body가 참 -> 떨어진다.
func test_upper_split_doors_let_bodies_through_and_keep_rooms_apart() -> void:
	var levels: Dictionary = _data.get("levels", {0: _data["grid"]})
	var maps := {}
	var upper := 0
	for row: Dictionary in _split_doors(_data):
		var lv: int = row["level"]
		if lv == 0:
			continue
		upper += 1
		var g: FieldGrid = levels[lv]
		var door: Vector2i = row["door"]
		var tag := "%s level %d %s (%s)" % [PLACE, lv, str(door), row["kind"]]
		assert_eq(g.solid_at(door), S.DOOR, tag + ": 문 칸 그대로(방 경계)")
		assert_true(g.doors.has(door), tag + ": 문 사전")
		assert_false(g.blocks_body(door), tag + ": 몸을 막지 않는다")
		assert_true(g.people_can_walk(door), tag + ": 사람이 지난다")
		var sides := _sides(g, door)
		assert_eq(sides.size(), 2, tag + ": 문 양옆 방 칸")
		if sides.size() != 2:
			continue
		assert_false(g.blocks_body(sides[0]) or g.blocks_body(sides[1]), tag + ": 문 앞 칸이 비었다")
		if not maps.has(lv):
			maps[lv] = Furnish.rooms_of(g)
		var of: PackedInt32Array = maps[lv]["of"]
		var ra := Furnish._at(g, of, sides[0])
		var rb := Furnish._at(g, of, sides[1])
		assert_true(ra >= 0 and rb >= 0 and ra != rb, tag + ": 문 양쪽은 다른 방(가르기 유지)")
	assert_gt(upper, 0, PLACE + ": 위층 가르기 문이 하나 이상(표본 확인)")


## (e) 재현 자리 확인: 씨앗 575 게임의 위층 (57,93)은 가르기 문(지도 좌표 = 게임 좌표). 지킴 시험.
func test_repro_door_is_an_upper_split_door() -> void:
	var game = _game()
	assert_true(game.levels.has(1), "위층이 있다")
	var lg: FieldGrid = game.levels[1]
	assert_eq(lg.solid_at(DOOR), S.DOOR, "위층 (57,93)은 문 칸")
	var found := false
	for row: Dictionary in _split_doors(game.data):
		found = found or (row["level"] == 1 and row["door"] == DOOR)
	assert_true(found, "위층 (57,93)은 가르기 문")


## (e) 재현: 위층 사람이 (57,94)에서 가르기 문을 지나 (57,92)에 닿는다. 고치기 전: 문 앞에서 멈춘다.
func test_person_walks_through_upper_split_door() -> void:
	var game = _game()
	var p = game.player
	p.position = game.lift(FROM, 1)
	var path: PackedVector3Array = game.find_path(p.position, game.lift(TO, 1), false)
	assert_false(path.is_empty(), "길찾기는 문을 지나는 길을 낸다(고치기 전에도)")
	p.go_to(path, false)
	for i in range(400):
		game._update_person(p, 0.05)
		if p.path.is_empty():
			break
	assert_eq(game.level_of(p.position), 1, "위층 그대로")
	assert_eq(FieldGrid.cell_of(p.position), TO, "문을 지나 (57,92)에 닿는다")


## (f) 관청 지도(office_01부터 차례로, 처음 맞는 지도 하나): 지도 원본이 단 위층·지하 닫힌 문 뒤의 상자에
## 계단에서 걸어 닿는다. 테두리 마을 전 지도(_build_plain)라 upper_doors_opened 칸과 좌표가 같다.
## 그 문들을 닫으면(고치기 전 상태) 못 닿던 상자가, 원본 문만 다시 열면 닿는다.
## 고치기 전: upper_doors_opened가 없어 떨어진다.
func test_office_box_behind_original_upper_door_is_reached() -> void:
	var tried: Array[String] = []
	for n in range(1, Maps.MOST_PER_KIND + 1):
		var id := "office_%02d" % n
		if not Maps.has(id):
			continue
		tried.append(id)
		var data: Dictionary = Maps._build_plain(load(Maps.path_of(id)), "")
		if not data.get("upper_doors_opened") is Array:
			fail_test(id + ": upper_doors_opened 없음(고치기 전)")
			return
		assert_eq(_closed_upper(data).size(), 0, id + ": 위층·지하 닫힌 문이 남지 않는다")
		var levels: Dictionary = data.get("levels", {0: data["grid"]})
		var split_cells := {}
		for row: Dictionary in _split_doors(data):
			split_cells["%d:%s" % [row["level"], str(row["door"])]] = true
		var original: Array = []
		for row: Dictionary in data["upper_doors_opened"]:
			assert_ne(int(row["level"]), 0, id + ": 땅층 문은 목록에 없다")
			if not split_cells.has("%d:%s" % [int(row["level"]), str(row["cell"])]):
				original.append(row)
		if original.is_empty():
			data.clear()
			continue
		_set_states(levels, data["upper_doors_opened"], "closed")
		var before := _boxes_reached(data)
		_set_states(levels, original, "open")
		var after := _boxes_reached(data)
		var gained: Array = after.keys().filter(func(k: Variant) -> bool: return not before.has(k))
		var lost: Array = before.keys().filter(func(k: Variant) -> bool: return not after.has(k))
		data.clear()
		assert_eq(lost.size(), 0, id + ": 문을 열어 못 닿게 된 상자는 없다")
		if gained.is_empty():
			continue
		gut.p("%s: 원본 위층 문 %d개를 열어 새로 닿는 상자 %d개 (닫힌 때 %d개)" % [id, original.size(), gained.size(), before.size()])
		return
	fail_test("관청 지도 %s 어디에도 원본 위층 닫힌 문 뒤 상자가 없다" % str(tried))
