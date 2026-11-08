extends "res://addons/gut/test.gd"
## The first slice failure of a non-campaign torn pair belongs to the separate High 2 change.

const FieldSave = preload("res://game/sim/field_save.gd")
const SliceSave = preload("res://game/sim/slice_save.gd")
const SliceFlow = preload("res://game/slice_flow.gd")
const TrainSave = preload("res://game/politics/save_slot.gd")
const TrainDom = preload("res://game/train/train_dom.gd")
const RouteState = preload("res://game/train/route_state.gd")

var folder: String = "user://test_save_write_combos_%d" % OS.get_process_id()
var train_at: String = folder + "/train.json"
var slice_at: String = folder + "/slice.json"
var field_at: String = folder + "/field.json"
var tables: Dictionary = {}
var board: Dictionary = {}
var old_field_fail: String
var old_slice_fail: String
var old_previous_parses: int
var old_train_parses: int
var old_field_reads: int
var old_int_texts: int


func before_each() -> void:
	old_field_fail = FieldSave._test_fail_step
	old_slice_fail = SliceSave._test_fail_step
	old_previous_parses = FieldSave._test_previous_parses
	old_train_parses = SliceSave._test_train_parses
	old_field_reads = FieldSave._test_reads
	old_int_texts = FieldSave._test_int_texts
	assert_eq(DirAccess.make_dir_recursive_absolute(folder), OK, "create the test folder")
	_clear_files()
	var start: Array = SliceFlow.start_board()
	board = (start[0] as Dictionary).duplicate(true)
	tables = start[1]
	if board.get("dom") == null:
		board["dom"] = TrainDom.start()
	TrainDom.ensure(board)
	TrainSave.fill_defaults(board)
	FieldSave._test_fail_step = ""
	SliceSave._test_fail_step = ""
	FieldSave._test_previous_parses = 0
	SliceSave._test_train_parses = 0


func after_each() -> void:
	_clear_files()
	assert_eq(DirAccess.remove_absolute(folder), OK, "remove the test folder")
	FieldSave._test_fail_step = old_field_fail
	SliceSave._test_fail_step = old_slice_fail
	FieldSave._test_previous_parses = old_previous_parses
	SliceSave._test_train_parses = old_train_parses
	FieldSave._test_reads = old_field_reads
	FieldSave._test_int_texts = old_int_texts


func _remove_tree(at: String) -> void:
	if FileAccess.file_exists(at):
		assert_eq(DirAccess.remove_absolute(at), OK, "remove " + at)
	elif DirAccess.dir_exists_absolute(at):
		var dir := DirAccess.open(at)
		assert_not_null(dir, "open directory " + at)
		if dir == null:
			return
		dir.list_dir_begin()
		var entries: Array[String] = []
		var name := dir.get_next()
		while name != "":
			if name != "." and name != "..":
				entries.append(name)
			name = dir.get_next()
		dir.list_dir_end()
		for entry: String in entries:
			_remove_tree(at + "/" + entry)
		assert_eq(DirAccess.remove_absolute(at), OK, "remove directory " + at)


func _clear_files() -> void:
	for at: String in [train_at, slice_at, field_at]:
		FieldSave.forget_good(at)
	var dir := DirAccess.open(folder)
	if dir == null:
		return
	dir.list_dir_begin()
	var entries: Array[String] = []
	var name := dir.get_next()
	while name != "":
		if name != "." and name != "..":
			entries.append(name)
		name = dir.get_next()
	dir.list_dir_end()
	for entry: String in entries:
		_remove_tree(folder + "/" + entry)


func _put(at: String, text: String) -> void:
	var f := FileAccess.open(at, FileAccess.WRITE)
	assert_not_null(f, "open " + at)
	if f != null:
		f.store_string(text)
		f.close()


func _bytes(at: String) -> Variant:
	return FileAccess.get_file_as_bytes(at) if FileAccess.file_exists(at) else null


func _snapshot(at: String) -> Dictionary:
	var out: Dictionary = {}
	for suffix: String in ["", ".bak", ".broken", ".tmp", ".primary.broken", ".primary.broken.2", ".bak.broken", ".bak.broken.2"]:
		out[suffix] = _bytes(at + suffix)
	return out


func _train(gen: int) -> Dictionary:
	var g: Dictionary = board.duplicate(true)
	g["combo_generation"] = gen
	return g


func _train_text(g: Dictionary) -> String:
	return SliceSave._text(TrainSave.slot_board(g))


func _slice(gen: int) -> Dictionary:
	return {"version": SliceSave.VERSION, "kind": SliceSave.KIND, "step": "train", "run": "combo_%d" % gen,
		"train_sha": "", "seg": 0, "applied": [], "contract": {}, "receipt": {}, "passed": false, "result_reason": ""}


