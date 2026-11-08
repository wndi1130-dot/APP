extends SceneTree
const Drive = preload("res://tools/_wide_proto_drive.gd")
const Brain = preload("res://game/sim/wide_bot_brain.gd")
const Grid = preload("res://game/world/field_grid.gd")
const Wear = preload("res://game/sim/wear.gd")
const SearchRules = preload("res://game/sim/search_rules.gd")
## 문 작업·하역·경로 굽이의 오차를 남기는 30 정차 초. 정차 길이 자체는 바꾸지 않는다.
const RETURN_MARGIN_S := 30.0
enum Phase { BUILD, PLAY, COPY, DONE }
var phase := Phase.BUILD
var config: Dictionary = {}
var field: Node3D
var boot: Node
var result: Dictionary = {}
var visited: Dictionary = {}
## 걷는 길이 막혀(위층 닫힌 문 등) 건너뛴 상자 id.
var skipped: Dictionary = {}
var current_house := -1
var go_back := false
var exhausted := false
var output_file := ""
var late := false
var started_ms: int = 0
var build_started_ms: int = 0
var guard := Mutex.new()
var watcher := Thread.new()
var done := false


func _initialize() -> void:
	_run.call_deferred()


static func arguments(args: PackedStringArray) -> Dictionary:
	var out := {"map": "", "seed": "", "dead": "off", "out": "", "limit-s": "900"}
	var seen := {}
	for arg in args:
		var pair := arg.trim_prefix("--").split("=", true, 1)
		if not arg.begins_with("--") or pair.size() != 2 or not out.has(pair[0]) or seen.has(pair[0]):
			return {"error": "인자가 잘못되었거나 겹칩니다: " + arg}
		out[pair[0]] = pair[1]
		seen[pair[0]] = true
	if out["map"] not in ["houses_03", "_town_wide_proto"] or not String(out["seed"]).is_valid_int() or out["dead"] not in ["off", "on"] or String(out["out"]).is_empty():
		return {"error": "--map, --seed, --dead, --out 값을 확인하십시오"}
	if not String(out["limit-s"]).is_valid_float() or not is_finite(float(out["limit-s"])) or float(out["limit-s"]) <= 0:
		return {"error": "--limit-s는 양의 실제 초여야 합니다"}
	out["seed"] = int(out["seed"])
	out["limit-s"] = float(out["limit-s"])
	return out


func _run() -> void:
	started_ms = Time.get_ticks_msec()
	config = arguments(OS.get_cmdline_user_args())
	if config.has("error"):
		printerr(config["error"])
		_stop("arguments", 2)
		return
	var err := DirAccess.make_dir_recursive_absolute(config["out"])
	if err != OK:
		_stop("out_directory", 2)
		return
	build_started_ms = Time.get_ticks_msec()
	if watcher.start(_watch) != OK:
		_stop("watchdog", 2)
		return
	boot = Drive.open(self, config["map"], config["seed"], {"playtest_record": true,
		"driver": "bot", "playtest_no_dead": config["dead"] == "off"})
	if not _live():
		return
	if boot == null:
		_stop("boot", 2)
		return
	field = boot.field
	while _live() and (not is_instance_valid(field) or not field.is_built):
		await process_frame
	if not _live():
		return
	guard.lock()
	phase = Phase.PLAY
	guard.unlock()
	if bool(field.opts.get("field_save", true)) or field.data.get("place_id") != config["map"]:
		_stop("start_options", 2)
		return
	field.finished.connect(func(value: Dictionary) -> void: result = value.duplicate(true))
	if not await _wait(func() -> bool: return field.arrive_t < 0.0, "arrival", 45.0):
		if _live() and field.ended:
			_finish_record()
		return
	for person in field.squad:
		if person != field.player:
			field.hud._command(person, "wait", false)
	# 메뉴·정차의 FPS 상한(boot._cap_fps)이 --fixed-fps 60 판을 실시간에 묶는다. 봇 판만 상한을 푼다(놀이 규칙 아님).
	Engine.max_fps = 0
	_perf_watch()
	print("BOT start map=", config["map"], " seed=", config["seed"], " dead=", config["dead"], " stop_s=", field.clock.limit_sec)
	await _play()
	if _live() and field.ended:
		_finish_record()


