extends GutTest
## 코디 판정 11-08 (버그로 고침): a field return that closes the stop hands the symbol to the promise check too, so
## the guard's field fetch (FETCH_WANT.guard = one symbol) can be kept. Before, gains held coal, food, medicine and
## luxury only and that promise was always broken. S1 field_receipt.test.ts, the same four cases.

const FieldReturn = preload("res://game/politics/field_return.gd")
const FieldDeparture = preload("res://game/politics/field_departure.gd")
const SliceFlow = preload("res://game/slice_flow.gd")
const TrainSave = preload("res://game/politics/save_slot.gd")

var _start: Dictionary
var _slice: Dictionary


func before_all() -> void:
	_start = JSON.parse_string(FileAccess.get_file_as_string("res://game/train/slice_start.json"))
	_slice = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/train/slice_vectors.json"))


func _t() -> Dictionary:
	return _start["tables"]


## The first stop, every promise cleared and one field fetch due at this stop on `comm`.
func _fetch_at(comm: String) -> Dictionary:
	var t := _t()
	var g: Dictionary = SliceFlow.first_stop((_start["state"] as Dictionary).duplicate(true), t)
	for c: String in g["comms"]:
		(g["comms"][c] as Dictionary).erase("promise")
	var want: Dictionary = t["FETCH_WANT"][comm]
	g["comms"][comm]["promise"] = {"kind": "fetch", "cond": {"kind": "target", "label": want["label"], "now": false},
		"label": "현장 조달: %s" % want["label"], "due": g["seg"], "madeSession": 0}
	return g


## Closes the stop with one field return that lost nobody and brought `stock`; the state after.
func _close_with(g: Dictionary, stock: Dictionary) -> Dictionary:
	var t := _t()
	var departure: Dictionary = FieldDeparture.build(g, t, {"placeId": _slice["placeId"]})
	var receipt: Dictionary = (_slice["cases"][0]["receipt"] as Dictionary).duplicate(true)
	receipt["receiptId"] = "ret_fetch_symbol"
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
	# A symbol in the stock comes with the one who carried it home (점검 569e0732 L2): the guard's own here.
	if int(stock.get("symbol", 0)) > 0:
		receipt["symbol"] = {"id": "sym_fetch_test", "groupId": "guard", "carriedBy": sent[0]}
	var result: Dictionary = FieldReturn.apply_field_return(g, t, departure, receipt)
	assert_eq(result["status"], "applied")
	var after: Dictionary = result["g"]
	assert_true(bool(after["stop"]["done"]), "the field return closed the stop")
	return after


func test_a_symbol_brought_keeps_the_guard_fetch_and_counts_once() -> void:
	var g := _fetch_at("guard")
	var kept := int(g["stats"]["promisesKept"])
	var broken := int(g["stats"]["promisesBroken"])
	var symbols := int(g["symbols"])
	var rel := float(g["comms"]["guard"]["rel"])
	var after := _close_with(g, {"coal": 2, "symbol": 1})
	assert_eq(int(after["stats"]["promisesKept"]), kept + 1)
	assert_eq(int(after["stats"]["promisesBroken"]), broken)
	assert_null(after["comms"]["guard"].get("promise"))
	assert_gt(float(after["comms"]["guard"]["rel"]), rel)
	assert_eq(after["stop"]["result"]["gains"], {"coal": 2, "symbol": 1})
	assert_eq(int(after["symbols"]), symbols + 1, "the train's symbols grow once (apply_field_return), not again from gains")


func test_no_symbol_breaks_the_guard_fetch() -> void:
	var g := _fetch_at("guard")
	var kept := int(g["stats"]["promisesKept"])
	var broken := int(g["stats"]["promisesBroken"])
	var after := _close_with(g, {"coal": 2})
	assert_eq(int(after["stats"]["promisesKept"]), kept)
	assert_eq(int(after["stats"]["promisesBroken"]), broken + 1)
	assert_eq(after["stop"]["result"]["gains"], {"coal": 2})


func test_another_car_fetch_is_judged_as_before_with_a_symbol_mixed_in() -> void:
	for case: Array in [[{"food": 10}, true], [{"food": 10, "symbol": 1}, true], [{"food": 9, "symbol": 1}, false]]:
		var g := _fetch_at("tail")
		var kept := int(g["stats"]["promisesKept"])
		var broken := int(g["stats"]["promisesBroken"])
		var after := _close_with(g, case[0])
		var moved := [int(after["stats"]["promisesKept"]) - kept, int(after["stats"]["promisesBroken"]) - broken]
		assert_eq(moved, [1, 0] if bool(case[1]) else [0, 1], str(case[0]))


## read_save does not check a stop result's gain keys today; this pins that it keeps taking both the new board (a
## symbol in gains) and an old one (none) should that check ever grow stricter (점검 569e0732 L1).
func test_a_new_save_with_the_symbol_in_its_stop_result_and_an_old_one_without_both_read() -> void:
	var after := _close_with(_fetch_at("guard"), {"coal": 2, "symbol": 1})
	var fresh: Dictionary = after.duplicate(true)
	assert_eq(fresh["stop"]["result"]["gains"], {"coal": 2, "symbol": 1})
	assert_true(bool(TrainSave.read_save(fresh, _t()).get("ok", false)))
	var old: Dictionary = after.duplicate(true)
	(old["stop"]["result"]["gains"] as Dictionary).erase("symbol")
	assert_true(bool(TrainSave.read_save(old, _t()).get("ok", false)))
