extends "res://addons/gut/test.gd"
## Only a menu choice may retire a blocked train; failed retirement can be retried.

const Boot = preload("res://game/boot.gd")
const SliceFlow = preload("res://game/slice_flow.gd")
const SliceSave = preload("res://game/sim/slice_save.gd")
const FieldSave = preload("res://game/sim/field_save.gd")
const TrainSave = preload("res://game/politics/save_slot.gd")
const TrainDom = preload("res://game/train/train_dom.gd")
const RouteState = preload("res://game/train/route_state.gd")

var folder: String = "user://test_save_new_start_%d" % OS.get_process_id()
var korean_folder: String = "user://저장 시험 %d" % OS.get_process_id()
var train_at: String = folder + "/train.json"
var slice_at: String = folder + "/slice.json"
var field_at: String = folder + "/field.json"
var had_auto: bool = false
var old_auto: String = ""


class Probe extends Boot:
	var starts: Array[String] = []

	func _start(_resume: Dictionary = {}) -> void:
		starts.append("field")

	func _start_slice(_resume: Dictionary = {}) -> void:
		starts.append("slice")

	func _start_campaign() -> void:
		starts.append("campaign")


func before_each() -> void:
	had_auto = OS.has_environment("S2_AUTOSTART")
	old_auto = OS.get_environment("S2_AUTOSTART")
	OS.unset_environment("S2_AUTOSTART")
	DirAccess.make_dir_recursive_absolute(folder)
	DirAccess.make_dir_recursive_absolute(korean_folder)
	_clean()
	SliceSave._test_retire_fail = -1


func after_each() -> void:
	SliceSave._test_retire_fail = -1
	_clean()
	DirAccess.remove_absolute(folder)
	DirAccess.remove_absolute(korean_folder)
	OS.unset_environment("S2_AUTOSTART")
	if had_auto:
		OS.set_environment("S2_AUTOSTART", old_auto)


func _clean() -> void:
	if FileAccess.file_exists(folder + "/load_broken.json"):
		DirAccess.remove_absolute(folder + "/load_broken.json")
	for at: String in [train_at, slice_at, field_at, folder + "/parse.json", korean_folder + "/열차 저장.json"]:
		FieldSave.forget_good(at)
		for suffix: String in ["", ".tmp", ".bak", ".broken", ".primary.broken", ".primary.broken.2", ".primary.broken.3", ".bak.broken", ".bak.broken.2", ".bak.broken.3"]:
			var file := at + suffix
			if FileAccess.file_exists(file):
				DirAccess.remove_absolute(file)
			elif DirAccess.dir_exists_absolute(file):
				if FileAccess.file_exists(file + "/keep.txt"):
					DirAccess.remove_absolute(file + "/keep.txt")
				DirAccess.remove_absolute(file)


func _put(at: String, text: String) -> void:
	var file := FileAccess.open(at, FileAccess.WRITE)
	assert_not_null(file, "open " + at)
	if file == null:
		return
	file.store_string(text)
	file.close()


func _board(campaign: bool = false) -> Array:
	var start: Array = SliceFlow.start_board()
	var g: Dictionary = (start[0] as Dictionary).duplicate(true)
	if g.get("dom") == null:
		g["dom"] = TrainDom.start()
	TrainDom.ensure(g)
	TrainSave.fill_defaults(g)
	if campaign:
		g = RouteState.start(g, "retire_old_campaign", RouteState.world_seed_for_run("retire_old_campaign"))
		g["phase"] = "travel"
	return [g, start[1]]


func _text(g: Dictionary) -> String:
	return SliceSave._text(TrainSave.slot_board(g))


func _newer(text: String) -> String:
	var raw: Dictionary = JSON.parse_string(text)
	raw["version"] = {"$type": "int", "value": str(TrainSave.SAVE_VERSION + 1)}
	return JSON.stringify(raw, "", false, true)


func _blocked_pair(campaign: bool) -> Array:
	var board := _board(true)
	var primary: String = _text(board[0]) if campaign else "{bad primary"
	var backup: String = _newer(primary) if campaign else "{bad backup"
	if campaign:
		assert_eq(String(SliceSave._train_candidate(primary, board[1])["status"]), "accepted")
		assert_eq(String(SliceSave._train_candidate(backup, board[1])["status"]), "newer")
	_put(train_at, primary)
	_put(train_at + ".bak", backup)
	assert_eq(String(SliceSave.boot_choice(slice_at, train_at, board[1], field_at)["kind"]), "blocked")
	return [primary.to_utf8_buffer(), backup.to_utf8_buffer(), board[1]]


func _boot() -> Probe:
	var boot := Probe.new()
	boot.slice_save_path = slice_at
	boot.train_save_path = train_at
	boot.field_save_path = field_at
	add_child(boot)
	return boot


