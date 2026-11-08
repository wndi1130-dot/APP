extends "res://addons/gut/test.gd"
## Save stage 3 (one write): the train and slice slots go down the way the field's does. These
## first tests pin what main gets wrong today — a train slot the reader refuses is promoted over a
## good backup, a failed replace leaves its .tmp behind, a newer slot moved aside as a backup holds
## every later start — beside what it already gets right (a slot that is not JSON goes to .broken,
## one the codec refuses is never promoted).

const SliceFlow = preload("res://game/slice_flow.gd")
const SliceSave = preload("res://game/sim/slice_save.gd")
const FieldSave = preload("res://game/sim/field_save.gd")
const TrainSave = preload("res://game/politics/save_slot.gd")

var folder: String = "user://test_save_write_one_%d" % OS.get_process_id()
var train_at: String = folder + "/train.json"
var slice_at: String = folder + "/slice.json"
var field_at: String = folder + "/field.json"


func before_each() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	_clear()


func after_each() -> void:
	_clear()


func _clear() -> void:
	for at: String in [train_at, slice_at, field_at]:
		SliceSave.clear(at)
		FieldSave.clear(at)
		for preserved: String in [at + ".primary.broken", at + ".bak.broken"]:
			if FileAccess.file_exists(preserved):
				DirAccess.remove_absolute(preserved)
		for blocker: String in [at + ".bak", at + ".broken"]:
			if DirAccess.dir_exists_absolute(blocker):
				DirAccess.remove_absolute(blocker + "/keep.txt")
				DirAccess.remove_absolute(blocker)


func _start() -> Array:
	var board := SliceFlow.start_board()
	board[0]["save_generation"] = 2
	return board


func _write_text(at: String, text: String) -> void:
	var file := FileAccess.open(at, FileAccess.WRITE)
	file.store_string(text)
	file.close()


## A directory with a file in it where a slot file would go: the rename onto it fails.
func _block(at: String) -> void:
	DirAccess.make_dir_recursive_absolute(at)
	_write_text(at + "/keep.txt", "x")


## A good train slot written by the game itself, moved aside as the backup; its bytes come back.
func _good_backup(g: Dictionary, t: Dictionary) -> PackedByteArray:
	var old: Dictionary = g.duplicate(true)
	old["save_generation"] = 1
	assert_true(SliceSave.write_train(old, t, train_at, {}), "precondition: the good board writes")
	var bytes := FileAccess.get_file_as_bytes(train_at)
	assert_eq(String(SliceSave._train_candidate(bytes.get_string_from_utf8(), t)["status"]), "accepted")
	assert_ne(bytes, SliceSave._text(TrainSave.slot_board(g)).to_utf8_buffer())
	assert_eq(DirAccess.rename_absolute(train_at, train_at + ".bak"), OK, "precondition: moved to .bak")
	return bytes


func _assert_new_train(g: Dictionary, t: Dictionary) -> void:
	var text := SliceSave._text(TrainSave.slot_board(g))
	assert_eq(FileAccess.get_file_as_bytes(train_at), text.to_utf8_buffer())
	assert_eq(String(SliceSave._train_candidate(FileAccess.get_file_as_string(train_at), t)["status"]), "accepted")
	assert_false(FileAccess.file_exists(train_at + ".tmp"))


func _slice_saved() -> Dictionary:
	return {"version": SliceSave.VERSION, "kind": SliceSave.KIND, "step": "train", "run": "r1", "train_sha": "",
		"seg": 0, "applied": [], "contract": {}, "receipt": {}, "passed": false, "result_reason": ""}


# --- fails on main today ---------------------------------------------------------------------

