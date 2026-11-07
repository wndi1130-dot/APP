extends RefCounted
## 시험판 아래 줄만 채우는 어댑터. MapRing.add는 네 변을 둘러싸므로 여기서는
## _clear/_house의 집터·문·울타리·마당·상자 규칙을 직접 쓴다. 기존 띠는 수정하지 않는다.
const Grid = preload("res://game/world/field_grid.gd")
const Shift = preload("res://game/world/map_shift.gd")
const Join = preload("res://game/world/map_join.gd")
const Ring = preload("res://game/world/map_ring.gd")
const RegionLooks = preload("res://game/world/region_looks.gd")
const LootRules = preload("res://game/sim/loot_rules.gd")
## 살림집 비율은 이 줄에서만 바꾼다. 기존 _house의 number를 이 순서에 맞춰 준다.
const HOME_PATTERN := [true, true, false]
## MapRing의 도시 가로 집터 크기. 간격과 도로 폭은 기존 상수를 그대로 읽는다.
const LOT_SIZE := Vector2i(12, 7)
const REGION_BAND := "K1"


static func append_rows(original: Dictionary, blocks: Array[Rect2i], height: int) -> Dictionary:
	if not original.get("grid") is Grid or blocks.size() != 2 or original.has("wide_lots"):
		return {"error": "새 아래 줄에는 위쪽 원본 블록 두 개가 필요합니다"}
	var old: Grid = original["grid"]
	var extent := Rect2i(0, 0, old.width, old.height)
	if height - old.height < LOT_SIZE.y * 2 + Ring.ROAD_WIDTH + 8:
		return {"error": "아래 줄이 집터 두 줄과 길을 놓기에 좁습니다"}
	for block in blocks:
		if not block.has_area() or not extent.encloses(block) or block.position.y != 0:
			return {"error": "위쪽 블록 경계가 잘못되었습니다"}
	var gap := blocks[1].position.x - blocks[0].end.x
	if blocks[0].position.x != 0 or blocks[1].end.x != old.width or gap < Ring.ROAD_WIDTH:
		return {"error": "위쪽 두 블록 사이에 연결 길이 필요합니다"}
	var road_y := old.height + (height - old.height) / 2
	var road := Rect2i(0, road_y, old.width, Ring.ROAD_WIDTH)
	var connectors: Array[Rect2i] = []
	for block in blocks:
		var x := _south_road(old, block)
		if x < 0:
			return {"error": "기존 건물이나 물을 건드리지 않고 이을 남쪽 길이 없습니다"}
		connectors.append(Rect2i(x, block.end.y, Ring.ROAD_WIDTH, road.end.y - block.end.y))
	connectors.append(Rect2i(blocks[0].end.x, old.height, gap, road.end.y - old.height))
	# 원본은 읽기만 한다. 위층에는 AIR, 지하에는 BLOCK을 늘리는 기존 규칙.
	var data := Shift.grow(original, 0, 0, 0, height - old.height, false)
	var g: Grid = data["grid"]
	Ring._paint_floor(g, road, Grid.Floor.ROAD)
	for link in connectors:
		Ring._paint_floor(g, link, Grid.Floor.ROAD)
	var next_id := 0
	for building: Dictionary in data["buildings"]:
		next_id = maxi(next_id, int(building["id"]) + 1)
	# 기존 지도 상자와 겹치지 않도록, 새 집터가 만드는 키를 생성 전에 확인한다.
	var capacity := 2 * ceili(float(old.width) / Ring.LOT_STEP)
	for id in range(next_id, next_id + capacity):
		for box in range(2):
			if data["containers"].has("ring_%d_%d" % [id, box]):
				return {"error": "아래 줄 집터 상자 이름이 원본과 겹칩니다"}
	var look := RegionLooks.of(String(data.get("region_band", REGION_BAND)), "houses")
	var lots: Array[Rect2i] = []
	var ids: Array[int] = []
	var homes := 0
	var rows: Array[int] = [0, 0]
	var boxes := {}
	for row in range(2):
		var y := old.height + 2 if row == 0 else height - 2 - LOT_SIZE.y
		for x in range(2, old.width - LOT_SIZE.x, Ring.LOT_STEP):
			var rect := Rect2i(Vector2i(x, y), LOT_SIZE)
			if not Ring._clear(g, rect.grow(1), extent, lots):
				continue
			var ordinal := ids.size()
			var home: bool = HOME_PATTERN[ordinal % HOME_PATTERN.size()]
			# _house는 number % 3 == 2를 살림집으로 삼는다. 다른 집터 규칙은 그대로.
			var number := ordinal * 3 + (2 if home else 0)
			var side := 0 if row == 0 else 2
			# 남쪽 문 앞길의 끝은 g.height - road - 1로 해석된다.
			var road_arg := road.position.y if row == 0 else height - road.end.y
			var id := next_id + ordinal
			var labels_before: int = data["labels"].size()
			Ring._house(data, rect, id, number, side, road_arg)
			_name_lot(data, look, ordinal, home, labels_before)
			for box in range(2):
				var key := "ring_%d_%d" % [id, box]
				boxes[key] = data["containers"][key]
			lots.append(rect.grow(1))
			ids.append(id)
			rows[row] += 1
			homes += 1 if home else 0
	if rows[0] == 0 or rows[1] == 0:
		return {"error": "길과 겹치지 않는 집터 두 줄을 놓을 수 없습니다"}
	# 원본 상자 이름으로 물건을 채우고, 방/가구/추가 상자는 FieldMaps 후처리에 한 번 맡긴다.
	var seed_value := (String(data.get("place_id", "")) + "|south-lots").hash()
	LootRules.fill(boxes, seed_value)
	Ring._keep_place_kinds(boxes, original["containers"])
	data["wide_lots"] = {"rect": Rect2i(0, old.height, old.width, height - old.height),
		"road": road, "connectors": connectors, "buildings": ids, "homes": homes,
		"rows": rows, "containers": boxes.keys(), "region": REGION_BAND}
	# 원본 남쪽 끝은 이제 내부다. 맨홀과 층 입구는 그대로 둔다.
	Join._prune_entries(data, Vector2i(g.width, g.height))
	return data


static func _south_road(g: Grid, block: Rect2i) -> int:
	var best := -1
	var best_distance := g.width
	var mid := block.position.x + block.size.x / 2
	for x in range(block.position.x, block.end.x - Ring.ROAD_WIDTH + 1):
		var clear := true
		for dx in range(Ring.ROAD_WIDTH):
			var c := Vector2i(x + dx, block.end.y - 1)
			if g.building_at(c) >= 0 or not g.people_can_walk(c) or g.floor_at(c) not in [Grid.Floor.ROAD, Grid.Floor.GRAVEL, Grid.Floor.WOOD]:
				clear = false
		if clear and absi(x - mid) < best_distance:
			best = x
			best_distance = absi(x - mid)
	return best


static func _name_lot(data: Dictionary, look: Dictionary, number: int, home: bool, labels_before: int) -> void:
	# 지역 이름만 읽는다. 띠 전체의 이름당 두 채 제한/가장자리 배치 함수는 이 두 줄에 적용하지 않는다.
	var names: Array = look.get("names", {}).get("home", ["외딴집"]) if home else look.get("sheds", Ring.TOWN_SHEDS)
	if names.is_empty():
		return
	var name: String = names[number % names.size()]
	data["buildings"][-1]["name"] = name
	if data["labels"].size() > labels_before:
		data["labels"][-1]["text"] = name