func _field(gen: int) -> Dictionary:
	return {"version": FieldSave.VERSION, "kind": FieldSave.KIND, "phase": "field", "seed": 4, "receipt_id": "combo_%d" % gen,
		"clock": {"elapsed": float(gen), "speed": 1.0}, "coal": {"delivered": 0.0, "spent": 0.0}}


func _newer(text: String) -> String:
	var json: Dictionary = JSON.parse_string(text)
	json["version"] = {"$type": "int", "value": str(TrainSave.SAVE_VERSION + 1)}
	return JSON.stringify(json, "", false, true)


func _warning(step: String, from_index: int = 0) -> bool:
	var errors := get_errors()
	for i: int in range(from_index, errors.size()):
		var e: Variant = errors[i]
		if e.is_push_warning() and e.contains_text(step):
			return true
	return false


func _block(at: String) -> void:
	DirAccess.make_dir_recursive_absolute(at)
	_put(at + "/keep.txt", "folder " + at)


func _markers(at: String) -> void:
	_put(at + ".broken", "older broken marker")
	_put(at + ".primary.broken", "preserved primary marker")
	_put(at + ".bak.broken", "preserved backup marker")


func _write_kind(kind: String, gen: int) -> bool:
	return SliceSave.write_train(_train(gen), tables, train_at) if kind == "train" else SliceSave.write(_slice(gen), slice_at)


func _text_kind(kind: String, gen: int) -> String:
	return _train_text(_train(gen)) if kind == "train" else SliceSave._text(_slice(gen))


func test_1_reject_new_train_shape_campaign_and_return_record() -> void:
	var good := _train(1)
	var primary := _train_text(good)
	var backup := _train_text(_train(2))
	assert_eq(String(SliceSave._train_candidate(primary, tables)["status"]), "accepted")
	var bad_shape := _train(3)
	bad_shape["seed"] = ""
	var bad_campaign := RouteState.start(_train(4), "combo_campaign", "123")
	bad_campaign["phase"] = "travel"
	bad_campaign["campaign"]["cursor"] = -1
	var bad_return := _train(5)
	bad_return["fieldReturns"] = {"applied": {}, "records": [{"receiptId": 7, "seg": 0}]}
	assert_false(bool(TrainSave.read_save(TrainSave.slot_board(bad_shape), tables)["ok"]))
	assert_ne(RouteState.problem(bad_campaign, tables), "")
	assert_true(bool(TrainSave.read_save(TrainSave.slot_board(bad_return), tables)["ok"]))
	assert_false(SliceSave._returns_whole(bad_return))
	for bad: Dictionary in [bad_shape, bad_campaign, bad_return]:
		assert_eq(String(SliceSave._train_candidate(_train_text(bad), tables)["status"]), "unacceptable")
		_clear_files()
		_put(train_at, primary)
		_put(train_at + ".bak", backup)
		_markers(train_at)
		var before := _snapshot(train_at)
		var error_index := get_errors().size()
		SliceSave._test_fail_step = "install"
		assert_false(SliceSave.write_train(bad, tables, train_at))
		assert_eq(SliceSave._test_fail_step, "")
		assert_false(_warning("install", error_index), "rejection occurs before installation")
		assert_eq(_snapshot(train_at), before)


func test_1_reject_new_train_text_refused_by_codec() -> void:
	var text := _train_text(_train(1))
	var raw: Dictionary = JSON.parse_string(text)
	assert_true(FieldSave.decode_checked(raw) is Dictionary)
	raw["bad_codec"] = {"$type": "int", "value": "007"}
	assert_null(FieldSave.decode_checked(raw))
	var invalid := JSON.stringify(raw, "", false, true)
	_put(train_at, text)
	_put(train_at + ".bak", _train_text(_train(2)))
	_markers(train_at)
	var before := _snapshot(train_at)
	var judge := func(value: String) -> String: return String(SliceSave._train_candidate(value, tables)["status"])
	assert_false(FieldSave.replace_file(train_at, invalid, judge, "", ""))
	assert_eq(_snapshot(train_at), before)


