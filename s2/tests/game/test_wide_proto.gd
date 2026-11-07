extends GutTest

const Grid = preload("res://game/world/field_grid.gd")
const Join = preload("res://game/world/map_join.gd")
const Proto = preload("res://game/world/maps/_town_wide_proto.gd")
const Maps = preload("res://game/world/field_maps.gd")
const Recorder = preload("res://game/sim/wide_proto_record.gd")
const Lots = preload("res://game/world/town_wide_lots.gd")
const Smoke = preload("res://tools/_wide_proto_smoke.gd")
## 리드가 2판 실측 뒤 조정할 건물 수 하한은 이 한 곳에 둔다.
const MIN_BUILDINGS := 70
const EMPTY_TILE_SIZE := 40


func test_smoke_selects_distinct_nearest_houses_with_stable_ties() -> void:
	var rows := [
		{"building": 8, "distance2": 9.0, "id": "z", "has_cargo": false},
		{"building": 4, "distance2": 4.0, "id": "b", "has_cargo": true},
		{"building": 2, "distance2": 4.0, "id": "c", "has_cargo": false},
		{"building": 4, "distance2": 4.0, "id": "a", "has_cargo": true},
		{"building": 2, "distance2": 4.0, "id": "d", "has_cargo": true},
		{"building": 1, "distance2": 16.0, "id": "e", "has_cargo": true}]
	var before := rows.duplicate(true)
	var chosen := Smoke.nearest_houses(rows)
	assert_eq(chosen.size(), 3)
	assert_eq([chosen[0]["building"], chosen[1]["building"], chosen[2]["building"]], [2, 4, 8])
	assert_eq([chosen[0]["id"], chosen[1]["id"], chosen[2]["id"]], ["d", "a", "z"])
	assert_eq(rows, before)
	rows.reverse()
	assert_eq(Smoke.nearest_houses(rows), chosen)
	assert_eq(Smoke.nearest_houses([]), [])
	assert_eq(Smoke.nearest_houses([rows[0]]).size(), 1)
	assert_eq(Smoke.nearest_houses(rows, 0), [])
	assert_eq(Smoke.nearest_houses([{}, null, {"building": 3, "id": "bad", "distance2": -1}]), [])


func test_smoke_comparison_uses_independent_counts_and_requires_both_outputs() -> void:
	var want := {"entered_building_ids": [2, 4, 8], "entered_houses": 3, "opened_boxes": 3,
		"unload_trips": 1, "unloaded_items": 7}
	var file := want.duplicate(true)
	file["entered_building_ids"] = [8.0, 2.0, 4.0]
	file["unloaded_items"] = 7.0
	for row in Smoke.compare_counts(want, file, want):
		assert_true(row["ok"])
	file["unloaded_items"] = 6
	var rows := Smoke.compare_counts(want, file, want)
	assert_false(rows[-1]["ok"])
	assert_eq(rows[-1]["want"], 7)
	assert_eq(rows[-1]["got_file"], 6)
	assert_eq(rows[-1]["got_receipt"], 7)
	file["entered_building_ids"] = [2, 2, 8]
	assert_false(Smoke.compare_counts(want, file, want)[0]["ok"])
	file["entered_building_ids"] = [2, 4.5, 8]
	assert_false(Smoke.compare_counts(want, file, want)[0]["ok"])
	for row in Smoke.compare_counts(want, want, {}):
		assert_false(row["ok"], "영수증 누락은 통과하지 않음")


