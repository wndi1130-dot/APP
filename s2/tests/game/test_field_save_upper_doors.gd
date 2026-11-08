extends GutTest
## 옛 저장(#1510 전 빌드)은 위층 · 지하의 닫힌 문을 그대로 담고 있다. 몸은 땅층 문만 열 수 있어 그 문 앞에서
## 막힌다. 이어 하기(FieldSave.apply의 정확 복원)가 새로 지은 지도처럼 room_split.UPPER_DOOR_STATE로 한 번 연다.
## 땅층 문 · 판자 댄 문 · 잠긴 문은 그대로, 새 저장은 아무것도 안 바뀌고, 두 번 이어 해도 같다.
## 지도와 재현 자리는 test_room_split_upper_doorway.gd와 같다(씨앗 575 houses_03 위층 (57,93) 가르기 문).

const FieldGame = preload("res://game/field_game.gd")
const FieldGrid = preload("res://game/world/field_grid.gd")
const FieldSave = preload("res://game/sim/field_save.gd")
const RoomSplit = preload("res://game/world/room_split.gd")

const PLACE := "houses_03"
const SEED := 575
const FROM := Vector2i(57, 94)
const DOOR := Vector2i(57, 93)
const TO := Vector2i(57, 92)


func _game():
	var game = FieldGame.new()
	game.opts = {"seed": SEED, "raiders": false, "auto_pause": false, "place": PLACE}
	add_child_autofree(game)
	game.set_process(false)
	game.zombies.list.clear()
	game.pending_spawn.clear()
	return game


func _saved(game) -> Dictionary:
	var saved: Dictionary = FieldSave.from_json(FieldSave.to_json(FieldSave.capture(game)))
	assert_false(saved.is_empty(), "the save round-trips")
	assert_true(FieldSave.exact(saved), "an exact save restores each level's doors")
	return saved


func _saved_door(saved: Dictionary, lv: int, cell: Vector2i) -> Dictionary:
	return saved["runtime"]["levels"][lv]["doors"][cell]


## The other doors off the ground, in a fixed order: [[level, cell], ...] without the repro door.
func _other_upper_doors(game) -> Array:
	var out: Array = []
	var lvs: Array = game.levels.keys()
	lvs.sort()
	for lv: int in lvs:
		if lv == 0:
			continue
		var cells: Array = (game.levels[lv] as FieldGrid).doors.keys()
		cells.sort()
		for c: Vector2i in cells:
			if not (lv == 1 and c == DOOR):
				out.append([lv, c])
	return out


func _first_ground_door(game) -> Vector2i:
	var cells: Array = (game.levels[0] as FieldGrid).doors.keys()
	cells.sort()
	return cells[0]


## An old save: the repro door closed again, one other upper door locked, one closed behind planks,
## one ground door closed. Returns [save, locked [lv, cell], planked [lv, cell], ground cell].
func _old_save(game) -> Array:
	var saved := _saved(game)
	assert_eq(String(_saved_door(saved, 1, DOOR)["state"]), RoomSplit.UPPER_DOOR_STATE, "a new build saves the repro door open")
	_saved_door(saved, 1, DOOR)["state"] = "closed"
	var others := _other_upper_doors(game)
	assert_gte(others.size(), 2, "the map has more doors off the ground")
	var locked: Array = others[0]
	var planked: Array = others[1]
	_saved_door(saved, locked[0], locked[1])["state"] = "locked"
	var with_planks := _saved_door(saved, planked[0], planked[1])
	with_planks["state"] = "closed"
	with_planks["planks"] = [1, 0]
	var ground := _first_ground_door(game)
	_saved_door(saved, 0, ground)["state"] = "closed"
	return [saved, locked, planked, ground]


func _state(game, lv: int, cell: Vector2i) -> String:
	return String((game.levels[lv] as FieldGrid).doors[cell]["state"])


func test_an_old_save_opens_its_closed_upper_doors_once_and_keeps_the_rest() -> void:
	var game = _game()
	var old := _old_save(game)
	var saved: Dictionary = old[0]
	var revision_before: int = int(saved["runtime"]["levels"][1]["revision"])
	var restored = _game()
	FieldSave.apply(restored, saved)
	assert_eq(_state(restored, 1, DOOR), RoomSplit.UPPER_DOOR_STATE, "red before fix: the old save's closed upper door stays closed")
	assert_eq(_state(restored, old[1][0], old[1][1]), "locked", "a locked door is not a closed one")
	assert_eq(_state(restored, old[2][0], old[2][1]), "closed", "a door behind planks stays shut")
	assert_eq(_state(restored, 0, old[3]), "closed", "the ground floor keeps its doors as saved")
	var opened_on_1: int = 1
	assert_eq((restored.levels[1] as FieldGrid).revision, revision_before + opened_on_1, "each door it opens bumps that level's revision")
	assert_eq(RoomSplit.open_upper_doors(restored.data), [], "nothing is left to open")


func test_a_body_walks_through_the_upper_door_of_an_old_save() -> void:
	var game = _game()
	var saved: Dictionary = _old_save(game)[0]
	var restored = _game()
	FieldSave.apply(restored, saved)
	var p = restored.player
	p.position = restored.lift(FROM, 1)
	var path: PackedVector3Array = restored.find_path(p.position, restored.lift(TO, 1), false)
	assert_false(path.is_empty(), "a route goes through the door")
	p.go_to(path, false)
	for i in range(400):
		restored._update_person(p, 0.05)
		if p.path.is_empty():
			break
	assert_eq(restored.level_of(p.position), 1, "still upstairs")
	assert_eq(FieldGrid.cell_of(p.position), TO, "red before fix: the body stops at the door")


func test_resuming_the_same_old_save_twice_gives_the_same_doors() -> void:
	var game = _game()
	var saved: Dictionary = _old_save(game)[0]
	var first = _game()
	FieldSave.apply(first, saved)
	var second = _game()
	FieldSave.apply(second, saved)
	for lv: int in first.levels:
		assert_eq((second.levels[lv] as FieldGrid).doors, (first.levels[lv] as FieldGrid).doors, "level %d doors" % lv)
		assert_eq((second.levels[lv] as FieldGrid).revision, (first.levels[lv] as FieldGrid).revision, "level %d revision" % lv)
	var again := _saved(first)
	var third = _game()
	FieldSave.apply(third, again)
	assert_eq(_state(third, 1, DOOR), RoomSplit.UPPER_DOOR_STATE, "a save of the resumed stop keeps the door open")
	assert_eq((third.levels[1] as FieldGrid).revision, int(again["runtime"]["levels"][1]["revision"]), "and opens nothing new")


func test_a_new_save_resumes_with_its_doors_and_revisions_unchanged() -> void:
	var game = _game()
	var saved := _saved(game)
	var restored = _game()
	FieldSave.apply(restored, saved)
	for lv: int in saved["runtime"]["levels"]:
		var row: Dictionary = saved["runtime"]["levels"][lv]
		assert_eq((restored.levels[lv] as FieldGrid).revision, int(row["revision"]), "level %d revision as saved" % lv)
		for c: Vector2i in row["doors"]:
			assert_eq(_state(restored, lv, c), String(row["doors"][c]["state"]), "level %d door %s as saved" % [lv, c])