func test_1_reject_new_slice_and_field_and_consume_injection() -> void:
	_put(slice_at, SliceSave._text(_slice(1)))
	_put(slice_at + ".bak", SliceSave._text(_slice(2)))
	_markers(slice_at)
	var before_slice := _snapshot(slice_at)
	var invalid_slice := _slice(3)
	invalid_slice.erase("step")
	assert_false(SliceSave._shape(invalid_slice))
	var slice_errors := get_errors().size()
	SliceSave._test_fail_step = "install"
	assert_false(SliceSave.write(invalid_slice, slice_at))
	assert_eq(SliceSave._test_fail_step, "")
	assert_false(_warning("install", slice_errors))
	assert_eq(_snapshot(slice_at), before_slice)
	_put(field_at, FieldSave.to_json(_field(1)))
	_put(field_at + ".bak", FieldSave.to_json(_field(2)))
	_markers(field_at)
	var before_field := _snapshot(field_at)
	var invalid_field := _field(3)
	invalid_field.erase("clock")
	assert_true(FieldSave.from_json(FieldSave.to_json(invalid_field)).is_empty())
	var field_errors := get_errors().size()
	FieldSave._test_fail_step = "install"
	assert_false(FieldSave.write(invalid_field, field_at))
	assert_eq(FieldSave._test_fail_step, "")
	assert_false(_warning("install", field_errors))
	assert_eq(_snapshot(field_at), before_field)


func test_1_open_failure_consumes_field_and_slice_injections() -> void:
	_put(field_at, FieldSave.to_json(_field(1)))
	_put(slice_at, SliceSave._text(_slice(1)))
	_put(field_at + ".bak", FieldSave.to_json(_field(2)))
	_put(slice_at + ".bak", SliceSave._text(_slice(2)))
	_markers(field_at)
	_markers(slice_at)
	_block(field_at + ".tmp")
	_block(slice_at + ".tmp")
	FieldSave._test_fail_step = "install"
	SliceSave._test_fail_step = "install"
	var field_errors := get_errors().size()
	assert_false(FieldSave.write(_field(3), field_at))
	assert_true(_warning("open_tmp: " + field_at + ".tmp", field_errors), "a folder blocking .tmp is named, not silent")
	var slice_errors := get_errors().size()
	assert_false(SliceSave.write(_slice(3), slice_at))
	assert_true(_warning("open_tmp: " + slice_at + ".tmp", slice_errors), "a folder blocking .tmp is named, not silent")
	assert_false(_warning("install", field_errors), "nothing got as far as installing")
	assert_eq(FieldSave._test_fail_step, "")
	assert_eq(SliceSave._test_fail_step, "")
	assert_eq(_bytes(field_at), FieldSave.to_json(_field(1)).to_utf8_buffer())
	assert_eq(_bytes(field_at + ".bak"), FieldSave.to_json(_field(2)).to_utf8_buffer())
	assert_eq(_bytes(slice_at), SliceSave._text(_slice(1)).to_utf8_buffer())
	assert_eq(_bytes(slice_at + ".bak"), SliceSave._text(_slice(2)).to_utf8_buffer())
	assert_eq(FileAccess.get_file_as_string(field_at + ".tmp/keep.txt"), "folder " + field_at + ".tmp")
	assert_eq(FileAccess.get_file_as_string(slice_at + ".tmp/keep.txt"), "folder " + slice_at + ".tmp")


func test_2_only_backup_success_and_install_failure() -> void:
	var accepted := _train_text(_train(1))
	for backup: String in [accepted, _newer(_train_text(_train(2))), "{bad backup"]:
		for fail: bool in [false, true]:
			_clear_files()
			_put(train_at + ".bak", backup)
			_markers(train_at)
			var error_index := get_errors().size()
			SliceSave._test_fail_step = "install" if fail else ""
			assert_eq(SliceSave.write_train(_train(3), tables, train_at), not fail)
			assert_eq(SliceSave._test_fail_step, "")
			assert_eq(_bytes(train_at), (backup if fail else _train_text(_train(3))).to_utf8_buffer())
			assert_eq(_bytes(train_at + ".bak"), null if fail else backup.to_utf8_buffer())
			assert_eq(FileAccess.get_file_as_string(train_at + ".broken"), "older broken marker")
			assert_eq(FileAccess.get_file_as_string(train_at + ".primary.broken"), "preserved primary marker")
			assert_eq(FileAccess.get_file_as_string(train_at + ".bak.broken"), "preserved backup marker")
			assert_false(FileAccess.file_exists(train_at + ".tmp"))
			if fail:
				assert_true(_warning("install", error_index))


