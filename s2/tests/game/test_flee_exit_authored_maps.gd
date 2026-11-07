extends GutTest

## 6차(story_03 회귀): 지도가 출구를 직접 정한 모든 지도에서 FieldMaps.build 뒤의 출구를 본다.
## 원래 지도 바깥 줄에 정한 칸 → 최종 바깥 줄(투영)이나 숲 예외 칸, 걸을 수 있고 집결지에서 닿음.
## 안쪽에 정한 칸 → 정한 칸 + 띠가 밀어 준 만큼(map_ring.inner.position, 띠 없으면 0)과 정확히 같음.
## 지도를 많이 지으므로 지도마다 한 번 지어 요약만 파일 안에서 나눠 쓴다(큰 격자는 들고 있지 않는다).

const FieldGrid = preload("res://game/world/field_grid.gd")
const FieldMaps = preload("res://game/world/field_maps.gd")
const Ring = preload("res://game/world/map_ring.gd")

const KEPT: String = "flee_exit_kept"

static var _cases: Array[Dictionary] = []
static var _scan_errors: Array[String] = []
static var _scanned: bool = false


func after_all() -> void:
	_cases.clear()
	_scan_errors.clear()
	_scanned = false


## 탐침(_flee_exit_probe.gd)과 같은 판단: 이름·문자열이 아니라 원본 build 결과에 flee_exit가 있는 지도.
## 지도 목록은 FieldMaps.all_ids() — maps/ 폴더 밖의 기본 지도(first_leg_01_sulechow = sulehuf_map.gd)도 든다.
func _all_cases() -> Array[Dictionary]:
	if _scanned:
		return _cases
	_scanned = true
	var places: Array[String] = FieldMaps.all_ids()
	places.sort()
	for place: String in places:
		var script: Script = load(FieldMaps.path_of(place))
		if script == null:
			_scan_errors.append(place + ": 지도 스크립트를 읽지 못함")
			continue
		var summary: Dictionary = _raw_summary(script)
		if summary.is_empty():
			continue
		if summary.has("error"):
			_scan_errors.append(place + ": " + String(summary["error"]))
			continue
		summary["place"] = place
		_finish_summary(summary, FieldMaps.build(place))
		_cases.append(summary)
	return _cases


## 원본 build 결과에서 정한 칸과 원래 크기만 읽는다. 원본 사전은 이 함수가 끝나면 놓는다.
func _raw_summary(script: Script) -> Dictionary:
	var raw: Dictionary = script.build()
	if not raw.get("anchors", {}).has("flee_exit"):
		return {}
	var cell: Variant = raw["anchors"]["flee_exit"]
	var g: FieldGrid = raw.get("grid")
	if g == null or not cell is Vector2i:
		return {"error": "원본 격자 또는 정한 출구 칸이 없음 flee_exit=%s" % [cell]}
	var on_edge: bool = g.inside(cell) and (cell.x == 0 or cell.x == g.width - 1
		or cell.y == 0 or cell.y == g.height - 1)
	return {"authored": cell, "raw_size": Vector2i(g.width, g.height), "raw_edge": on_edge}


## 지은 지도에서 출구·띠 이동·숲 표시·보행·닿음을 읽고, 무인수 확정을 한 번 더 불러 같은지도 적는다.
func _finish_summary(summary: Dictionary, data: Dictionary) -> void:
	var g: FieldGrid = data.get("grid")
	var exit: Variant = data.get("anchors", {}).get("flee_exit")
	var shift: Vector2i = Vector2i.ZERO
	var ring: Variant = data.get("map_ring")
	if ring is Dictionary and ring.get("inner") is Rect2i:
		shift = ring["inner"].position
	summary["shift"] = shift
	summary["exit"] = exit
	summary["size"] = Vector2i(g.width, g.height) if g != null else Vector2i.ZERO
	var kept: Variant = data.get(KEPT)
	summary["kept"] = kept.duplicate(true) if kept is Dictionary else kept
	summary["final_edge"] = false
	summary["walk"] = false
	summary["reaches"] = false
	summary["refinish"] = null
	if g == null or not exit is Vector2i or not g.inside(exit):
		return
	summary["final_edge"] = exit.x == 0 or exit.x == g.width - 1 or exit.y == 0 or exit.y == g.height - 1
	summary["walk"] = g.people_can_walk(exit)
	var start: Variant = _start(g, Ring.anchor_home(data))
	summary["reaches"] = start is Vector2i and _region(g, start)[g.index(exit)] != 0
	Ring.finish_flee_exit(data)
	summary["refinish"] = data.get("anchors", {}).get("flee_exit")


