extends RefCounted
## The slice's place beside the train's S1 save. The train wins a torn pair.
## Both slots keep every value's type and every float's digits (field_save.gd's codec): plain
## JSON brings a 9 back as 9.0 and cuts floats to six figures, and a board read back must be
## the board that was saved.

const VERSION := 1
const KIND := "s3_slice"
const PATH := "user://slice_save.json"
const TrainSave = preload("res://game/politics/save_slot.gd")
const FieldSave = preload("res://game/sim/field_save.gd")
const FieldReceipt = preload("res://game/sim/receipt.gd")
const FieldArrival = preload("res://game/politics/field_arrival.gd")
const RouteState = preload("res://game/train/route_state.gd")
const CampaignRoute = preload("res://game/train/campaign_route.gd")
const FieldReturn = preload("res://game/politics/field_return.gd")
const STEPS: Array[String] = ["train", "stop_pick", "field", "receipt", "council", "travel", "arrive", "end"]

## Tests only: actual parses of the train candidates in _train_read(), the slot or its backup.
static var _test_train_parses: int = 0
static var _test_fail_step: String = ""
static var _test_retire_fail: int = -1


## The train's fingerprint is of the board as write_train writes it (slot_board: a supplies
## run carries its slot version), so it matches the train file it stands beside.
static func capture(flow) -> Dictionary:
	var g: Dictionary = flow.train_g
	var captured: Dictionary = {
		"version": VERSION, "kind": KIND, "step": resume_step(g, flow.current()),
		"run": flow.run, "train_sha": _text(TrainSave.slot_board(g)).sha256_text(),
		"seg": int(g.get("seg", 0)), "applied": applied_ids(g),
		"contract": flow.contract.duplicate(true), "receipt": flow.receipt.duplicate(true),
		"passed": flow.passed, "result_reason": String(flow.result.get("reason", "")),
	}
	if RouteState.is_campaign(g):
		captured["mode"] = "campaign"
		captured["visit_id"] = String(g["campaign"]["visit"].get("id", ""))
		captured["passed"] = g["campaign"]["visit"].get("result") == "passed"
	return captured


static func applied_ids(g: Dictionary) -> Array:
	var returns := _returns(g)
	var ids: Array = (returns.get("applied", {}) as Dictionary).keys()
	ids.sort()
	return ids


static func _returns(g: Dictionary) -> Dictionary:
	return g["fieldReturns"] if g.get("fieldReturns") is Dictionary else {}


## A left session still says "opened"; its result and phase say it was left.
static func step_of_board(g: Dictionary) -> String:
	if RouteState.is_campaign(g):
		return _campaign_step(g)
	var phase := String(g.get("phase", ""))
	if phase == "end":
		return "end"
	var returns := _returns(g)
	var records: Array = returns.get("records", [])
	var special: Variant = returns.get("special")
	if phase == "council" and special is Dictionary and special.get("status") == "opened":
		return "council"
	if not records.is_empty():
		if FieldArrival.second_station_reached(g):
			return "arrive"
		if special is Dictionary and (special.get("status") == "skipped" or special.get("result") is Dictionary):
			return "travel"
		return "receipt"
	var stop: Variant = g.get("stop")
	if stop is Dictionary and bool(stop.get("done", false)):
		return "travel"
	return "stop_pick" if phase == "stop" else "train"


## A return or a vote can be saved before its screen has changed.
static func resume_step(g: Dictionary, wanted: String) -> String:
	if RouteState.is_campaign(g):
		var at: String = step_of_board(g)
		return "field" if at == "stop_pick" and wanted == "field" else at
	var board := step_of_board(g)
	if board == "end" or board == "council" or not STEPS.has(wanted):
		return board
	return board if STEPS.find(board) > STEPS.find(wanted) else wanted


