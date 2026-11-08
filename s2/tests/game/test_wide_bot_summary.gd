extends GutTest
## 봇 기록 모아 보기(_wide_bot_summary.gd)의 정적 판단 시험. 가짜 기록 사전만 쓰고 user://는 건드리지 않는다.
## WIDE_SUM_FAKE_DIR 환경 변수가 있으면 그 폴더에 도구 실행용 가짜 기록(지도 둘 × 씨앗 셋 + 중복 하나 + 깨진 파일 하나)을 쓴다.
const Summary = preload("res://tools/_wide_bot_summary.gd")


static func _record(place: String, seed_value: int, extra: Dictionary = {}) -> Dictionary:
	var out := {"place_id": place, "seed": seed_value, "driver": "bot", "walk_s": 120.0, "search_s": 60.0, "stop_s": 300.0,
		"late": false, "entered_houses": 4, "entered_building_ids": [1, 2, 3, 4], "total_houses": 10, "left_houses": 6,
		"opened_boxes": 9, "unload_trips": 2, "unloaded_items": 11, "walked_m": 500.0, "farthest_station_m": 80.0,
		"train_walk_s": 50.0, "between_walk_s": 30.0, "inside_walk_s": 40.0,
		"upper_search_s": 10.0, "upper_rooms_entered": 2, "upper_boxes_opened": 3}
	out.merge(extra, true)
	return out


const NEW_KEYS := ["train_walk_s", "between_walk_s", "inside_walk_s", "upper_search_s", "upper_rooms_entered", "upper_boxes_opened"]


## 나눈 값 셋(코디 12): ③ 집 안 ÷ 연 상자, ② 집 사이 ÷ 들어간 집, ① 열차 ÷ 하역 번. 분모 0·없음이면 칸 없음(「기록 없음」).
func test_per_unit_walk_columns() -> void:
	var row := _row("houses_03", 1)
	assert_almost_eq(float(row.get("inside_per_box", -1.0)), 40.0 / 9.0, 1e-9, "③ 40초 / 상자 9")
	assert_almost_eq(float(row.get("between_per_house", -1.0)), 30.0 / 4.0, 1e-9, "② 30초 / 집 4")
	assert_almost_eq(float(row.get("train_per_trip", -1.0)), 50.0 / 2.0, 1e-9, "① 50초 / 하역 2")
	var zero: Dictionary = Summary.parse_record(JSON.stringify(_record("houses_03", 2, {"unload_trips": 0, "opened_boxes": 0})))["row"]
	assert_false(zero.has("train_per_trip"), "하역 0번이면 나누지 않음")
	assert_false(zero.has("inside_per_box"), "상자 0개면 나누지 않음")
	assert_true(zero.has("between_per_house"))
	var old_record := _record("houses_03", 3)
	old_record.erase("inside_walk_s")
	assert_false(Summary.parse_record(JSON.stringify(old_record))["row"].has("inside_per_box"), "분자 없는 옛 기록")
	assert_false(row.has("train_per_round"), "왕복 번 없는 옛 기록은 ① 초/왕복 없음")
	var rounds: Dictionary = Summary.parse_record(JSON.stringify(_record("houses_03", 4, {"train_round_trips": 3})))["row"]
	assert_almost_eq(float(rounds.get("train_per_round", -1.0)), 50.0 / 3.0, 1e-9, "① 50초 / 왕복 3")
	var keys := Summary.COLUMNS.map(func(c: Array) -> String: return c[0])
	for key: String in ["unload_trips", "train_round_trips", "inside_per_box", "between_per_house", "train_per_trip", "train_per_round"]:
		assert_has(keys, key, "표 칸 " + key)