func test_3_newer_backup_survives_each_primary_status() -> void:
	var newer_backup := _newer(_train_text(_train(2)))
	for status: String in ["absent", "accepted", "unacceptable", "newer"]:
		_clear_files()
		var primary := ""
		if status == "accepted":
			primary = _train_text(_train(1))
		elif status == "unacceptable":
			primary = "{bad primary"
		elif status == "newer":
			primary = _newer(_train_text(_train(1)))
		if status != "absent":
			_put(train_at, primary)
		_put(train_at + ".bak", newer_backup)
		_markers(train_at)
		assert_true(SliceSave.write_train(_train(3), tables, train_at), status)
		assert_eq(_bytes(train_at), _train_text(_train(3)).to_utf8_buffer())
		assert_false(FileAccess.file_exists(train_at + ".tmp"))
		assert_eq(FileAccess.get_file_as_string(train_at + ".primary.broken"), "preserved primary marker")
		assert_eq(FileAccess.get_file_as_string(train_at + ".bak.broken"), "preserved backup marker")
		if status == "accepted":
			assert_eq(_bytes(train_at + ".bak"), primary.to_utf8_buffer())
			assert_eq(_bytes(train_at + ".bak.broken.2"), newer_backup.to_utf8_buffer())
		else:
			assert_eq(_bytes(train_at + ".bak"), newer_backup.to_utf8_buffer())
			assert_null(_bytes(train_at + ".bak.broken.2"))
		if status == "newer":
			assert_eq(_bytes(train_at + ".primary.broken.2"), primary.to_utf8_buffer())
		else:
			assert_null(_bytes(train_at + ".primary.broken.2"))
		assert_eq(FileAccess.get_file_as_string(train_at + ".broken"), primary if status == "unacceptable" else "older broken marker")


func test_4_newer_version_precedes_codec_in_three_encodings() -> void:
	var original: Dictionary = JSON.parse_string(_train_text(_train(1)))
	for form: String in ["number", "tag", "pairs"]:
		for bad_codec: bool in [false, true]:
			var raw: Dictionary = original.duplicate(true)
			var version: Variant = float(TrainSave.SAVE_VERSION + 1) if form == "number" else {"$type": "int", "value": str(TrainSave.SAVE_VERSION + 1)}
			raw["version"] = version
			if bad_codec:
				raw["bad_codec"] = {"$type": "int", "value": "007"}
			if form == "pairs":
				var pairs: Array = []
				for key: String in raw:
					pairs.append([key, raw[key]])
				raw = {"$type": "Dictionary", "value": pairs}
			if bad_codec:
				assert_null(FieldSave.decode_checked(raw), form)
			var text := JSON.stringify(raw, "", false, true)
			assert_eq(String(SliceSave._train_candidate(text, tables)["status"]), "newer", form)
			_put(train_at, text)
			assert_eq(String(SliceSave._train_read(train_at, tables)["status"]), "newer", form)


func test_4_accepted_primary_backup_only_changes_result_for_newer_version() -> void:
	var primary := _train_text(_train(1))
	var invalid: Dictionary = JSON.parse_string(_train_text(_train(2)))
	invalid["bad_codec"] = {"$type": "int", "value": "007"}
	assert_null(FieldSave.decode_checked(invalid))
	_put(train_at, primary)
	_put(train_at + ".bak", JSON.stringify(invalid, "", false, true))
	SliceSave._test_train_parses = 0
	var result := SliceSave._train_read(train_at, tables)
	assert_eq(String(result["status"]), "accepted")
	assert_eq(String(result["sha"]), primary.sha256_text())
	assert_eq(SliceSave._test_train_parses, 2)
	invalid["version"] = {"$type": "int", "value": str(TrainSave.SAVE_VERSION + 1)}
	_put(train_at + ".bak", JSON.stringify(invalid, "", false, true))
	SliceSave._test_train_parses = 0
	assert_eq(String(SliceSave._train_read(train_at, tables)["status"]), "newer")
	assert_eq(SliceSave._test_train_parses, 2)


