extends SceneTree
## 리드의 창 실행 전용. 게임 규칙/기록기 상태를 쓰지 않고 정상 행동과 결과를 맞댄다.
const Boot = preload("res://game/boot.gd")
const Grid = preload("res://game/world/field_grid.gd")
const SearchRules = preload("res://game/sim/search_rules.gd")
const Wear = preload("res://game/sim/wear.gd")
const SLOT_NAMES := ["field_save.json", "s1a_game_v2.json", "slice_save.json"]
const COUNT_KEYS := ["entered_building_ids", "entered_houses", "opened_boxes", "unload_trips", "unloaded_items"]
const BUILD_SECONDS := 180
const SEED := "575"


class SmokeBoot:
	extends Boot

	func _ready() -> void:
		# 저장 자동 재개만 생략한다. 메뉴 기본값을 준비한 뒤 원래 _start를 그대로 호출한다.
		theme = UiTheme.make(24)
		for row in CHOICES:
			settings[row[0]] = row[2][0][0]
		settings["fps_cap"] = default_fps_cap()
		_cap_fps()


var boot: Node
var field: Node3D
var out_dir := ""
var run_name := ""
var before_slots: Dictionary = {}
var before_records: Dictionary = {}
var initially_searched: Dictionary = {}
var observing := false
var visited: Dictionary = {}
var opened: Dictionary = {}
var trips := 0
var items_unloaded := 0
var result: Dictionary = {}
var search_picture := false
var end_picture := false
var old_seed := ""
var had_seed := false
var seed_changed := false
var guard := Mutex.new()
var watchdog := Thread.new()
var deadline_ms: int = 0
var deadline_phase := "짓기"
var finished := false


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_dir = arg.trim_prefix("--out=")
		else:
			printerr("알 수 없는 인자: ", arg)
			print("WIDE_SMOKE_DONE ok=0")
			quit(2)
			return
	if out_dir.is_empty() or DisplayServer.get_name() == "headless" or OS.has_feature("mobile"):
		printerr("PC 창과 --out=<화면 저장 폴더>가 필요합니다")
		print("WIDE_SMOKE_DONE ok=0")
		quit(2)
		return
	var err := DirAccess.make_dir_recursive_absolute(out_dir)
	if err != OK:
		printerr("화면 폴더 생성 실패: ", error_string(err))
		print("WIDE_SMOKE_DONE ok=0")
		quit(2)
		return
	run_name = "wide_smoke_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	before_slots = slot_snapshot()
	before_records = record_files()
	print("SMOKE save_files_before=", JSON.stringify(before_slots))
	if before_slots.has("error"):
		_fail("저장 슬롯을 비교할 기준을 읽지 못했습니다")
		return
	deadline_ms = Time.get_ticks_msec() + BUILD_SECONDS * 1000
	err = watchdog.start(_watch)
	if err != OK:
		_fail("제한시간 감시 시작 실패: " + error_string(err))
		return
	had_seed = OS.has_environment("S2_SEED")
	old_seed = OS.get_environment("S2_SEED")
	OS.set_environment("S2_SEED", SEED)
	seed_changed = true
	boot = SmokeBoot.new()
	root.add_child(boot)
	boot.settings["place_kind"] = "_town_wide_proto"
	boot._start()
	field = boot.field
	if Time.get_ticks_msec() >= deadline_ms:
		_fail("지도 짓기: 180초 초과")
		return
	if not await _wait_until(func() -> bool: return is_instance_valid(field) and field.is_built, BUILD_SECONDS, "지도 짓기"):
		return
	# _start의 동기 짓기도 별도 감시 스레드가 180초에 끊는다.
	guard.lock()
	deadline_ms = Time.get_ticks_msec() + 420000
	deadline_phase = "정차 진행"
	guard.unlock()
	_restore_seed()
	if field.data.get("place_id") != "_town_wide_proto" or bool(field.opts.get("field_save", true)):
		_fail("메뉴 시험판 진입 또는 저장 격리 옵션이 다릅니다")
		return
	print("SMOKE start=boot._start seed=", field.opts.get("seed"), " field_save=", field.opts.get("field_save"))
	field.finished.connect(func(value: Dictionary) -> void: result = value.duplicate(true))
	for id in field.data["containers"]:
		if bool(field.data["containers"][id].get("searched", false)):
			initially_searched[id] = true
	observing = true
	if not await _wait_until(func() -> bool: return field.arrive_t < 0.0, 40, "도착 연출"):
		return
	for person in field.squad:
		if person != field.player:
			field.hud._command(person, "wait", false)
	_observe()
	var targets := nearest_houses(_candidates())
	print("SMOKE targets=", JSON.stringify(targets))
	if targets.size() != 3:
		_fail("실제 수색 가능한 서로 다른 집이 세 채 미만입니다")
		return
	for index in range(targets.size()):
		if not await _visit(targets[index], index == 0):
			return
	if not await _unload():
		return
	_observe()
	field.depart()
	if not await _wait_until(func() -> bool: return not result.is_empty(), 15, "정차 종료", true):
		return
	if result.get("reason") != "departed":
		_fail("열차 출발로 끝나지 않았습니다")
		return
	if field.hud != null:
		if not await _wait_until(func() -> bool: return field.hud.end_up, 30, "영수증 카드", true):
			return
		end_picture = await _capture("receipt")
	else:
		print("SMOKE receipt_picture=카드 없음")
	_end(search_picture and (end_picture or field.hud == null))