## 걷기 세 갈래·기타·위층 칸: 기록에 있으면 그대로, 없으면 「기록 없음」. 기타 = stop_s - walk_s - search_s.
func test_walk_split_other_and_upper_columns() -> void:
	var row := _row("houses_03", 1)
	assert_almost_eq(float(row.get("other_s", -1.0)), 120.0, 1e-9, "기타 = 정차 300 - 걷기 120 - 뒤지기 60")
	for key: String in NEW_KEYS:
		assert_true(row.has(key), key)
	var old := _row("houses_03", 2)
	for key: String in NEW_KEYS:
		old.erase(key)
	var no_stop := _record("houses_03", 3)
	no_stop.erase("stop_s")
	assert_false(Summary.parse_record(JSON.stringify(no_stop)).get("row", {}).has("other_s"), "정차 초가 없으면 기타도 없음")
	var columns := {}
	for column: Array in Summary.COLUMNS:
		columns[column[0]] = column
	for key: String in NEW_KEYS + ["other_s"]:
		assert_true(columns.has(key), "표 칸 " + key)
	if not columns.has("other_s") or not columns.has("train_walk_s") or not columns.has("inside_walk_s") or not columns.has("upper_rooms_entered"):
		return
	assert_eq(Summary.run_cell(old, columns["train_walk_s"]), Summary.MISSING)
	assert_eq(Summary.run_cell(old, columns["upper_rooms_entered"]), Summary.MISSING)
	assert_eq(Summary.run_cell(row, columns["other_s"]), "120.0")
	assert_eq(Summary.run_cell(row, columns["train_walk_s"]), "50.0")
	assert_eq(Summary.stat_cell([row, old], columns["inside_walk_s"], "mean"), "40.0 (1판)")
	var groups := Summary.group_by_map([row, old, _row("_town_wide_proto", 1, {"walk_s": 200.0, "train_walk_s": 120.0, "between_walk_s": 50.0, "inside_walk_s": 30.0, "stop_s": 600.0})])
	var text := Summary.markdown(groups, {"in_dir": "C:/x", "files": 3})
	for key: String in NEW_KEYS + ["other_s"]:
		assert_true(text.contains("`%s`" % key), "md 칸 이름 " + key)
	var svg := Summary.chart_svg(groups, {"skipped_total": 0})
	assert_true(svg.contains("정차 시간"), "네 번째 칸 제목")
	assert_true(svg.contains("정차 300.0"), "houses_03 쌓은 막대 위 평균 정차 초(갈래 있는 판만)")
	assert_true(svg.contains("정차 600.0"))
	assert_true(svg.contains("쌓기 1판 (2판 중)"), "갈래 칸이 없는 판은 쌓기에서 빠짐")
	assert_eq(svg.find("\u2212"), -1)
	var image := Image.new()
	assert_eq(image.load_svg_from_string(svg, 1.0), OK)
	assert_eq(image.get_width(), Summary.WIDTH)


static func _row(place: String, seed_value: int, extra: Dictionary = {}) -> Dictionary:
	var parsed := Summary.parse_record(JSON.stringify(_record(place, seed_value, extra), "\t"))
	return parsed.get("row", {})


static func _entry(row: Dictionary, path: String, mtime: int = 0) -> Dictionary:
	return {"path": path, "mtime": mtime, "row": row}


func test_ratio_zero_search_missing_and_bad_values() -> void:
	assert_almost_eq(float(Summary.ratio(120.0, 60.0)), 2.0, 1e-9)
	assert_almost_eq(float(Summary.ratio(0.0, 30.0)), 0.0, 1e-9)
	assert_null(Summary.ratio(120.0, 0.0))
	assert_null(Summary.ratio(0.0, 0.0))
	assert_null(Summary.ratio(10.0, -1.0))
	assert_null(Summary.ratio(null, 5.0))
	assert_null(Summary.ratio("12", 5.0))
	assert_null(Summary.ratio(INF, 2.0))
	assert_null(Summary.ratio(-1.0, 2.0))