func _live() -> bool:
	guard.lock()
	var stopped := done
	var stage := phase
	guard.unlock()
	if stopped:
		return false
	if stage != Phase.BUILD and not is_instance_valid(field):
		_stop("field_freed", 5)
		return false
	var now := Time.get_ticks_msec()
	if now - started_ms >= float(config.get("limit-s", 900)) * 1000.0:
		_stop("limit", 3)
		return false
	if stage == Phase.BUILD and now - build_started_ms >= 180000:
		_stop("build_timeout", 4)
		return false
	return true


func _wait(predicate: Callable, reason: String, wall_seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(wall_seconds * 1000.0)
	while _live() and not field.ended:
		if predicate.call():
			return true
		if Time.get_ticks_msec() >= deadline:
			_stop(reason + "_timeout", 4)
			return false
		await process_frame
	return false


func _time_left() -> float:
	return maxf(0.0, field.clock.limit_sec - field.clock.elapsed)


func _eta(route: Dictionary) -> float:
	# 깊은 눈에서 현재 몸 상태의 걸음 속도로 보수적으로 잡는다. 경로 꺾임마다 문 시간도 더한다.
	var speed: float = field.player.walk_speed(Grid.Floor.DEEP_SNOW)
	if speed <= 0.0:
		return INF
	return float(route["m"]) / speed + route["path"].size() * field.actions.DOOR_TIME


func _play() -> void:
	var train = Drive.train_place(field)
	if not train is Vector3:
		_stop("no_train_place", 5)
		return
	while _live() and not field.ended:
		if config["dead"] == "off" and not field.zombies.list.is_empty():
			_stop("dead_off_failed", 5)
			return
		if not field.player.can_act():
			_stop("cannot_act", 5)
			return
		var back := Drive.route(field, train)
		if not back["ok"]:
			_stop("no_path_back", 5)
			return
		if go_back or exhausted or Brain.should_go_back(field.player.weight(), field.player.carry_limit(), _time_left(), _eta(back), RETURN_MARGIN_S):
			if not await _walk(train, true, _eta(back)):
				return
			Drive.load_train(field)
			go_back = false
			current_house = -1
			if exhausted or _time_left() <= RETURN_MARGIN_S or field.player.weight() >= field.player.carry_limit():
				# 정상 _check_end -> finish("limit")를 기다린다. depart()를 호출하지 않는다.
				while _live() and not field.ended:
					await process_frame
				return
		var selected := _select()
		if not _live():
			return
		if selected.is_empty():
			if current_house >= 0:
				current_house = -1
			else:
				exhausted = true
			continue
		if current_house < 0:
			current_house = int(selected["id"])
			print("BOT house=", current_house, " path_m=", selected["path_m"], " elapsed_s=", field.clock.elapsed,
				" wall_s=", (Time.get_ticks_msec() - started_ms) / 1000.0, " carry=", field.player.weight(), "/", field.player.carry_limit())
		var travel := {"m": float(back["m"]) + float(selected["path_m"]), "path": selected["route"]["path"]}
		if not await _walk(selected["at"], false, _eta(travel)):
			if go_back and _live() and not field.ended:
				continue
			return
		visited[current_house] = true
		var box_id: String = selected["box"]
		var box: Dictionary = field.data["containers"][box_id]
		if not Drive.search(field, box_id):
			_stop("search_rejected", 5)
			return
		if not await _wait(func() -> bool: return bool(box.get("searched", false)) and field.player.action == "", "search", 60.0):
			return
		field.hud._close_modal(false)
		var items: Array = []
		for item in box.get("items", []):
			if item is String and not Wear.is_garment(item):
				items.append(item)
		var chosen := Brain.take_items(items, field.player.carry_limit() - field.player.weight())
		if chosen.size() == items.size() and not chosen.is_empty():
			Drive.take_all(field, box_id)
			if not await _taking_done():
				return
		else:
			for item: String in chosen:
				if _time_left() < _eta(travel) + RETURN_MARGIN_S:
					go_back = true
					break
				if Brain.take_items([item], field.player.carry_limit() - field.player.weight()).is_empty():
					go_back = true
					break
				if not Drive.take_one(field, box_id, item):
					_stop("take_rejected", 5)
					return
				if not await _taking_done():
					return
		if chosen.size() < items.size():
			go_back = true
		await process_frame


func _taking_done() -> bool:
	if not await _wait(func() -> bool: return field.player.action == "" and not field.actions.take_queue.has(field.player.get_instance_id()), "take", 120.0):
		return false
	field.hud._close_modal(false)
	return true


func _select() -> Dictionary:
	var candidates: Array = []
	var no_path := 0
	for key in field.data["containers"]:
		var box: Dictionary = field.data["containers"][key]
		var id := int(box.get("building", -1))
		if id < 0 or (current_house >= 0 and id != current_house) or (current_house < 0 and visited.has(id)) or skipped.has(String(key)) or not SearchRules.can_search(box) or box.has("pick"):
			continue
		# 앞 칸 후보는 열린 옆 칸 모두(DOWN·LEFT·RIGHT·UP). 직선 거리는 그 가운데 가장 가까운 칸이라 아래 가지치기의 하한이 된다.
		var sides := Drive.box_sides(field, box)
		if sides.is_empty():
			continue
		var air := INF
		for side: Vector3 in sides:
			air = minf(air, field.player.position.distance_to(side))
		candidates.append({"id": id, "box": String(key), "sides": sides, "air_m": air})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a["air_m"] < b["air_m"] if a["air_m"] != b["air_m"] else (a["id"] < b["id"] if a["id"] != b["id"] else a["box"] < b["box"]))
	var routes: Array = []
	var best := INF
	for candidate: Dictionary in candidates:
		# 직선 거리도 이미 찾은 길보다 길면 이 뒤 후보는 이길 수 없다.
		if float(candidate["air_m"]) > best:
			break
		if not _live():
			return {}
		# 갇힌 주머니 칸을 피해, 지금 자리에서 실제로 걸어 닿는 첫 옆 칸을 고른다(Brain.pick_reachable).
		var pick := Drive.reach_front(field, candidate["sides"], field.player.position)
		if not pick.has("at"):
			# 닿을 수 없는 상자는 판을 끝내지 않고 건너뛴다(사람도 못 가는 곳). 까닭은 마지막 실패 길로 남긴다.
			var failed: Dictionary = pick.get("route", {})
			skipped[candidate["box"]] = true
			if failed.has("blocked"):
				print("BOT skip box=", candidate["box"], " house=", candidate["id"], " reason=path_blocked cell=", failed["blocked"], " lv=", failed["level"], " elapsed_s=", field.clock.elapsed)
			else:
				no_path += 1
				print("BOT skip box=", candidate["box"], " house=", candidate["id"], " reason=no_path sides=", candidate["sides"].size(), " elapsed_s=", field.clock.elapsed)
			continue
		var path: Dictionary = pick["route"]
		candidate["at"] = pick["at"]
		candidate["path_m"] = path["m"]
		candidate["boxes_left"] = 1
		candidate["route"] = path
		routes.append(candidate)
		best = minf(best, float(path["m"]))
	var id := Brain.pick_next_house(routes, {})
	for row in routes:
		if row["id"] == id and float(row["path_m"]) == best:
			return row
	if routes.is_empty() and no_path > 0:
		print("BOT no_route_left skipped_now=", no_path, " current_house=", current_house)
	return {}