static func _shape(d: Dictionary) -> bool:
	var version: Variant = d.get("version")
	var seg: Variant = d.get("seg")
	if not (version is int or version is float) or version != VERSION:
		return false
	if d.get("kind") != KIND or not d.get("step") is String or not STEPS.has(d["step"]):
		return false
	if not (seg is int or seg is float) or not is_finite(float(seg)) or float(seg) < 0.0 or float(seg) != floorf(float(seg)):
		return false
	if not d.get("applied") is Array or not d.get("contract") is Dictionary or not d.get("receipt") is Dictionary:
		return false
	if not d.get("passed") is bool or not d.get("result_reason") is String:
		return false
	if not d.get("run") is String or not d.get("train_sha") is String:
		return false
	var seen: Dictionary = {}
	for id: Variant in d["applied"]:
		if not id is String or seen.has(id):
			return false
		seen[id] = true
	return true


static func _parse(at: String, source: Dictionary = {}) -> Dictionary:
	if not FileAccess.file_exists(at):
		return {}
	var text := FileAccess.get_file_as_string(at)
	return _parse_text(text, source)


static func _parse_text(text: String, source: Variant = null) -> Dictionary:
	var json := JSON.new()
	if json.parse(text) != OK or not json.data is Dictionary:
		return {}
	# A value the codec does not read (a broken packed run, a typed int that is not its text, ...)
	# is a broken file, as a cut-off one (FieldSave.decode_checked).
	var decoded: Variant = FieldSave.decode_checked(json.data)
	if not decoded is Dictionary:
		return {}
	if source is Dictionary:
		source["train_sha"] = text.sha256_text()
	return decoded


static func write(d: Dictionary, path: String = PATH) -> bool:
	var fail_step := _test_fail_step
	_test_fail_step = ""
	return FieldSave.replace_file(path, _text(d), func(text: String) -> String:
		return "accepted" if _shape(_parse_text(text)) else "unacceptable", fail_step, "slice:%d" % VERSION)


## The S1 board as the train slot holds it (save_slot.gd slot_board: a supplies run carries its
## version), through the same temporary-file boundary as the slice slot.
static func write_train(g: Dictionary, t: Dictionary, path: String = TrainSave.DEFAULT_PATH, written: Dictionary = {}) -> bool:
	var fail_step := _test_fail_step
	_test_fail_step = ""
	var text := _text(TrainSave.slot_board(g))
	if not FieldSave.replace_file(path, text, func(value: String) -> String:
		return String(_train_candidate(value, t)["status"]), fail_step, ""):
		return false
	written["train_sha"] = text.sha256_text()
	return true


## Keys keep their order, as S1's JSON and save_slot.gd do: ties picked by insertion order
## (laws repealed in the same segment) stay the same after a resume.
static func _text(d: Dictionary) -> String:
	return JSON.stringify(FieldSave._encode(d), "", false, true)


static func read(path: String = PATH) -> Dictionary:
	for at: String in [path, path + ".bak"]:
		if not FileAccess.file_exists(at):
			continue
		var bytes := FileAccess.get_file_as_bytes(at)
		var text := bytes.get_string_from_utf8()
		var d := _parse_text(text)
		if _shape(d):
			if at == path:
				FieldSave.remember_good(path, bytes, "slice:%d" % VERSION)
			return d
	return {}


static func clear(path: String = PATH) -> void:
	FieldSave.forget_good(path)
	for at: String in [path, path + ".tmp", path + ".bak", path + ".broken"]:
		if FileAccess.file_exists(at):
			DirAccess.remove_absolute(at)


## Move accepted counterparts first so a failed retirement still leaves a blocking cause.
static func retire_plan(states: Dictionary) -> Array:
	var primary: String = String(states.get("primary", "absent"))
	var backup: String = String(states.get("backup", "absent"))
	var blocked: bool = primary == "newer" or backup == "newer" or (
		(primary != "absent" or backup != "absent") and primary != "accepted" and backup != "accepted")
	var plan: Array = []
	if not blocked:
		return plan
	for status: String in ["accepted", "unacceptable", "newer"]:
		for slot: String in ["primary", "backup"]:
			if String(states.get(slot, "absent")) == status:
				plan.append({"slot": slot, "why": "counterpart" if status == "accepted" else status})
	return plan