func _press(boot: Probe, kind: String) -> void:
	var label: String = {"field": "내린다", "slice": "슬라이스 흐름(시험)", "campaign": "캠페인(두 정차 시험)"}[kind]
	var button: Button = null
	for child: Node in boot.menu.find_children("*", "Button", true, false):
		if (child as Button).text == label:
			button = child
			break
	assert_not_null(button, label)
	if button != null:
		button.pressed.emit()


func _assert_preserved(primary: PackedByteArray, backup: PackedByteArray) -> void:
	assert_false(FileAccess.file_exists(train_at))
	assert_false(FileAccess.file_exists(train_at + ".bak"))
	assert_eq(FileAccess.get_file_as_bytes(train_at + ".primary.broken"), primary)
	assert_eq(FileAccess.get_file_as_bytes(train_at + ".bak.broken"), backup)


func test_retire_plan_all_sixteen_state_pairs() -> void:
	var p := func(why: String) -> Dictionary: return {"slot": "primary", "why": why}
	var b := func(why: String) -> Dictionary: return {"slot": "backup", "why": why}
	var cases: Array = [
		["absent", "absent", []], ["absent", "accepted", []], ["absent", "newer", [b.call("newer")]], ["absent", "unacceptable", [b.call("unacceptable")]],
		["accepted", "absent", []], ["accepted", "accepted", []], ["accepted", "newer", [p.call("counterpart"), b.call("newer")]], ["accepted", "unacceptable", []],
		["newer", "absent", [p.call("newer")]], ["newer", "accepted", [b.call("counterpart"), p.call("newer")]], ["newer", "newer", [p.call("newer"), b.call("newer")]], ["newer", "unacceptable", [b.call("unacceptable"), p.call("newer")]],
		["unacceptable", "absent", [p.call("unacceptable")]], ["unacceptable", "accepted", []], ["unacceptable", "newer", [p.call("unacceptable"), b.call("newer")]], ["unacceptable", "unacceptable", [p.call("unacceptable"), b.call("unacceptable")]],
	]
	assert_eq(cases.size(), 16)
	for row: Array in cases:
		assert_eq(SliceSave.retire_plan({"primary": row[0], "backup": row[1]}), row[2], "%s / %s" % [row[0], row[1]])


func test_each_button_retires_both_blocked_candidates() -> void:
	for kind: String in ["field", "slice", "campaign"]:
		for campaign: bool in [true, false]:
			_clean()
			var pair := _blocked_pair(campaign)
			var boot := _boot()
			assert_not_null(boot.menu)
			_press(boot, kind)
			assert_eq(boot.starts, [kind])
			assert_eq(boot.save_note, "")
			_assert_preserved(pair[0], pair[1])
			assert_ne(String(SliceSave.boot_choice(slice_at, train_at, pair[2], field_at)["kind"]), "blocked")
			boot.free()


func test_buttons_leave_an_unblocked_slot_in_place() -> void:
	for kind: String in ["field", "slice", "campaign"]:
		_clean()
		var board := _board()
		var text := _text(board[0])
		var older: Dictionary = (board[0] as Dictionary).duplicate(true)
		older["test_generation"] = 1
		var backup := _text(older)
		_put(train_at, text)
		_put(train_at + ".bak", backup)
		var boot := _boot()
		assert_not_null(boot.menu)
		_press(boot, kind)
		assert_eq(boot.starts, [kind])
		assert_eq(FileAccess.get_file_as_string(train_at), text)
		assert_eq(FileAccess.get_file_as_string(train_at + ".bak"), backup)
		assert_false(FileAccess.file_exists(train_at + ".primary.broken"))
		assert_false(FileAccess.file_exists(train_at + ".bak.broken"))
		boot.free()


func test_button_rechecks_files_changed_after_menu_was_shown() -> void:
	var boot := _boot()
	assert_not_null(boot.menu)
	var pair := _blocked_pair(true)
	_press(boot, "slice")
	assert_eq(boot.starts, ["slice"])
	_assert_preserved(pair[0], pair[1])
	boot.free()
	_clean()
	pair = _blocked_pair(true)
	boot = _boot()
	_clean()
	var board := _board()
	var text := _text(board[0])
	_put(train_at, text)
	_press(boot, "field")
	assert_eq(boot.starts, ["field"])
	assert_eq(FileAccess.get_file_as_string(train_at), text)
	assert_false(FileAccess.file_exists(train_at + ".primary.broken"))
	assert_false(FileAccess.file_exists(train_at + ".bak.broken"))
	boot.free()