func test_train_slot_the_reader_refuses_does_not_replace_a_good_backup() -> void:
	var start := _start()
	var g: Dictionary = (start[0] as Dictionary).duplicate(true)
	var t: Dictionary = start[1]
	var good := _good_backup(g, t)
	# Valid JSON with a number seg, nothing the codec refuses — and still no board the reader takes.
	_write_text(train_at, "{\"seg\":0}")
	assert_eq(String(SliceSave._train_read(train_at, t)["status"]), "accepted", "precondition: the reader takes the backup")
	assert_true(SliceSave.write_train(g, t, train_at, {}))
	_assert_new_train(g, t)
	assert_eq(FileAccess.get_file_as_bytes(train_at + ".bak"), good, "the good backup is kept as it was")
	assert_eq(FileAccess.get_file_as_string(train_at + ".broken"), "{\"seg\":0}", "the refused slot is set aside as broken")
	assert_eq(String(SliceSave._train_read(train_at, t)["status"]), "accepted")


func test_train_slot_without_its_version_does_not_replace_a_good_backup() -> void:
	var start := _start()
	var g: Dictionary = (start[0] as Dictionary).duplicate(true)
	var t: Dictionary = start[1]
	var good := _good_backup(g, t)
	var text := good.get_string_from_utf8()
	var cut := text.replace("\"version\":{\"$type\":\"int\",\"value\":\"%d\"}," % int(TrainSave.slot_board(g)["version"]), "")
	assert_ne(cut, text, "precondition: the version key was in the written text")
	_write_text(train_at, cut)
	assert_true(SliceSave.write_train(g, t, train_at, {}))
	_assert_new_train(g, t)
	assert_eq(FileAccess.get_file_as_bytes(train_at + ".bak"), good, "the good backup is kept as it was")
	assert_eq(FileAccess.get_file_as_string(train_at + ".broken"), cut)


func test_train_newer_slot_set_aside_does_not_hold_the_next_start() -> void:
	var start := _start()
	var g: Dictionary = (start[0] as Dictionary).duplicate(true)
	var t: Dictionary = start[1]
	var old: Dictionary = g.duplicate(true)
	old["save_generation"] = 1
	assert_true(SliceSave.write_train(old, t, train_at, {}))
	var text := FileAccess.get_file_as_string(train_at)
	var mark := "\"version\":{\"$type\":\"int\",\"value\":\"%d\"}" % int(TrainSave.slot_board(g)["version"])
	var newer := text.replace(mark, "\"version\":{\"$type\":\"int\",\"value\":\"%d\"}" % (TrainSave.SAVE_VERSION + 1))
	assert_ne(newer, text, "precondition: the version was rewritten")
	_write_text(train_at, newer)
	assert_eq(String(SliceSave._train_read(train_at, t)["status"]), "newer", "precondition: a newer slot")
	# The player picked a new start from the menu: this build writes its own board over it.
	assert_true(SliceSave.write_train(g, t, train_at, {}))
	_assert_new_train(g, t)
	assert_eq(FileAccess.get_file_as_string(train_at + ".primary.broken"), newer)
	assert_false(FileAccess.file_exists(train_at + ".broken"))


func test_train_failed_replace_leaves_no_tmp() -> void:
	var start := _start()
	var g: Dictionary = (start[0] as Dictionary).duplicate(true)
	var t: Dictionary = start[1]
	var old: Dictionary = g.duplicate(true)
	old["save_generation"] = 1
	assert_true(SliceSave.write_train(old, t, train_at, {}))
	var before := FileAccess.get_file_as_bytes(train_at)
	_block(train_at + ".bak")
	assert_false(SliceSave.write_train(g, t, train_at, {}), "the backup place is blocked")
	assert_false(FileAccess.file_exists(train_at + ".tmp"), "no .tmp left behind")
	assert_eq(FileAccess.get_file_as_bytes(train_at), before, "the slot is untouched")