func _walk(destination: Vector3, returning: bool, back_eta: float) -> bool:
	var route := Drive.route(field, destination)
	if not route["ok"]:
		_stop("no_path", 5)
		return false
	Drive.walk(field, route["path"])
	var last_cell := _cell()
	var changed_ms := Time.get_ticks_msec()
	while _live() and not field.ended:
		if not returning and _time_left() < back_eta + RETURN_MARGIN_S:
			field.player.stop()
			go_back = true
			exhausted = true
			return false
		if field.player.position.distance_to(destination) <= 0.2 and field.player.path.is_empty():
			return true
		var cell := _cell()
		if cell != last_cell:
			last_cell = cell
			changed_ms = Time.get_ticks_msec()
		elif Time.get_ticks_msec() - changed_ms >= 10000:
			_stuck_note(destination)
			_stop("stuck", 5)
			return false
		await process_frame
	return false


## 끼임 진단 한 줄: 무엇을 하다 멈췄는지(동작·남은 길·다음 칸 판정·게임 시계).
func _stuck_note(destination: Vector3) -> void:
	var p = field.player
	var path: PackedVector3Array = p.path
	var next_cell := Grid.cell_of(path[0]) if not path.is_empty() else Vector2i(-1, -1)
	var level: int = field.level_of(p.position)
	var g: Grid = field.levels.get(level, field.grid)
	print("BOT stuck at=", _cell(), " pos=", p.position, " dest=", destination, " action=", p.action,
		" action_t=", p.action_t, " path_left=", path.size(), " next=", next_cell,
		" next_solid=", g.solid_at(next_cell) if g.inside(next_cell) else -1,
		" next_walk=", g.people_can_walk(next_cell) if g.inside(next_cell) else false,
		" elapsed_s=", field.clock.elapsed, " stick=", p.stick, " drive=", p.drive_speed,
		" moving=", p.moving, " sled=", field.Sled.speed_mult(field, p), " feet_held=", field.combat.feet_held(p),
		" goal=", p.brain.get("goal"), " max_fps=", Engine.max_fps)
	print("BOT stuck path=", path)
	var from := Grid.cell_of(p.position)
	var to := next_cell if not path.is_empty() else from
	var steps := maxi(1, int(ceil(Vector2(from).distance_to(Vector2(to)) * 3.0)))
	var seen := {}
	for s in range(steps + 1):
		var c := Vector2i(Vector2(from).lerp(Vector2(to), float(s) / steps).round())
		if seen.has(c) or not g.inside(c):
			continue
		seen[c] = true
		var i := g.index(c)
		var boxes: Array = []
		for key in field.data["containers"]:
			var box: Dictionary = field.data["containers"][key]
			if box.get("cell") == c and int(box.get("level", 0)) == level:
				boxes.append(key)
		print("BOT stuck cell=", c, " lv=", level, " solid=", g.solid_at(c), " blocks_body=", g.blocks_body(c),
			" people_can_walk=", g.people_can_walk(c), " walk_cache=", g.walk_people[i], " astar_solid=", g.people_path.is_point_solid(c),
			" door=", g.doors.get(c), " window=", g.windows.get(c), " boxes=", boxes, " ground_grid=", g == field.grid)