func test_second_move_failure_keeps_menu_blocked_then_retry_moves_only_cause() -> void:
	var pair := _blocked_pair(true)
	FieldSave.remember_good(train_at, pair[0], "train-test")
	var boot := _boot()
	var old_layer := boot.menu.get_parent()
	SliceSave._test_retire_fail = 2
	_press(boot, "field")
	assert_eq(SliceSave._test_retire_fail, -1)
	assert_eq(boot.starts, [])
	assert_not_null(boot.menu)
	assert_null(old_layer.get_parent(), "the previous menu layer was removed")
	# The first move landed (primary → .primary.broken), so the note must not say the files are as they were (6 Pro 51d24129 Low).
	assert_eq(boot.save_note, "저장은 모두 남겨 두었지만 일부 파일을 옮기지 못해 새로 시작하지 못했어요.")
	var note := boot.menu.find_child("SaveNote", true, false) as Label
	assert_not_null(note)
	if note != null:
		assert_eq(note.text, boot.save_note)
	assert_false(FieldSave._known_good.has(train_at))
	assert_false(FileAccess.file_exists(train_at))
	assert_eq(FileAccess.get_file_as_bytes(train_at + ".primary.broken"), pair[0])
	assert_eq(FileAccess.get_file_as_bytes(train_at + ".bak"), pair[1])
	assert_eq(String(SliceSave.boot_choice(slice_at, train_at, pair[2], field_at)["kind"]), "blocked")
	_press(boot, "field")
	assert_eq(boot.starts, ["field"])
	_assert_preserved(pair[0], pair[1])
	assert_false(FileAccess.file_exists(train_at + ".primary.broken.2"))
	boot.free()


func test_first_move_failure_says_the_files_are_as_they_were() -> void:
	var pair := _blocked_pair(true)
	var boot := _boot()
	SliceSave._test_retire_fail = 1
	_press(boot, "field")
	assert_eq(SliceSave._test_retire_fail, -1)
	assert_eq(boot.starts, [])
	assert_eq(boot.save_note, "저장을 옮기지 못해 새로 시작할 수 없어요. 저장 파일은 그대로예요.")
	assert_eq(FileAccess.get_file_as_bytes(train_at), pair[0], "nothing moved: the primary is where it was")
	assert_eq(FileAccess.get_file_as_bytes(train_at + ".bak"), pair[1])
	assert_false(FileAccess.file_exists(train_at + ".primary.broken"))
	assert_false(FileAccess.file_exists(train_at + ".bak.broken"))
	boot.free()


func test_retire_result_reports_partial_move_and_retry() -> void:
	var pair := _blocked_pair(true)
	SliceSave._test_retire_fail = 2
	var first := SliceSave.retire_blocked_train(train_at, pair[2])
	assert_false(first["ok"])
	assert_eq(first["moved"], [train_at + ".primary.broken"])
	assert_eq(first["failed"], "backup")
	assert_eq(SliceSave._test_retire_fail, -1)
	var second := SliceSave.retire_blocked_train(train_at, pair[2])
	assert_true(second["ok"])
	assert_eq(second["moved"], [train_at + ".bak.broken"])
	assert_eq(second["failed"], "")
	_assert_preserved(pair[0], pair[1])
	var counterpart_warning := false
	var newer_warning := false
	for tracked: Variant in get_errors():
		if tracked.is_push_warning() and tracked.contains_text(" · counterpart"):
			counterpart_warning = true
		if tracked.is_push_warning() and tracked.contains_text(" · newer"):
			newer_warning = true
	assert_true(counterpart_warning)
	assert_true(newer_warning)


func test_directory_slot_is_absent_and_injection_is_consumed() -> void:
	var board := _board()
	DirAccess.make_dir_recursive_absolute(train_at)
	_put(train_at + "/keep.txt", "untouched directory")
	_put(train_at + ".bak", "{bad backup")
	SliceSave._test_retire_fail = 2
	var result := SliceSave.retire_blocked_train(train_at, board[1])
	assert_true(result["ok"])
	assert_eq(result["moved"], [train_at + ".bak.broken"])
	assert_eq(result["failed"], "")
	assert_eq(SliceSave._test_retire_fail, -1)
	assert_eq(FileAccess.get_file_as_string(train_at + "/keep.txt"), "untouched directory")
	assert_eq(FileAccess.get_file_as_string(train_at + ".bak.broken"), "{bad backup")


func test_parse_preserves_source_hash_for_even_an_empty_dictionary() -> void:
	var at := folder + "/parse.json"
	_put(at, "{}")
	var source: Dictionary = {}
	assert_eq(SliceSave._parse(at, source), {})
	assert_eq(source.get("train_sha"), "{}".sha256_text())
	_put(at, "{")
	var invalid_source: Dictionary = {}
	assert_eq(SliceSave._parse(at, invalid_source), {})
	assert_false(invalid_source.has("train_sha"))


