extends RefCounted
## 세기 판단은 begin/reduce/summary. 시계와 파일은 finish에 주입한다.
const PLACE_ID := "_town_wide_proto"
const Grid = preload("res://game/world/field_grid.gd")
var state: Dictionary = {}
var closed := false


static func begin(place: String, buildings: Array, station: Vector3) -> Dictionary:
	if place != PLACE_ID:
		return {}
	var ids := {}
	for id in buildings:
		ids[int(id)] = true
	return {"place_id": place, "buildings": ids, "entered": {}, "boxes": {},
		"station": station, "last": null, "walked_m": 0.0, "farthest_station_m": 0.0,
		"unload_trips": 0, "unloaded_items": 0}


static func reduce(before: Dictionary, event: Dictionary) -> Dictionary:
	if before.is_empty():
		return {}
	var out := before.duplicate(true)
	var kind := String(event.get("kind", ""))
	if kind == "move" or kind == "enter":
		var id := int(event.get("building", -1))
		if out["buildings"].has(id):
			out["entered"][id] = true
	if kind == "move" and event.get("position") is Vector3:
		var pos: Vector3 = event["position"]
		if not pos.is_finite():
			return before.duplicate(true)
		# 층 이동도 미터 단위 실거리로 센다. 역까지 거리는 평면 거리다.
		if out["last"] is Vector3:
			out["walked_m"] += pos.distance_to(out["last"])
		out["last"] = pos
		var origin: Vector3 = out["station"]
		out["farthest_station_m"] = maxf(out["farthest_station_m"], Vector2(pos.x, pos.z).distance_to(Vector2(origin.x, origin.z)))
	elif kind == "search" and not String(event.get("id", "")).is_empty():
		out["boxes"][String(event["id"])] = true
	elif kind == "unload" and int(event.get("items", 0)) > 0:
		out["unload_trips"] += 1
		out["unloaded_items"] += int(event["items"])
	return out


static func summary(value: Dictionary) -> Dictionary:
	if value.is_empty():
		return {}
	var entered: Array = value["entered"].keys()
	entered.sort()
	return {"place_id": PLACE_ID, "entered_houses": entered.size(), "entered_building_ids": entered,
		"total_houses": value["buildings"].size(), "left_houses": value["buildings"].size() - entered.size(),
		"opened_boxes": value["boxes"].size(), "unload_trips": value["unload_trips"],
		"unloaded_items": value["unloaded_items"], "walked_m": value["walked_m"],
		"farthest_station_m": value["farthest_station_m"]}


static func finish(value: Dictionary, clock: Callable, writer: Callable) -> Error:
	if value.is_empty():
		return OK
	if not clock.is_valid() or not writer.is_valid():
		return ERR_INVALID_PARAMETER
	var stamp := String(clock.call())
	if stamp.is_empty() or stamp.validate_filename() != stamp:
		return ERR_INVALID_PARAMETER
	return writer.call("user://playtest/wide_%s.json" % stamp, summary(value))


func start(data: Dictionary) -> void:
	if data.get("place_id", "") != PLACE_ID:
		state = {}
		closed = false
		return
	var ids: Array = []
	for b in data.get("buildings", []):
		ids.append(b["id"])
	state = begin(String(data.get("place_id", "")), ids, Grid.center(data.get("anchors", {}).get("horde_home", Vector2i.ZERO)))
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
			event({"kind": "move" if person == game.player else "enter", "position": person.position,
				"building": game.grid_at(person.position).building_at(Grid.cell_of(person.position))})


func close() -> Error:
	if closed or state.is_empty():
		return OK
	var err := finish(state, timestamp, write_json)
	closed = err == OK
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