func test_5_nonempty_directory_in_each_slot() -> void:
	for suffix: String in ["", ".tmp", ".bak", ".broken", ".primary.broken"]:
		_clear_files()
		var before := _train_text(_train(1))
		if suffix == ".broken":
			before = "{broken primary"
		elif suffix == ".primary.broken":
			before = _newer(_train_text(_train(1)))
		if suffix != "":
			_put(train_at, before)
		var backup := _train_text(_train(2))
		if suffix != ".bak":
			_put(train_at + ".bak", backup)
		if suffix != ".broken":
			_put(train_at + ".broken", "older broken marker")
		if suffix != ".primary.broken":
			_put(train_at + ".primary.broken", "older preserved primary")
		_put(train_at + ".bak.broken", "older preserved backup")
		var dir := train_at + suffix
		_block(dir)
		if suffix == ".tmp":
			SliceSave._test_fail_step = "install"
		var ok := SliceSave.write_train(_train(3), tables, train_at)
		assert_eq(ok, suffix == ".primary.broken", suffix)
		assert_eq(FileAccess.get_file_as_string(dir + "/keep.txt"), "folder " + dir)
		assert_eq(SliceSave._test_fail_step, "")
		assert_eq(FileAccess.get_file_as_string(train_at + ".bak.broken"), "older preserved backup")
		if suffix != ".bak":
			assert_eq(_bytes(train_at + ".bak"), backup.to_utf8_buffer())
		if suffix != ".broken":
			assert_eq(FileAccess.get_file_as_string(train_at + ".broken"), "older broken marker")
		if suffix != ".primary.broken":
			assert_eq(FileAccess.get_file_as_string(train_at + ".primary.broken"), "older preserved primary")
		if suffix == ".primary.broken":
			assert_eq(_bytes(train_at), _train_text(_train(3)).to_utf8_buffer())
			assert_eq(_bytes(train_at + ".primary.broken.2"), before.to_utf8_buffer())
			assert_false(FileAccess.file_exists(train_at + ".tmp"))
		else:
			assert_eq(_bytes(train_at), before.to_utf8_buffer() if suffix != "" else null)
			if suffix != ".tmp":
				assert_false(FileAccess.file_exists(train_at + ".tmp"))


func _staged_files(at: String, old_a: String, old_b: String, new_text: String, stage: String) -> void:
	if stage == "a":
		_put(at, old_a)
		_put(at + ".bak", old_b)
		_put(at + ".tmp", new_text)
	elif stage == "b":
		_put(at, old_a)
		_put(at + ".tmp", new_text)
	elif stage == "c":
		_put(at + ".bak", old_a)
		_put(at + ".tmp", new_text)
	else:
		_put(at, new_text)
		_put(at + ".bak", old_a)
	_markers(at)


func test_6_interrupted_disk_states_are_read_and_next_write_recovers() -> void:
	for stage: String in ["a", "b", "c", "d"]:
		_clear_files()
		_staged_files(train_at, _train_text(_train(1)), _train_text(_train(2)), _train_text(_train(3)), stage)
		_staged_files(slice_at, SliceSave._text(_slice(1)), SliceSave._text(_slice(2)), SliceSave._text(_slice(3)), stage)
		_staged_files(field_at, FieldSave.to_json(_field(1)), FieldSave.to_json(_field(2)), FieldSave.to_json(_field(3)), stage)
		if stage == "d":
			for at: String in [train_at, slice_at, field_at]:
				assert_null(_bytes(at + ".tmp"), stage)
		else:
			assert_eq(_bytes(train_at + ".tmp"), _train_text(_train(3)).to_utf8_buffer())
			assert_eq(_bytes(slice_at + ".tmp"), SliceSave._text(_slice(3)).to_utf8_buffer())
			assert_eq(_bytes(field_at + ".tmp"), FieldSave.to_json(_field(3)).to_utf8_buffer())
		var expected := 3 if stage == "d" else 1
		var read := SliceSave._train_read(train_at, tables)
		assert_eq(String(read["status"]), "accepted", stage)
		assert_eq(int(read["g"]["combo_generation"]), expected, stage)
		assert_eq(String(read["sha"]), _train_text(_train(expected)).sha256_text(), stage)
		assert_ne(String(SliceSave.boot_choice(slice_at, train_at, tables, field_at)["kind"]), "blocked", stage)
		assert_eq(String(SliceSave.read(slice_at).get("run", "")), "combo_%d" % expected, stage)
		assert_eq(String(FieldSave.read(field_at).get("receipt_id", "")), "combo_%d" % expected, stage)
		assert_true(SliceSave.write_train(_train(4), tables, train_at), stage)
		assert_true(SliceSave.write(_slice(4), slice_at), stage)
		assert_true(FieldSave.write(_field(4), field_at), stage)
		assert_eq(_bytes(train_at), _train_text(_train(4)).to_utf8_buffer())
		assert_eq(_bytes(slice_at), SliceSave._text(_slice(4)).to_utf8_buffer())
		assert_eq(_bytes(field_at), FieldSave.to_json(_field(4)).to_utf8_buffer())
		assert_eq(_bytes(train_at + ".bak"), _train_text(_train(expected)).to_utf8_buffer())
		assert_eq(_bytes(slice_at + ".bak"), SliceSave._text(_slice(expected)).to_utf8_buffer())
		assert_eq(_bytes(field_at + ".bak"), FieldSave.to_json(_field(expected)).to_utf8_buffer())
		for at: String in [train_at, slice_at, field_at]:
			assert_false(FileAccess.file_exists(at + ".tmp"), stage)
			assert_eq(FileAccess.get_file_as_string(at + ".broken"), "older broken marker")
			assert_eq(FileAccess.get_file_as_string(at + ".primary.broken"), "preserved primary marker")
			assert_eq(FileAccess.get_file_as_string(at + ".bak.broken"), "preserved backup marker")