func test_existing_preserved_files_and_directories_get_number_three() -> void:
	var pair := _blocked_pair(false)
	for base: String in [train_at + ".primary.broken", train_at + ".bak.broken"]:
		_put(base, "keep " + base)
		DirAccess.make_dir_recursive_absolute(base + ".2")
		_put(base + ".2/keep.txt", "directory content")
	var result := SliceSave.retire_blocked_train(train_at, pair[2])
	assert_true(result["ok"])
	assert_eq(FileAccess.get_file_as_bytes(train_at + ".primary.broken.3"), pair[0])
	assert_eq(FileAccess.get_file_as_bytes(train_at + ".bak.broken.3"), pair[1])
	for base: String in [train_at + ".primary.broken", train_at + ".bak.broken"]:
		assert_eq(FileAccess.get_file_as_string(base), "keep " + base)
		assert_eq(FileAccess.get_file_as_string(base + ".2/keep.txt"), "directory content")


func test_korean_space_path_retirement_and_newer_write() -> void:
	var at := korean_folder + "/열차 저장.json"
	var board := _board()
	_put(at, "{한글 본")
	_put(at + ".bak", "{한글 백업")
	var result := SliceSave.retire_blocked_train(at, board[1])
	assert_true(result["ok"])
	assert_eq(FileAccess.get_file_as_string(at + ".primary.broken"), "{한글 본")
	assert_eq(FileAccess.get_file_as_string(at + ".bak.broken"), "{한글 백업")
	assert_true(SliceSave.write_train(board[0], board[1], at))
	var newer := _newer(FileAccess.get_file_as_string(at))
	_put(at, newer)
	assert_true(SliceSave.write_train(board[0], board[1], at))
	assert_eq(FileAccess.get_file_as_string(at + ".primary.broken.2"), newer)
	assert_eq(String(SliceSave._train_candidate(FileAccess.get_file_as_string(at), board[1])["status"]), "accepted")


func test_ready_autostart_and_read_paths_never_retire_candidates() -> void:
	var pair := _blocked_pair(true)
	var normal := _boot()
	assert_not_null(normal.menu)
	assert_eq(normal.starts, [])
	assert_eq(FileAccess.get_file_as_bytes(train_at), pair[0])
	assert_eq(FileAccess.get_file_as_bytes(train_at + ".bak"), pair[1])
	normal.free()
	OS.set_environment("S2_AUTOSTART", "1")
	var boot := _boot()
	assert_not_null(boot.menu)
	assert_eq(boot.starts, [])
	assert_eq(String(SliceSave.boot_choice(slice_at, train_at, pair[2], field_at)["kind"]), "blocked")
	assert_eq(SliceSave.pick(slice_at, train_at, pair[2], field_at), {})
	SliceSave.read(train_at)
	TrainSave.load_slot(pair[2], train_at, folder + "/load_broken.json")
	assert_eq(FileAccess.get_file_as_bytes(train_at), pair[0])
	assert_eq(FileAccess.get_file_as_bytes(train_at + ".bak"), pair[1])
	assert_false(FileAccess.file_exists(train_at + ".primary.broken"))
	assert_false(FileAccess.file_exists(train_at + ".bak.broken"))
	boot.free()
	_clean()
	var board := _board()
	var text := _text(board[0])
	_put(train_at, text)
	var automatic := _boot()
	assert_eq(automatic.starts, ["field"])
	assert_eq(FileAccess.get_file_as_string(train_at), text)
	assert_false(FileAccess.file_exists(train_at + ".primary.broken"))
	automatic.free()


func test_preserved_files_survive_writes_and_both_clear_functions() -> void:
	var pair := _blocked_pair(false)
	assert_true(SliceSave.retire_blocked_train(train_at, pair[2])["ok"])
	var board := _board()
	assert_true(SliceSave.write_train(board[0], board[1], train_at))
	var slice := {"version": SliceSave.VERSION, "kind": SliceSave.KIND, "step": "train", "run": "test", "train_sha": "", "seg": 0, "applied": [], "contract": {}, "receipt": {}, "passed": false, "result_reason": ""}
	assert_true(SliceSave.write(slice, train_at))
	var field := {"version": FieldSave.VERSION, "kind": FieldSave.KIND, "phase": "field", "seed": 4, "receipt_id": "test", "clock": {"elapsed": 12.5, "speed": 1.0}, "coal": {"delivered": 0.0, "spent": 0.0}}
	assert_true(FieldSave.write(field, train_at))
	SliceSave.clear(train_at)
	FieldSave.clear(train_at)
	assert_eq(FileAccess.get_file_as_bytes(train_at + ".primary.broken"), pair[0])
	assert_eq(FileAccess.get_file_as_bytes(train_at + ".bak.broken"), pair[1])