## 시계만 기다리며 게임의 _step/타이머를 직접 돌리거나 수색 시간을 바꾸지 않는다.
func _wait_until(predicate: Callable, seconds: int, label: String, allow_end: bool = false) -> bool:
	var until := Time.get_ticks_msec() + seconds * 1000
	while true:
		if is_instance_valid(field) and field.is_built:
			_observe()
			if field.ended and not allow_end:
				_fail(label + ": 정차가 먼저 끝났습니다")
				return false
		if predicate.call():
			return true
		if Time.get_ticks_msec() >= until:
			_fail(label + ": 제한시간 초과")
			return false
		await process_frame
	return false


func _visit(target: Dictionary, first: bool) -> bool:
	var id: String = target["id"]
	var box: Dictionary = field.data["containers"][id]
	if not _teleport(target["front"], int(target["level"])):
		return false
	var settle := Time.get_ticks_msec() + 450
	if not await _wait_until(func() -> bool: return Time.get_ticks_msec() >= settle, 5, "집 안 화면"):
		return false
	var player = field.player
	if field.grid_at(player.position).building_at(Grid.cell_of(player.position)) != int(target["building"]):
		_fail("상자 앞 칸이 고른 집 안이 아닙니다")
		return false
	field.actions.search(player, id)
	if player.action != "search":
		_fail("수색을 시작하지 못했습니다: " + id)
		return false
	if first:
		search_picture = await _capture("search")
		if not search_picture:
			_fail("첫 수색 화면 저장 실패")
			return false
	if not await _wait_until(func() -> bool: return bool(box.get("searched", false)) and player.action == "", 60, "수색 " + id):
		return false
	_observe()
	field.hud._close_modal(false)
	var before: Dictionary = player.items.duplicate(true)
	var box_count: int = box.get("items", []).size()
	var takeable := false
	for item in box.get("items", []):
		if item is String and not Wear.is_garment(item):
			takeable = true
	if not box.get("items", []).is_empty():
		field.actions.take_all(player, id)
		if not await _wait_until(func() -> bool: return player.action == "" and not field.actions.take_queue.has(player.get_instance_id()), 120, "물건 담기 " + id):
			return false
	if takeable and box.get("items", []).size() >= box_count:
		_fail("담을 물건이 있지만 하나도 꺼내지 못했습니다: " + id)
		return false
	field.hud._close_modal(false)
	print("SMOKE searched_box=", id, " building=", target["building"], " bag_added=", _added_items(before, player.items))
	return true