func test_7_failure_stages_reachable_disk_states_for_train_and_slice() -> void:
	for kind: String in ["train", "slice"]:
		var at := train_at if kind == "train" else slice_at
		var a := _text_kind(kind, 1)
		var b := _text_kind(kind, 2)
		var x := "{bad primary"
		var fresh := _text_kind(kind, 3)
		for step: String in ["remove_dest", "move_primary", "install", "restore", "remove_tmp"]:
			for state: String in ["a_b", "x_b", "x_none", "none_b"]:
				# With no primary there is no rotation; with no backup there is no restore.
				if (state == "none_b" and step in ["remove_dest", "move_primary"]) or (state == "x_none" and step == "restore"):
					continue
				_clear_files()
				if state == "a_b":
					_put(at, a)
				elif state in ["x_b", "x_none"]:
					_put(at, x)
				if state != "x_none":
					_put(at + ".bak", b)
				_markers(at)
				var error_index := get_errors().size()
				SliceSave._test_fail_step = step
				assert_false(_write_kind(kind, 3), "%s %s %s" % [kind, step, state])
				assert_eq(SliceSave._test_fail_step, "")
				assert_true(_warning(step, error_index), "%s %s %s" % [kind, step, state])
				var primary: Variant = null
				var backup: Variant = null
				var broken: Variant = "older broken marker".to_utf8_buffer()
				if step == "remove_dest":
					primary = (a if state == "a_b" else x).to_utf8_buffer()
					backup = b.to_utf8_buffer() if state != "x_none" else null
				elif step == "move_primary":
					primary = (a if state == "a_b" else x).to_utf8_buffer()
					backup = b.to_utf8_buffer() if state == "x_b" else null
					if state != "a_b":
						broken = null
				elif step == "restore":
					backup = (a if state == "a_b" else b).to_utf8_buffer()
					if state == "x_b":
						broken = x.to_utf8_buffer()
				else:
					if state == "a_b":
						primary = a.to_utf8_buffer()
					elif state in ["x_b", "none_b"]:
						primary = b.to_utf8_buffer()
					if state in ["x_b", "x_none"]:
						broken = x.to_utf8_buffer()
				assert_eq(_bytes(at), primary, "%s %s %s primary" % [kind, step, state])
				assert_eq(_bytes(at + ".bak"), backup, "%s %s %s backup" % [kind, step, state])
				assert_eq(_bytes(at + ".broken"), broken, "%s %s %s broken" % [kind, step, state])
				assert_eq(_bytes(at + ".tmp"), fresh.to_utf8_buffer() if step == "remove_tmp" else null)
				assert_eq(FileAccess.get_file_as_string(at + ".primary.broken"), "preserved primary marker")
				assert_eq(FileAccess.get_file_as_string(at + ".bak.broken"), "preserved backup marker")
				assert_null(_bytes(at + ".primary.broken.2"))
				assert_null(_bytes(at + ".bak.broken.2"))


func test_7_unreachable_injections_show_why_failure_cannot_be_forced() -> void:
	for kind: String in ["train", "slice"]:
		var at := train_at if kind == "train" else slice_at
		var b := _text_kind(kind, 2)
		for step: String in ["remove_dest", "move_primary"]:
			_clear_files()
			_put(at + ".bak", b)
			_markers(at)
			var error_index := get_errors().size()
			SliceSave._test_fail_step = step
			assert_true(_write_kind(kind, 3), "%s %s has no primary to rotate" % [kind, step])
			assert_eq(SliceSave._test_fail_step, "")
			assert_false(_warning(step, error_index))
			assert_eq(_bytes(at), _text_kind(kind, 3).to_utf8_buffer())
			assert_eq(_bytes(at + ".bak"), b.to_utf8_buffer())
			assert_false(FileAccess.file_exists(at + ".tmp"))
		_clear_files()
		_put(at, "{bad primary")
		_markers(at)
		var error_index := get_errors().size()
		SliceSave._test_fail_step = "restore"
		assert_false(_write_kind(kind, 3))
		assert_true(_warning("install", error_index))
		assert_false(_warning("restore", error_index), "no backup exists to restore")
		assert_null(_bytes(at))
		assert_null(_bytes(at + ".bak"))
		assert_eq(FileAccess.get_file_as_string(at + ".broken"), "{bad primary")
		assert_false(FileAccess.file_exists(at + ".tmp"))