## Recheck both candidates at the menu boundary before moving the planned files.
static func retire_blocked_train(path: String, t: Dictionary) -> Dictionary:
	var fail_at := _test_retire_fail
	_test_retire_fail = -1
	var states: Dictionary = {}
	for slot: String in ["primary", "backup"]:
		var at := path if slot == "primary" else path + ".bak"
		states[slot] = String(_train_candidate(FileAccess.get_file_as_string(at), t)["status"]) if FileAccess.file_exists(at) else "absent"
	var moved: Array = []
	for row: Dictionary in retire_plan(states):
		var slot: String = row["slot"]
		var at := path if slot == "primary" else path + ".bak"
		var target := path + (".primary.broken" if slot == "primary" else ".bak.broken")
		if fail_at == moved.size() + 1:
			return {"ok": false, "moved": moved, "failed": slot}
		var saved := FieldSave.preserve_move(at, target, String(row["why"]))
		if saved == "":
			return {"ok": false, "moved": moved, "failed": slot}
		moved.append(saved)
		FieldSave.forget_good(path)
	return {"ok": true, "moved": moved, "failed": ""}


## The board _train_read accepts, and its hash in `source` (round-trip checks read a written
## board back with it). A newer candidate holds it as it holds the start: {}.
static func _train(path: String, t: Dictionary, source: Dictionary = {}) -> Dictionary:
	var result := _train_read(path, t)
	if String(result["status"]) != "accepted":
		return {}
	source["train_sha"] = String(result["sha"])
	return result["g"]


## The train's slot and its backup read once each, as one decision: what this build can take
## (status "accepted", the first accepted board) and whether a candidate is newer than this
## build ("newer"), which stops the start before anything is chosen. Read through S1's shape
## check without writing its global broken-save slot.
static func _train_read(path: String, t: Dictionary) -> Dictionary:
	var found: bool = false
	var accepted: bool = false
	var newer: bool = false
	var g: Dictionary = {}
	var sha: String = ""
	for at: String in [path, path + ".bak"]:
		if not FileAccess.file_exists(at):
			continue
		found = true
		_test_train_parses += 1
		var text := FileAccess.get_file_as_string(at)
		# The first accepted candidate stands: a later one is read for a newer version only,
		# never decoded or checked, so it can neither replace the board nor cost a second decode.
		if accepted:
			var json := JSON.new()
			var raw: Variant = json.data if json.parse(text) == OK else null
			var version: Variant = _train_version(raw)
			if version != null and float(version) > float(TrainSave.SAVE_VERSION):
				newer = true
			continue
		var candidate := _train_candidate(text, t)
		if candidate["status"] == "newer":
			newer = true
			continue
		if candidate["status"] != "accepted":
			continue
		accepted = true
		g = candidate["g"]
		sha = text.sha256_text()
	return {"status": "newer" if newer else ("accepted" if accepted else ("unacceptable" if found else "absent")),
		"g": g, "sha": sha, "newer": newer}


## Version precedes the codec; all other checks match the reader's accepted board.
static func _train_candidate(text: String, t: Dictionary) -> Dictionary:
	var json := JSON.new()
	var raw: Variant = json.data if json.parse(text) == OK else null
	var version: Variant = _train_version(raw)
	if version != null and float(version) > float(TrainSave.SAVE_VERSION):
		return {"status": "newer", "g": {}}
	var decoded: Variant = FieldSave.decode_checked(raw)
	if not decoded is Dictionary:
		return {"status": "unacceptable", "g": {}}
	var loaded: Dictionary = TrainSave.read_save(decoded, t)
	if not bool(loaded.get("ok", false)):
		return {"status": "unacceptable", "g": {}}
	var g: Dictionary = loaded["g"]
	if (g.has("campaign") and RouteState.problem(g, t) != "") or not _returns_whole(g):
		return {"status": "unacceptable", "g": {}}
	return {"status": "accepted", "g": g}