func raw() -> Dictionary:
	var g := Grid.new(4, 4)
	g.building[g.index(Vector2i(2, 2))] = 7
	g.floor[g.index(Vector2i(1, 1))] = Grid.Floor.RAIL
	g.solid[g.index(Vector2i(1, 1))] = Grid.Solid.BLOCK
	g.doors[Vector2i(2, 2)] = {"building": 7, "key": "door", "state": "closed"}
	g.floor_glass[Vector2i(2, 3)] = Vector2i(2, 2)
	return {"grid": g, "levels": {0: g}, "buildings": [{"id": 7, "rect": Rect2i(2, 2, 1, 1)}],
		"train": Rect2i(1, 1, 1, 1), "platform": Rect2i(1, 2, 1, 1),
		"anchors": {"engine": Vector2i(1, 1), "flee_exit": Vector2i(0, 0)},
		"spawns": {"squad": [Vector2i(1, 2)], "dead_street": [Vector2i(3, 3)]},
		"containers": {"box": {"id": "box", "building": 7, "cell": Vector2i(2, 2)}},
		"entries": {"west": [Vector2i(0, 1)], "east": [Vector2i(3, 1)], "manhole": [Vector2i(2, 2)]},
		"manholes": {"manhole": Vector2i(2, 2)}, "hole_faces": {"manhole": Vector2i.RIGHT},
		"props": [{"rect": Rect2i(2, 2, 1, 1), "side": Vector2i.LEFT}],
		"train_doors": {"lower": [Vector2i(1, 2)]}, "stairs": []}


func test_join_moves_places_and_ids_without_mutating_sources() -> void:
	var a := raw()
	var b := raw()
	var d := Join.join([a, b], [Vector2i.ZERO, Vector2i(4, 0)])
	assert_false(d.has("error"))
	assert_eq(d["grid"].width, 8)
	assert_ne(d["buildings"][0]["id"], d["buildings"][1]["id"])
	assert_eq(d["containers"]["box__b1"]["cell"], Vector2i(6, 2))
	assert_eq(d["containers"]["box__b1"]["id"], "box__b1")
	assert_eq(d["grid"].doors[Vector2i(6, 2)]["key"], "door__b1")
	assert_eq(d["props"][1]["rect"], Rect2i(6, 2, 1, 1))
	assert_eq(d["props"][1]["side"], Vector2i.LEFT)
	assert_eq(d["hole_faces"]["manhole__b1"], Vector2i.RIGHT)
	assert_eq(d["grid"].floor_glass[Vector2i(6, 3)], Vector2i(6, 2))
	assert_eq(d["train"], a["train"])
	assert_eq(d["spawns"]["squad"].size(), 1)
	assert_eq(d["grid"].solid_at(Vector2i(5, 1)), Grid.Solid.NONE)
	assert_ne(d["grid"].floor_at(Vector2i(5, 1)), Grid.Floor.RAIL)
	assert_false(d["anchors"].has("flee_exit"))
	assert_false(d["entries"].has("east"))
	assert_false(d["entries"].has("west__b1"))
	assert_true(d["entries"].has("west"))
	assert_true(d["entries"].has("east__b1"))
	assert_true(d["entries"].has("manhole__b1"))
	assert_eq(b["grid"].building_at(Vector2i(2, 2)), 7)
	assert_eq(b["containers"]["box"]["cell"], Vector2i(2, 2))
	d["grid"].doors[Vector2i(6, 2)]["state"] = "open"
	assert_eq(b["grid"].doors[Vector2i(2, 2)]["state"], "closed")


func test_join_rejects_invalid_input_and_accepts_one_block() -> void:
	for args in [[[], []], [[raw()], []], [[null], [Vector2i.ZERO]],
		[[raw()], [Vector2(0, 0)]], [[raw()], [Vector2i(-1, 0)]],
		[[raw(), raw()], [Vector2i.ZERO, Vector2i(3, 0)]]]:
		assert_true(Join.join(args[0], args[1]).has("error"))
	var bad := raw()
	bad["buildings"].append(bad["buildings"][0].duplicate())
	assert_true(Join.join([bad], [Vector2i.ZERO]).has("error"))
	var one := Join.join([raw()], [Vector2i.ZERO])
	assert_false(one.has("error"))
	assert_eq(one["grid"].height, 4)
	bad = raw()
	bad["spawns"]["dead_street"] = 12
	assert_true(Join.join([bad], [Vector2i.ZERO]).has("error"))
	bad = raw()
	bad["containers"]["box__b1"] = {"cell": Vector2i(2, 2)}
	assert_true(Join.join([bad, raw()], [Vector2i.ZERO, Vector2i(4, 0)]).has("error"))


