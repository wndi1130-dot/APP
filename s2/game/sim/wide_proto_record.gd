extends RefCounted
## 세기 판단은 begin/reduce/summary. 시계와 파일은 finish에 주입한다.
const PLACE_ID := "_town_wide_proto"
const Grid = preload("res://game/world/field_grid.gd")
const Rooms = preload("res://game/world/room_furnish.gd")
var state: Dictionary = {}
var closed := false
var last_path := ""
## 층마다 room_furnish.rooms_of 방 번호(칸마다). 벽·문·창 자리로만 나뉘어 판 동안 바뀌지 않는다. state에 넣지 않는다(reduce가 매번 복사).
var _room_of: Dictionary = {}


static func begin(place: String, buildings: Array, station: Vector3, options: Dictionary = {}) -> Dictionary:
	if place != PLACE_ID and not bool(options.get("playtest_record", false)):
		return {}
	var ids := {}
	for id in buildings:
		ids[int(id)] = true
	return {"place_id": place, "seed": int(options.get("seed", 0)), "driver": "bot" if options.get("driver", "human") == "bot" else "human",
		"walk_s": 0.0, "search_s": 0.0, "stop_s": 0.0, "late": false,
		"buildings": ids, "entered": {}, "boxes": {},
		"station": station, "last": null, "walked_m": 0.0, "farthest_station_m": 0.0,
		"unload_trips": 0, "unloaded_items": 0,
		"train_walk_s": 0.0, "between_walk_s": 0.0, "inside_walk_s": 0.0,
		"walk_inside": false, "walk_pending_s": 0.0, "walk_unload": false, "walk_entered": false,
		"upper_search_s": 0.0, "upper_rooms": {}, "upper_boxes": {},
		# 마지막으로 열차를 떠난 뒤(정차 시작·하역) 집에 들어갔나 — 열차 왕복 번을 세는 데 쓴다.
		"out_since_train": false}


static func reduce(before: Dictionary, event: Dictionary) -> Dictionary:
	if before.is_empty():
		return {}
	var out := before.duplicate(true)
	var kind := String(event.get("kind", ""))
	if kind == "time":
		for key in ["walk_s", "search_s"]:
			var seconds := float(event.get(key, 0.0))
			if is_finite(seconds) and seconds > 0.0:
				out[key] += seconds
				# 층이 없는 옛 이벤트는 땅층(0)으로 본다. 땅층 아닌 층(위층·지하)만 upper_ 칸에 더한다.
				if key == "search_s" and int(event.get("level", 0)) != 0:
					out["upper_search_s"] += seconds
				elif key == "walk_s":
					_split_walk(out, seconds)
	elif kind == "tick" or kind == "end":
		var elapsed := float(event.get("elapsed", 0.0))
		if is_finite(elapsed):
			out["stop_s"] = maxf(out["stop_s"], elapsed)
		if kind == "end":
			out["late"] = bool(event.get("late", false))
	if kind == "move" or kind == "enter":
		var id := int(event.get("building", -1))
		if out["buildings"].has(id):
			out["entered"][id] = true
			out["out_since_train"] = true
			var room := int(event.get("room", -1))
			if int(event.get("level", 0)) != 0 and room >= 0:
				out["upper_rooms"]["%d:%d" % [int(event["level"]), room]] = true
	if kind == "move" and event.get("position") is Vector3:
		var pos: Vector3 = event["position"]
		if not pos.is_finite():
			return before.duplicate(true)
		# 층 이동도 미터 단위 실거리로 센다. 역까지 거리는 평면 거리다.
		if out["last"] is Vector3:
			out["walked_m"] += pos.distance_to(out["last"])
		out["last"] = pos
		_walk_place(out, out["buildings"].has(int(event.get("building", -1))))
		var origin: Vector3 = out["station"]
		out["farthest_station_m"] = maxf(out["farthest_station_m"], Vector2(pos.x, pos.z).distance_to(Vector2(origin.x, origin.z)))
	elif kind == "search" and not String(event.get("id", "")).is_empty():
		out["boxes"][String(event["id"])] = true
		if int(event.get("level", 0)) != 0:
			out["upper_boxes"][String(event["id"])] = true
	elif kind == "unload" and int(event.get("items", 0)) > 0:
		out["unload_trips"] += 1
		out["unloaded_items"] += int(event["items"])
		out["out_since_train"] = false
		if not out["walk_inside"]:
			out["walk_unload"] = true
	return out


