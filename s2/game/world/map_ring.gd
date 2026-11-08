extends RefCounted
## A stop's outer village. The finished old map is translated as one unit:
## room-number and window-coordinate seeds must not reroll its interiors.
const FieldGrid = preload("res://game/world/field_grid.gd")
const MapShift = preload("res://game/world/map_shift.gd")
const Shell = preload("res://game/world/sulehuf_map.gd")
const RoomFurnish = preload("res://game/world/room_furnish.gd")
const BuildingRules = preload("res://game/sim/building_rules.gd")
const LootRules = preload("res://game/sim/loot_rules.gd")
const RegionLooks = preload("res://game/world/region_looks.gd")
const StoryMaps = preload("res://game/world/story_maps.gd")
const S = FieldGrid.Solid
const F = FieldGrid.Floor
const TOWN: Array[String] = ["houses", "freight", "office", "factory", "hospital", "church"]
const WILD: Array[String] = ["lake", "sawmill", "lodge", "mine", "summit", "bare_line"]
const TOWN_WIDTH := 30
const WILD_WIDTH := 20
const ROAD_WIDTH := 2
const LOT_STEP := 22
const TREE_STEP := 9
const FENCE_PIECE := 7
const TOWN_SHEDS: Array[String] = ["차고", "바깥 헛간"]
const WILD_SHEDS: Array[String] = ["장작 헛간", "외양간"]
static var _finishing := false
## Set while the plain map is built for a ring: its own path refresh is skipped, as the
## ring builds every floor's grid anew at the larger size (field_maps.gd build_from).
static var skip_paths := false


static func width_for(kind: String) -> int:
	return TOWN_WIDTH if TOWN.has(kind) else (WILD_WIDTH if WILD.has(kind) else 0)


static func enabled(script: Script) -> bool:
	return not _finishing and script.resource_path.begins_with("res://game/world/maps/")


## Re-enter the existing finishing pipeline once, at the original coordinates.
## Synchronous only: no scene state, random stream or save file is changed.
static func plain_build(script: Script, finish: Callable) -> Dictionary:
	var previous := _finishing
	_finishing = true
	var data: Dictionary = finish.call(script)
	_finishing = previous
	return data


static func build(script: Script, finish: Callable) -> Dictionary:
	skip_paths = true
	var plain := plain_build(script, finish)
	skip_paths = false
	var data := add(plain)
	if is_same(data, plain):
		for g: FieldGrid in plain.get("levels", {0: plain["grid"]}).values():
			g.refresh_paths()
	return data