func test_nested_coordinate_keys_move_but_direction_fields_do_not() -> void:
	var a := raw()
	a["levels"][1] = Grid.new(4, 4)
	a["entries"]["floor_entry"] = [Vector2i(2, 1)]
	a["entry_levels"] = {"floor_entry": 1}
	a["marks"] = {Rect2i(1, 1, 1, 1): Vector3(1, 2, 3), Vector3(2, 1, 1): Vector2i.ONE}
	a["props"][0]["facing"] = Vector3(0, 0, 1)
	var d := Join.join([a], [Vector2i(4, 3)])
	assert_eq(d["marks"][Rect2i(5, 4, 1, 1)], Vector3(5, 2, 6))
	assert_eq(d["marks"][Vector3(6, 1, 4)], Vector2i(5, 4))
	assert_eq(d["props"][0]["facing"], Vector3(0, 0, 1))
	assert_eq(d["entries"]["floor_entry"], [Vector2i(6, 4)])


func test_raw_size_and_registry_isolation() -> void:
	var d := Proto.build()
	assert_between(d["grid"].width, 300, 360)
	assert_between(d["grid"].height, 180, 220)
	assert_false(Maps.has(Proto.PLACE_ID))
	assert_false(Maps.ids().has(Proto.PLACE_ID))
	assert_false(d["anchors"].has("flee_exit"))
	assert_eq(d["train_cars"].size(), 5)
	var ids := {}
	for b in d["buildings"]:
		assert_false(ids.has(b["id"]))
		ids[b["id"]] = true
	for id in d["containers"]:
		assert_eq(d["containers"][id]["id"], id)
	assert_eq(d["containers"].size(), Proto.West.build()["containers"].size() + Proto.East.build()["containers"].size() + d["wide_lots"]["containers"].size())


func test_two_blocks_share_top_row_and_south_has_two_rows_of_lots() -> void:
	var sources := Proto.sources()
	var positions := Proto.layout(sources)
	assert_eq(positions, [Vector2i.ZERO, Vector2i(174, 0)])
	var d := Proto.assemble(sources)
	assert_has(d, "wide_lots")
	if not d.has("wide_lots"):
		return
	var lots: Dictionary = d["wide_lots"]
	assert_eq(lots["rect"], Rect2i(0, 145, 334, 55))
	assert_eq(lots["connectors"].size(), 3)
	assert_gt(lots["rows"][0], 0)
	assert_gt(lots["rows"][1], 0)
	assert_eq(lots["buildings"].size(), lots["rows"][0] + lots["rows"][1])
	var homes := 0
	for b in d["buildings"]:
		if lots["buildings"].has(b["id"]):
			assert_true(lots["rect"].encloses(b["rect"]))
			homes += 1 if b["role"] == "home" else 0
	assert_eq(homes, lots["homes"])
	assert_gte(homes * 3, lots["buildings"].size() * 2)
	# 기존 원본의 바닥과 건물은 그대로다. 없앤 열차/승강장과 연장한 철길만 예외다.
	var building_index := 0
	for block in range(sources.size()):
		var src: Grid = sources[block]["grid"]
		var offset: Vector2i = positions[block]
		for building in sources[block]["buildings"]:
			var rect: Rect2i = building["rect"]
			assert_eq(d["buildings"][building_index]["rect"], Rect2i(rect.position + offset, rect.size))
			building_index += 1
		var changed: Array[Vector2i] = []
		for y in range(src.height):
			for x in range(src.width):
				var c := Vector2i(x, y)
				if block == 1 and (src.floor_at(c) in [Grid.Floor.RAIL, Grid.Floor.PLATFORM] or sources[block]["train"].has_point(c)):
					continue
				if d["grid"].floor_at(c + offset) != src.floor_at(c):
					changed.append(c)
		assert_eq(changed, [], "기존 블록의 바닥 변경: " + str(block))