func _teleport(cell: Vector2i, level: int) -> bool:
	var player = field.player
	if not player.can_act() or player.action != "":
		_fail("대장이 움직일 수 없는 상태입니다")
		return false
	field.hud._close_modal(false)
	player.stop()
	player.stick = Vector2.ZERO
	player.drive_speed = 0.0
	player.drive_dir = Vector3.ZERO
	player.position = field.lift(cell, level)
	# recorder.observe는 호출하지 않는다. 게임의 다음 _step이 이 순간이동을 관측한다.
	print("SMOKE teleport cell=", cell, " level=", level)
	return true


func _unload() -> bool:
	var cell = _unload_cell()
	if not cell is Vector2i:
		_fail("걸을 수 있는 열차 하역 자리가 없습니다")
		return false
	if not _teleport(cell, 0):
		return false
	var settle := Time.get_ticks_msec() + 150
	if not await _wait_until(func() -> bool: return Time.get_ticks_msec() >= settle, 5, "하역 자리"):
		return false
	var before: Dictionary = field.player.items.duplicate(true)
	var moved: bool = field.actions.load_train(field.player)
	# 실제 소지품 감소에서 독립 집계한다. unloaded/telemetry/recorder 카운터는 기대값으로 읽지 않는다.
	var removed := 0
	for id in before:
		removed += maxi(0, int(before[id]) - int(field.player.items.get(id, 0)))
	if not moved or removed <= 0:
		_fail("실제 하역 1회 이상을 수행하지 못했습니다")
		return false
	trips += 1
	items_unloaded += removed
	return true


func _observe() -> void:
	if not observing or not is_instance_valid(field) or not field.is_built or field.ended:
		return
	# 기록기와 별개로 실제 위치와 상자의 검색 완료 전이를 읽는다.
	for person in field.squad:
		if person.is_alive():
			var id: int = field.grid_at(person.position).building_at(Grid.cell_of(person.position))
			if id >= 0:
				visited[id] = true
	for id in field.data["containers"]:
		if not initially_searched.has(id) and bool(field.data["containers"][id].get("searched", false)):
			opened[id] = true


func _candidates() -> Array:
	var out: Array = []
	var buildings := {}
	for building in field.data["buildings"]:
		buildings[int(building["id"])] = building
	var station := Vector2(field.data["anchors"]["horde_home"])
	for id in field.data["containers"]:
		var box: Dictionary = field.data["containers"][id]
		var building := int(box.get("building", -1))
		if not buildings.has(building) or not SearchRules.can_search(box) or box.has("pick"):
			continue
		var level := int(box.get("level", 0))
		var front = _box_front(box)
		if not front is Vector2i:
			continue
		var has_cargo := false
		for item in box.get("items", []):
			if item is String and not Wear.is_garment(item) and not field.actions.AMMO_ITEMS.has(item) and field.actions.goes_to_train(item):
				has_cargo = true
		var rect: Rect2i = buildings[building]["rect"]
		out.append({"building": building, "distance2": station.distance_squared_to(Vector2(rect.get_center())),
			"id": String(id), "level": level, "front": front, "has_cargo": has_cargo})
	return out


func _box_front(box: Dictionary):
	var level := int(box.get("level", 0))
	if not field.levels.has(level):
		return null
	var grid: Grid = field.levels[level]
	var at: Vector2i = box["cell"]
	for step in [Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP]:
		var c: Vector2i = at + step
		if grid.solid_at(c) == Grid.Solid.NONE and grid.people_can_walk(c) and grid.building_at(c) == int(box.get("building", -1)) and grid.body_line_clear(c, at):
			return c
	return null


func _unload_cell():
	var best = null
	var distance := INF
	var station := Vector2(field.data["anchors"]["horde_home"])
	for rect: Rect2i in field.data["unloading"]:
		for y in range(rect.position.y, rect.end.y):
			for x in range(rect.position.x, rect.end.x):
				var c := Vector2i(x, y)
				var d := station.distance_squared_to(Vector2(c))
				if d < distance and field.grid.building_at(c) < 0 and field.grid.people_can_walk(c) and field.FieldMaps.by_train(field.data, c):
					best = c
					distance = d
	return best