## 6 Pro 51d24129 Medium: every failure stage with a newer train generation in the slot. Expected disk per
## stage, then the contract on top: the last accepted generation stays at primary or .bak byte for byte,
## each newer generation stays at its place or a numbered preserved name, the old markers are untouched.
func test_7_failure_stages_with_newer_train_generations() -> void:
	var accepted_1 := _train_text(_train(1))
	var accepted_2 := _train_text(_train(2))
	var newer_1 := _newer(accepted_1)
	var newer_2 := _newer(accepted_2)
	var fresh := _train_text(_train(3))
	# state -> [primary, backup, accepted generation or "", newer generations]
	var states: Dictionary = {
		"accepted_newer": [accepted_1, newer_2, accepted_1, [newer_2]],
		"newer_accepted": [newer_1, accepted_2, accepted_2, [newer_1]],
		"newer_newer": [newer_1, newer_2, "", [newer_1, newer_2]],
	}
	# state -> step -> [write result, primary, .bak, .primary.broken.2, .bak.broken.2]; null = no file.
	# An accepted primary rotates into .bak (the newer .bak goes to .bak.broken.2 first); a newer primary
	# goes to .primary.broken.2 and .bak stays, so remove_dest cannot be forced there and the write lands.
	var expect: Dictionary = {
		"accepted_newer": {
			"remove_dest": [false, accepted_1, newer_2, null, null],
			"move_primary": [false, accepted_1, null, null, newer_2],
			"install": [false, accepted_1, null, null, newer_2],
			"restore": [false, null, accepted_1, null, newer_2],
			"remove_tmp": [false, accepted_1, null, null, newer_2],
		},
		"newer_accepted": {
			"remove_dest": [true, fresh, accepted_2, newer_1, null],
			"move_primary": [false, newer_1, accepted_2, null, null],
			"install": [false, accepted_2, null, newer_1, null],
			"restore": [false, null, accepted_2, newer_1, null],
			"remove_tmp": [false, accepted_2, null, newer_1, null],
		},
		"newer_newer": {
			"remove_dest": [true, fresh, newer_2, newer_1, null],
			"move_primary": [false, newer_1, newer_2, null, null],
			"install": [false, newer_2, null, newer_1, null],
			"restore": [false, null, newer_2, newer_1, null],
			"remove_tmp": [false, newer_2, null, newer_1, null],
		},
	}
	for state: String in states:
		var row: Array = states[state]
		for step: String in ["remove_dest", "move_primary", "install", "restore", "remove_tmp"]:
			var label := "%s %s" % [state, step]
			var want: Array = expect[state][step]
			_clear_files()
			_put(train_at, row[0])
			_put(train_at + ".bak", row[1])
			_markers(train_at)
			for at: String in [train_at, train_at + ".bak"]:
				var text: String = row[0] if at == train_at else row[1]
				var status := "newer" if text in (row[3] as Array) else "accepted"
				assert_eq(String(SliceSave._train_candidate(text, tables)["status"]), status, label + " fixture " + at)
			var error_index := get_errors().size()
			SliceSave._test_fail_step = step
			assert_eq(SliceSave.write_train(_train(3), tables, train_at), want[0], label)
			assert_eq(SliceSave._test_fail_step, "", label + " injection consumed")
			assert_eq(_warning(step, error_index), not bool(want[0]), label + " warning names the stage")
			var places: Array = ["", ".bak", ".primary.broken.2", ".bak.broken.2"]
			for i: int in places.size():
				var have: Variant = _bytes(train_at + places[i])
				var expected: Variant = null if want[i + 1] == null else (want[i + 1] as String).to_utf8_buffer()
				assert_eq(have, expected, "%s %s" % [label, places[i] if places[i] != "" else "primary"])
			assert_eq(_bytes(train_at + ".tmp"), fresh.to_utf8_buffer() if step == "remove_tmp" else null, label + " tmp")
			assert_eq(FileAccess.get_file_as_string(train_at + ".broken"), "older broken marker", label)
			assert_eq(FileAccess.get_file_as_string(train_at + ".primary.broken"), "preserved primary marker", label)
			assert_eq(FileAccess.get_file_as_string(train_at + ".bak.broken"), "preserved backup marker", label)
			# The contract itself, apart from the layout above.
			if String(row[2]) != "" and not bool(want[0]):
				var kept := [_bytes(train_at), _bytes(train_at + ".bak")]
				assert_true((row[2] as String).to_utf8_buffer() in kept, label + " the last accepted generation stays at primary or .bak")
			var everywhere := []
			for place: String in places:
				everywhere.append(_bytes(train_at + place))
			for newer: String in row[3]:
				assert_true(newer.to_utf8_buffer() in everywhere, label + " a newer generation is never deleted")


