extends RefCounted
## 후처리 전 블록 전용. 첫 블록이 역을 소유한다. 실패는 {error: 설명}.
## 입력 격자/배열을 쓰지 않으며 파일·시계·전역 난수에 접근하지 않는다.
const Grid = preload("res://game/world/field_grid.gd")
const Shift = preload("res://game/world/map_shift.gd")
const STATION := ["train", "platform", "unload", "train_cars", "train_doors", "anchors", "bands", "crossings", "boarding", "unloading"]
const ENTRY_TABLES := ["entries", "entry_gap", "entry_levels", "entry_names", "entry_weights", "hole_faces", "manholes", "manhole_levels", "sewer_names"]
const NAMED := ["containers", "spots", "entries", "manholes", "zone_names"]


static func join(raws: Array, layout: Array) -> Dictionary:
	var error := _validate(raws, layout)
	if not error.is_empty():
		return {"error": error}
	var size := Vector2i.ZERO
	var levels := {}
	for i in range(raws.size()):
		var g: Grid = raws[i]["grid"]
		size = size.max(layout[i] + Vector2i(g.width, g.height))
		for lv in raws[i].get("levels", {0: g}):
			levels[lv] = null
	for lv in levels:
		var g := Grid.new(size.x, size.y)
		g.solid.fill(Grid.Solid.AIR if int(lv) > 0 else (Grid.Solid.BLOCK if int(lv) < 0 else Grid.Solid.NONE))
		levels[lv] = g
	var out := {"levels": levels, "grid": levels[0], "spawns": {}}
	var next_building := 0
	var used_names := {}
	for block in range(raws.size()):
		var source: Dictionary = raws[block]
		var ids := {}
		for building in source.get("buildings", []):
			ids[building["id"]] = next_building
			next_building += 1
		var names := _names(source, block)
		for name in names.values():
			if used_names.has(name):
				return {"error": "다시 매긴 이름이 원본 이름과 겹칩니다: " + String(name)}
		for name in names.values():
			used_names[name] = true
		var moved: Dictionary = _remap(Shift._offset(source, layout[block], ""), ids, names)
		for lv in source.get("levels", {0: source["grid"]}):
			_copy_grid(source.get("levels", {0: source["grid"]})[lv], levels[lv], layout[block], ids, names, source, block == 0, int(lv))
		for key in moved:
			if key in ["flee_exit", "flee_exit_set", "bounds", "first_entry"]:
				continue
			if key in STATION:
				if block == 0:
					out[key] = moved[key]
				continue
			if key == "spawns":
				if block == 0:
					out[key] = moved[key]
				else:
					for spawn_key in ["dead_street", "dead_levels"]:
						if not out[key].has(spawn_key):
							out[key][spawn_key] = []
						out[key][spawn_key].append_array(moved[key].get(spawn_key, []))
				continue
			if not out.has(key):
				out[key] = moved[key]
			elif moved[key] is Array:
				out[key].append_array(moved[key])
			elif moved[key] is Dictionary:
				out[key].merge(moved[key])
	out["anchors"] = out.get("anchors", {})
	out["anchors"].erase("flee_exit")
	_prune_entries(out, size)
	return out