## 순수 선택: 건물 중심의 역까지 거리, 건물 번호, 상자 이름 순으로 고정한다.
## 같은 집에서는 하역 가능한 물건이 있는 상자를 우선한다. 입력은 바꾸지 않는다.
static func nearest_houses(candidates: Array, count: int = 3) -> Array:
	var by_house := {}
	for row in candidates:
		if not row is Dictionary or not row.get("building") is int or int(row["building"]) < 0 or not row.get("id") is String:
			continue
		if String(row["id"]).is_empty() or not (row.get("distance2") is int or row.get("distance2") is float):
			continue
		if not is_finite(float(row["distance2"])) or float(row["distance2"]) < 0.0:
			continue
		var id: int = row["building"]
		if not by_house.has(id) or _box_before(row, by_house[id]):
			by_house[id] = row.duplicate(true)
	var rows: Array = by_house.values()
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var da := float(a.get("distance2", INF))
		var db := float(b.get("distance2", INF))
		return da < db if da != db else int(a["building"]) < int(b["building"]))
	return rows.slice(0, maxi(0, count))


static func _box_before(a: Dictionary, b: Dictionary) -> bool:
	var cargo_a := bool(a.get("has_cargo", false))
	var cargo_b := bool(b.get("has_cargo", false))
	return cargo_a if cargo_a != cargo_b else String(a["id"]) < String(b["id"])


static func compare_counts(want: Dictionary, file: Dictionary, receipt: Dictionary) -> Array:
	var rows: Array = []
	for key in COUNT_KEYS:
		rows.append({"key": key, "want": want.get(key), "got_file": file.get(key), "got_receipt": receipt.get(key),
			"ok": _same_count(key, want.get(key), file.get(key)) and _same_count(key, want.get(key), receipt.get(key))})
	return rows


static func _same_count(key: String, want, got) -> bool:
	if key == "entered_building_ids":
		if not want is Array or not got is Array or want.size() != got.size():
			return false
		var a: Array = []
		var b: Array = []
		for pair in [[want, a], [got, b]]:
			for id in pair[0]:
				if not (id is int or id is float) or not is_finite(float(id)) or float(id) != floorf(float(id)) or pair[1].has(int(id)):
					return false
				pair[1].append(int(id))
		a.sort()
		b.sort()
		return a == b
	return (want is int or want is float) and (got is int or got is float) and float(want) == float(got)


static func _added_items(before: Dictionary, after: Dictionary) -> int:
	var total := 0
	for id in after:
		total += maxi(0, int(after[id]) - int(before.get(id, 0)))
	return total


func _capture(label: String) -> bool:
	await RenderingServer.frame_post_draw
	if label == "search" and field.player.action != "search":
		return false
	var shot := root.get_texture().get_image()
	if shot == null or shot.is_empty():
		return false
	var path := out_dir.path_join(run_name + "_" + label + ".png")
	if FileAccess.file_exists(path):
		return false
	var err := shot.save_png(path)
	print("SMOKE picture=", path, " ok=", int(err == OK))
	return err == OK


static func slot_snapshot() -> Dictionary:
	var out := {}
	var directory := DirAccess.open("user://")
	if directory == null:
		return {"error": "user 디렉터리를 읽지 못했습니다"}
	for base in SLOT_NAMES:
		out[base] = {"exists": false}
	var files := directory.get_files()
	files.sort()
	for name in files:
		var belongs := false
		for base in SLOT_NAMES:
			belongs = belongs or name == base or name.begins_with(base + ".")
		if not belongs:
			continue
		var path := "user://".path_join(name)
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			out["error"] = "저장 파일 읽기 실패: " + name
			continue
		var length := file.get_length()
		file.close()
		var digest := FileAccess.get_sha256(path)
		if digest.is_empty():
			out["error"] = "저장 파일 해시 실패: " + name
		out[name] = {"exists": true, "bytes": length, "sha256": digest, "modified": FileAccess.get_modified_time(path)}
	return out


