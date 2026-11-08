extends GutTest
## S3 P1: the promises judged as a field return closes the stop leave one line each in the return record's
## lines, k "stopPromise" (the receipt's own field promises keep k "promise"). The verdicts, trust, relations,
## stats and promise slots stay what _check_stop_promises made them before. S1 field_receipt.test.ts, the same
## cases and the same words (s1 stopPromiseLine).

const FieldReturn = preload("res://game/politics/field_return.gd")
const FieldDeparture = preload("res://game/politics/field_departure.gd")
const FieldCouncil = preload("res://game/politics/field_council.gd")
const SliceFlow = preload("res://game/slice_flow.gd")
const TrainSave = preload("res://game/politics/save_slot.gd")
const TrainAdvance = preload("res://game/train/train_advance.gd")
const TurnSettle = preload("res://game/train/turn/turn_settle.gd")

var _start: Dictionary
var _slice: Dictionary


func before_all() -> void:
	_start = JSON.parse_string(FileAccess.get_file_as_string("res://game/train/slice_start.json"))
	_slice = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/train/slice_vectors.json"))


func _t() -> Dictionary:
	return _start["tables"]


func _fetch_promise(g: Dictionary, comm: String) -> Dictionary:
	var want: Dictionary = _t()["FETCH_WANT"][comm]
	return {"kind": "fetch", "cond": {"kind": "target", "label": want["label"], "now": false},
		"label": "현장 조달: %s" % want["label"], "due": g["seg"], "madeSession": 0}


## The first stop, every promise cleared and one field fetch due at this stop on `comm` (test_field_fetch_symbol.gd).
func _fetch_at(comm: String) -> Dictionary:
	var g: Dictionary = SliceFlow.first_stop((_start["state"] as Dictionary).duplicate(true), _t())
	for c: String in g["comms"]:
		(g["comms"][c] as Dictionary).erase("promise")
	g["comms"][comm]["promise"] = _fetch_promise(g, comm)
	return g


## Applies one field return that lost nobody and brought `stock`; `late` moves the departure a stretch back.
## Returns the apply result ({status, record, g}).
func _apply_with(g: Dictionary, stock: Dictionary, late: bool = false) -> Dictionary:
	var t := _t()
	var departure: Dictionary = FieldDeparture.build(g, t, {"placeId": _slice["placeId"]})
	if late:
		departure["segment"] = int(g["seg"]) - 1
	var receipt: Dictionary = (_slice["cases"][0]["receipt"] as Dictionary).duplicate(true)
	receipt["receiptId"] = "ret_stop_promise_line"
	receipt["departureId"] = departure["departureId"]
	receipt["stopId"] = departure["stopId"]
	receipt["symbol"] = null
	receipt["fieldPromises"] = []
	receipt["stock"] = stock.duplicate()
	var sent: Array = []
	for row: Dictionary in departure["roster"]:
		sent.append(row["id"])
	for key: String in receipt["people"]:
		receipt["people"][key] = []
	receipt["people"]["sent"] = sent
	var result: Dictionary = FieldReturn.apply_field_return(g, t, departure, receipt)
	assert_eq(result["status"], "applied")
	return result


func _stop_lines(record: Dictionary) -> Array:
	var out: Array = []
	for line: Dictionary in record["lines"]:
		if line["k"] == "stopPromise":
			out.append(line)
	return out


func _fetch_text(comm: String, kept: bool, got: int) -> String:
	var t := _t()
	var want: Dictionary = t["FETCH_WANT"][comm]
	return "%s과(와)의 현장 조달 약속을 %s(원한 것 %s, 가져온 것 %s %d)." % [t["COMM_NAME"][comm], "지켰다" if kept else "어겼다", want["label"], t["LOOT_NAME"][want["target"]], got]


func _moved(before: Dictionary, after: Dictionary) -> Array:
	return [int(after["stats"]["promisesKept"]) - int(before["stats"]["promisesKept"]),
		int(after["stats"]["promisesBroken"]) - int(before["stats"]["promisesBroken"])]