static func _validate(raws: Array, layout: Array) -> String:
	if raws.is_empty() or raws.size() != layout.size():
		return "블록과 배치가 비었거나 수가 다릅니다"
	var rects: Array[Rect2i] = []
	for i in range(raws.size()):
		if not raws[i] is Dictionary or not layout[i] is Vector2i:
			return "블록은 Dictionary, 배치는 Vector2i여야 합니다"
		var d: Dictionary = raws[i]
		if not d.get("grid") is Grid or d.has("map_ring") or d.has("bounds_stamp"):
			return "후처리 전 격자가 필요합니다"
		var g: Grid = d["grid"]
		if g.width <= 0 or g.height <= 0 or layout[i].x < 0 or layout[i].y < 0:
			return "크기 또는 위치가 잘못되었습니다"
		var rect := Rect2i(layout[i], Vector2i(g.width, g.height))
		for other in rects:
			if rect.intersects(other):
				return "블록이 겹칩니다"
		rects.append(rect)
		for key in NAMED + ENTRY_TABLES + ["levels", "anchors", "spawns", "train_doors", "bands"]:
			if d.has(key) and not d[key] is Dictionary:
				return "사전 형식이 아닙니다: " + key
		for key in NAMED + ENTRY_TABLES:
			for id in d.get(key, {}):
				if not id is String or id.is_empty():
					return "이름은 빈 문자열이 아니어야 합니다: " + key
		for key in ["buildings", "stairs", "props", "labels", "train_cars", "lights", "trees", "low_blocks", "upper_rects", "wagons", "stoves", "crossings", "barricade_slots", "interior_kind_slots"]:
			if d.has(key) and not d[key] is Array:
				return "배열 형식이 아닙니다: " + key
		var ids := {}
		for b in d.get("buildings", []):
			if not b is Dictionary or not b.get("id") is int or int(b["id"]) < 0 or ids.has(b["id"]):
				return "건물 번호가 잘못되었거나 겹칩니다"
			ids[b["id"]] = true
		var source: Dictionary = d.get("levels", {0: g})
		if not source.has(0) or source[0] != g:
			return "땅층 격자가 일치하지 않습니다"
		for lv in source:
			var grid = source[lv]
			if not lv is int or not grid is Grid:
				return "층 형식이 잘못되었습니다"
			if grid.width != g.width or grid.height != g.height:
				return "층 크기가 다릅니다"
			for cells in [grid.solid, grid.floor, grid.building, grid.zone]:
				if cells.size() != g.width * g.height:
					return "격자 배열 길이가 다릅니다"
			for id in grid.building:
				if id >= 0 and not ids.has(id):
					return "격자가 없는 건물 번호를 가리킵니다"
			for table in [grid.doors, grid.windows]:
				for c in table:
					if not c is Vector2i or not grid.inside(c) or not table[c] is Dictionary:
						return "문 또는 창 자료가 잘못되었습니다"
					if table[c].has("key") and not table[c]["key"] is String:
						return "문 또는 창 열쇠가 문자열이 아닙니다"
		for id in d.get("containers", {}):
			if not d["containers"][id] is Dictionary or not d["containers"][id].get("cell") is Vector2i:
				return "상자 좌표가 잘못되었습니다"
		for id in d.get("entries", {}):
			if not d["entries"][id] is Array:
				return "입구 좌표 목록이 잘못되었습니다"
			for c in d["entries"][id]:
				if not c is Vector2i or not g.inside(c):
					return "입구 좌표가 격자 밖입니다"
		if not d.get("train") is Rect2i or not d.get("platform") is Rect2i:
			return "열차와 승강장 사각형이 필요합니다"
		var extent := Rect2i(Vector2i.ZERO, Vector2i(g.width, g.height))
		if not extent.encloses(d["train"]) or not extent.encloses(d["platform"]):
			return "열차 또는 승강장이 격자 밖입니다"
		for key in ["squad", "train_door", "dead_street", "dead_levels"]:
			if d.get("spawns", {}).has(key) and not d["spawns"][key] is Array:
				return "시작 좌표 목록이 잘못되었습니다"
		if i > 0:
			var train: Rect2i = d["train"]
			for y in range(train.position.y, train.end.y):
				for x in range(train.position.x, train.end.x):
					if g.building_at(Vector2i(x, y)) >= 0:
						return "열차를 지우면 건물이 훼손됩니다"
	return ""


static func _names(d: Dictionary, block: int) -> Dictionary:
	var out := {}
	for table in NAMED:
		for key in d.get(table, {}):
			out[key] = String(key) + ("__b%d" % block if block > 0 else "")
	for g: Grid in d.get("levels", {0: d["grid"]}).values():
		for table in [g.doors, g.windows]:
			for row in table.values():
				if row.has("key") and not String(row["key"]).is_empty():
					out[row["key"]] = String(row["key"]) + ("__b%d" % block if block > 0 else "")
	return out


static func _remap(value, ids: Dictionary, names: Dictionary, key: String = ""):
	if value is int and key in ["building", "id"]:
		return ids.get(value, value)
	if value is String and key in ["id", "key", "zone", "first_entry"]:
		return names.get(value, value)
	if value is Dictionary:
		var out := {}
		for k in value:
			var mapped_key = names.get(k, k) if key in NAMED or key in ENTRY_TABLES else k
			out[mapped_key] = _remap(value[k], ids, names, k if k is String else key)
		return out
	if value is Array:
		var out := []
		for item in value:
			out.append(_remap(item, ids, names, key))
		return out
	return value


static func _copy_grid(src: Grid, dst: Grid, offset: Vector2i, ids: Dictionary, names: Dictionary, raw: Dictionary, station: bool, lv: int) -> void:
	for y in range(src.height):
		for x in range(src.width):
			var c := Vector2i(x, y)
			var a := src.index(c)
			var b := dst.index(c + offset)
			dst.solid[b] = src.solid[a]
			dst.floor[b] = src.floor[a]
			dst.building[b] = ids.get(src.building[a], -1)
			dst.zone[b] = names.get(src.zone[a], src.zone[a])
			if not station and lv == 0:
				if raw["train"].has_point(c):
					dst.solid[b] = Grid.Solid.NONE
				if src.floor[a] in [Grid.Floor.RAIL, Grid.Floor.PLATFORM] or raw["train"].has_point(c):
					dst.floor[b] = Grid.Floor.SNOW
	for key in ["doors", "windows", "floor_glass"]:
		dst.get(key).merge(_remap(Shift._offset(src.get(key), offset, ""), ids, names))
	# 길찾기는 방·띠 후처리가 마지막으로 갱신한다.


static func _prune_entries(data: Dictionary, size: Vector2i) -> void:
	for id in data.get("entries", {}).keys():
		if data.get("manholes", {}).has(id) or int(data.get("entry_levels", {}).get(id, 0)) != 0:
			continue
		var cells: Array = []
		for c: Vector2i in data["entries"][id]:
			if c.x == 0 or c.y == 0 or c.x == size.x - 1 or c.y == size.y - 1:
				cells.append(c)
		if not cells.is_empty():
			data["entries"][id] = cells
		else:
			for key in ENTRY_TABLES:
				if data.has(key):
					data[key].erase(id)
	for id in data.get("entries", {}):
		if not data.get("manholes", {}).has(id) and int(data.get("entry_levels", {}).get(id, 0)) == 0:
			data["first_entry"] = id
			break