static func add(original: Dictionary, widths: Array[int] = [], inset: int = 0) -> Dictionary:
	if StoryMaps.is_story(String(original.get("place_id", ""))):
		return original
	if original.get("place_id", "") == "first_leg_01_sulechow":
		return original
	var width := width_for(String(original.get("place_kind", "")))
	if width == 0:
		return original
	var edges: Array[int] = [width, width, width, width]
	if not widths.is_empty():
		assert(widths.size() == 4 and widths.min() >= width)
		edges.assign(widths)
	assert(inset >= 0)
	var left: int = edges[0]
	var top: int = edges[1]
	var right: int = edges[2]
	var bottom: int = edges[3]
	var town: bool = TOWN.has(String(original.get("place_kind", "")))
	var look: Dictionary = RegionLooks.of(String(original.get("region_band", "")), String(original.get("place_kind", "")))
	var lot_step: int = int(look.get("lot_step", LOT_STEP))
	var old: FieldGrid = original["grid"]
	var legacy_owned: bool = _legacy_entry_exit(original)
	var inner := Rect2i(left, top, old.width, old.height)
	var data := MapShift.grow(original, left, top, right, bottom, false)
	var g: FieldGrid = data["grid"]
	var rng := RandomNumberGenerator.new()
	rng.seed = (String(data["place_id"]) + "|outer-village").hash()
	var seed_value := rng.seed
	# 지역값이 있어도 원래 범위에서 한 번 뽑아 난수 차례를 지키고, 지역은 그 수를 lot_shift만큼 옮긴다.
	# 지도마다 원래 마을 크기가 달라 고정 범위로 주면 상자 양이 지도마다 크게 갈린다(교회 지도 -19%).
	var target: int = rng.randi_range(4, 8) if town else rng.randi_range(1, 3)
	target = maxi(1, target + int(look.get("lot_shift", 0)))
	# Work only on the ring. The solid mask prevents furnishing the old rooms.
	var rg := FieldGrid.new(g.width, g.height)
	for y in range(g.height):
		for x in range(g.width):
			var c := Vector2i(x, y)
			if inner.has_point(c):
				rg.solid[rg.index(c)] = S.BLOCK
	var ring := {"grid": rg, "levels": {0: rg}, "place_id": data["place_id"],
		"place_kind": data["place_kind"], "buildings": [], "props": [], "containers": {},
		"stairs": [], "low_blocks": [], "trees": [], "labels": [], "_defer_paths": true}
	var roads: Array[Rect2i] = []
	# 집터의 변 순서: 위, 오른쪽, 아래, 왼쪽. 균일 폭의 난수 차례는 그대로 둔다.
	var mids: Array[int] = [top >> 1, right >> 1, bottom >> 1, left >> 1]
	for r in [Rect2i(mids[3], mids[0], g.width - mids[3] - mids[1], ROAD_WIDTH),
		Rect2i(mids[3], g.height - mids[2] - ROAD_WIDTH, g.width - mids[3] - mids[1], ROAD_WIDTH),
		Rect2i(mids[3], mids[0], ROAD_WIDTH, g.height - mids[0] - mids[2]),
		Rect2i(g.width - mids[1] - ROAD_WIDTH, mids[0], ROAD_WIDTH, g.height - mids[0] - mids[2])]:
		_paint_floor(rg, r, F.ROAD)
		roads.append(r)
	# Boundary lanes retain their whole width, including track on any side.
	for y in range(old.height):
		_extend(rg, old, Vector2i(0, y), Rect2i(0, y + top, left, 1), roads)
		_extend(rg, old, Vector2i(old.width - 1, y), Rect2i(inner.end.x, y + top, right, 1), roads)
	for x in range(old.width):
		_extend(rg, old, Vector2i(x, 0), Rect2i(x + left, 0, 1, top), roads)
		_extend(rg, old, Vector2i(x, old.height - 1), Rect2i(x + left, inner.end.y, 1, bottom), roads)
	# A river the map names (edge_water) runs on to the new edge as it lies at the old one, its
	# frozen bank and its deep water, so the ring road does not walk round it. Laid before the
	# lots and trees, which stand only on clear snow.
	var water: Array[Rect2i] = []
	for r: Rect2i in original.get("edge_water", []):
		for y in range(r.position.y, r.end.y):
			if r.position.x == 0:
				_run_water(rg, old, Vector2i(0, y), Rect2i(0, y + top, left, 1), water)
			if r.end.x == old.width:
				_run_water(rg, old, Vector2i(old.width - 1, y), Rect2i(inner.end.x, y + top, right, 1), water)
		for x in range(r.position.x, r.end.x):
			if r.position.y == 0:
				_run_water(rg, old, Vector2i(x, 0), Rect2i(x + left, 0, 1, top), water)
			if r.end.y == old.height:
				_run_water(rg, old, Vector2i(x, old.height - 1), Rect2i(x + left, inner.end.y, 1, bottom), water)
	for r in _merge_runs(water):
		ring["props"].append({"kind": "water", "rect": r, "solid": "low", "facing": 0, "level": 0})
		ring["low_blocks"].append(r)
	# The named rects too, at the grown map's cells and out to the new edge: side_path.gd keeps
	# its strip off an edge the river reaches, where it would walk round the river's end.
	var reaches: Array[Rect2i] = []
	for r: Rect2i in original.get("edge_water", []):
		var x0 := 0 if r.position.x == 0 else r.position.x + left
		var y0 := 0 if r.position.y == 0 else r.position.y + top
		var x1 := g.width if r.end.x == old.width else r.end.x + left
		var y1 := g.height if r.end.y == old.height else r.end.y + top
		reaches.append(Rect2i(x0, y0, x1 - x0, y1 - y0))
	if not reaches.is_empty():
		data["edge_water"] = reaches
	var next_id := 0
	for b: Dictionary in data.get("buildings", []):
		next_id = maxi(next_id, int(b["id"]) + 1)
	# Choose among all four sides. Try every candidate, with no random retry loop.
	var sides: Array = [[], [], [], []]
	for x in range(inner.position.x, inner.end.x - 12, lot_step):
		sides[0].append(Rect2i(x, 2 + inset, 12, 7 if town else 6))
		sides[2].append(Rect2i(x, g.height - (9 if town else 8) - inset, 12, 7 if town else 6))
	for y in range(inner.position.y, inner.end.y - 12, lot_step):
		sides[1].append(Rect2i(g.width - (9 if town else 8) - inset, y, 7 if town else 6, 12))
		sides[3].append(Rect2i(2 + inset, y, 7 if town else 6, 12))
	for list: Array in sides:
		for i in range(list.size() - 1, 0, -1):
			var j := rng.randi_range(0, i)
			var tmp: Rect2i = list[i]
			list[i] = list[j]
			list[j] = tmp
	var lots: Array[Rect2i] = []
	var placed: Array[Dictionary] = []
	_move_entries_out(data, inner)
	var start_side := rng.randi_range(0, 3)
	for round_index in range(20):
		for k in range(4):
			var side := (start_side + k) % 4
			if lots.size() >= target or round_index >= sides[side].size():
				continue
			var r: Rect2i = sides[side][round_index]
			var mid: int = mids[side]
			var choice: Dictionary = {}
			if not look.is_empty():
				var neighbours: Array[Dictionary] = _regional_neighbours(r, side, placed)
				choice = _regional_choice(look, rng, lots.size(), width, neighbours, placed)
				if choice.is_empty():
					continue
				r = _regional_fit(rg, r, side, mid, inner, lots, choice, neighbours, inset)
				if not r.has_area():
					continue
			if look.is_empty() and not _clear(rg, r.grow(1), inner, lots):
				continue
			# 들임이 큰 좁은 띠에서는 문이 길을 지나치지 않게 집터를 비운다.
			if inset > 0 and inset + (r.size.y if side % 2 == 0 else r.size.x) + 2 > mid:
				continue
			_house(ring, r, next_id + lots.size(), lots.size(), side, mid)
			if not look.is_empty():
				# 한 채씩의 기존 울타리와 상자 틀은 두고 용도와 이름을 고른 값으로 바꾼다.
				var building: Dictionary = ring["buildings"][-1]
				building["name"] = choice["name"]
				building["role"] = choice["use"]
				if lots.size() % 3 == 0:
					ring["labels"][-1]["text"] = choice["name"]
				placed.append({"rect": r, "name": choice["name"], "side": side})
			lots.append(r.grow(1))
	# Snow-covered furrows are floor colour only; no props or collision rows.
	var fields: Array[Rect2i] = []
	for x in range(inner.position.x, inner.end.x - 10, LOT_STEP):
		for y in [2 + inset, g.height - 8 - inset]:
			var r := Rect2i(x, y, 10, 6)
			if _clear(rg, r.grow(1), inner, lots):
				for fy in range(r.position.y, r.end.y, 2):
					_paint_floor(rg, Rect2i(r.position.x, fy, r.size.x, 1), F.GRAVEL)
				fields.append(r)
				lots.append(r.grow(1))
	for y in range(3, g.height - 3, TREE_STEP):
		for x in range(3, g.width - 3, TREE_STEP):
			var c := Vector2i(x + rng.randi_range(-1, 1), y + rng.randi_range(-1, 1))
			if rng.randf() < 0.55 and _clear(rg, Rect2i(c - Vector2i.ONE * 2, Vector2i.ONE * 5), inner.grow(2), lots):
				rg.set_solid(c, S.BLOCK)
				ring["trees"].append(c)
				ring["props"].append({"kind": "bare_tree", "rect": Rect2i(c, Vector2i.ONE), "facing": rng.randi_range(0, 3), "level": 0})
	ring["room_stats"] = RoomFurnish.furnish_rooms(ring)
	RoomFurnish.clear_fronts(ring)
	RoomFurnish.block_furniture(ring)
	# Fill by name before the spare boxes come: they stay empty and take a share of the place's
	# bundles when the stop opens (room_furnish boxes_into_furniture), as on the inner map. Their
	# names (서랍장, 찬장, 곁탁자, 수건 선반) would roll a box of their own.
	LootRules.fill(ring["containers"], seed_value)
	RoomFurnish.boxes_into_furniture(ring)
	BuildingRules.dress_windows(ring)
	# After the fill (it reads the names): a box in a piece whose name says another room takes the piece's name.
	RoomFurnish.name_boxes_by_furniture(ring)
	_keep_place_kinds(ring["containers"], data["containers"])
	for y in range(g.height):
		for x in range(g.width):
			var c := Vector2i(x, y)
			if inner.has_point(c):
				continue
			var i := g.index(c)
			g.solid[i] = rg.solid[i]
			g.floor[i] = rg.floor[i]
			g.building[i] = rg.building[i]
			g.zone[i] = ""
	g.doors.merge(rg.doors)
	g.windows.merge(rg.windows)
	for key in ["buildings", "props", "low_blocks", "trees", "labels", "rugs"]:
		if not data.has(key):
			data[key] = []
		data[key].append_array(ring.get(key, []))
	data["containers"].merge(ring["containers"])
	g.refresh_paths()
	# The room kinds were numbered by room on the grid that was furnished: the grown grid numbers
	# its rooms anew, so the old table would name the wrong rooms (box keys, room_furnish.gd).
	data.erase("density_classes")
	data["map_ring"] = {"width": width, "sides": edges, "inner": inner, "seed": seed_value,
		"buildings": ring["buildings"].size(), "target": target, "roads": roads,
		"fields": fields, "containers": ring["containers"].keys(), "rooms": ring["room_stats"]}
	# 옛 입구 겹침으로 정한 출구의 출처 표시는 finish_flee_exit가 남긴다.
	finish_flee_exit(data, inner, legacy_owned, true)
	return data