func test_a_kept_field_fetch_leaves_one_kept_line_and_the_same_values() -> void:
	var g := _fetch_at("tail")
	var rel := float(g["comms"]["tail"]["rel"])
	var result := _apply_with(g, {"food": 12})
	var after: Dictionary = result["g"]
	assert_true(bool(after["stop"]["done"]))
	assert_eq(_moved(g, after), [1, 0])
	assert_null(after["comms"]["tail"].get("promise"))
	assert_gt(float(after["comms"]["tail"]["rel"]), rel)
	assert_eq(_stop_lines(result["record"]), [{"k": "stopPromise", "comm": "tail", "verdict": "kept", "text": _fetch_text("tail", true, 12)}])
	for line: Dictionary in result["record"]["lines"]:
		assert_ne(line["k"], "promise", "the receipt's own promise lines stay apart")


func test_a_broken_field_fetch_leaves_one_broken_line_with_nothing_brought() -> void:
	var g := _fetch_at("guard")
	var result := _apply_with(g, {"coal": 2})
	assert_eq(_moved(g, result["g"]), [0, 1])
	assert_eq(_stop_lines(result["record"]), [{"k": "stopPromise", "comm": "guard", "verdict": "broken", "text": _fetch_text("guard", false, 0)}])


func test_a_promise_not_yet_due_is_not_judged_and_leaves_no_line() -> void:
	var g := _fetch_at("tail")
	g["comms"]["tail"]["promise"]["due"] = int(g["seg"]) + 2
	var result := _apply_with(g, {"food": 12})
	var after: Dictionary = result["g"]
	assert_eq(_stop_lines(result["record"]), [])
	assert_eq(_moved(g, after), [0, 0])
	assert_eq(int(after["comms"]["tail"]["promise"]["due"]), int(g["seg"]) + 2)


## The strike puts a stop promise off to the next stretch (turn_settle.gd check_due_promises); the stop then judges nothing.
func test_a_promise_put_off_by_the_strike_leaves_no_line() -> void:
	var g := _fetch_at("tail")
	g["inStrike"] = true
	TurnSettle.check_due_promises(g, _t())
	assert_eq(int(g["comms"]["tail"]["promise"]["due"]), int(g["seg"]) + 1, "the strike put it off")
	g["inStrike"] = false
	var result := _apply_with(g, {"food": 12})
	assert_eq(_stop_lines(result["record"]), [])
	assert_eq(_moved(g, result["g"]), [0, 0])


## A late receipt (the stop already closed, or a departure of an earlier stretch) does not close the stop:
## _close_field_stop returns at once, so no promise is judged and no line is written.
func test_a_late_receipt_judges_nothing_and_leaves_no_line() -> void:
	for late: String in ["done", "segment"]:
		var g := _fetch_at("tail")
		if late == "done":
			g["stop"]["done"] = true
		var result := _apply_with(g, {"food": 12}, late == "segment")
		var after: Dictionary = result["g"]
		assert_eq(_stop_lines(result["record"]), [], late)
		assert_eq(_moved(g, after), [0, 0], late)
		assert_eq(after["comms"]["tail"]["promise"]["kind"], "fetch", late)


func test_several_promises_leave_several_lines_in_car_order() -> void:
	var g := _fetch_at("tail")
	g["comms"]["engine"]["promise"] = _fetch_promise(g, "engine")
	var result := _apply_with(g, {"food": 10, "coal": 5})
	assert_eq(_stop_lines(result["record"]), [
		{"k": "stopPromise", "comm": "tail", "verdict": "kept", "text": _fetch_text("tail", true, 10)},
		{"k": "stopPromise", "comm": "engine", "verdict": "broken", "text": _fetch_text("engine", false, 5)},
	])


