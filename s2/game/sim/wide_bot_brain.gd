extends RefCounted
const Carry = preload("res://game/sim/carry.gd")


static func pick_next_house(cands: Array, visited: Dictionary) -> int:
	var chosen := -1
	var distance := INF
	for c in cands:
		if not c is Dictionary or not c.get("id") is int:
			continue
		if not (c.get("path_m") is int or c.get("path_m") is float) or not c.get("boxes_left") is int:
			continue
		var id := int(c["id"])
		var path_m := float(c.get("path_m", INF))
		if id < 0 or visited.has(id) or int(c.get("boxes_left", 0)) <= 0 or not is_finite(path_m) or path_m < 0.0:
			continue
		if path_m < distance or (path_m == distance and (chosen < 0 or id < chosen)):
			chosen = id
			distance = path_m
	return chosen


## next_weight는 다음 물건이 안 들어가는 경계도 같은 판단에서 검사하기 위한 선택 인자.
static func should_go_back(carry_used: float, carry_cap: float, time_left_s: float, back_eta_s: float, margin_s: float, next_weight: float = 0.0) -> bool:
	if not is_finite(carry_used) or not is_finite(carry_cap) or not is_finite(time_left_s) or not is_finite(back_eta_s) or not is_finite(margin_s) or not is_finite(next_weight):
		return true
	return carry_used >= carry_cap or carry_used + maxf(0.0, next_weight) > carry_cap or time_left_s < maxf(0.0, back_eta_s) + maxf(0.0, margin_s)


## items는 게임의 물건 id 배열, cap_left도 Carry와 같은 배낭 단위다.
static func take_items(items: Array, cap_left: float) -> Array:
	var out: Array = []
	if not is_finite(cap_left) or cap_left < 0.0:
		return out
	var left := cap_left
	for item in items:
		if not item is String:
			continue
		var weight := Carry.item_weight(item)
		if weight <= left:
			out.append(item)
			left -= weight
	return out


## 걷는 길이 지나는 칸 검사(결정 575 봇): 길점 사이 곧은 선을 몸 가운데가 지나는 칸을 차례로 보고,
## blocks(level, cell)이 참인 첫 칸을 {"cell", "level"}로 돌려준다. 없으면 빈 사전.
## xz로 STAIR_HOP_M 안의 다음 점은 계단 오르내림이라 칸을 지나지 않는다(field_game _move_person).
## 칸 층은 그 구간 끝 점의 층(level_of(at) -> int)이다. find_path는 한 구간을 한 층 안에서만 잇는다.
const STAIR_HOP_M := 0.12
const SCAN_STEP_M := 0.1


static func first_blocked(start: Vector3, path: PackedVector3Array, blocks: Callable, level_of: Callable) -> Dictionary:
	if not blocks.is_valid() or not level_of.is_valid():
		return {"cell": Vector2i(-1, -1), "level": 0, "error": "callable"}
	var from := start
	var last := Vector3i(floori(start.x), int(level_of.call(start)), floori(start.z))
	for point: Vector3 in path:
		var run := Vector2(point.x - from.x, point.z - from.z).length()
		if not is_finite(run):
			return {"cell": Vector2i(-1, -1), "level": 0, "error": "point"}
		if run < STAIR_HOP_M:
			from = point
			continue
		var lv := int(level_of.call(point))
		var steps := maxi(1, ceili(run / SCAN_STEP_M))
		for s in range(1, steps + 1):
			var at := from.lerp(point, float(s) / steps)
			var key := Vector3i(floori(at.x), lv, floori(at.z))
			if key == last:
				continue
			last = key
			if bool(blocks.call(lv, Vector2i(key.x, key.z))):
				return {"cell": Vector2i(key.x, key.z), "level": lv}
		from = point
	return {}


## 상자 앞 칸 고르기(결정 575 봇): sides(옆 칸 자리, 부르는 쪽 차례 그대로) 가운데 reachable(at) -> {"ok": bool, ...}가
## ok인 첫 칸을 {"at", "route"}로 돌려준다. 닿는 칸이 없으면 마지막 실패 답을 {"route"}로(건너뛴 까닭 줄용),
## 사전 답이 하나도 없으면 빈 사전. 앞 칸이 닿으면 뒤 칸은 묻지 않는다(길 찾기가 비싸다).
static func pick_reachable(sides: Array, reachable: Callable) -> Dictionary:
	if not reachable.is_valid():
		return {"error": "callable"}
	var last := {}
	for at in sides:
		var answer: Variant = reachable.call(at)
		if not answer is Dictionary:
			continue
		var row: Dictionary = answer
		if bool(row.get("ok", false)):
			return {"at": at, "route": row}
		last = row
	return {"route": last} if not last.is_empty() else {}