## 배치 순서는 섞여 있으므로 같은 변의 앞뒤 집터를 좌표로 찾는다.
static func _regional_neighbours(anchor: Rect2i, side: int, placed: Array[Dictionary]) -> Array[Dictionary]:
	var before: Dictionary = {}
	var after: Dictionary = {}
	var before_at: int = -1
	var after_at: int = 2147483647
	var axis: int = anchor.position.x if side % 2 == 0 else anchor.position.y
	for row: Dictionary in placed:
		if int(row["side"]) != side:
			continue
		var rect: Rect2i = row["rect"]
		var at: int = rect.position.x if side % 2 == 0 else rect.position.y
		if at < axis and at > before_at:
			before = row
			before_at = at
		elif at >= axis and at < after_at:
			after = row
			after_at = at
	var out: Array[Dictionary] = []
	if not before.is_empty():
		out.append(before)
	if not after.is_empty():
		out.append(after)
	return out


## 같은 이름은 바깥 마을 전체에 두 채까지. 0 비중과 이웃의 이름은 후보에서 뺀다.
## 후보를 만든 뒤 한 번씩 뽑으며, 실패한 집터를 난수 재시도로 채우지 않는다.
static func _regional_choice(look: Dictionary, rng: RandomNumberGenerator, number: int, width: int,
		neighbours: Array[Dictionary], placed: Array[Dictionary]) -> Dictionary:
	var home: bool = number % 3 == 2
	var sheds: Array = look.get("sheds", TOWN_SHEDS if width == TOWN_WIDTH else WILD_SHEDS)
	var fallback: String = "외딴집" if home else (String(sheds[(number / 3) % sheds.size()]) if number % 3 == 0 else "바깥 창고")
	var fallback_use: String = "home" if home else "shed"
	var weights: Dictionary = look.get("uses", {fallback_use: 1})
	var names: Dictionary = look.get("names", {})
	var counts: Dictionary = {}
	for row: Dictionary in placed:
		var old_name: String = String(row["name"])
		counts[old_name] = int(counts.get(old_name, 0)) + 1
	var options: Dictionary = {}
	var total: float = 0.0
	for use: String in weights:
		if float(weights[use]) <= 0.0:
			continue
		var candidates: Array[String] = []
		for candidate: String in names.get(use, [fallback]):
			var available: bool = int(counts.get(candidate, 0)) < 2
			for neighbour: Dictionary in neighbours:
				if String(neighbour["name"]) == candidate:
					available = false
			if available:
				candidates.append(candidate)
		if not candidates.is_empty():
			options[use] = candidates
			total += float(weights[use])
	if total <= 0.0:
		return {}
	var ticket: float = rng.randf() * total
	var chosen_use: String = String(options.keys()[-1])
	for use: String in options:
		ticket -= float(weights[use])
		if ticket < 0.0:
			chosen_use = use
			break
	var chosen_names: Array = options[chosen_use]
	var chosen_name: String = String(chosen_names[rng.randi_range(0, chosen_names.size() - 1)])
	var depth: int = 7 if width == TOWN_WIDTH else 6
	var sizes: Dictionary = look.get("sizes", {})
	var bounds: Array = sizes.get(chosen_use, [12, depth, 12, depth])
	return {"use": chosen_use, "name": chosen_name,
		"size": Vector2i(rng.randi_range(int(bounds[0]), int(bounds[2])), rng.randi_range(int(bounds[1]), int(bounds[3]))),
		"min_width": int(bounds[0]), "max_width": int(bounds[2])}