static func record_files() -> Dictionary:
	var out := {}
	var directory := DirAccess.open("user://playtest")
	if directory == null:
		return out
	for name in directory.get_files():
		if name.begins_with("wide_") and name.ends_with(".json"):
			out["user://playtest/" + name] = true
	return out


func _record_read() -> Dictionary:
	var added: Array[String] = []
	for path: String in record_files():
		if not before_records.has(path) and path.get_file().contains("_%d_" % OS.get_process_id()):
			added.append(path)
	if added.size() != 1:
		print("SMOKE record_file_count=", added.size(), " want=1")
		return {}
	var file := FileAccess.open(added[0], FileAccess.READ)
	if file == null:
		return {}
	var content := file.get_as_text()
	file.close()
	var parser := JSON.new()
	if parser.parse(content) != OK or not parser.data is Dictionary:
		return {}
	print("SMOKE record_file=", added[0])
	return parser.data


func _fail(reason: String) -> void:
	printerr("SMOKE 실패: ", reason)
	_end(false)


func _end(ok: bool) -> void:
	guard.lock()
	if finished:
		guard.unlock()
		return
	finished = true
	guard.unlock()
	if watchdog.is_started():
		watchdog.wait_to_finish()
	_restore_seed()
	var after_slots := slot_snapshot()
	var saves_ok := not before_slots.has("error") and not after_slots.has("error") and before_slots == after_slots
	print("SMOKE save_files_after=", JSON.stringify(after_slots))
	print("SMOKE save_files_unchanged ok=", int(saves_ok))
	var ids: Array = visited.keys()
	ids.sort()
	var want := {"entered_building_ids": ids, "entered_houses": ids.size(), "opened_boxes": opened.size(),
		"unload_trips": trips, "unloaded_items": items_unloaded}
	var file := _record_read()
	var receipt: Dictionary = result.get("receipt", {}).get("placeState", {}).get("wideProto", {})
	for row in compare_counts(want, file, receipt):
		print("SMOKE %s want=%s got_file=%s got_receipt=%s ok=%d" % [row["key"],
			JSON.stringify(row["want"]), JSON.stringify(row["got_file"]), JSON.stringify(row["got_receipt"]), int(row["ok"])])
		ok = ok and bool(row["ok"])
	print("SMOKE walked_m got_file=", file.get("walked_m"), " got_receipt=", receipt.get("walked_m"), " comparison=안함 순간이동포함")
	ok = ok and saves_ok and opened.size() == 3 and trips >= 1 and items_unloaded > 0 and result.get("reason") == "departed"
	print("WIDE_SMOKE_DONE ok=", int(ok))
	quit(0 if ok else 1)


func _restore_seed() -> void:
	if not seed_changed:
		return
	if had_seed:
		OS.set_environment("S2_SEED", old_seed)
	else:
		OS.unset_environment("S2_SEED")
	seed_changed = false


## 동기 지도 짓기가 메인 루프를 막아도 실제 벽시계 제한시간은 지킨다.
## 새 프로세스는 만들지 않는다. 초과 시 현재 도구 자신만 종료한다(PID 재탐색 없음).
func _watch() -> void:
	while true:
		guard.lock()
		var stop := finished
		var deadline := deadline_ms
		var phase := deadline_phase
		if not stop and Time.get_ticks_msec() >= deadline:
			finished = true
			guard.unlock()
			printerr("SMOKE 제한시간 초과: ", phase)
			var after := slot_snapshot()
			print("SMOKE save_files_after=", JSON.stringify(after))
			print("SMOKE save_files_unchanged ok=", int(not before_slots.has("error") and not after.has("error") and before_slots == after))
			print("WIDE_SMOKE_DONE ok=0")
			OS.kill(OS.get_process_id())
			return
		guard.unlock()
		if stop:
			return
		OS.delay_msec(100)


func _finalize() -> void:
	guard.lock()
	finished = true
	guard.unlock()
	if watchdog.is_started():
		watchdog.wait_to_finish()
	_restore_seed()