func _cell() -> Vector3i:
	var c := Grid.cell_of(field.player.position)
	return Vector3i(c.x, field.level_of(field.player.position), c.y)


func _finish_record() -> void:
	guard.lock()
	phase = Phase.COPY
	guard.unlock()
	var source: String = field.wide_record.last_path
	if source.is_empty() or not FileAccess.file_exists(source):
		_stop("record_missing", 6)
		return
	var bytes := FileAccess.get_file_as_bytes(source)
	var json := JSON.new()
	if bytes.is_empty() or json.parse(bytes.get_string_from_utf8()) != OK or not json.data is Dictionary:
		_stop("record_invalid", 6)
		return
	var report: Dictionary = json.data
	late = bool(report.get("late", true))
	output_file = String(config["out"]).path_join(source.get_file())
	if FileAccess.file_exists(output_file) or FileAccess.file_exists(output_file + ".tmp"):
		_stop("out_exists", 6)
		return
	var file := FileAccess.open(output_file + ".tmp", FileAccess.WRITE)
	if file == null:
		_stop("copy_open", 6)
		return
	file.store_buffer(bytes)
	file.flush()
	var err := file.get_error()
	file.close()
	if err != OK or DirAccess.rename_absolute(output_file + ".tmp", output_file) != OK or FileAccess.get_file_as_bytes(output_file) != bytes:
		_stop("copy_verify", 6)
		return
	var receipt: Dictionary = result.get("receipt", {}).get("placeState", {}).get("wideProto", {})
	# 기록 파일과 같은 JSON 직렬화를 거쳐 부동소수점 출력 정밀도를 맞춘다.
	var expected = JSON.parse_string(JSON.stringify(receipt, "\t"))
	if not expected is Dictionary or report != expected or report.get("place_id") != config["map"] or int(report.get("seed", -1)) != config["seed"] or report.get("driver") != "bot":
		_stop("record_mismatch", 6)
		return
	_stop("complete" if not late and result.get("reason") == "limit" else "late_or_ended", 0 if not late and result.get("reason") == "limit" else 7)