## 긴 변은 길을 따라 놓고 깊이는 길 앞까지만 쓴다. 길과 고리 너비는 늘리지 않는다.
static func _regional_rect(g: FieldGrid, anchor: Rect2i, side: int, span: int, depth: int, inset: int = 0) -> Rect2i:
	if side == 0:
		return Rect2i(anchor.position.x, 2 + inset, span, depth)
	if side == 2:
		return Rect2i(anchor.position.x, g.height - 2 - depth - inset, span, depth)
	if side == 1:
		return Rect2i(g.width - 2 - depth - inset, anchor.position.y, depth, span)
	return Rect2i(2 + inset, anchor.position.y, depth, span)


## 모든 바깥 건물은 기존처럼 지상 한 층이다. 긴 이웃은 길이를 세 칸 이상 달리한다.
static func _regional_size_distinct(rect: Rect2i, side: int, neighbours: Array[Dictionary]) -> bool:
	var size: Vector2i = rect.size if side % 2 == 0 else Vector2i(rect.size.y, rect.size.x)
	var length: int = maxi(size.x, size.y)
	for neighbour: Dictionary in neighbours:
		var other: Rect2i = neighbour["rect"]
		var other_size: Vector2i = other.size if side % 2 == 0 else Vector2i(other.size.y, other.size.x)
		var other_length: int = maxi(other_size.x, other_size.y)
		if size == other_size or (maxi(length, other_length) >= 20 and absi(length - other_length) < 3):
			return false
	return true


## 크기 범위 안을 먼저 훑는다. 빈 자리가 전혀 없을 때만 최소보다 줄여 맞춘다.
## 크기나 이름의 이웃 제한만 걸린 집터는 범위를 벗어나 억지로 채우지 않는다.
static func _regional_fit(g: FieldGrid, anchor: Rect2i, side: int, road: int, inner: Rect2i,
		lots: Array[Rect2i], choice: Dictionary, neighbours: Array[Dictionary], inset: int = 0) -> Rect2i:
	var size: Vector2i = choice["size"]
	var axis: int = anchor.position.x if side % 2 == 0 else anchor.position.y
	var available: int = (g.width if side % 2 == 0 else g.height) - 2 - axis
	var high: int = mini(int(choice["max_width"]), available)
	var low: int = mini(int(choice["min_width"]), high)
	var depth: int = mini(size.y, road - 3 - inset)
	if low < 4 or depth < 4:
		return Rect2i()
	var first: int = clampi(size.x, low, high)
	var has_space: bool = false
	for offset in range(high - low + 1):
		var span: int = low + (first - low + offset) % (high - low + 1)
		var rect: Rect2i = _regional_rect(g, anchor, side, span, depth, inset)
		if _clear(g, rect.grow(1), inner, lots):
			has_space = true
			if _regional_size_distinct(rect, side, neighbours):
				return rect
	if not has_space:
		for span in range(low - 1, 3, -1):
			var rect: Rect2i = _regional_rect(g, anchor, side, span, depth, inset)
			if _clear(g, rect.grow(1), inner, lots) and _regional_size_distinct(rect, side, neighbours):
				return rect
	return Rect2i()


## The outer houses belong to the same place: their boxes keep only the kinds of things the
## place's own boxes hold, so a place whose boxes have none of a thing (the pass's scrap lies
## only on its rails and core heap) gets none from its outer houses either.
static func _keep_place_kinds(ring_boxes: Dictionary, place_boxes: Dictionary) -> void:
	var kinds: Dictionary = {}
	for id in place_boxes:
		for it in place_boxes[id].get("items", []):
			kinds[_item_id(it)] = true
	for id in ring_boxes:
		var kept: Array = []
		for it in ring_boxes[id].get("items", []):
			if kinds.has(_item_id(it)):
				kept.append(it)
		ring_boxes[id]["items"] = kept