## The slot's version as a number, or null when the file has none. A board with a key that is
## not text is written as one typed map of [key, value] pairs (field_save.gd _encode, which
## writes a text key as itself): its version is the pair keyed "version". A repeated key makes
## the codec refuse the file; the first such pair is the one asked here.
static func _train_version(raw: Variant) -> Variant:
	if not raw is Dictionary:
		return null
	var top: Dictionary = raw
	if top.get("$type") == "Dictionary":
		var pairs: Variant = top.get("value")
		if not pairs is Array:
			return null
		for pair: Variant in pairs:
			if pair is Array and (pair as Array).size() == 2 and (pair as Array)[0] is String and (pair as Array)[0] == "version":
				return _version_number((pair as Array)[1])
		return null
	return _version_number(top.get("version"))


## A version value as a number: a JSON number comes back as a float; a typed int tag keeps the
## encoder's text. Anything else (a fraction, inf, another tag, text) is no version.
static func _version_number(version: Variant) -> Variant:
	if version is Dictionary:
		var tag: Dictionary = version as Dictionary
		if tag.size() == 2 and tag.get("$type") == "int":
			return FieldSave._int_of_text(tag.get("value"))
		return null
	if not (version is int or version is float) or not is_finite(float(version)) or float(version) != floorf(float(version)):
		return null
	return version


## The field returns' records as the resume reads them. read_save already made records a list
## where fieldReturns is present; a list of anything else is not this build's.
static func _returns_whole(g: Dictionary) -> bool:
	var raw_records: Variant = _returns(g).get("records", [])
	if not raw_records is Array:
		return false
	for record: Variant in raw_records:
		if not record is Dictionary or not record.get("receiptId") is String or not (record.get("seg") is int or record.get("seg") is float):
			return false
	return true


## S1 keeps the whole canonical receipt as the applied id's fingerprint.
static func receipt_of_board(g: Dictionary) -> Dictionary:
	var returns := _returns(g)
	var records: Array = returns.get("records", [])
	if RouteState.is_campaign(g):
		var record: Dictionary = RouteState.record_for_visit(g)
		records = [record] if not record.is_empty() else []
	if records.is_empty():
		return {}
	var id := String(records[0].get("receiptId", ""))
	var raw: Variant = (returns.get("applied", {}) as Dictionary).get(id)
	if not raw is String:
		return {}
	var json := JSON.new()
	if json.parse(raw) != OK or not json.data is Dictionary:
		return {}
	var receipt: Dictionary = json.data
	return receipt if receipt.get("receiptId") == id else {}


static func receipt_of_field(saved: Dictionary) -> Dictionary:
	var ended = FieldReceipt.new(String(saved.get("place", "")))
	FieldSave._put_receipt(ended, saved.get("receipt_state", {}))
	return ended.to_dict()


## The slice's resume alone (boot_choice's slice and campaign kinds), held as the start holds
## it: a newer or unreadable train resumes nothing.
static func pick(slice_path: String, train_path: String, t: Dictionary, field_path: String = FieldSave.PATH, read_context: Variant = null) -> Dictionary:
	var result := _train_read(train_path, t)
	var status := String(result["status"])
	if status == "newer" or status == "unacceptable":
		return {}
	var source: Dictionary = {}
	if status == "accepted":
		source["train_sha"] = String(result["sha"])
	return _pick_with(read(slice_path), result["g"], source, field_path, read_context)