func test_parse_record_rejects_broken_and_keeps_only_real_fields() -> void:
	assert_eq(Summary.parse_record("")["error"], "empty")
	assert_true(String(Summary.parse_record("{ not json").get("error", "")).begins_with("json_line_"))
	assert_eq(Summary.parse_record("[1, 2]")["error"], "not_object")
	assert_eq(Summary.parse_record(JSON.stringify({"seed": 1, "driver": "bot"}))["error"], "place_id_missing")
	assert_eq(Summary.parse_record(JSON.stringify(_record("houses_03", 1, {"driver": "human"})))["error"], "not_bot")
	assert_eq(Summary.parse_record(JSON.stringify(_record("houses_03", 1, {"seed": 1.5})))["error"], "seed_invalid")
	assert_eq(Summary.parse_record(JSON.stringify(_record("houses_03", 1, {"seed": "7"})))["error"], "seed_invalid")
	var row := _row("houses_03", 7)
	assert_eq(row["seed"], 7)
	assert_typeof(row["seed"], TYPE_INT)
	assert_eq(row["entered_houses"], 4.0)
	assert_eq(row["opened_boxes"], 9.0)
	assert_eq(row["unloaded_items"], 11.0)
	assert_eq(row["left_houses"], 6.0)
	assert_eq(row["late"], false)
	assert_almost_eq(float(row[Summary.RATIO_KEY]), 2.0, 1e-9)
	# 다른 칸은 표에 안 쓰므로 줄에 담지 않는다.
	assert_false(row.has("walked_m"))
	var broken := _row("houses_03", 2, {"opened_boxes": "많음", "late": "yes"})
	assert_false(broken.has("opened_boxes"))
	assert_false(broken.has("late"))
	var trimmed := _record("houses_03", 3)
	trimmed.erase("unloaded_items")
	var no_items: Dictionary = Summary.parse_record("\uFEFF" + JSON.stringify(trimmed))["row"]
	assert_false(no_items.has("unloaded_items"))


func test_zero_search_is_shown_and_left_out_of_stats() -> void:
	var rows := [_row("houses_03", 1, {"search_s": 0.0}), _row("houses_03", 2, {"walk_s": 90.0, "search_s": 30.0})]
	assert_false(rows[0].has(Summary.RATIO_KEY))
	var ratio_column: Array = Summary.COLUMNS[5]
	assert_eq(ratio_column[0], Summary.RATIO_KEY)
	assert_eq(Summary.run_cell(rows[0], ratio_column), Summary.NO_DIVIDE)
	assert_eq(Summary.run_cell(rows[1], ratio_column), "3.00")
	var stats := Summary.column_stats(rows, Summary.RATIO_KEY)
	assert_eq(stats["n"], 1)
	assert_almost_eq(float(stats["mean"]), 3.0, 1e-9)
	assert_eq(Summary.stat_cell(rows, ratio_column, "mean"), "3.00 (1판)")
	var text := Summary.markdown(Summary.group_by_map(rows), {"in_dir": "C:/x", "files": 2})
	assert_true(text.contains(Summary.NO_DIVIDE))
	var walk_only := _row("houses_03", 3)
	walk_only.erase("search_s")
	walk_only.erase(Summary.RATIO_KEY)
	assert_eq(Summary.run_cell(walk_only, ratio_column), Summary.MISSING)


func test_empty_list_gives_missing_tables_and_valid_svg() -> void:
	var picked := Summary.dedupe([])
	assert_eq(picked["rows"], [])
	assert_eq(picked["dropped"], [])
	assert_eq(Summary.group_by_map([]), [])
	assert_eq(Summary.column_stats([], "walk_s"), {"n": 0})
	assert_eq(Summary.stat_cell([], Summary.COLUMNS[0], "mean"), Summary.MISSING)
	var text := Summary.markdown([], {"in_dir": "C:/empty", "files": 0})
	assert_true(text.contains("읽은 판 없음"))
	assert_false(text.contains("| 지도 | 씨앗 |"))
	var svg := Summary.chart_svg([], {})
	assert_true(svg.contains(Summary.MISSING))
	var image := Image.new()
	assert_eq(image.load_svg_from_string(svg, 1.0), OK)
	assert_eq(image.get_width(), Summary.WIDTH)