func test_slice_failed_replace_leaves_no_tmp() -> void:
	assert_true(SliceSave.write(_slice_saved(), slice_at))
	var before := FileAccess.get_file_as_bytes(slice_at)
	_block(slice_at + ".bak")
	var next := _slice_saved()
	next["run"] = "r2"
	assert_false(SliceSave.write(next, slice_at), "the backup place is blocked")
	assert_false(FileAccess.file_exists(slice_at + ".tmp"), "no .tmp left behind")
	assert_eq(FileAccess.get_file_as_bytes(slice_at), before, "the slot is untouched")


# --- already right on main (kept) ------------------------------------------------------------

func test_train_slot_that_is_not_json_goes_to_broken_and_keeps_the_backup() -> void:
	var start := _start()
	var g: Dictionary = (start[0] as Dictionary).duplicate(true)
	var t: Dictionary = start[1]
	var good := _good_backup(g, t)
	_write_text(train_at, "{")
	assert_true(SliceSave.write_train(g, t, train_at, {}))
	_assert_new_train(g, t)
	assert_eq(FileAccess.get_file_as_bytes(train_at + ".bak"), good)
	assert_eq(FileAccess.get_file_as_string(train_at + ".broken"), "{")


func test_train_slot_the_codec_refuses_goes_to_broken_and_keeps_the_backup() -> void:
	var start := _start()
	var g: Dictionary = (start[0] as Dictionary).duplicate(true)
	var t: Dictionary = start[1]
	var good := _good_backup(g, t)
	var refused := "{\"seg\":0,\"bad\":{\"$type\":\"int\",\"value\":\"007\"}}"
	_write_text(train_at, refused)
	assert_true(SliceSave.write_train(g, t, train_at, {}))
	_assert_new_train(g, t)
	assert_eq(FileAccess.get_file_as_bytes(train_at + ".bak"), good)
	assert_eq(FileAccess.get_file_as_string(train_at + ".broken"), refused)


func test_train_single_noncanonical_integer_is_quarantined() -> void:
	var start := _start()
	var g: Dictionary = (start[0] as Dictionary).duplicate(true)
	var t: Dictionary = start[1]
	var good := _good_backup(g, t)
	var text := good.get_string_from_utf8()
	var marker := '"$type":"int","value":"'
	var value_at := text.find(marker) + marker.length()
	assert_true(value_at >= marker.length(), "precondition: an integer tag exists")
	if value_at < marker.length():
		return
	var end_at := text.find('"', value_at)
	assert_true(end_at > value_at, "precondition: the integer tag has a value")
	if end_at <= value_at:
		return
	var refused := text.substr(0, value_at) + "007" + text.substr(end_at)
	assert_ne(refused, text)
	var raw_good: Variant = JSON.parse_string(text)
	var raw_refused: Variant = JSON.parse_string(refused)
	assert_true(FieldSave.decode_checked(raw_good) is Dictionary)
	assert_false(FieldSave.decode_checked(raw_refused) is Dictionary)
	assert_eq(String(SliceSave._train_read(train_at, t)["status"]), "accepted")
	_write_text(train_at, refused)
	assert_true(SliceSave.write_train(g, t, train_at, {}))
	_assert_new_train(g, t)
	assert_eq(FileAccess.get_file_as_bytes(train_at + ".bak"), good)
	assert_eq(FileAccess.get_file_as_string(train_at + ".broken"), refused)
	assert_false(FileAccess.file_exists(train_at + ".tmp"))


func test_train_good_slot_becomes_the_backup() -> void:
	var start := _start()
	var g: Dictionary = (start[0] as Dictionary).duplicate(true)
	var t: Dictionary = start[1]
	var old: Dictionary = g.duplicate(true)
	old["save_generation"] = 1
	assert_true(SliceSave.write_train(old, t, train_at, {}))
	var first := FileAccess.get_file_as_bytes(train_at)
	assert_true(SliceSave.write_train(g, t, train_at, {}))
	_assert_new_train(g, t)
	assert_eq(FileAccess.get_file_as_bytes(train_at + ".bak"), first)
	assert_false(FileAccess.file_exists(train_at + ".broken"))