static func _item_id(it: Variant) -> String:
	return String(it.get("id", "")) if it is Dictionary else String(it)


## The dead still come from beyond the map: a ground entry on the old border moves
## straight out to the new edge. No lot, fence or tree stands on the outermost row, so
## the dead walk in round the yards. An owned flee exit on the old border uses the same
## projection after all ground and walking data are finished; one the map set further in
## stays where the ring moved it (finish_flee_exit).
static func _move_entries_out(data: Dictionary, inner: Rect2i) -> void:
	var g: FieldGrid = data["grid"]
	for id in data.get("entries", {}):
		if data.get("manholes", {}).has(id) or int(data.get("entry_levels", {}).get(id, 0)) != 0:
			continue
		var cells: Array = data["entries"][id]
		for i in range(cells.size()):
			var c: Vector2i = cells[i]
			cells[i] = _outer_cell(g, c, inner)


## 출처가 없는 옛 자료에서만, 실제로 옮길 지상 입구와 겹친 출구를 보존한다.
## 원본 좌표로 판정한다. add는 이 값을 finish_flee_exit에 넘기고, 출처 표시(flee_exit_set)는
## finish_flee_exit가 그 출구를 실제로 정했을 때만 남긴다.
static func _legacy_entry_exit(data: Dictionary) -> bool:
	if data.has("flee_exit_set"):
		return false
	var g: FieldGrid = data.get("grid")
	var cell: Variant = data.get("anchors", {}).get("flee_exit")
	if g == null or not cell is Vector2i or not _on_edge(g, cell):
		return false
	for id in data.get("entries", {}):
		if data.get("manholes", {}).has(id) or int(data.get("entry_levels", {}).get(id, 0)) != 0:
			continue
		if data["entries"][id].has(cell):
			return true
	return false


## 숲 예외 표시 {"cell": 지킨 원래 칸, "toward": 투영하려던 바깥 칸}. 출구가 cell과 같고, cell 다음부터
## toward 쪽 지금 지도 끝까지 여전히 막혔고, 집결지에서 닿을 때만 다음 확정이 그 칸을 그대로 둔다.
## 다른 출구로 바뀌거나 조건이 깨지면 지운다. 조건이 깨진 표시 칸은 정한 출구여도 다시 센다(안쪽에 정한
## 출구를 지키는 6차 갈래보다 표시가 앞선다). MapShift가 두 칸을 함께 평행이동한다.
const FLEE_KEPT: String = "flee_exit_kept"


## 공통 출구 확정. FieldMaps를 역으로 preload하지 않도록 격자/자료만 읽는다.
## legacy_owned는 옛 자료의 입구 겹침과 StopGround의 값 비교 호환에만 쓴다.
## inner는 넓히기가 방금 옛 지도를 옮겨 놓은 자리이며 넓히기마다 한 번만 넘긴다. 그 안에서 투영이 칸을
## 옮길 때만 바깥 줄로 투영한다. 이번 넓히기가 옮기지 않은 정한 출구는 끝 줄이 아니어도 집결지에서 닿으면
## 그대로 둔다(6차, 지도가 안쪽에 직접 정한 출구). 갈래 차례는 _owned_exit에 적었다.
## 무인수 확정은 확정한 칸을 다시 투영하지 않아 몇 번 불러도 같다.
## 같은 inner를 거듭 넘기는 것은 계약 밖이다(지도 끝에 닿은 inner면 두 번째가 칸을 옮길 수 있다).
## 출처 표시 없는 자료에서 legacy_owned가 출구를 정하면 flee_exit_set=true를 남겨 뒤의 확정도 지킨다.
## 남기는 출구는 모두 집결지의 4방향 연결 영역 안이다. 닿는 바깥 칸이 없으면 원래 값(없으면 없음)과
## 다른 기준점을 건드리지 않고 경고만 남긴다.
static func finish_flee_exit(data: Dictionary, inner: Rect2i = Rect2i(), legacy_owned: bool = false, walk_cache_ready: bool = false) -> void:
	var g: FieldGrid = data.get("grid")
	if g == null:
		return
	var anchors: Dictionary = data.get("anchors", {})
	var cell: Variant = anchors.get("flee_exit")
	var home: Vector2i = anchor_home(data)
	var region: PackedByteArray = _walk_region(g, home, walk_cache_ready)
	var decided: Dictionary = {}
	if cell is Vector2i:
		decided = _owned_exit(g, cell, inner, bool(data.get("flee_exit_set", legacy_owned)), data.get(FLEE_KEPT), region)
	var chosen: Variant = decided.get("exit")
	if not chosen is Vector2i:
		chosen = _edge_in_region(g, home, region)
	if not chosen is Vector2i:
		data.erase(FLEE_KEPT)
		push_warning("닿을 수 있는 달아날 바깥 칸이 없음: %s" % String(data.get("place_id", "<unknown>")))
		return
	anchors["flee_exit"] = chosen
	data["anchors"] = anchors
	if legacy_owned and decided.has("exit") and not data.has("flee_exit_set"):
		data["flee_exit_set"] = true
	if decided.has("kept"):
		data[FLEE_KEPT] = decided["kept"]
	else:
		data.erase(FLEE_KEPT)