func test_duplicates_keep_newest_and_count_dropped() -> void:
	var old := _entry(_row("houses_03", 1, {"entered_houses": 2}), "C:/a/wide_2026-11-08T10-00-00_1_1.json", 900)
	var fresh := _entry(_row("houses_03", 1, {"entered_houses": 5}), "C:/a/wide_2026-11-08T11-00-00_2_2.json", 100)
	var other := _entry(_row("houses_03", 2), "C:/a/wide_2026-11-08T09-00-00_3_3.json")
	var picked := Summary.dedupe([fresh, other, old])
	assert_eq(picked["rows"].size(), 2)
	assert_eq(picked["dropped"].size(), 1)
	assert_eq(picked["dropped"][0]["path"], old["path"])
	for row: Dictionary in picked["rows"]:
		if row["seed"] == 1:
			assert_eq(row["entered_houses"], 5.0)
	# 순서를 바꿔도 같은 쪽이 남는다.
	assert_eq(Summary.dedupe([old, fresh, other])["dropped"][0]["path"], old["path"])
	# 이름에 시각이 없으면 수정 시각, 그것도 같으면 경로가 큰 쪽.
	assert_true(Summary.is_newer({"path": "C:/b/x.json", "mtime": 5}, {"path": "C:/c/x.json", "mtime": 3}))
	assert_true(Summary.is_newer({"path": "C:/c/x.json", "mtime": 3}, {"path": "C:/b/x.json", "mtime": 3}))
	assert_false(Summary.is_newer({"path": "C:/b/x.json", "mtime": 3}, {"path": "C:/b/x.json", "mtime": 3}))
	assert_eq(Summary.file_stamp("C:/d/wide_2026-11-08T11-00-00_2_2.json"), "2026-11-08T11-00-00")
	assert_eq(Summary.file_stamp("C:/d/other.json"), "")
	# 다른 지도의 같은 씨앗은 중복이 아니다.
	var two_maps := Summary.dedupe([fresh, _entry(_row("_town_wide_proto", 1), "C:/a/wide_2026-11-08T08-00-00_4_4.json")])
	assert_eq(two_maps["rows"].size(), 2)
	assert_eq(two_maps["dropped"].size(), 0)


func test_one_map_only_and_stats() -> void:
	var rows := [_row("_town_wide_proto", 3, {"entered_houses": 9, "late": true}), _row("_town_wide_proto", 1, {"entered_houses": 6}),
		_row("_town_wide_proto", 2, {"entered_houses": 12})]
	rows[2].erase("opened_boxes")
	var groups := Summary.group_by_map(rows)
	assert_eq(groups.size(), 1)
	var seeds: Array = []
	for row: Dictionary in groups[0]["rows"]:
		seeds.append(row["seed"])
	assert_eq(seeds, [1, 2, 3])
	var stats := Summary.column_stats(rows, "entered_houses")
	assert_eq(stats, {"n": 3, "mean": 9.0, "min": 6.0, "max": 12.0})
	assert_eq(Summary.stat_cell(rows, Summary.COLUMNS[0], "mean"), "9.0")
	assert_eq(Summary.stat_cell(rows, Summary.COLUMNS[0], "min"), "6")
	assert_eq(Summary.stat_cell(rows, Summary.COLUMNS[1], "mean"), "9.0 (2판)")
	assert_eq(Summary.stat_cell(rows, Summary.COLUMNS[7], "mean"), "1/3")
	assert_eq(Summary.stat_cell(rows, Summary.COLUMNS[7], "max"), "-")
	var text := Summary.markdown(groups, {"in_dir": "C:/one", "files": 3})
	assert_true(text.contains("| _town_wide_proto | 2 | 12 | " + Summary.MISSING + " |"))
	assert_true(text.contains("| _town_wide_proto | 평균 | 3 | 9.0 |"))
	for column: Array in Summary.COLUMNS:
		if column[0] != Summary.RATIO_KEY:
			assert_true(text.contains("`%s`" % column[0]), "칸 이름 %s" % column[0])
	var svg := Summary.chart_svg(groups, {"skipped_total": 0})
	assert_eq(svg.find("\u2212"), -1)
	assert_true(svg.contains("_town_wide_proto"))
	assert_false(svg.contains("houses_03 "))
	var image := Image.new()
	assert_eq(image.load_svg_from_string(svg, 1.0), OK)
	assert_eq(image.get_width(), Summary.WIDTH)
	assert_eq(image.get_height(), Summary.HEIGHT)


