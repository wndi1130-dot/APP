extends RefCounted
## 두 놀이 도구가 공유하는 메뉴 진입·행동 호출. 규칙 값과 물건 상태는 쓰지 않는다.
const Boot = preload("res://game/boot.gd")
const Grid = preload("res://game/world/field_grid.gd")
const Brain = preload("res://game/sim/wide_bot_brain.gd")


class MenuBoot:
	extends Boot
	func _ready() -> void:
		theme = UiTheme.make(24)
		for row in CHOICES:
			settings[row[0]] = row[2][0][0]
		settings["fps_cap"] = default_fps_cap()
		_cap_fps()


static func menu_settings(map_id: String, extra: Dictionary = {}) -> Dictionary:
	if map_id not in ["houses_03", "_town_wide_proto"]:
		return {}
	var options := {}
	for row in Boot.CHOICES:
		options[row[0]] = row[2][0][0]
	options = options.duplicate(true)
	options["fps_cap"] = Boot.default_fps_cap()
	options["place_kind"] = "houses" if map_id == "houses_03" else map_id
	options["place_no"] = 3 if map_id == "houses_03" else 1
	options["driver"] = "human"
	options.merge(extra, true)
	return options


static func open(tree: SceneTree, map_id: String, seed_value: int, extra: Dictionary = {}) -> Node:
	var settings := menu_settings(map_id, extra)
	if settings.is_empty():
		return null
	var existed := OS.has_environment("S2_SEED")
	var previous := OS.get_environment("S2_SEED")
	OS.set_environment("S2_SEED", str(seed_value))
	var menu := MenuBoot.new()
	tree.root.add_child(menu)
	menu.settings = settings
	menu._start()
	if existed:
		OS.set_environment("S2_SEED", previous)
	else:
		OS.unset_environment("S2_SEED")
	return menu


static func search(field, id: String) -> bool:
	field.hud._close_modal(false)
	field.actions.search(field.player, id)
	return field.player.action == "search"


static func take_all(field, id: String) -> void:
	field.hud._close_modal(false)
	field.actions.take_all(field.player, id)


static func take_one(field, id: String, item: String) -> bool:
	field.hud._close_modal(false)
	var index: int = field.data["containers"].get(id, {}).get("items", []).find(item)
	if index < 0:
		return false
	field.actions.take(field.player, id, index, true)
	return field.player.action == "take"


static func load_train(field) -> bool:
	field.hud._close_modal(false)
	return field.actions.load_train(field.player)


static func box_front(field, box: Dictionary):
	var sides := box_sides(field, box)
	if sides.is_empty():
		return null
	return sides[0]


static func train_place(field):
	var best = null
	var distance := INF
	var station := Vector2(field.data["anchors"]["horde_home"])
	for rect: Rect2i in field.data["unloading"]:
		for y in range(rect.position.y, rect.end.y):
			for x in range(rect.position.x, rect.end.x):
				var c := Vector2i(x, y)
				var d := station.distance_squared_to(Vector2(c))
				if d < distance and field.grid.building_at(c) < 0 and field.grid.people_can_walk(c) and field.FieldMaps.by_train(field.data, c):
					best = field.lift(c, 0)
					distance = d
	return best


static func _route_raw(field, from: Vector3, destination: Vector3) -> Dictionary:
	if from.distance_to(destination) <= 0.2:
		return {"ok": true, "path": PackedVector3Array(), "m": 0.0}
	var path: PackedVector3Array = field.find_path(from, destination, false)
	if path.is_empty() or path[-1].distance_to(destination) > 0.2:
		return {"ok": false, "path": path, "m": INF}
	var length := 0.0
	var previous := from
	for point in path:
		length += previous.distance_to(point)
		previous = point
	return {"ok": true, "path": path, "m": length}