## 문서화된 시작 칸 규칙: 집결지가 걸을 수 있으면 그 칸, 아니면 거리 제곱이 가장 작은 보행 칸(동률은 행 우선).
func _start(g: FieldGrid, home: Vector2i) -> Variant:
	if g.inside(home) and g.people_can_walk(home):
		return home
	var best: Variant = null
	var best_d: int = -1
	for y in range(g.height):
		for x in range(g.width):
			var c := Vector2i(x, y)
			if not g.people_can_walk(c):
				continue
			var d: int = (c - home).length_squared()
			if best_d < 0 or d < best_d:
				best = c
				best_d = d
	return best


## 구현(_walk_region)과 따로 세는 4방향 보행 연결 영역(1 = 닿는 칸).
func _region(g: FieldGrid, start: Vector2i) -> PackedByteArray:
	var seen := PackedByteArray()
	seen.resize(g.width * g.height)
	seen[g.index(start)] = 1
	var queue: Array[Vector2i] = [start]
	while not queue.is_empty():
		var at: Vector2i = queue.pop_back()
		for step: Vector2i in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			var next: Vector2i = at + step
			if g.inside(next) and seen[g.index(next)] == 0 and g.people_can_walk(next):
				seen[g.index(next)] = 1
				queue.append(next)
	return seen


func _label(c: Dictionary, expected: String) -> String:
	return "%s 정한=%s 띠이동=%s 기대=%s 실제=%s 크기=%s→%s" % [c["place"], c["authored"], c["shift"],
		expected, c["exit"], c["raw_size"], c["size"]]


func test_scan_finds_maps_that_set_their_own_exit_inside_and_on_the_edge() -> void:
	var cases: Array[Dictionary] = _all_cases()
	assert_true(_scan_errors.is_empty(), "지도 훑기 오류: %s" % [_scan_errors])
	var inside: Array[String] = []
	var edge: int = 0
	for c: Dictionary in cases:
		if c["raw_edge"]:
			edge += 1
		else:
			inside.append(String(c["place"]))
	assert_gt(edge, 0, "시험 전제 — 원래 바깥 줄에 출구를 정한 지도가 있음")
	assert_false(inside.is_empty(), "시험 전제 — 안쪽에 출구를 정한 지도(최소 story_03)가 있음")
	var places: Array = cases.map(func(c: Dictionary) -> String: return String(c["place"]))
	assert_has(places, FieldMaps.DEFAULT_PLACE, "maps/ 밖의 기본 지도도 훑음(출구를 직접 정함)")


func test_exits_set_on_the_original_edge_end_on_the_final_edge_or_forest_line() -> void:
	for c: Dictionary in _all_cases():
		if not c["raw_edge"]:
			continue
		var label: String = _label(c, "최종 바깥 줄(투영) 또는 숲 예외·보행·닿음")
		var forest: bool = c["exit"] is Vector2i and c["exit"] == c["authored"] + c["shift"] \
			and c["kept"] is Dictionary and c["kept"].get("cell") == c["exit"]
		assert_true(c["final_edge"] or forest, label + ": 최종 바깥 줄 또는 숲 예외 칸")
		assert_true(c["walk"], label + ": 걸을 수 있음")
		assert_true(c["reaches"], label + ": 집결지에서 걸어서 닿음")
		assert_eq(c["refinish"], c["exit"], label + ": 무인수 확정을 다시 불러도 같음")


func test_exits_set_inside_stay_at_the_authored_cell_plus_ring_shift() -> void:
	for c: Dictionary in _all_cases():
		if c["raw_edge"]:
			continue
		var expected: Vector2i = c["authored"] + c["shift"]
		var label: String = _label(c, str(expected))
		assert_eq(c["exit"], expected, label + ": 안쪽에 정한 출구는 정한 칸 + 띠 이동 그대로")
		assert_true(c["walk"] and c["reaches"], label + ": 걸을 수 있고 집결지에서 닿음")
		assert_eq(c["refinish"], c["exit"], label + ": 무인수 확정을 다시 불러도 같음")