func test_outline_path_and_text_function() -> void:
	var square := PackedVector3Array([Vector3(0, 0, 1), Vector3(10, 0, 1), Vector3(10, 10, 1), Vector3(0, 10, 1)])
	assert_eq(Summary.outline_path(square, PackedInt32Array([3]), 1.0, 2.0), "M1.00,2.00L11.00,2.00L11.00,12.00L1.00,12.00Z")
	var arc := PackedVector3Array([Vector3(0, 0, 1), Vector3(5, 5, 0), Vector3(10, 0, 1)])
	assert_eq(Summary.outline_path(arc, PackedInt32Array([2]), 0.0, 0.0), "M0.00,0.00Q5.00,5.00 10.00,0.00Z")
	var all_control := PackedVector3Array([Vector3(0, 0, 0), Vector3(10, 0, 0), Vector3(10, 10, 0), Vector3(0, 10, 0)])
	assert_eq(Summary.outline_path(all_control, PackedInt32Array([3]), 0.0, 0.0),
		"M0.00,5.00Q0.00,0.00 5.00,0.00Q10.00,0.00 10.00,5.00Q10.00,10.00 5.00,10.00Q0.00,10.00 0.00,5.00Z")
	assert_eq(Summary.outline_path(PackedVector3Array(), PackedInt32Array(), 0.0, 0.0), "")
	var groups := Summary.group_by_map([_row("houses_03", 1), _row("_town_wide_proto", 1)])
	var as_path := func(_x: float, _y: float, _t: String, _s: int, _a: String, _b: bool, _f: String) -> String: return "<path d=\"M0,0Z\"/>"
	var empty := func(_x: float, _y: float, _t: String, _s: int, _a: String, _b: bool, _f: String) -> String: return ""
	assert_false(Summary.chart_svg(groups, {}, as_path).contains("<text"))
	assert_true(Summary.chart_svg(groups, {}, empty).contains("<text"))
	assert_true(Summary.chart_svg(groups, {}).contains("<text"))


func test_map_order_puts_current_map_first() -> void:
	var groups := Summary.group_by_map([_row("_town_wide_proto", 1), _row("zeta", 1), _row("houses_03", 1), _row("alpha", 1)])
	var order: Array = []
	for group: Dictionary in groups:
		order.append(group["place_id"])
	assert_eq(order, ["houses_03", "_town_wide_proto", "alpha", "zeta"])


func test_arguments_need_absolute_disk_paths() -> void:
	var ok := Summary.arguments(PackedStringArray(["--in=C:\\tmp\\bot\\", "--out=C:/tmp/sum"]))
	assert_eq(ok, {"in": "C:/tmp/bot", "out": "C:/tmp/sum"})
	assert_true(Summary.arguments(PackedStringArray(["--in=C:/a"])).has("error"))
	assert_true(Summary.arguments(PackedStringArray(["--in=user://playtest", "--out=C:/b"])).has("error"))
	assert_true(Summary.arguments(PackedStringArray(["--in=res://x", "--out=C:/b"])).has("error"))
	assert_true(Summary.arguments(PackedStringArray(["--in=rel/dir", "--out=C:/b"])).has("error"))
	assert_true(Summary.arguments(PackedStringArray(["--in=C:/a", "--in=C:/b", "--out=C:/c"])).has("error"))
	assert_true(Summary.arguments(PackedStringArray(["--in=C:/a", "--out=C:/c", "--extra=1"])).has("error"))


func test_reads_folder_recursively_and_skips_broken() -> void:
	var temp := DirAccess.create_temp("wide_sum_test", false)
	assert_not_null(temp)
	if temp == null:
		return
	var folder := temp.get_current_dir()
	assert_eq(DirAccess.make_dir_recursive_absolute(folder.path_join("houses_03/s1")), OK)
	var files := {
		"houses_03/s1/wide_2026-11-08T10-00-00_1_1.json": JSON.stringify(_record("houses_03", 1), "\t"),
		"wide_2026-11-08T10-00-01_1_2.json": JSON.stringify(_record("_town_wide_proto", 1), "\t"),
		"broken.json": "{ \"place_id\": ",
		"notes.txt": "not a record",
	}
	for rel: String in files:
		var file := FileAccess.open(folder.path_join(rel), FileAccess.WRITE)
		file.store_string(String(files[rel]))
		file.close()
	var paths := Summary.list_json_files(folder)
	assert_eq(paths.size(), 3)
	var read := Summary.read_entries(paths)
	assert_eq(read["entries"].size(), 2)
	assert_eq(read["skipped"].size(), 1)
	assert_eq(String(read["skipped"][0]["path"]).get_file(), "broken.json")
	assert_eq(Summary.list_json_files(folder.path_join("none")).size(), 0)
	for rel: String in files:
		DirAccess.remove_absolute(folder.path_join(rel))
	DirAccess.remove_absolute(folder.path_join("houses_03/s1"))
	DirAccess.remove_absolute(folder.path_join("houses_03"))