## Review of PR #1516 (M1): the expected words written out, not built by the same template as the code, so
## S1 and S2 are tied to one text. s1 field_receipt.test.ts 「줄 글은 글자 그대로다」 has the same four lines.
func test_the_line_words_are_written_out_the_same_as_s1() -> void:
	var g := _fetch_at("tail")
	var aimed: Variant = g["stop"].get("target")
	var other: String = ""
	for kind: String in ["coal", "food", "medicine", "luxury"]:
		if other == "" and kind != aimed:
			other = kind
	g["comms"]["guard"]["promise"] = _fetch_promise(g, "guard")
	g["comms"]["front"]["promise"] = {"kind": "open", "cond": {"kind": "target", "label": "그 갈래를 노린다", "now": false, "target": aimed},
		"label": "그 갈래를 노린다", "due": g["seg"], "madeSession": 0}
	g["comms"]["engine"]["promise"] = {"kind": "open", "cond": {"kind": "target", "label": "그 갈래를 노린다", "now": false, "target": other},
		"label": "그 갈래를 노린다", "due": g["seg"], "madeSession": 0}
	var rows: Array = []
	for line: Dictionary in _stop_lines(_apply_with(g, {"food": 12})["record"]):
		rows.append([line["comm"], line["verdict"], line["text"]])
	assert_eq(rows, [
		["tail", "kept", "꼬리칸과(와)의 현장 조달 약속을 지켰다(원한 것 식량 10, 가져온 것 식량 12)."],
		["guard", "broken", "경비대과(와)의 현장 조달 약속을 어겼다(원한 것 상징물 하나, 가져온 것 상징물 0)."],
		["front", "kept", "앞칸과(와)의 약속을 지켰다: 그 갈래를 노린다."],
		["engine", "broken", "기관실과(와)의 약속을 어겼다: 그 갈래를 노린다."],
	])


## Review of PR #1516 (Low): a kept field fetch adds to the relation exactly once. Against the same stop and
## return with the promise not yet due (no verdict): keep +5 and the fetch +10 = +15; twice would be +25.
func test_a_kept_field_fetch_adds_exactly_fifteen_to_the_relation() -> void:
	var kept := _fetch_at("tail")
	var kept_after: Dictionary = _apply_with(kept, {"food": 12})["g"]
	var later := _fetch_at("tail")
	later["comms"]["tail"]["promise"]["due"] = int(later["seg"]) + 1
	var later_after: Dictionary = _apply_with(later, {"food": 12})["g"]
	var kept_gain := float(kept_after["comms"]["tail"]["rel"]) - float(kept["comms"]["tail"]["rel"])
	var later_gain := float(later_after["comms"]["tail"]["rel"]) - float(later["comms"]["tail"]["rel"])
	assert_almost_eq(kept_gain - later_gain, 15.0, 0.0001)


## The dispatch and the pass call the same check (train_advance.gd resolve_stop); it now returns its verdicts,
## and a skip-dispatch promise with no dispatch is put off, not returned (S1 the same case).
func test_the_stop_check_returns_its_verdicts_and_leaves_a_put_off_promise_out() -> void:
	var g := _fetch_at("tail")
	g["comms"]["medtech"]["promise"] = {"kind": "open", "cond": {"kind": "skip_dispatch", "label": "파견 제외", "now": false},
		"label": "파견 제외", "due": g["seg"], "madeSession": 0}
	var kept := int(g["stats"]["promisesKept"])
	var out: Array = TrainAdvance._check_stop_promises(g, _t(), null, {"food": 10})
	assert_eq(out, [{"comm": "tail", "kind": "fetch", "label": "현장 조달: %s" % _t()["FETCH_WANT"]["tail"]["label"], "verdict": "kept", "got": 10.0}])
	assert_eq(int(g["stats"]["promisesKept"]), kept + 1)
	assert_eq(int(g["comms"]["medtech"]["promise"]["due"]), int(g["seg"]) + 1)


## A save with the new line and an old one without it both read, and the council's reasons (promise and symbol
## lines only) are the same either way.
func test_a_record_with_the_line_and_an_old_one_without_it_both_read() -> void:
	var after: Dictionary = _apply_with(_fetch_at("tail"), {"food": 12})["g"]
	for line: Dictionary in FieldCouncil.special_reasons(after):
		assert_ne(line["k"], "stopPromise")
	assert_true(bool(TrainSave.read_save(after.duplicate(true), _t()).get("ok", false)))
	var old: Dictionary = after.duplicate(true)
	for record: Dictionary in old["fieldReturns"]["records"]:
		var kept_lines: Array = []
		for line: Dictionary in record["lines"]:
			if line["k"] != "stopPromise":
				kept_lines.append(line)
		record["lines"] = kept_lines
	assert_true(bool(TrainSave.read_save(old, _t()).get("ok", false)))
	assert_eq(FieldCouncil.special_reasons(old), FieldCouncil.special_reasons(after))