## Where the app starts, decided from one read of the train: "blocked" (a newer or unreadable
## train), a slice or campaign resume, a field resume, or the menu. The layer above reads no
## save of its own.
static func boot_choice(slice_path: String, train_path: String, t: Dictionary, field_path: String, read_context: Variant = null) -> Dictionary:
	var result := _train_read(train_path, t)
	var status := String(result["status"])
	if status == "newer" or status == "unacceptable":
		push_warning("train save at %s is %s; resuming is held" % [train_path, status])
		return {"kind": "blocked", "resume": {}, "why": status}
	var g: Dictionary = result["g"]
	var source: Dictionary = {}
	if status == "accepted":
		source["train_sha"] = String(result["sha"])
	var picked := _pick_with(read(slice_path), g, source, field_path, read_context)
	if not picked.is_empty():
		return {"kind": "campaign" if picked.get("mode") == "campaign" else "slice", "resume": picked, "why": ""}
	var save: Dictionary = FieldSave.read_for_start(field_path, read_context) if read_context is Dictionary else FieldSave.read(field_path)
	# A board from before the returns (or a broken applied slot) has taken nothing in.
	var applied_raw: Variant = _returns(g).get("applied")
	var applied: Dictionary = {}
	if applied_raw is Dictionary:
		applied = applied_raw
	var opts := FieldSave.pick_start_with(save, applied, field_path)
	if not opts.is_empty():
		return {"kind": "field", "resume": opts, "why": ""}
	return {"kind": "menu", "resume": {}, "why": ""}


## The slice's own decision, over a board the caller already read: the same board brings its
## session back (a torn pair reads the train's step instead), else nothing.
static func _pick_with(d: Dictionary, g: Dictionary, source: Dictionary, field_path: String, read_context: Variant = null) -> Dictionary:
	if RouteState.is_campaign(g):
		return _pick_campaign(d, g, source, field_path, read_context)
	if d.is_empty():
		return {}
	if g.is_empty() or String(g.get("phase", "")) == "end":
		return {}
	var saved_ids: Array = d["applied"].duplicate()
	saved_ids.sort()
	var torn: bool = int(d["seg"]) != int(g["seg"]) or saved_ids != applied_ids(g) or d["train_sha"] != source.get("train_sha")
	var at := step_of_board(g) if torn else resume_step(g, String(d["step"]))
	if at == "end":
		return {}
	var receipt := receipt_of_board(g)
	# The train keeps the receipt as S1's canonical text; the slice slot keeps its types.
	if not receipt.is_empty():
		if d["receipt"].get("receiptId") == receipt.get("receiptId"):
			receipt = d["receipt"].duplicate(true)
		else:
			var saved: Dictionary = FieldSave.read_for_start(field_path, read_context) if read_context is Dictionary else FieldSave.read(field_path)
			if saved.get("phase") == "ended" and saved.get("receipt_id") == receipt.get("receiptId"):
				receipt = receipt_of_field(saved)
			# Without either typed copy, the canonical train text loses number types.
	var contract: Dictionary = d["contract"].duplicate(true)
	if not contract.is_empty():
		if not receipt.is_empty():
			if contract.get("departureId") != receipt.get("departureId"):
				contract = {}
		elif int(contract.get("segment", -1)) != int(g["seg"]):
			contract = {}
	var stop: Dictionary = g.get("stop", {}) if g.get("stop") is Dictionary else {}
	var passed: bool = applied_ids(g).is_empty() and bool(stop.get("done", false))
	var reason := String(receipt.get("endReason", ""))
	if not torn and String(d["result_reason"]) != "" and d["receipt"].get("receiptId") == receipt.get("receiptId"):
		reason = String(d["result_reason"])
	return {
		"g": g, "step": at, "run": d["run"], "contract": contract, "receipt": receipt, "passed": passed,
		"result_reason": reason, "reconciled": torn,
	}