## 도구 실행용 가짜 기록. WIDE_SUM_FAKE_DIR이 없으면 아무것도 쓰지 않는다.
func test_write_fake_folder_when_asked() -> void:
	var folder := OS.get_environment("WIDE_SUM_FAKE_DIR").strip_edges().replace("\\", "/")
	if folder.is_empty():
		pass_test("WIDE_SUM_FAKE_DIR 없음: 가짜 기록 폴더를 쓰지 않음")
		return
	assert_true(folder.is_absolute_path() and not folder.begins_with("user://") and not folder.begins_with("res://"))
	var written := 0
	for i in 3:
		var seed_value := i + 1
		var near_walk := 170.0 + 20.0 * i
		var wide_walk := 300.0 + 20.0 * i
		var near := _record("houses_03", seed_value, {"walk_s": near_walk, "search_s": 290.0 - 15.0 * i, "stop_s": 600.0,
			"entered_houses": 5 + i % 2, "total_houses": 8, "left_houses": 3 - i % 2, "opened_boxes": 14 + 2 * i, "unloaded_items": 21 + 3 * i,
			"train_walk_s": near_walk * 0.4, "between_walk_s": near_walk * 0.25, "inside_walk_s": near_walk * 0.35,
			"upper_search_s": 60.0 + 5.0 * i, "upper_rooms_entered": 3 + i, "upper_boxes_opened": 4 + i})
		var wide := _record("_town_wide_proto", seed_value, {"walk_s": wide_walk, "search_s": 220.0 - 10.0 * i, "stop_s": 600.0,
			"late": i == 2, "entered_houses": 9 + i, "total_houses": 24, "left_houses": 15 - i, "opened_boxes": 22 + 3 * i, "unloaded_items": 27 + 2 * i,
			"train_walk_s": wide_walk * 0.5, "between_walk_s": wide_walk * 0.3, "inside_walk_s": wide_walk * 0.2,
			"upper_search_s": 40.0 + 5.0 * i, "upper_rooms_entered": 2 + i, "upper_boxes_opened": 3 + i})
		written += _write_fake(folder.path_join("houses_03/seed_%d" % seed_value), "wide_2026-11-08T10-0%d-00_100_%d.json" % [i, seed_value], near)
		written += _write_fake(folder.path_join("_town_wide_proto/seed_%d" % seed_value), "wide_2026-11-08T11-0%d-00_200_%d.json" % [i, seed_value], wide)
	# 같은 지도·씨앗의 옛 기록 하나(버려져야 함)와 깨진 파일 하나.
	written += _write_fake(folder.path_join("houses_03/old"), "wide_2026-11-08T09-00-00_99_1.json",
		_record("houses_03", 1, {"entered_houses": 1, "opened_boxes": 1, "unloaded_items": 1}))
	written += _write_text(folder.path_join("broken"), "wide_broken.json", "{ \"place_id\": \"houses_03\", ")
	assert_eq(written, 8)


static func _write_fake(dir_path: String, file_name: String, payload: Dictionary) -> int:
	return _write_text(dir_path, file_name, JSON.stringify(payload, "\t"))


static func _write_text(dir_path: String, file_name: String, text: String) -> int:
	if DirAccess.make_dir_recursive_absolute(dir_path) != OK:
		return 0
	var file := FileAccess.open(dir_path.path_join(file_name), FileAccess.WRITE)
	if file == null:
		return 0
	file.store_string(text)
	file.close()
	return 1