static func summary(value: Dictionary) -> Dictionary:
	if value.is_empty():
		return {}
	var entered: Array = value["entered"].keys()
	entered.sort()
	return {"place_id": value["place_id"], "seed": value["seed"], "driver": value["driver"],
		"walk_s": value["walk_s"], "search_s": value["search_s"], "stop_s": value["stop_s"], "late": value["late"],
		"entered_houses": entered.size(), "entered_building_ids": entered,
		"total_houses": value["buildings"].size(), "left_houses": value["buildings"].size() - entered.size(),
		"opened_boxes": value["boxes"].size(), "unload_trips": value["unload_trips"],
		"unloaded_items": value["unloaded_items"], "walked_m": value["walked_m"],
		"farthest_station_m": value["farthest_station_m"],
		"upper_search_s": value["upper_search_s"], "upper_rooms_entered": value["upper_rooms"].size(),
		"upper_boxes_opened": value["upper_boxes"].size(),
		"train_walk_s": value["train_walk_s"] + value["walk_pending_s"], "between_walk_s": value["between_walk_s"],
		"inside_walk_s": value["inside_walk_s"],
		# 열차 왕복 번(코디 12, 11-08): 하역마다 한 번, 마지막 하역(없으면 정차 시작) 뒤 집에 들어갔으면 하나 더 —
		# 첫 토막(열차 -> 첫 집)과 그 끝 토막이 합쳐 왕복 하나. 하역으로 끝난 정차는 하역 번 그대로.
		"ended_at_train": not bool(value.get("out_since_train", false)),
		"train_round_trips": int(value["unload_trips"]) + (1 if bool(value.get("out_since_train", false)) else 0)}


static func finish(value: Dictionary, clock: Callable, writer: Callable) -> Error:
	if value.is_empty():
		return OK
	if not clock.is_valid() or not writer.is_valid():
		return ERR_INVALID_PARAMETER
	var stamp := String(clock.call())
	if stamp.is_empty() or stamp.validate_filename() != stamp:
		return ERR_INVALID_PARAMETER
	return writer.call("user://playtest/wide_%s.json" % stamp, summary(value))


func start(data: Dictionary, options: Dictionary = {}, stop_seed: int = 0) -> void:
	last_path = ""
	_room_of = {}
	if data.get("place_id", "") != PLACE_ID and not bool(options.get("playtest_record", false)):
		state = {}
		closed = false
		return
	var ids: Array = []
	for b in data.get("buildings", []):
		ids.append(b["id"])
	var config := options.duplicate()
	config["seed"] = stop_seed
	state = begin(String(data.get("place_id", "")), ids, Grid.center(data.get("anchors", {}).get("horde_home", Vector2i.ZERO)), config)
	closed = false


func event(value: Dictionary) -> void:
	if not closed:
		state = reduce(state, value)


func observe(game) -> void:
	if state.is_empty() or closed:
		return
	# 대원만 센다. 주민·습격자의 방문은 원정대가 뒤진 집이 아니다.
	for person in game.squad:
		if person.is_alive():
			var lv: int = game.level_of(person.position)
			event({"kind": "move" if person == game.player else "enter", "position": person.position,
				"building": game.grid_at(person.position).building_at(Grid.cell_of(person.position)),
				"level": lv, "room": _room(game, lv, Grid.cell_of(person.position))})


## 땅층 아닌 층의 방 번호(room_furnish.rooms_of). 땅층·바깥·문턱 칸은 -1.
func _room(game, lv: int, c: Vector2i) -> int:
	if lv == 0 or not game.levels.has(lv):
		return -1
	var g = game.levels[lv]
	if not g.inside(c):
		return -1
	if not _room_of.has(lv):
		_room_of[lv] = Rooms.rooms_of(g)["of"]
	return int(_room_of[lv][g.index(c)])


func close() -> Error:
	if closed or state.is_empty():
		return OK
	var err := finish(state, timestamp, _write_record)
	closed = err == OK
	return err


func _write_record(path: String, payload: Dictionary) -> Error:
	var err := write_json(path, payload)
	if err == OK:
		last_path = path
	return err


static func timestamp() -> String:
	return "%s_%d_%d" % [Time.get_datetime_string_from_system().replace(":", "-"), OS.get_process_id(), Time.get_ticks_usec()]


static func write_json(path: String, payload: Dictionary) -> Error:
	var err := DirAccess.make_dir_recursive_absolute("user://playtest")
	if err != OK:
		return err
	if FileAccess.file_exists(path) or FileAccess.file_exists(path + ".tmp"):
		return ERR_ALREADY_EXISTS
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(payload, "\t"))
	file.flush()
	err = file.get_error()
	file.close()
	if err != OK:
		return err
	return DirAccess.rename_absolute(path + ".tmp", path)


## 걷기 세 갈래(코디 12 확정): 건물 칸 안 걸음은 ③ inside, 바깥 걸음은 다음 건물에 들 때까지 한 토막으로 모았다가
## 들어갈 때 ① train(정차 첫 토막이거나 토막 사이 unload_trips에 세는 하역이 있었음) 또는 ② between(그 밖)으로 닫는다.
## 아직 열린 토막은 정차 끝 열차로 가는 마지막 토막이라 summary가 ①에 더한다. 안/밖은 대원 move 이벤트의
## 건물 번호(센 집 buildings)로 가르고, 걸음 시간은 그 틱 처음 move(observe)의 자리로 센다. 사람 기록도 같다.
static func _split_walk(out: Dictionary, seconds: float) -> void:
	if out["walk_inside"]:
		out["inside_walk_s"] += seconds
	else:
		out["walk_pending_s"] += seconds


static func _walk_place(out: Dictionary, inside: bool) -> void:
	if inside and not out["walk_inside"]:
		var key := "train_walk_s" if out["walk_unload"] or not out["walk_entered"] else "between_walk_s"
		out[key] += out["walk_pending_s"]
		out["walk_pending_s"] = 0.0
		out["walk_unload"] = false
		out["walk_entered"] = true
	out["walk_inside"] = inside