func test_lot_adapter_keeps_source_and_rejects_missing_roads_or_short_band() -> void:
	var g := Grid.new(70, 10)
	for x in range(g.width):
		g.floor[g.index(Vector2i(x, 9))] = Grid.Floor.ROAD
	var original := {"grid": g, "levels": {0: g}, "buildings": [], "containers": {},
		"labels": [], "props": [], "low_blocks": [], "place_id": Proto.PLACE_ID, "place_kind": "houses"}
	var blocks: Array[Rect2i] = [Rect2i(0, 0, 33, 10), Rect2i(37, 0, 33, 10)]
	var before_floor := g.floor.duplicate()
	assert_true(Lots.append_rows({}, [], 65).has("error"))
	assert_true(Lots.append_rows(original, blocks, 20).has("error"))
	var d := Lots.append_rows(original, blocks, 65)
	assert_false(d.has("error"))
	assert_eq(g.height, 10)
	assert_eq(g.floor, before_floor)
	assert_eq(original["buildings"], [])
	assert_eq(original["containers"], {})
	if d.has("error"):
		return
	assert_true(Lots.append_rows(d, blocks, 100).has("error"), "중복 집터 생성 거절")
	g.floor.fill(Grid.Floor.SNOW)
	assert_true(Lots.append_rows(original, blocks, 65).has("error"), "남쪽 연결 길 없음")


func test_no_large_empty_fields_and_enough_buildings() -> void:
	var d := Proto.build()
	var empty := empty_tiles(d["grid"])
	assert_lte(empty.size(), 2, "건물도 길도 없는 40칸 구획: " + str(empty))
	assert_gte(d["buildings"].size(), MIN_BUILDINGS)


func test_empty_field_check_counts_partial_edge_tiles() -> void:
	var g := Grid.new(45, 41)
	assert_eq(empty_tiles(g).size(), 4)
	g.floor[g.index(Vector2i(44, 40))] = Grid.Floor.ROAD
	g.building[g.index(Vector2i(0, 0))] = 0
	assert_eq(empty_tiles(g), [Rect2i(40, 0, 5, 40), Rect2i(0, 40, 40, 1)])


static func empty_tiles(g: Grid, area: Rect2i = Rect2i()) -> Array[Rect2i]:
	var empty: Array[Rect2i] = []
	if not area.has_area():
		area = Rect2i(0, 0, g.width, g.height)
	for y in range(area.position.y, area.end.y, EMPTY_TILE_SIZE):
		for x in range(area.position.x, area.end.x, EMPTY_TILE_SIZE):
			var tile := Rect2i(x, y, mini(EMPTY_TILE_SIZE, area.end.x - x), mini(EMPTY_TILE_SIZE, area.end.y - y))
			var occupied := false
			for row in range(tile.position.y, tile.end.y):
				for col in range(tile.position.x, tile.end.x):
					var c := Vector2i(col, row)
					if g.building_at(c) >= 0 or g.floor_at(c) == Grid.Floor.ROAD:
						occupied = true
						break
				if occupied:
					break
			if not occupied:
				empty.append(tile)
	return empty


