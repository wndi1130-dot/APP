extends SceneTree
## 리드 실행 전용. 단계 진단은 아래 기존 후처리 함수 순서로 수행한다.
## ring_ms는 내부 길 갱신을 포함한다. paths_refresh_ms는 별도 재갱신 비용이며 합산하지 않는다.
const Proto = preload("res://game/world/maps/_town_wide_proto.gd")
const Maps = preload("res://game/world/field_maps.gd")
const Ring = preload("res://game/world/map_ring.gd")
const Grid = preload("res://game/world/field_grid.gd")
const Furnish = preload("res://game/world/room_furnish.gd")
const Cellar = preload("res://game/world/cellar_rules.gd")
const Roof = preload("res://game/world/roof_rules.gd")
const Split = preload("res://game/world/room_split.gd")
const Decor = preload("res://game/world/room_decor.gd")
const Yard = preload("res://game/world/yard_dress.gd")
const Buildings = preload("res://game/sim/building_rules.gd")
const Lights = preload("res://game/world/night_lights.gd")
var field: Node3D
var frames: Array[float] = []
var start_us: int = -1
var last_us: int = -1
var ready_deadline: int = 0
var report: Dictionary = {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if "--frames" in OS.get_cmdline_user_args() and DisplayServer.get_name() == "headless":
		push_error("--frames는 창을 띄워야 합니다")
		quit(2)
		return
	var memory_before := int(Performance.get_monitor(Performance.MEMORY_STATIC))
	var t := Time.get_ticks_usec()
	var build_start := t
	var raws := Proto.sources()
	report["sources_ms"] = elapsed(t)
	t = Time.get_ticks_usec()
	var data := Proto.assemble(raws)
	report["join_ms"] = elapsed(t)
	raws.clear()
	if data.has("error"):
		push_error(String(data["error"]))
		quit(1)
		return
	t = Time.get_ticks_usec()
	finish_rooms(data)
	report["rooms_ms"] = elapsed(t)
	t = Time.get_ticks_usec()
	data = Ring.add(data)
	Lights.extend(data)
	Ring.finish_flee_exit(data)
	report["ring_ms_including_paths"] = elapsed(t)
	report["build_total_ms"] = elapsed(build_start)
	report["map_memory_static_delta_bytes"] = int(Performance.get_monitor(Performance.MEMORY_STATIC)) - memory_before
	t = Time.get_ticks_usec()
	for level_grid: Grid in data["levels"].values():
		level_grid.refresh_paths()
	report["paths_refresh_ms_nonadditive"] = elapsed(t)
	var grid: Grid = data["grid"]
	t = Time.get_ticks_usec()
	var route := grid.people_path.get_id_path(data["anchors"]["horde_home"], data["anchors"]["flee_exit"])
	report["path_query_ms"] = elapsed(t)
	report["path_query_cells"] = route.size()
	report["path_from"] = str(data["anchors"]["horde_home"])
	report["path_to"] = str(data["anchors"]["flee_exit"])
	report["buildings"] = data["buildings"].size()
	report["south_lots"] = data.get("wide_lots", {}).get("buildings", []).size()
	report["south_homes"] = data.get("wide_lots", {}).get("homes", 0)
	report["south_rows"] = data.get("wide_lots", {}).get("rows", [])
	report["containers"] = data["containers"].size()
	report["rooms"] = 0
	for floor_grid: Grid in data["levels"].values():
		report["rooms"] += Furnish.rooms_of(floor_grid)["rooms"].size()
	report["width"] = grid.width
	report["height"] = grid.height
	report["memory_scope"] = "MEMORY_STATIC 차이: 지도와 길 격자, 실행기 임시 참조 포함; 최고치 아님"
	print("WIDE_COST ", JSON.stringify(report))
	if "--frames" not in OS.get_cmdline_user_args():
		print("WIDE_COST_DONE")
		quit()
		return
	# 실제 FieldGame 화면을 짓고, 도착 연출이 끝난 뒤 20초를 잰다.
	data.clear()
	field = load("res://game/field_game.gd").new()
	field.map_script = Proto
	field.opts = {"field_save": false}
	ready_deadline = Time.get_ticks_msec() + 300000
	root.add_child(field)
	process_frame.connect(_frame)


static func elapsed(start: int) -> float:
	return (Time.get_ticks_usec() - start) / 1000.0


static func finish_rooms(data: Dictionary) -> void:
	# FieldMaps._build_plain의 공개 함수들을 같은 순서로 부른다. 원본 재생성은 하지 않는다.
	for key in Maps.OPTIONAL:
		if not data.has(key):
			data[key] = Maps.OPTIONAL[key].duplicate(true)
	data["boarding"] = [data["platform"]] + Maps.side_strips(data, data["platform"])
	data["unloading"] = [data["unload"]] + Maps.side_strips(data, data["unload"])
	var ground: Grid = data["grid"]
	for rect: Rect2i in data["slow_rects"]:
		for y in range(rect.position.y, rect.end.y):
			for x in range(rect.position.x, rect.end.x):
				ground.floor[ground.index(Vector2i(x, y))] = Grid.Floor.DEEP_SNOW
	data["_defer_paths"] = true
	var hatches := Cellar.hatches(data)
	Roof.plan(data)
	Split.apply(data, Proto)
	data["room_stats"] = Furnish.furnish_rooms(data)
	data["room_stats"]["hatches"] = hatches
	data["room_stats"]["fronts"] = Furnish.clear_fronts(data)
	data["furniture_stats"] = Furnish.block_furniture(data)
	data["room_stats"]["boxes_moved"] = Furnish.boxes_into_furniture(data)
	data["room_stats"]["boxes_renamed"] = Furnish.name_boxes_by_furniture(data)
	data["room_stats"]["decor"] = Decor.dress(data)
	data["yard_stats"] = Yard.dress(data)
	data["cellar_windows"] = Cellar.windows(data)
	data.erase("_rooms")
	data.erase("_defer_paths")
	Buildings.dress_windows(data)
	Lights.plan(data)
	data["flee_exit_set"] = false
	var anchors := Maps.anchors(data)
	anchors.merge(data["anchors"], true)
	data["anchors"] = anchors


func _frame() -> void:
	if not is_instance_valid(field):
		quit(1)
		return
	if not field.is_built or field.arrive_t >= 0.0:
		if Time.get_ticks_msec() > ready_deadline:
			push_error("화면 준비 제한시간 초과")
			quit(1)
		return
	var now := Time.get_ticks_usec()
	if start_us < 0:
		start_us = now
		last_us = now
		return
	frames.append((now - last_us) / 1000.0)
	last_us = now
	if now - start_us < 20000000:
		return
	frames.sort()
	print("WIDE_FRAMES ", JSON.stringify({"seconds": (now - start_us) / 1000000.0,
		"samples": frames.size(), "p50_ms": percentile(frames, 0.5),
		"p95_ms": percentile(frames, 0.95), "max_ms": frames.back(),
		"fps_cap": Engine.max_fps, "scenario": "역 앞 기본 카메라, 입력 없이 20초"}))
	print("WIDE_COST_DONE")
	quit()


static func percentile(sorted: Array[float], quantile: float) -> float:
	if sorted.is_empty():
		return 0.0
	return sorted[clampi(ceili(sorted.size() * quantile) - 1, 0, sorted.size() - 1)]