## 게임 길(field_game.gd find_path)은 출발 층과 도착 층 번호가 같으면 그 층 안에서만 찾고, 층이 달라도
## 계단 고리는 출발 집의 계단만 본다. 그래서 한 집 위층에서 다른 집 위층·지하의 상자로는 길이 안 나온다
## (houses_03 씨앗 575 봇 판에서 건너뛴 101개 중 95개, 탐침으로 확인). 사람은 먼저 계단으로 내려간 뒤 다시 누른다.
## 봇도 같은 두 다리로 간다: 발밑 땅칸으로 가는 게임 길에서 처음 땅층에 닿는 계단 끝까지, 거기서 목적지까지.
static func _via_ground(field, from: Vector3, destination: Vector3, failed: Dictionary) -> Dictionary:
	var down: PackedVector3Array = field.find_path(from, field.lift(Grid.cell_of(from), 0), false)
	var landing := -1
	for i in range(down.size()):
		if field.level_of(down[i]) == 0:
			landing = i
			break
	if landing < 0:
		return failed
	var rest := _route_raw(field, down[landing], destination)
	if not rest["ok"]:
		return failed
	var path := down.slice(0, landing + 1)
	var length := 0.0
	var previous := from
	for point in path:
		length += previous.distance_to(point)
		previous = point
	path.append_array(rest["path"])
	return {"ok": true, "path": path, "m": length + float(rest["m"])}


static func walk(field, path: PackedVector3Array) -> void:
	field.hud._close_modal(false)
	field.player.brain.erase("goal")
	field.player.drive_speed = 0.0
	field.player.stick = Vector2.ZERO
	field.player.go_to(path, false)


## 게임 길(find_path)에 걷는 몸이 못 지나는 칸이 있으면 그 길은 쓰지 않는다: {"ok": false, "blocked", "level"}.
## A*는 닫힌 문을 걸을 수 있는 칸으로 보지만(field_grid.gd people_can_walk), 걸으며 문을 여는 것은
## 땅층뿐이다(field_game.gd _door_step은 lg == grid일 때만). 위층 닫힌 문 앞에서 10초 끼지 않고 미리 거른다.
static func route(field, destination: Vector3) -> Dictionary:
	return route_from(field, field.player.position, destination)


static func route_from(field, from: Vector3, destination: Vector3) -> Dictionary:
	var out := _route_raw(field, from, destination)
	if not out["ok"] and field.level_of(from) != 0:
		out = _via_ground(field, from, destination, out)
	if not out["ok"]:
		return out
	var hit := Brain.first_blocked(from, out["path"],
		func(lv: int, c: Vector2i) -> bool: return body_blocked(field, lv, c),
		func(at: Vector3) -> int: return field.level_of(at))
	if hit.is_empty():
		return out
	return {"ok": false, "path": out["path"], "m": INF, "blocked": hit["cell"], "level": hit["level"]}


## 걷는 몸이 이 칸에서 멈추는가. 땅층의 닫힌(안 잠긴·판자 없는) 문만 걷는 길이 열어 준다.
static func body_blocked(field, lv: int, c: Vector2i) -> bool:
	if not field.levels.has(lv):
		return true
	var g: Grid = field.levels[lv]
	if not g.blocks_body(c):
		return false
	return not (g == field.grid and g.doors.has(c) and String(g.doors[c].get("state", "")) == "closed")


## 상자 옆 열린 칸(빈 칸·같은 집·상자까지 몸이 지나는 곧은 선) 자리를 DOWN·LEFT·RIGHT·UP 차례로 모두 돌려준다.
## 열렸어도 가구·벽에 갇힌 주머니일 수 있다(houses_03 씨앗 575에서 6개). 봇은 이 가운데 지금 자리에서
## 걸어 닿는 칸을 reach_front로 고른다. box_front는 그 첫 칸(옛 뜻 그대로, 연기 도구·탐침용).
static func box_sides(field, box: Dictionary) -> Array:
	var out: Array = []
	var level := int(box.get("level", 0))
	if not field.levels.has(level) or not box.get("cell") is Vector2i:
		return out
	var grid: Grid = field.levels[level]
	var at: Vector2i = box["cell"]
	for step: Vector2i in [Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP]:
		var c: Vector2i = at + step
		if grid.solid_at(c) == Grid.Solid.NONE and grid.building_at(c) == int(box.get("building", -1)) and grid.body_line_clear(c, at):
			out.append(field.lift(c, level))
	return out


## sides 가운데 from에서 게임 길(route_from: find_path + 막힌 칸 검사 + 위층이면 땅층 경유)로 걸어 닿는 첫 칸.
## 돌려주는 꼴은 Brain.pick_reachable 그대로: {"at", "route"} / 못 닿으면 {"route": 마지막 실패} / {}.
static func reach_front(field, sides: Array, from: Vector3) -> Dictionary:
	return Brain.pick_reachable(sides, func(at: Vector3) -> Dictionary: return route_from(field, from, at))