## 순수 판정: 지도가 정한 출구와 숲 예외로 지킨 칸. {"exit": 칸[, "kept": 표시]}, 빈 사전이면 셈한 출구.
## 입력(격자·영역·표시)은 바꾸지 않는다. 갈래 차례(6차):
## ① 이번 넓히기가 옮긴 정한 칸(투영 != 칸): 새 바깥 칸, 줄이 끝까지 막혔으면 숲 앞의 원래 칸, 아니면 다시 셈.
## ② 이미 지도 끝 줄인 정한 칸은 닿으면 그대로.
## ③ 숲 표시가 이 칸을 가리키면 표시가 판정한다: 줄이 아직 막혔고 닿으면 표시와 함께 지키고, 줄이 열렸거나
##    닿지 않으면 다시 셈(표시가 있다는 것은 앞선 넓히기가 바깥 줄로 옮기려던 칸이라는 뜻이다).
## ④ 그 밖에 이번 넓히기가 옮기지 않은 정한 칸은 끝 줄이 아니어도 닿으면 그대로(지도가 안쪽에 직접 정한 출구,
##    예: story_03의 숲 쪽 (5,152)). 셈한 출구(출처 거짓)는 ④를 타지 않고 최종 끝 줄에서 다시 센다.
## 표시는 출처 있는 확정에서만 생기므로 출처 표시가 없는 옛 값 비교 자료에서도 ③으로 지킨 칸으로 본다.
static func _owned_exit(g: FieldGrid, cell: Vector2i, inner: Rect2i, owned: bool, kept: Variant, region: PackedByteArray) -> Dictionary:
	var projected: Vector2i = _outer_cell(g, cell, inner)
	if owned and projected != cell:
		# ① 넓히기가 방금 옮긴 칸: 같은 줄의 새 바깥 칸, 그 줄이 지도 끝까지 막혔으면 숲 앞의 원래 칸.
		if _on_edge(g, projected) and _reaches(g, projected, region):
			return {"exit": projected}
		if _reaches(g, cell, region) and _blocked_ray(g, cell, projected):
			# 이미 지도 끝 줄인 칸은 표시 없이 지킨다 — 다음 확정은 ② 갈래가 같은 칸을 낸다.
			if _on_edge(g, cell):
				return {"exit": cell}
			return {"exit": cell, "kept": {"cell": cell, "toward": projected}}
		return {}
	# ② 이미 지도 끝 줄.
	if owned and _on_edge(g, cell) and _reaches(g, cell, region):
		return {"exit": cell}
	# ③ 숲 표시가 이 칸의 것이면 표시 조건만 본다(열린 줄을 ④가 지키지 않게 여기서 끝낸다).
	if kept is Dictionary and kept.get("cell") is Vector2i and kept.get("toward") is Vector2i and kept["cell"] == cell:
		if _reaches(g, cell, region) and _blocked_ray(g, cell, kept["toward"]):
			return {"exit": cell, "kept": kept}
		return {}
	# ④ 이번 넓히기가 옮기지 않은 정한 칸.
	if owned and _reaches(g, cell, region):
		return {"exit": cell}
	return {}


## 순수 판정: cell 다음 칸부터 toward 방향으로 지금 지도 끝까지(적어도 한 칸) 걸을 수 있는 칸이 없다.
## toward는 방향만 정한다. 넓히기로 안쪽이 된 옛 바깥 칸이어도 지금 끝까지 다시 본다.
static func _blocked_ray(g: FieldGrid, cell: Vector2i, toward: Vector2i) -> bool:
	var delta: Vector2i = toward - cell
	if not g.inside(cell) or delta == Vector2i.ZERO or (delta.x != 0 and delta.y != 0):
		return false
	var step := Vector2i(signi(delta.x), signi(delta.y))
	var at: Vector2i = cell + step
	if not g.inside(at):
		return false
	while g.inside(at):
		if g.people_can_walk(at):
			return false
		at += step
	return true


## 걸을 수 있고 집결지 연결 영역 안인 칸. 빈 영역(시작할 칸 없음)은 아무 칸도 닿지 않는다.
static func _reaches(g: FieldGrid, cell: Vector2i, region: PackedByteArray) -> bool:
	return g.inside(cell) and region.size() == g.width * g.height and region[g.index(cell)] != 0 \
		and g.people_can_walk(cell)


static func _on_edge(g: FieldGrid, cell: Vector2i) -> bool:
	return g.inside(cell) and (cell.x == 0 or cell.x == g.width - 1 or cell.y == 0 or cell.y == g.height - 1)


## 망자 입구의 기존 우선순위(왼쪽, 오른쪽, 위, 아래)를 모서리에도 그대로 쓴다.
static func _outer_cell(g: FieldGrid, cell: Vector2i, inner: Rect2i) -> Vector2i:
	if not inner.has_point(cell):
		return cell
	if cell.x == inner.position.x:
		return Vector2i(0, cell.y)
	if cell.x == inner.end.x - 1:
		return Vector2i(g.width - 1, cell.y)
	if cell.y == inner.position.y:
		return Vector2i(cell.x, 0)
	if cell.y == inner.end.y - 1:
		return Vector2i(cell.x, g.height - 1)
	return cell