func _stop(reason: String, code: int) -> void:
	guard.lock()
	if done:
		guard.unlock()
		return
	done = true
	phase = Phase.DONE
	guard.unlock()
	print("WIDE_BOT_DONE ok=%d reason=%s map=%s seed=%s file=%s late=%d wall_s=%.3f" % [int(code == 0), reason,
		config.get("map", ""), str(config.get("seed", "")), JSON.stringify(output_file), int(late), (Time.get_ticks_msec() - started_ms) / 1000.0])
	quit(code)


## SceneTree.quit는 종료 요청이다. 오류로 주 코루틴이 사라져도 이 감시가 남아 종료한다.
func _watch() -> void:
	while true:
		guard.lock()
		var stopped := done
		var stage := phase
		guard.unlock()
		if stopped:
			return
		if Time.get_ticks_msec() - started_ms >= float(config["limit-s"]) * 1000.0:
			_stop("limit", 3)
			return
		if stage == Phase.BUILD and Time.get_ticks_msec() - build_started_ms >= 180000:
			_stop("build_timeout", 4)
			return
		OS.delay_msec(100)


func _finalize() -> void:
	guard.lock()
	done = true
	guard.unlock()
	if watcher.is_started():
		watcher.wait_to_finish()


## 진단: 600 프레임마다 실제 시간·게임 시계·Godot 처리 시간을 한 줄로 찍는다(놀이 규칙을 건드리지 않음).
func _perf_watch() -> void:
	var frames := 0
	var proc_sum := 0.0
	var proc_max := 0.0
	var wall0 := Time.get_ticks_usec()
	var game0: float = field.clock.elapsed
	while not done and is_instance_valid(field) and not field.ended:
		await process_frame
		frames += 1
		var proc_ms := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		proc_sum += proc_ms
		proc_max = maxf(proc_max, proc_ms)
		if frames % 600 != 0 or done or not is_instance_valid(field):
			continue
		var wall := Time.get_ticks_usec()
		print("BOT perf frames=", frames, " wall_ms_per_frame=", snappedf((wall - wall0) / 600000.0, 0.01),
			" game_s=", snappedf(field.clock.elapsed - game0, 0.01), " process_ms_avg=", snappedf(proc_sum / 600.0, 0.01), " process_ms_max=", snappedf(proc_max, 0.01),
			" physics_ms=", snappedf(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0, 0.01),
			" fps=", Engine.get_frames_per_second(), " lowproc=", OS.low_processor_usage_mode, " lowproc_sleep_us=", OS.low_processor_usage_mode_sleep_usec,
			" can_draw=", DisplayServer.window_can_draw(), " ds=", DisplayServer.get_name(), " max_fps=", Engine.max_fps,
			" time_scale=", Engine.time_scale, " phys_tps=", Engine.physics_ticks_per_second, " clock_speed=", field.clock.speed)
		wall0 = wall
		game0 = field.clock.elapsed
		proc_sum = 0.0
		proc_max = 0.0