func test_finished_map_is_deterministic_and_every_box_is_reachable() -> void:
	var a := Maps.build_from(Proto)
	var b := Maps.build_from(Proto)
	for key in ["containers", "buildings", "props", "stairs", "anchors", "entries", "train", "wide_lots"]:
		assert_eq(a[key], b[key], key)
	for lv in a["levels"]:
		for key in ["solid", "floor", "building", "zone", "doors", "windows"]:
			assert_eq(a["levels"][lv].get(key), b["levels"][lv].get(key), str(lv) + key)
	var g: Grid = a["grid"]
	var ids := {}
	for building in a["buildings"]:
		assert_false(ids.has(building["id"]))
		ids[building["id"]] = true
	assert_eq(a["train_cars"].size(), 5)
	assert_gte(a["buildings"].size(), MIN_BUILDINGS)
	var filled := {}
	for box in a["containers"].values():
		filled[int(box.get("building", -1))] = true
	for id in a["wide_lots"]["buildings"]:
		assert_true(filled.has(id), "아래 줄 집터의 후처리 상자: " + str(id))
	var exit: Vector2i = a["anchors"]["flee_exit"]
	assert_true(exit.x == 0 or exit.y == 0 or exit.x == g.width - 1 or exit.y == g.height - 1)
	assert_eq(g.width, 394)
	assert_eq(g.height, 260)
	assert_lte(empty_tiles(g, a["map_ring"]["inner"]).size(), 2, "후처리 뒤 본체의 빈 들판")
	for id in a["entries"]:
		if a.get("manholes", {}).has(id) or int(a.get("entry_levels", {}).get(id, 0)) != 0:
			continue
		for c: Vector2i in a["entries"][id]:
			assert_true(c.x == 0 or c.y == 0 or c.x == g.width - 1 or c.y == g.height - 1, id)
	var seen := reachable(a, a["spawns"]["squad"][0])
	for id in a["containers"]:
		var box: Dictionary = a["containers"][id]
		var c: Vector2i = box["cell"]
		var lv := int(box.get("level", 0))
		var touches := false
		for step in [Vector2i.ZERO, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			touches = touches or seen.has(Vector3i(c.x + step.x, lv, c.y + step.y))
		assert_true(touches, id)


# test_map_ring's four-neighbour flood, extended through actual stair cells.
static func reachable(data: Dictionary, start: Vector2i) -> Dictionary:
	var first := Vector3i(start.x, 0, start.y)
	var queue: Array[Vector3i] = [first]
	var seen := {first: true}
	var links := {}
	for stair in data["stairs"]:
		var c: Vector2i = stair["cell"]
		var low := Vector3i(c.x, int(stair["low"]), c.y)
		var high := Vector3i(c.x, int(stair["high"]), c.y)
		if not links.has(low):
			links[low] = []
		if not links.has(high):
			links[high] = []
		links[low].append(high)
		links[high].append(low)
	var head := 0
	while head < queue.size():
		var at := queue[head]
		head += 1
		var next: Array = links.get(at, []).duplicate()
		for step in [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK]:
			next.append(at + step)
		for cell: Vector3i in next:
			if not seen.has(cell) and data["levels"].has(cell.y) and data["levels"][cell.y].people_can_walk(Vector2i(cell.x, cell.z)):
				seen[cell] = true
				queue.append(cell)
	return seen


func test_record_counts_events_and_injects_io_only_for_proto() -> void:
	var state := Recorder.begin(Proto.PLACE_ID, [2, 3], Vector3.ZERO)
	state = Recorder.reduce(state, {"kind": "move", "position": Vector3.ZERO, "building": -1})
	state = Recorder.reduce(state, {"kind": "move", "position": Vector3(3, 0, 4), "building": 2})
	state = Recorder.reduce(state, {"kind": "move", "position": Vector3.ZERO, "building": 2})
	for id in ["a", "a", "b"]:
		state = Recorder.reduce(state, {"kind": "search", "id": id})
	state = Recorder.reduce(state, {"kind": "unload", "items": 3})
	state = Recorder.reduce(state, {"kind": "unload", "items": 0})
	var summary := Recorder.summary(state)
	assert_eq(summary["entered_houses"], 1)
	assert_eq(summary["left_houses"], 1)
	assert_eq(summary["opened_boxes"], 2)
	assert_eq(summary["unload_trips"], 1)
	assert_eq(summary["unloaded_items"], 3)
	assert_eq(summary["walked_m"], 10.0)
	assert_eq(summary["farthest_station_m"], 5.0)
	var writes: Array = []
	var writer := func(path: String, payload: Dictionary) -> Error:
		writes.append([path, payload])
		return OK
	var clock := func() -> String: return "fake"
	assert_eq(Recorder.finish(state, clock, writer), OK)
	assert_eq(writes[0][0], "user://playtest/wide_fake.json")
	assert_eq(Recorder.finish(Recorder.begin("houses_01", [], Vector3.ZERO), clock, writer), OK)
	assert_eq(writes.size(), 1)
	assert_eq(Recorder.finish(state, clock, func(_p: String, _d: Dictionary) -> Error: return ERR_CANT_CREATE), ERR_CANT_CREATE)
	assert_eq(Recorder.finish(state, func() -> String: return "../bad", writer), ERR_INVALID_PARAMETER)
	assert_eq(writes.size(), 1)
	var original := state.duplicate(true)
	var changed := Recorder.reduce(state, {"kind": "enter", "building": 3})
	assert_eq(state, original)
	assert_eq(Recorder.summary(changed)["left_houses"], 0)