## FieldMaps.anchors와 출구 확정이 같은 집결지와 동률 순서를 사용한다.
static func anchor_home(data: Dictionary) -> Vector2i:
	var g: FieldGrid = data["grid"]
	var doors: Array = data.get("train_doors", {}).get("lower", [])
	if doors.is_empty():
		doors = data.get("train_doors", {}).get("upper", [])
	if doors.is_empty():
		doors = data.get("spawns", {}).get("train_door", [])
	if doors.is_empty():
		doors = data.get("spawns", {}).get("squad", [])
	return doors[doors.size() / 2] if not doors.is_empty() else Vector2i(g.width / 2, g.height / 2)


## 순수 선택: 집결지의 4방향 연결 영역에서 가장 먼 경계. 동률은 행 우선이다.
## 막힌 집결지는 거리 제곱이 가장 작은 보행 칸(동률도 행 우선)에서 시작한다.
## paths_ready는 최신성 보장이 아니다. 후처리 중인 호출자는 캐시 사용을 끈다.
static func farthest_reachable_edge(g: FieldGrid, home: Vector2i, walk_cache_ready: bool = true) -> Variant:
	return _edge_in_region(g, home, _walk_region(g, home, walk_cache_ready))


## 순수 셈: 집결지의 4방향 보행 연결 영역(1 = 닿는 칸). 시작할 보행 칸이 없으면 빈 배열이다.
## walk_cache_ready가 참이고 캐시가 준비됐을 때만 g.walk_people을 읽는다. 격자는 바꾸지 않는다.
static func _walk_region(g: FieldGrid, home: Vector2i, walk_cache_ready: bool) -> PackedByteArray:
	var region := PackedByteArray()
	if g.width <= 0 or g.height <= 0:
		return region
	var count: int = g.width * g.height
	var walk := PackedByteArray()
	if walk_cache_ready and g.paths_ready() and g.walk_people.size() == count:
		walk = g.walk_people
	else:
		walk.resize(count)
		for i in range(count):
			walk[i] = 1 if g.people_can_walk(Vector2i(i % g.width, i / g.width)) else 0
	var start: int = g.index(home) if g.inside(home) else -1
	if start < 0 or walk[start] == 0:
		start = -1
		var near: int = -1
		for i in range(count):
			if walk[i] == 0:
				continue
			var distance: int = (Vector2i(i % g.width, i / g.width) - home).length_squared()
			if near < 0 or distance < near:
				start = i
				near = distance
	if start < 0:
		return region
	region.resize(count)
	var queue := PackedInt32Array()
	queue.resize(count)
	queue[0] = start
	region[start] = 1
	var head: int = 0
	var tail: int = 1
	var offsets := PackedInt32Array([-g.width, -1, 1, g.width])
	while head < tail:
		var at: int = queue[head]
		head += 1
		var x: int = at % g.width
		for direction in range(4):
			if (direction == 1 and x == 0) or (direction == 2 and x == g.width - 1):
				continue
			var next: int = at + offsets[direction]
			if next < 0 or next >= count or region[next] != 0 or walk[next] == 0:
				continue
			region[next] = 1
			queue[tail] = next
			tail += 1
	return region


## 순수 선택: 연결 영역 안 바깥 줄 칸 중 집결지에서 가장 먼 칸. 번호 순으로 훑어 동률은 행 우선, 없으면 null.
static func _edge_in_region(g: FieldGrid, home: Vector2i, region: PackedByteArray) -> Variant:
	if region.is_empty() or region.size() != g.width * g.height:
		return null
	var best: int = -1
	var far: int = -1
	for y in range(g.height):
		# 가운데 줄은 왼쪽·오른쪽 끝 칸만 바깥 줄이다(너비 1이면 한 칸).
		var stride: int = 1 if y == 0 or y == g.height - 1 else maxi(1, g.width - 1)
		for x in range(0, g.width, stride):
			var i: int = y * g.width + x
			if region[i] == 0:
				continue
			var distance: int = (Vector2i(x, y) - home).length_squared()
			if distance > far:
				far = distance
				best = i
	return Vector2i(best % g.width, best / g.width) if best >= 0 else null


static func _paint_floor(g: FieldGrid, r: Rect2i, floor_kind: int) -> void:
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			var i := g.index(Vector2i(x, y))
			if g.floor[i] != F.RAIL:
				g.floor[i] = floor_kind


static func _extend(g: FieldGrid, old: FieldGrid, c: Vector2i, r: Rect2i, roads: Array[Rect2i]) -> void:
	var floor_kind := old.floor_at(c)
	if floor_kind == F.RAIL or (floor_kind == F.ROAD and old.people_can_walk(c)):
		_paint_floor(g, r, floor_kind)
		roads.append(r)


## One edge cell of a named river: its ice runs on over `r`, and deep water (the low water
## blocks) blocks it as it does inside.
static func _run_water(g: FieldGrid, old: FieldGrid, c: Vector2i, r: Rect2i, deep: Array[Rect2i]) -> void:
	if old.floor_at(c) != F.ICE:
		return
	var low := old.solid_at(c) == S.LOW
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			var at := Vector2i(x, y)
			g.floor[g.index(at)] = F.ICE
			g.set_solid(at, S.LOW if low else S.NONE)
	if low:
		deep.append(r)


## Rows (or columns) of deep water laid one by one, joined where they lie side by side.
static func _merge_runs(runs: Array[Rect2i]) -> Array[Rect2i]:
	var out: Array[Rect2i] = []
	for r in runs:
		var joined := false
		for i in range(out.size()):
			var o := out[i]
			if (o.position.x == r.position.x and o.size.x == r.size.x and o.end.y == r.position.y) \
					or (o.position.y == r.position.y and o.size.y == r.size.y and o.end.x == r.position.x):
				out[i] = o.merge(r)
				joined = true
				break
		if not joined:
			out.append(r)
	return out