func test_8_scope_mismatch_and_same_length_change_force_previous_parse() -> void:
	assert_true(FieldSave.write(_field(1), slice_at))
	assert_eq(FieldSave._known_scope.get(slice_at), "field:%d" % FieldSave.VERSION)
	FieldSave._test_previous_parses = 0
	assert_true(SliceSave.write(_slice(1), slice_at))
	assert_eq(FieldSave._test_previous_parses, 1)
	assert_eq(FieldSave._known_scope.get(slice_at), "slice:%d" % SliceSave.VERSION)
	assert_eq(_bytes(slice_at + ".broken"), FieldSave.to_json(_field(1)).to_utf8_buffer())
	var before := FileAccess.get_file_as_string(slice_at)
	var changed := SliceSave._text(_slice(2))
	assert_eq(before.to_utf8_buffer().size(), changed.to_utf8_buffer().size())
	assert_ne(before, changed)
	_put(slice_at, changed)
	assert_true(SliceSave.write(_slice(3), slice_at))
	assert_eq(FieldSave._test_previous_parses, 2)
	assert_eq(_bytes(slice_at + ".bak"), changed.to_utf8_buffer())
	assert_true(SliceSave.write(_slice(4), slice_at))
	assert_eq(FieldSave._test_previous_parses, 2, "the matching primary uses the scoped cache")


func test_8_backup_read_never_remembers_bad_primary() -> void:
	_put(slice_at, "{bad slice")
	_put(slice_at + ".bak", SliceSave._text(_slice(1)))
	_put(field_at, "{bad field")
	_put(field_at + ".bak", FieldSave.to_json(_field(1)))
	assert_eq(SliceSave.read(slice_at), _slice(1))
	assert_eq(FieldSave.read(field_at), _field(1))
	for at: String in [slice_at, field_at]:
		assert_false(FieldSave._known_good.has(at))
		assert_false(FieldSave._known_scope.has(at))
	FieldSave._test_previous_parses = 0
	assert_true(SliceSave.write(_slice(2), slice_at))
	assert_true(FieldSave.write(_field(2), field_at))
	assert_eq(FieldSave._test_previous_parses, 2)
	assert_eq(FileAccess.get_file_as_string(slice_at + ".broken"), "{bad slice")
	assert_eq(FileAccess.get_file_as_string(field_at + ".broken"), "{bad field")


func test_8_clear_preserve_and_failed_write_cache_lifetimes() -> void:
	assert_true(FieldSave.write(_field(1), field_at))
	assert_true(SliceSave.write(_slice(1), slice_at))
	var original_good := FieldSave._known_good.duplicate(true)
	var original_scope := FieldSave._known_scope.duplicate(true)
	FieldSave._test_previous_parses = 0
	FieldSave._test_fail_step = "install"
	assert_false(FieldSave.write(_field(2), field_at))
	assert_eq(FieldSave._test_fail_step, "")
	assert_eq(FieldSave._known_good, original_good)
	assert_eq(FieldSave._known_scope, original_scope)
	SliceSave._test_fail_step = "install"
	assert_false(SliceSave.write(_slice(2), slice_at))
	assert_eq(FieldSave._known_good, original_good)
	assert_eq(FieldSave._known_scope, original_scope)
	assert_eq(FieldSave._test_previous_parses, 0)
	FieldSave.clear(field_at)
	SliceSave.clear(slice_at)
	for at: String in [field_at, slice_at]:
		assert_false(FieldSave._known_good.has(at))
		assert_false(FieldSave._known_scope.has(at))
	assert_true(SliceSave.write(_slice(3), slice_at))
	var preserved := FieldSave.preserve_move(slice_at, slice_at + ".primary.broken", "test")
	assert_eq(preserved, slice_at + ".primary.broken")
	assert_false(FieldSave._known_good.has(slice_at))
	assert_false(FieldSave._known_scope.has(slice_at))
	assert_eq(_bytes(preserved), SliceSave._text(_slice(3)).to_utf8_buffer())


func test_8_train_never_caches_and_new_validation_does_not_count_previous() -> void:
	FieldSave._test_previous_parses = 0
	assert_true(SliceSave.write_train(_train(1), tables, train_at))
	assert_eq(FieldSave._test_previous_parses, 0)
	assert_false(FieldSave._known_good.has(train_at))
	assert_false(FieldSave._known_scope.has(train_at))
	assert_true(SliceSave.write_train(_train(2), tables, train_at))
	assert_eq(FieldSave._test_previous_parses, 1)
	assert_false(FieldSave._known_good.has(train_at))
	assert_false(FieldSave._known_scope.has(train_at))