static func _campaign_step(g: Dictionary) -> String:
	if RouteState.problem(g) != "":
		return ""
	var route: Dictionary = g["campaign"]
	if g.get("phase") == "end" or int(route["cursor"]) == CampaignRoute.size():
		return "end"
	var visit: Dictionary = route["visit"]
	if visit.is_empty():
		return "train"
	if visit["result"] == "open":
		return "stop_pick"
	if int(route["cursor"]) == CampaignRoute.size() - 1:
		return "receipt" if visit["result"] == "returned" else "end"
	if FieldArrival.second_station_reached(g):
		return "arrive"
	if visit["result"] == "passed":
		return "travel"
	var special: Variant = _returns(g).get("special")
	if special is Dictionary and special.get("receiptId") == visit.get("receipt_id"):
		if g.get("phase") == "council" and special.get("status") == "opened":
			return "council"
		if special.get("status") == "skipped" or special.get("result") is Dictionary:
			return "travel"
	return "receipt"


static func field_opts_belong(g: Dictionary, options: Dictionary) -> bool:
	if not RouteState.is_campaign(g) or not options.get("departure") is Dictionary:
		return false
	var visit: Dictionary = g["campaign"]["visit"]
	if visit.is_empty():
		return false
	if options.get("slice") != true or options.get("slice_run") != g["campaign"]["run"] or options.get("visit_id") != visit["id"] or options.get("place") != visit["map"] or options.get("seed") != visit["field_seed"]:
		return false
	var order: Dictionary = options["departure"]
	return RouteState.owns_contract(g, order) and visit.get("contract") is Dictionary and FieldReturn.canonical(order) == FieldReturn.canonical(visit["contract"])


static func field_belongs(g: Dictionary, saved: Dictionary) -> bool:
	if not RouteState.is_campaign(g) or not saved.get("start_opts") is Dictionary:
		return false
	var options: Dictionary = saved["start_opts"].duplicate(true)
	options["departure"] = saved.get("departure", {})
	options["place"] = saved.get("place", "")
	options["seed"] = saved.get("seed", -1)
	return field_opts_belong(g, options) and saved.get("stop_id") == g["campaign"]["visit"].get("stop_id") and saved.get("receipt_id") == "ret_" + String(g["campaign"]["visit"].get("departure_id", "")).trim_prefix("dep_")


static func _pick_campaign(d: Dictionary, g: Dictionary, source: Dictionary, field_path: String, read_context: Variant = null) -> Dictionary:
	if RouteState.problem(g) != "" or step_of_board(g) == "end":
		return {}
	var route: Dictionary = g["campaign"]
	var visit: Dictionary = route["visit"]
	var torn: bool = d.is_empty() or d.get("mode") != "campaign" or d.get("run") != route["run"] or d.get("visit_id") != visit.get("id", "") or d.get("train_sha") != source.get("train_sha") or d.get("seg") != g["seg"] or d.get("applied") != applied_ids(g)
	var at: String = step_of_board(g) if torn else resume_step(g, String(d["step"]))
	var receipt: Dictionary = receipt_of_board(g)
	var saved: Dictionary = FieldSave.read_for_start(field_path, read_context) if read_context is Dictionary else FieldSave.read(field_path)
	if not receipt.is_empty():
		var fingerprint: String = FieldReturn.canonical(receipt)
		if not torn and RouteState.owns_receipt(g, d["receipt"]) and FieldReturn.canonical(d["receipt"]) == fingerprint:
			receipt = d["receipt"].duplicate(true)
		elif field_belongs(g, saved) and saved.get("phase") == "ended":
			var typed: Dictionary = receipt_of_field(saved)
			if FieldReturn.canonical(typed) == fingerprint:
				receipt = typed
	return {"g": g, "mode": "campaign", "run": route["run"], "step": at,
		"contract": (visit.get("contract", {}) as Dictionary).duplicate(true), "receipt": receipt,
		"passed": visit.get("result") == "passed", "result_reason": String(receipt.get("endReason", "")), "reconciled": torn}