static func _clear(g: FieldGrid, r: Rect2i, inner: Rect2i, lots: Array[Rect2i]) -> bool:
	if inner.intersects(r) or not Rect2i(0, 0, g.width, g.height).encloses(r):
		return false
	for lot in lots:
		if r.intersects(lot):
			return false
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			var i := g.index(Vector2i(x, y))
			if g.solid[i] != S.NONE or g.floor[i] != F.SNOW:
				return false
	return true


static func _house(data: Dictionary, r: Rect2i, id: int, number: int, side: int, road: int) -> void:
	var g: FieldGrid = data["grid"]
	var home := number % 3 == 2
	# Every third lot a lone house, the rest sheds by what the place is (ref-ops 대조 7): the
	# room names furnish them (room_furnish.gd: garage, barn, woodshed kits). Box names stay.
	var sheds: Array[String] = TOWN_SHEDS if TOWN.has(String(data.get("place_kind", ""))) else WILD_SHEDS
	var name: String = "외딴집" if home else (sheds[(number / 3) % sheds.size()] if number % 3 == 0 else "바깥 창고")
	data["buildings"].append({"id": id, "name": name, "rect": r, "warm": false,
		"window_broken": false, "role": "home" if home else "shed"})
	if number % 3 == 0:
		data["labels"].append({"text": name, "cell": r.position + Vector2i(2, 2), "level": 0})
	Shell._rooms(g, id, r)
	var door := Vector2i(r.position.x + r.size.x / 2, r.end.y - 1)
	var direction := Vector2i.DOWN
	var end := Vector2i(door.x, road)
	if side == 2:
		door.y = r.position.y
		direction = Vector2i.UP
		end = Vector2i(door.x, g.height - road - 1)
	elif side == 1:
		door = Vector2i(r.position.x, r.position.y + r.size.y / 2)
		direction = Vector2i.LEFT
		end = Vector2i(g.width - road - 1, door.y)
	elif side == 3:
		door = Vector2i(r.end.x - 1, r.position.y + r.size.y / 2)
		direction = Vector2i.RIGHT
		end = Vector2i(road, door.y)
	Shell._door(g, door, "closed", id)
	# 폭 4~6칸 지역 헛간은 창 자리가 문 칸과 겹칠 수 있다 — 문을 두고 그 창은 뺀다(원래 마을 크기는 안 겹침).
	for window: Vector2i in [Vector2i(r.position.x + 2, r.position.y), Vector2i(r.end.x - 3, r.end.y - 1)]:
		if window != door:
			Shell._window(g, window, id)
	# Low wooden yard fences, with a three-cell opening facing the road; each straight
	# run is drawn as plank-fence models (6 m) of at most FENCE_PIECE cells, turned
	# along the run: the model fit turns a piece only when it fits either way.
	var yard := r.grow(1)
	var gate := door + direction
	var sides_cells: Array = [[], [], [], []]
	for x in range(yard.position.x, yard.end.x):
		sides_cells[0].append(Vector2i(x, yard.position.y))
		sides_cells[1].append(Vector2i(x, yard.end.y - 1))
	for y in range(yard.position.y + 1, yard.end.y - 1):
		sides_cells[2].append(Vector2i(yard.position.x, y))
		sides_cells[3].append(Vector2i(yard.end.x - 1, y))
	for side_index in range(4):
		var cells: Array = sides_cells[side_index]
		var facing := 0 if side_index < 2 else 1
		var run: Array[Vector2i] = []
		for k in range(cells.size() + 1):
			var c: Vector2i = cells[k] if k < cells.size() else Vector2i(-1, -1)
			var open: bool = k < cells.size() and (c - gate).length_squared() > 1
			if open:
				g.set_solid(c, S.LOW)
				data["low_blocks"].append(Rect2i(c, Vector2i.ONE))
				run.append(c)
			if not open and not run.is_empty():
				# Even pieces of 4 to 7 cells from a run of 4 on (8 -> 4, 4; 15 -> 5, 5, 5),
				# so no short stub squashes the planks past what the fit allows.
				var pieces := ceili(float(run.size()) / FENCE_PIECE)
				var from := 0
				for p in range(pieces):
					var n := run.size() / pieces + (1 if p < run.size() % pieces else 0)
					data["props"].append({"kind": "plank_fence", "rect": Rect2i(run[from], run[from + n - 1] - run[from] + Vector2i.ONE), "facing": facing, "level": 0})
					from += n
				run.clear()
	var at := door + direction
	while at != end:
		g.floor[g.index(at)] = F.ROAD
		at += direction
	g.floor[g.index(end)] = F.ROAD
	for i in range(2):
		var box_id := "ring_%d_%d" % [id, i]
		var c := r.position + Vector2i(2 + i * (r.size.x - 5), 2)
		if i == 1 and r.size.x == 5:
			# 폭 5칸이면 두 상자가 같은 칸이 되므로 둘째는 한 줄 아래로.
			c.y += 1
		data["containers"][box_id] = {"id": box_id, "name": ("부엌 찬장" if i == 0 else "옷장") if home else ("창고 상자" if i == 0 else "공구함"),
			"cell": c, "level": 0, "building": id, "search": 4.0, "items": [], "locked": false, "searched": false}
