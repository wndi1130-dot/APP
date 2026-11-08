extends RefCounted
## What people do with the place: doors, windows, searching, salvage, the
## water tower, the signal box ladder, the coal work site, sewer lids,
## unloading and departure (s2_station 2.2-2.4, body_injury 3·6·9).

const FieldGrid = preload("res://game/world/field_grid.gd")
const W = preload("res://game/sim/weapons.gd")
const SimNoise = preload("res://game/sim/noise.gd")
const Carry = preload("res://game/sim/carry.gd")
const Sled = preload("res://game/sim/sled.gd")
const HordeDirector = preload("res://game/sim/horde_director.gd")
const Treatment = preload("res://game/sim/treatment.gd")
const Amputation = preload("res://game/sim/amputation.gd")
const BodyState = preload("res://game/sim/body_state.gd")
const SearchRules = preload("res://game/sim/search_rules.gd")
const DoorRules = preload("res://game/sim/door_rules.gd")
const DoorWalk = preload("res://game/sim/door_walk.gd")
const WindowRules = preload("res://game/sim/window_rules.gd")
const CoreScenes = preload("res://game/world/core_scenes.gd")
const BuildingRules = preload("res://game/sim/building_rules.gd")
const Pose = preload("res://game/actors/person_pose.gd")

const REACH: float = 1.4
const INTERACT_REACH: float = REACH + 0.6
const DOOR_TIME: float = DoorRules.TOGGLE_SECONDS
const PRY_TIME: float = DoorRules.PRY_SECONDS
const KICK_TIME: float = DoorRules.KICK_SECONDS
const GLASS_TIME: float = WindowRules.CLEAR_SECONDS
# The pass's snow plough (user decisions 176, 188): its drives are the salvage
# spots named so, and with the last of them off comes the core and this much scrap.
const DRIVE_PREFIX: String = "plow_drive_"
const CORE_ITEM: String = "plow_core"
const CORE_SCRAP: int = 10
const CORE_HEAP: String = "plow_core_heap"
const SALVAGE_TIME: float = 6.0
const FIRE_LIGHT_TIME: float = 10.0
const FIRE_BURN: float = 120.0
const SNOW_TIME: float = 240.0
const CLIMB_FAST: float = 3.0
const CLIMB_CAREFUL: float = 6.0
# Over the train at a coupling (a map's "crossings"), one at a time, like a
# ladder: first values, to be tuned by play (user 2026-10-12).
const CROSS_TIME: float = 3.0
const CROSS_LOADED: float = 5.0
const CROSS_NEAR: float = 1.6
const CROSS_FOLLOW: float = 8.0     # companions this near the way come over after the chief
const BLOCK_LID_TIME: float = 8.0
const RUB_SNOW_TIME: float = 10.0
const UPSTAIRS_Y: float = 3.0
const CARE_REACH: float = 2.0     # how near you must be to treat someone else
# Planks and spirits go on the train as wood and luxury (user decision 407 B1); cloth and bandages stay field stores.
const UNLOAD_KEEP: Array = ["bandage", "cloth", "medkit", "ammo_craft", "flare", "tweezers", "needle_thread"]
## A thing this light moves by the handful in the bag (move_count): the
## reference moves small things twenty at a time (inventory.md 1절).
const SMALL_THING: float = 0.1
const FieldItems = preload("res://game/sim/field_items.gd")
const Wear = preload("res://game/sim/wear.gd")
## 나단계 손일 (decision 423, P12·P22): a key turns in a second and a half
## without a sound; boarding a door takes a plank and a handful of nails, eight
## seconds of hammering, and gives the door three more blows to break; a
## stake is whittled from a plank in six.
const KEY_TIME: float = 1.5
## A door that will not give, met on the way (open_door_on_way), is told again
## (its note and its sound) only after this many seconds of the field's clock:
## walking into it asks every frame (field_game _drive).
const SHUT_TELL_S: float = 0.8
const BOARD_TIME: float = 8.0
const BOARD_HP: int = 3
const STAKE_TIME: float = 6.0
## Who sees one of the dead gone through (card 12): a companion this near, in sight.
const BODY_SEEN_M: float = 8.0
## Going through the pockets of a plain body: three seconds with the hands
## busy (a grab stops it, as any work). The frozen and the padded take their
## own (loot_tables.gd BODY, zombies.search_time).
const BODY_SEARCH_TIME: float = 3.0
## Going through a container is quiet (3 m, indoors 1.5 m), once every four
## seconds of it (loot spec v1 4, user decision 407 B4).
const SEARCH_NOISE_EVERY: float = SearchRules.NOISE_EVERY
const ROUND_NAMES: Dictionary = {"pistol": "권총탄", "shell": "산탄"}
const AMMO_ITEMS: Dictionary = {"ammo_pistol": ["pistol", 6], "ammo_shell": ["shell", 4], "ammo_craft": ["craft", 1]}

var game
var coal_delivered: float = 0.0
var wood_delivered: float = 0.0
var coal_spent: float = 0.0
var work_started: bool = false
var fire_left: float = 0.0
var fire_noise_t: float = 0.0
var dig_noise_t: float = 0.0
var unload_t: float = 0.0
## Short-lived reservations, separate from saved AI state. No actor or callback is retained.
var ongoing: Dictionary = {}
## A door's no told on the way: "x,y,why" -> the field's clock when it was told (SHUT_TELL_S).
var shut_told: Dictionary = {}
## A work of the hands the player asked for while in a blow or a shove waits
## here and is done once as soon as the blow is over (decision 420: one body
## does one thing at a time). Short-lived, never saved.
var after_blow: Dictionary = {}
## What 「모두 담기」 still has to take out of a box, by who takes it (card R1 가):
## {"box": id, "left": [item ids, heaviest first]}. Short-lived, never saved.
var take_queue: Dictionary = {}
## The thing coming out of a box now, by who takes it (the pane's bar shows it).
var taking: Dictionary = {}
## Who stands on broken glass, and on which cell (one crunch a cell, J08).
var glass_feet: Dictionary = {}
## Frames with glass in them the player was stopped at and asked about: cell -> when.
var glass_asked: Dictionary = {}
## Synchronous transfer tickets are consumed before changing either inventory.
var sled_moves: Dictionary = {}
var sled_move_serial: int = 0


func _init(field_game) -> void:
	game = field_game


## In a blow or a shove: drawn back, landing, or coming back from it.
func striking(p) -> bool:
	return p.swing_t > 0.0 or p.strike_t > 0.0 or p.shove_t > 0.0


## Asked for mid-blow, a work does not start (true: not now). The player's own
## press waits for the blow to end and lets the fight go, as walking off to a
## thing lets it go (go_and_do). A companion's AI only asks again later: its
## fight is its own to keep.
func _wait_blow(p, call: Callable) -> bool:
	if not striking(p):
		return false
	if p == game.player:
		after_blow[p.get_instance_id()] = call
		p.target_zombie = {}
		p.target_person = null
	return true


## Does what waited for a blow to end; dropped if the body was taken meanwhile.
func _after_blows() -> void:
	for id in after_blow.keys():
		var p = instance_from_id(id)
		var call: Callable = after_blow[id]
		if p == null or not is_instance_valid(p) or not call.is_valid() or not p.can_act():
			after_blow.erase(id)
		elif not striking(p):
			after_blow.erase(id)
			call.call()


func _in_reach(p, at: Vector3, boundary: bool = false, reach: float = INTERACT_REACH) -> bool:
	if game.level_of(p.position) != game.level_of(at) or p.position.distance_to(at) > reach:
		return false
	var lg = game.grid_at(at)
	var from_cell := FieldGrid.cell_of(p.position)
	var to_cell := FieldGrid.cell_of(at)
	# A door/frame may itself block the body; ordinary items may not be taken through one.
	return lg.line_clear(from_cell, to_cell) if boundary else lg.body_line_clear(from_cell, to_cell)


func _can_start(p, at: Vector3, boundary: bool = false, reach: float = INTERACT_REACH) -> bool:
	return p.can_act() and p.action == "" and not striking(p) and _in_reach(p, at, boundary, reach)


func _target(work: Dictionary) -> Dictionary:
	match work["kind"]:
		"container": return game.data["containers"].get(work["key"], {})
		"door": return game.grid.doors.get(work["key"], {})
		"window": return game.grid.windows.get(work["key"], {})
	return {}


func _work_valid(p, work: Dictionary) -> bool:
	if not p.can_act() or not _in_reach(p, work["at"], work["kind"] != "container", float(work.get("reach", INTERACT_REACH))):
		return false
	if work["action"] == "door_walk" and not DoorWalk.follows(p.position, p.path,
			p.stick, p.drive_dir, p.drive_speed, work["key"], game.grid.windows):
		return false
	if p.body.injured_at != work["injured_at"] or p.body.wounds.size() > int(work["wounds"]):
		return false
	if work["pry"] and not has_pry(p):
		return false
	var target := _target(work)
	if not is_same(target, work["object"]):
		return false
	for key in work["state"]:
		if target.get(key) != work["state"][key]:
			return false
	return true


func _begin_work(p, action: String, label: String, seconds: float, done: Callable,
		kind: String, key, at: Vector3, needs_pry: bool = false, reach: float = INTERACT_REACH) -> bool:
	var work := {"kind": kind, "key": key, "at": at, "pry": needs_pry}
	if action == "door_walk":
		work["reach"] = reach
	var target := _target(work)
	if target.is_empty() or bool(target.get("busy", false)) or not _can_start(p, at, kind != "container", reach):
		return false
	if needs_pry and not has_pry(p):
		return false
	var state: Dictionary = {}
	for field in ["state", "locked", "searched", "broken", "glass", "open", "curtain"]:
		if target.has(field):
			state[field] = target[field]
	work.merge({"action": action, "object": target, "state": state, "ready": false,
		"injured_at": p.body.injured_at, "wounds": p.body.wounds.size()})
	p.start_action(action, label, seconds, done)
	target["busy"] = true
	p.action_busy = target
	ongoing[p.get_instance_id()] = work
	return true


## Called before the body/action tick, including for fallen or grabbed people.
func validate_work(p) -> void:
	_validate_sled_work(p)
	_check_chain(p)
	var id: int = p.get_instance_id()
	if not ongoing.has(id):
		return
	var work: Dictionary = ongoing[id]
	if p.action != work["action"] or not is_same(p.action_busy, work["object"]):
		ongoing.erase(id)
		return
	if not _work_valid(p, work):
		p.cancel_action()
		ongoing.erase(id)


## Only the timed-action completion branch can issue a completion ticket.
func complete_work(p) -> void:
	if not p.sled_job.is_empty() and p.action_t <= 0.0 and _sled_job_valid(p, p.sled_job):
		p.sled_job["ready"] = true
	var id: int = p.get_instance_id()
	if ongoing.has(id) and _work_valid(p, ongoing[id]):
		ongoing[id]["ready"] = true


func _finished_work(p, action: String) -> bool:
	var id: int = p.get_instance_id()
	if not ongoing.has(id):
		return false
	var work: Dictionary = ongoing[id]
	ongoing.erase(id)
	return work["action"] == action and work["ready"] and _work_valid(p, work)


func update(delta: float) -> void:
	_tower(delta)
	_ladder_falls()
	_crossing_falls()
	_after_blows()
	_glass_steps()
	_player_goal()
	unload_t -= delta
	if unload_t <= 0.0:
		unload_t = 0.5
		_auto_unload()
		_load_garments()
		_auto_pickup()


# ---------------------------------------------------------------- go and do

## Walk to an interactable, then act. kind: door | window | container | spot | item | manhole.
func go_and_do(p, kind: String, key, at: Vector3, verb: String = "") -> void:
	if not p.can_act():
		return
	# Ground-array indices change as other people pick things up while this person walks.
	var ground_item: Dictionary = {}
	if kind == "item":
		if not key is int or key < 0 or key >= game.ground_items.size():
			return
		ground_item = game.ground_items[key]
	p.brain["goal"] = {"kind": kind, "key": key, "at": at, "verb": verb}
	if kind == "item":
		p.brain["goal"]["ground_item"] = ground_item
	p.target_zombie = {}
	var stand: Dictionary = _stand_for(p, kind, at)
	if p.position.distance_to(stand["at"]) <= REACH:
		_do_goal(p)
	else:
		var path: PackedVector3Array = stand["path"]
		p.go_to(path if not path.is_empty() else game.find_path(p.position, stand["at"], false), p.running)


## Where `p` stands to use the thing at `at`, and the walk there when choosing the
## spot already made it (else empty). A door or a window is used from the walker's
## side; a box or a spot from whichever side the walk gets to first (not a pocket
## boxed in by furniture).
func _stand_for(p, kind: String, at: Vector3) -> Dictionary:
	var stand: Vector3 = at
	var path := PackedVector3Array()
	if kind in ["door", "window", "container", "spot", "manhole"]:
		var lg = game.grid_at(at)
		var lv: int = game.level_of(at)
		var c: Vector2i = lg.nearest_walkable(FieldGrid.cell_of(at), false, 2)
		if lg.blocks_body(FieldGrid.cell_of(at)):
			if kind in ["door", "window"]:
				stand = game.lift(_side_cell(lg, FieldGrid.cell_of(at), p.position), lv)
			else:
				var side: Dictionary = _walked_side(lg, FieldGrid.cell_of(at), lv, p.position)
				stand = game.lift(side["cell"], lv)
				path = side["path"]
		elif FieldGrid.cell_of(at) != c:
			stand = game.lift(c, lv)
	return {"at": stand, "path": path}


## The walkable neighbour of a box or spot cell (on floor lv) the walker gets to by
## the shortest walk, and that walk ({"cell", "path"}; no walk when already there);
## the one nearest in a straight line (_side_cell, no walk) when the walk gets to none
## of them, as before. The sides' walks share their stairs (game.find_paths).
func _walked_side(lg, c: Vector2i, lv: int, from: Vector3) -> Dictionary:
	var sides: Array = []
	var goals: Array = []
	for o in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var n: Vector2i = c + o
		if not lg.people_can_walk(n) or lg.blocks_body(n):
			continue
		if FieldGrid.cell_of(from) == n and game.level_of(from) == lv:
			return {"cell": n, "path": PackedVector3Array()}
		sides.append(n)
		goals.append(game.lift(n, lv))
	var paths: Array = game.find_paths(from, goals, false) if not goals.is_empty() else []
	var best := -1
	var best_length := INF
	for i in sides.size():
		var length := _walk_length(from, paths[i], goals[i])
		if length < best_length:
			best_length = length
			best = i
	if best < 0:
		# None is walked to: the side in a straight line, and the walk that got nearest.
		var near := PackedVector3Array()
		var at := FieldGrid.center(c)
		for path: PackedVector3Array in paths:
			if not path.is_empty() and (near.is_empty() or _flat(path[path.size() - 1], at) < _flat(near[near.size() - 1], at)):
				near = path
		return {"cell": _side_cell(lg, c, from), "path": near}
	return {"cell": sides[best], "path": paths[best]}


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## How long a walk from `from` along `path` is; INF when it stops short of `to`.
static func _walk_length(from: Vector3, path: PackedVector3Array, to: Vector3) -> float:
	if path.is_empty() or path[path.size() - 1].distance_to(to) > 0.01:
		return INF
	var length := 0.0
	var last := from
	for point: Vector3 in path:
		length += last.distance_to(point)
		last = point
	return length


## The walkable neighbour of a door/window cell on the walker's side.
func _side_cell(lg, c: Vector2i, from: Vector3) -> Vector2i:
	var best := c
	var best_d := 999.0
	for o in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var n: Vector2i = c + o
		if not lg.people_can_walk(n) or lg.blocks_body(n):
			continue
		var d: float = FieldGrid.center(n).distance_to(from)
		if d < best_d:
			best_d = d
			best = n
	return best


func _player_goal() -> void:
	for p in game.squad:
		# Mid-blow the goal waits: it is done once the blow is over.
		if not p.brain.has("goal") or not p.can_act() or p.action != "" or striking(p):
			continue
		var g: Dictionary = p.brain["goal"]
		if p.path.is_empty() or p.position.distance_to(g["at"]) <= REACH:
			if p.position.distance_to(g["at"]) <= INTERACT_REACH:
				_do_goal(p)
			else:
				p.brain.erase("goal")


func _do_goal(p) -> void:
	var g: Dictionary = p.brain["goal"]
	p.brain.erase("goal")
	p.stop()
	p.face_point(g["at"])
	match g["kind"]:
		"door":
			door_default(p, g["key"], g["verb"])
		"window":
			window_default(p, g["key"], g["verb"])
		"container":
			search(p, g["key"])
		"spot":
			spot_default(p, g["key"], g["verb"])
		"item":
			var idx: int = int(g["key"])
			if g.has("ground_item") and (idx < 0 or idx >= game.ground_items.size() or not is_same(game.ground_items[idx], g["ground_item"])):
				return
			pick_up(p, idx)
		"body":
			search_body(p, g["key"])
		"strip":
			# The player picks which garment from the body's list (field_hud.gd).
			if p == game.player:
				game.hud.strip_pane(int(g["key"]))
		"manhole":
			block_lid(p, g["key"])
		"ladder":
			climb_ladder(p, g["key"], g["verb"])


# ---------------------------------------------------------------- doors

func open_door_on_way(p, c: Vector2i, distance: float = -1.0, speed: float = 0.0) -> void:
	var door: Dictionary = game.grid.doors.get(c, {})
	var at := FieldGrid.center(c)
	var reach: float = INTERACT_REACH
	if distance >= 0.0:
		# Anticipation never unlocks or rattles a refused door early. A run can
		# reach a threshold in 0.5 s from beyond the ordinary hand-work radius.
		var rate: float = float(p.mults()["hands"])
		if rate <= 0.0 or not DoorRules.can_toggle(door, "open"):
			return
		if not DoorWalk.should_start(distance, speed, DOOR_TIME / rate):
			return
		# The route may bend: distance to the cell edge plus its half diagonal
		# bounds the centre distance all along this short approach.
		reach = maxf(reach, distance + sqrt(0.5))
	if door.is_empty() or not _can_start(p, at, true, reach):
		return
	if BuildingRules.planks_total(door) > 0:
		p.stop()
		if p == game.player:
			_tell_shut(c, "boarded", "판자로 막혀 있다")
		return
	if door["state"] == "locked":
		p.stop()
		if has_key(p, c):
			unlock_with_key(p, c)
		elif p == game.player:
			_tell_shut(c, "locked", "잠김")
		return
	if not DoorRules.can_toggle(door, "open"):
		return
	# A separate action id leaves the feet free and avoids the standing work
	# clip in person_visual. The timer, reservation and completion stay work.
	_begin_work(p, "door_walk", "문", DOOR_TIME, _door_on_way_done.bind(p, c),
		"door", c, at, false, reach)


## The player told on the way that this door will not give ("boarded" or
## "locked"): its note and the ear's sound (field_audio shut_fast), once in
## SHUT_TELL_S for the same door and reason.
func _tell_shut(c: Vector2i, why: String, note: String) -> void:
	var key := "%d,%d,%s" % [c.x, c.y, why]
	var now: float = float(game.clock.elapsed)
	if now - float(shut_told.get(key, -SHUT_TELL_S)) < SHUT_TELL_S:
		return
	shut_told[key] = now
	game.hud.toast(note)
	if game.audio != null:
		game.audio.shut_fast(c, why)


func _door_on_way_done(p, c: Vector2i, keep: PackedVector3Array = PackedVector3Array(), run: bool = false) -> void:
	# Old saves bound the suspended route and run to this four-argument callback.
	# Keep that continuation readable; new work never replaces the current route.
	var work: Dictionary = ongoing.get(p.get_instance_id(), {})
	var walking: bool = String(work.get("action", "")) == "door_walk"
	if not _finished_work(p, "door_walk" if walking else "door"):
		return
	_set_door(c, "open")
	if not walking and game.grid.doors.has(c) and game.grid.doors[c]["state"] == "open" and p.can_act():
		p.go_to(keep, run)


func door_default(p, c: Vector2i, verb: String) -> void:
	if _wait_blow(p, door_default.bind(p, c, verb)):
		return
	var door: Dictionary = game.grid.doors.get(c, {})
	if door.is_empty() or not _can_start(p, FieldGrid.center(c), true):
		return
	# A boarded door (J08): the planks on this face come off with a bar; boarded
	# only on the far face, it can be kicked at.
	if BuildingRules.planks_total(door) > 0 and verb in ["", "unboard"]:
		if can_unboard(p, c):
			unboard(p, c)
		elif p == game.player:
			var mine: int = BuildingRules.planks(door, game.grid.face_toward(c, p.position))
			game.hud.toast("판자로 막혀 있다 · 쇠지렛대 없음" if mine > 0 else "안쪽이 판자로 막혀 있다")
			if game.audio != null:
				game.audio.shut_fast(c, "boarded")
			if mine == 0:
				game.hud.offer([{"label": "문 차기", "call": kick_door.bind(p, c)}])
		return
	match verb:
		"close":
			if door["state"] == "open":
				_begin_work(p, "door", "문 닫기", DOOR_TIME, _set_door.bind(c, "closed", p), "door", c, FieldGrid.center(c))
		"pry":
			pry_door(p, c)
		"kick":
			kick_door(p, c)
		_:
			if door["state"] == "closed":
				_begin_work(p, "door", "문 열기", DOOR_TIME, _set_door.bind(c, "open", p), "door", c, FieldGrid.center(c))
			elif door["state"] == "open":
				_begin_work(p, "door", "문 닫기", DOOR_TIME, _set_door.bind(c, "closed", p), "door", c, FieldGrid.center(c))
			elif door["state"] == "locked":
				if has_key(p, c):
					unlock_with_key(p, c)
				elif has_pry(p):
					pry_door(p, c)
				elif p == game.player:
					game.hud.toast("잠김")
					if game.audio != null:
						game.audio.shut_fast(c, "locked")


func _set_door(c: Vector2i, state: String, p = null, pried: bool = false) -> void:
	if p != null and not _finished_work(p, "pry" if pried else "door"):
		return
	if not DoorRules.can_toggle(game.grid.doors.get(c, {}), state, pried):
		return
	# Something standing in the doorway keeps it from closing.
	if state == "closed":
		if not game.zombies.in_radius(FieldGrid.center(c), DoorRules.OCCUPANT_RADIUS).is_empty():
			return
		for person in game.people:
			if person.is_alive() and person.position.distance_to(FieldGrid.center(c)) < DoorRules.OCCUPANT_RADIUS:
				return
	game.grid.set_door_state(c, state)
	game.view.update_door(c)
	if game.audio != null:
		game.audio.door_turn(c, state)   # the ear's; no rule hears a door turned
	_check_raider_door(c)
	# Pried open is broken into (J17); opened with its key, or as it was, is not.
	if pried and state == "open":
		game.building_alarms.broken_into(int(game.grid.doors[c].get("building", -1)), c)


func has_pry(p) -> bool:
	for h in p.hands:
		if bool(W.get_data(h["id"]).get("pry", false)):
			return true
	return false


## The key of this door's building is in the pack (P12), and no plank is on
## the door.
func has_key(p, c: Vector2i) -> bool:
	var door: Dictionary = game.grid.doors.get(c, {})
	if door.is_empty() or BuildingRules.planks_total(door) > 0:
		return false
	return int(p.items.get(FieldItems.key_for(int(door.get("building", -1))), 0)) > 0


## A key opens a locked door quickly and with no sound the dead hear (P12:
## the reward for going through the dead of the house); the player hears only
## a small click and the door going quietly (field_audio door_turn by_key).
func unlock_with_key(p, c: Vector2i) -> void:
	if not _can_start(p, FieldGrid.center(c), true):
		return
	_begin_work(p, "door", "열쇠로 열기", KEY_TIME, _key_opened.bind(p, c), "door", c, FieldGrid.center(c))


func _key_opened(p, c: Vector2i) -> void:
	if not _finished_work(p, "door") or not has_key(p, c):
		return
	if String(game.grid.doors[c]["state"]) != "locked":
		return
	game.grid.set_door_state(c, "open")
	game.view.update_door(c)
	if game.audio != null:
		game.audio.door_turn(c, "open", true)   # the ear's small click; none the dead hear (P12)
	_check_raider_door(c)


# ---------------------------------------------------------------- boards (J08)

## A plank and a nail in the pack (P22: what boarding takes).
func _board_stuff(p) -> bool:
	return (int(p.items.get("plank", 0)) > 0 or int(p.items.get("wood", 0)) > 0) \
		and int(p.items.get("nails", 0)) >= BuildingRules.NAILS_PER_PLANK


## A shut door near by can be boarded on the face one stands on (P22, J08): up
## to four planks a face, both faces; it no longer opens, and each plank gives
## it three more blows to break. Heard while it is done.
func can_board(p, c: Vector2i) -> bool:
	var door: Dictionary = game.grid.doors.get(c, {})
	return not door.is_empty() and String(door["state"]) in ["closed", "locked"] \
		and BuildingRules.can_add_plank(door, game.grid.face_toward(c, p.position)) and _board_stuff(p)


## A window, whole or broken but not open, is boarded the same way; from the
## third plank on a face nobody sees through it.
func can_board_window(p, c: Vector2i) -> bool:
	var w: Dictionary = game.grid.windows.get(c, {})
	return not w.is_empty() and not bool(w.get("open", false)) \
		and BuildingRules.can_add_plank(w, game.grid.face_toward(c, p.position)) and _board_stuff(p)


func board_door(p, c: Vector2i) -> void:
	if _wait_blow(p, board_door.bind(p, c)):
		return
	if not can_board(p, c) or not _can_start(p, FieldGrid.center(c), true):
		return
	var face: int = game.grid.face_toward(c, p.position)
	if _begin_work(p, "craft", "문 막기", BOARD_TIME, _boarded.bind(p, c, "door", face), "door", c, FieldGrid.center(c)):
		game.make_sound(FieldGrid.center(c), SimNoise.Level.NORMAL, "hammer", p)


func board_window(p, c: Vector2i) -> void:
	if _wait_blow(p, board_window.bind(p, c)):
		return
	if not can_board_window(p, c) or not _can_start(p, FieldGrid.center(c), true):
		return
	var face: int = game.grid.face_toward(c, p.position)
	if _begin_work(p, "craft", "창 막기", BOARD_TIME, _boarded.bind(p, c, "window", face), "window", c, FieldGrid.center(c)):
		game.make_sound(FieldGrid.center(c), SimNoise.Level.NORMAL, "hammer", p)


func _boarded(p, c: Vector2i, kind: String, face: int) -> void:
	if not _finished_work(p, "craft"):
		return
	var d: Dictionary = (game.grid.doors if kind == "door" else game.grid.windows).get(c, {})
	if d.is_empty() or not BuildingRules.can_add_plank(d, face) or not _board_stuff(p):
		return
	if not (p.take_item("plank") or p.take_item("wood")) or not p.take_item("nails", BuildingRules.NAILS_PER_PLANK):
		return
	BuildingRules.add_plank(d, face)
	_boards_changed(c, kind)


## The planks on one's own face come off one at a time with a bar (J08): twice
## the hammering, quiet, and the plank back in the pack (its nail is bent).
## Those nailed on the far face cannot be got at from here.
func can_unboard(p, c: Vector2i) -> bool:
	var d: Dictionary = game.grid.doors.get(c, game.grid.windows.get(c, {}))
	return not d.is_empty() and has_pry(p) and BuildingRules.planks(d, game.grid.face_toward(c, p.position)) > 0


func unboard(p, c: Vector2i) -> void:
	if _wait_blow(p, unboard.bind(p, c)):
		return
	if not can_unboard(p, c) or not _can_start(p, FieldGrid.center(c), true):
		return
	var kind := "door" if game.grid.doors.has(c) else "window"
	var face: int = game.grid.face_toward(c, p.position)
	if _begin_work(p, "pry", "판자 뜯기", BuildingRules.UNBOARD_SECONDS, _unboarded.bind(p, c, kind, face), kind, c, FieldGrid.center(c), true):
		game.make_sound(FieldGrid.center(c), SimNoise.Level.QUIET, "pry", p)


func _unboarded(p, c: Vector2i, kind: String, face: int) -> void:
	if not _finished_work(p, "pry"):
		return
	var d: Dictionary = (game.grid.doors if kind == "door" else game.grid.windows).get(c, {})
	if d.is_empty() or not BuildingRules.remove_plank(d, face):
		return
	game.make_sound(FieldGrid.center(c), SimNoise.Level.QUIET, "pry", p)
	p.add_item("plank")
	_boards_changed(c, kind)


func _boards_changed(c: Vector2i, kind: String) -> void:
	game.grid.refresh_cell(c)
	if kind == "door":
		game.view.update_door(c)
	else:
		game.view.update_window(c)
		_note_cold(c)


## A plank whittled to a stake (P22, P23): into a free hand.
func whittle_stake(p) -> void:
	if p.sled_weapon_stowed:
		return
	if _wait_blow(p, whittle_stake.bind(p)):
		return
	if int(p.items.get("plank", 0)) <= 0 or p.hands.size() >= 2:
		return
	p.start_action("craft", "말뚝 깎기", STAKE_TIME, _whittled.bind(p))


func _whittled(p) -> void:
	if p.sled_weapon_stowed or p.hands.size() >= 2 or not p.take_item("plank"):
		return
	_into_hand(p, "wood_stake")


## An improvised weapon goes straight into a free hand (P23: one tap). Returns
## false when both hands are full or the sled weapon is still stowed.
func _into_hand(p, id: String) -> bool:
	if p.sled_weapon_stowed:
		return false
	if p.hands.size() >= 2 or not W.is_known(id) or not (String(W.get_data(id).get("kind", "")) == "melee" or W.is_ranged(id)):
		return false
	var h := {"id": id, "quality": "factory", "condition": 1.0, "loaded": 0}
	if p.hands.is_empty():
		p.hands.append(h)
	else:
		p.hands.insert(0, h)
	p.set_weapon_slots(p.hands)
	if p == game.player:
		game.hud.toast("%s을(를) 쥐었다." % String(W.get_data(id)["name"]))
	return true


## Pry a locked door with a crowbar: a few seconds and a normal sound. A
## boarded door is not pried: its planks come off first (J08).
func pry_door(p, c: Vector2i) -> void:
	if _wait_blow(p, pry_door.bind(p, c)):
		return
	if BuildingRules.planks_total(game.grid.doors.get(c, {})) > 0:
		if can_unboard(p, c):
			unboard(p, c)
		elif p == game.player:
			game.hud.toast("안쪽이 판자로 막혀 있다")
		return
	if not DoorRules.can_force(game.grid.doors.get(c, {})) or not _can_start(p, FieldGrid.center(c), true):
		return
	if not has_pry(p):
		if p == game.player:
			game.hud.toast("쇠지렛대 없음")
		return
	if _begin_work(p, "pry", "문 따기", PRY_TIME, _set_door.bind(c, "open", p, true), "door", c, FieldGrid.center(c), true):
		game.make_sound(FieldGrid.center(c), SimNoise.Level.NORMAL, "pry", p)


## Kick: one loud try, half the time it gives (s2_station 2.4). Planks nailed on
## the far face come off one a kick that gives (J08); planks on one's own face
## are in the way of the foot and come off with a bar.
func kick_door(p, c: Vector2i) -> void:
	if _wait_blow(p, kick_door.bind(p, c)):
		return
	if DoorRules.can_force(game.grid.doors.get(c, {})) or _far_planks_only(p, c):
		_begin_work(p, "kick", "문 차기", KICK_TIME, _kicked.bind(p, c), "door", c, FieldGrid.center(c))


## The door is boarded only on the far face from p, and shut.
func _far_planks_only(p, c: Vector2i) -> bool:
	var door: Dictionary = game.grid.doors.get(c, {})
	var face: int = game.grid.face_toward(c, p.position)
	return String(door.get("state", "")) in ["closed", "locked"] and BuildingRules.planks(door, face) == 0 		and BuildingRules.planks(door, 1 - face) > 0


func _kicked(p, c: Vector2i) -> void:
	if not _finished_work(p, "kick"):
		return
	if _far_planks_only(p, c):
		game.make_sound(FieldGrid.center(c), SimNoise.Level.LOUD, "kick", p)
		if game.rng.randf() < DoorRules.KICK_CHANCE:
			BuildingRules.remove_plank(game.grid.doors[c], 1 - game.grid.face_toward(c, p.position))
			_boards_changed(c, "door")
			if p == game.player:
				game.hud.toast("안쪽 판자 하나가 떨어져 나갔다.")
		elif p == game.player:
			game.hud.toast("문이 버텼다.")
		return
	if not DoorRules.can_force(game.grid.doors.get(c, {})):
		return
	game.make_sound(FieldGrid.center(c), SimNoise.Level.LOUD, "kick", p)
	if game.rng.randf() < DoorRules.KICK_CHANCE:
		game.grid.set_door_state(c, "broken")
		game.view.update_door(c)
		_check_raider_door(c)
		game.building_alarms.broken_into(int(game.grid.doors[c].get("building", -1)), c)
	elif p == game.player:
		game.hud.toast("문이 버텼다.")


## Opening the door of the raiders' den lets them see us (s2_station 2.5): the
## building's role, not its place in the map's list (J08, R09).
func _check_raider_door(c: Vector2i) -> void:
	if BuildingRules.role_of(game.data, int(game.grid.doors[c]["building"])) != "raider_den":
		return
	for r in game.raiders:
		if r.is_alive() and r.brain.get("state", "") == "idle":
			r.brain["aware"] = 0.6


# ---------------------------------------------------------------- windows

## What is done at a window (J08). The player is offered what makes sense
## there; a companion goes in by the quiet way when there is one and breaks
## the glass when there is not.
func window_default(p, c: Vector2i, verb: String) -> void:
	if _wait_blow(p, window_default.bind(p, c, verb)):
		return
	var w: Dictionary = game.grid.windows.get(c, {})
	if w.is_empty() or not _can_start(p, FieldGrid.center(c), true):
		return
	match verb:
		"break":
			if WindowRules.can_break(w):
				_begin_work(p, "window", "창 깨기", WindowRules.BREAK_SECONDS, _window_work_done.bind(p, c), "window", c, FieldGrid.center(c))
			return
		"open":
			open_window(p, c)
			return
		"close":
			close_window(p, c)
			return
		"curtain":
			toggle_curtain(p, c)
			return
		"board":
			board_window(p, c)
			return
		"unboard":
			unboard(p, c)
			return
		"glass":
			if WindowRules.can_clear(w):
				_begin_work(p, "glass", "유리 치우기", GLASS_TIME, _clear_glass.bind(c, p), "window", c, FieldGrid.center(c))
			return
		"cross":
			cross_window(p, c)
			return
	if p != game.player:
		if BuildingRules.can_open(w) and not latched_against(p, c):
			open_window(p, c)
		elif WindowRules.can_break(w):
			window_default(p, c, "break")
		return
	var rows := window_choices(p, c)
	if rows.size() == 1:
		(rows[0]["call"] as Callable).call()
	elif not rows.is_empty():
		game.hud.offer(rows)
	elif BuildingRules.planks_total(w) > 0:
		game.hud.toast("판자로 막혀 있다")
		if game.audio != null:
			game.audio.shut_fast(c, "boarded")


## The choices at a window for the player, most useful first, at most four.
func window_choices(p, c: Vector2i) -> Array:
	var w: Dictionary = game.grid.windows.get(c, {})
	var rows: Array = []
	if can_unboard(p, c):
		rows.append({"label": "판자 뜯기", "call": window_default.bind(p, c, "unboard")})
	if BuildingRules.can_open(w):
		rows.append({"label": "걸쇠 비틀기" if latched_against(p, c) else "창 열기", "call": window_default.bind(p, c, "open")})
	elif BuildingRules.can_shut(w):
		rows.append({"label": "창 닫기", "call": window_default.bind(p, c, "close")})
	if WindowRules.can_clear(w):
		rows.append({"label": "유리 치우기", "call": window_default.bind(p, c, "glass")})
	if WindowRules.can_cross(w, p.carry_state()):
		rows.append({"label": "그냥 넘기" if WindowRules.can_clear(w) else "넘어가기", "call": window_default.bind(p, c, "cross")})
	if BuildingRules.has_curtain(w):
		rows.append({"label": "커튼 열기" if String(w["curtain"]) == "closed" else "커튼 닫기", "call": window_default.bind(p, c, "curtain")})
	if can_board_window(p, c):
		rows.append({"label": "창 막기", "call": window_default.bind(p, c, "board")})
	if WindowRules.can_break(w):
		rows.append({"label": "창을 깬다", "call": window_default.bind(p, c, "break")})
	return rows.slice(0, 4)


## A latched window seen from its outer face: the latch is on the other side.
func latched_against(p, c: Vector2i) -> bool:
	var w: Dictionary = game.grid.windows.get(c, {})
	var outer: int = game.grid.outer_face(c)
	return bool(w.get("latched", false)) and outer >= 0 and game.grid.face_toward(c, p.position) == outer


## Open a shut window: quiet and quick from inside, the latch lifted; from
## outside a latched one is a struggle, one quiet try after another until it
## gives or the latch snaps and only breaking opens it (building_rules.gd).
func open_window(p, c: Vector2i) -> void:
	var w: Dictionary = game.grid.windows.get(c, {})
	if not BuildingRules.can_open(w) or not _can_start(p, FieldGrid.center(c), true):
		if bool(w.get("stuck", false)) and p == game.player:
			game.hud.toast("걸쇠가 망가져 안 열린다")
		return
	if latched_against(p, c):
		if _begin_work(p, "door", "걸쇠 비틀기", BuildingRules.LATCH_TRY_SECONDS, _latch_tried.bind(p, c), "window", c, FieldGrid.center(c)):
			game.make_sound(FieldGrid.center(c), SimNoise.Level.QUIET, "latch", p)
		return
	_begin_work(p, "door", "창 열기", BuildingRules.WINDOW_SECONDS, _window_set.bind(p, c, true), "window", c, FieldGrid.center(c))


func _latch_tried(p, c: Vector2i) -> void:
	if not _finished_work(p, "door"):
		return
	var w: Dictionary = game.grid.windows.get(c, {})
	if not BuildingRules.can_open(w):
		return
	match BuildingRules.try_latch(int(p.skills.get("strength", 0)), game.rng.randf(), game.rng.randf()):
		"open":
			w["latched"] = false
			_set_window_open(c, true)
		"stuck":
			w["stuck"] = true
			if p == game.player:
				game.hud.toast("걸쇠가 부러져 끼었다. 이제 깨야 열린다.")
		_:
			open_window(p, c)


func close_window(p, c: Vector2i) -> void:
	if not BuildingRules.can_shut(game.grid.windows.get(c, {})) or not _can_start(p, FieldGrid.center(c), true):
		return
	_begin_work(p, "door", "창 닫기", BuildingRules.WINDOW_SECONDS, _window_set.bind(p, c, false), "window", c, FieldGrid.center(c))


func _window_set(p, c: Vector2i, open: bool) -> void:
	if not _finished_work(p, "door"):
		return
	_set_window_open(c, open)


## Something standing in the frame keeps a window from shutting, as a door.
func _set_window_open(c: Vector2i, open: bool) -> void:
	var w: Dictionary = game.grid.windows.get(c, {})
	if w.is_empty() or (open and not BuildingRules.can_open(w)) or (not open and not BuildingRules.can_shut(w)):
		return
	if not open:
		if not game.zombies.in_radius(FieldGrid.center(c), DoorRules.OCCUPANT_RADIUS).is_empty():
			return
		for person in game.people:
			if person.is_alive() and person.position.distance_to(FieldGrid.center(c)) < DoorRules.OCCUPANT_RADIUS:
				return
	w["open"] = open
	if open:
		w["latched"] = false
	game.grid.refresh_cell(c)
	game.view.update_window(c)
	_note_cold(c)
	if game.audio != null:
		game.audio.window_turn(c, "open" if open else "closed")   # the ear's; no rule hears a window turned


## Draw or open a window's curtain: at once and quiet; drawn, nobody sees
## through that window either way.
func toggle_curtain(p, c: Vector2i) -> void:
	var w: Dictionary = game.grid.windows.get(c, {})
	if not BuildingRules.has_curtain(w) or not _can_start(p, FieldGrid.center(c), true):
		return
	var to := "open" if String(w["curtain"]) == "closed" else "closed"
	_begin_work(p, "door", "커튼 닫기" if to == "closed" else "커튼 열기", BuildingRules.CURTAIN_SECONDS, _curtain_set.bind(p, c, to), "window", c, FieldGrid.center(c))


func _curtain_set(p, c: Vector2i, to: String) -> void:
	if not _finished_work(p, "door"):
		return
	var w: Dictionary = game.grid.windows.get(c, {})
	if not BuildingRules.has_curtain(w):
		return
	w["curtain"] = to
	game.grid.refresh_cell(c)
	game.view.update_window(c)
	if game.audio != null:
		game.audio.window_turn(c, "curtain")   # the ear's; quiet to the rules


## The player who broke it is asked at once: the glass out first, or straight through.
func _window_work_done(p, c: Vector2i) -> void:
	if _finished_work(p, "window"):
		_break_window(p, c)
		if p == game.player and WindowRules.can_clear(game.grid.windows.get(c, {})):
			_ask_glass(p, c)


func _ask_glass(p, c: Vector2i) -> void:
	glass_asked[c] = game.clock.elapsed
	game.hud.offer([{"label": "유리 치우기", "call": window_default.bind(p, c, "glass")},
		{"label": "그냥 넘기", "call": window_default.bind(p, c, "cross")}])


## Through to the far side of the frame; walking into it does the climb (vault_window).
func cross_window(p, c: Vector2i) -> void:
	var w: Dictionary = game.grid.windows.get(c, {})
	if not WindowRules.can_cross(w, p.carry_state()):
		return
	glass_asked[c] = -INF
	var sides: Array[Vector2i] = game.grid.faces(c)
	var far: Vector2i = sides[1 - game.grid.face_toward(c, p.position)]
	var path: PackedVector3Array = game.find_path(p.position, FieldGrid.center(far), false)
	if not path.is_empty():
		p.go_to(path, p.running)


## Also called by a weapon impact: the combat caller already resolved the hit.
## The glass falls on the far side from the one who broke it (J08).
func _break_window(p, c: Vector2i) -> void:
	if not WindowRules.can_break(game.grid.windows.get(c, {})):
		return
	game.grid.break_window(c)
	var sides: Array[Vector2i] = game.grid.faces(c)
	var fell: Vector2i = sides[1 - game.grid.face_toward(c, p.position)] if p != null else sides[1]
	if game.grid.people_can_walk(fell):
		game.grid.floor_glass[fell] = c
	game.view.update_window(c)
	_note_cold(c)
	game.make_sound(FieldGrid.center(c), SimNoise.Level.LOUD, "glass", p)
	game.building_alarms.broken_into(int(game.grid.windows[c].get("building", -1)), c)


## A window of a building changed: does the building still keep the warmth?
func _note_cold(c: Vector2i) -> void:
	var b: int = int(game.grid.windows.get(c, {}).get("building", -1))
	var row: Dictionary = BuildingRules.building(game.data, b)
	if not row.is_empty():
		row["window_broken"] = BuildingRules.lets_cold_in(game.data.get("levels", {0: game.grid}), b)


func _clear_glass(c: Vector2i, p = null) -> void:
	if p != null and not _finished_work(p, "glass"):
		return
	if not WindowRules.can_clear(game.grid.windows.get(c, {})):
		return
	game.grid.windows[c]["glass"] = false
	game.view.update_window(c)
	if p != null and game.rng.randf() < WindowRules.clear_cut_chance(p.gloves, not p.hands.is_empty()):
		p.body.apply_cut(false, game.clock.elapsed, game.combat.wound_side("arm"))
		game.telemetry.injury(game.clock.elapsed, p.pid, "glass")
		if p.team != "raider":
			game.say(p, "%s 유리에 손을 베였다." % p.display_name, true, "cut")


## The glass on the floor is swept aside as the frame's is (three seconds).
func sweep_glass(p, cell: Vector2i) -> void:
	if _wait_blow(p, sweep_glass.bind(p, cell)):
		return
	if not game.grid.floor_glass.has(cell) or not _can_start(p, FieldGrid.center(cell)):
		return
	p.start_action("glass", "유리 치우기", GLASS_TIME, _swept.bind(cell))


func _swept(cell: Vector2i) -> void:
	var from: Variant = game.grid.floor_glass.get(cell)
	game.grid.floor_glass.erase(cell)
	if from is Vector2i and game.grid.windows.has(from):
		game.view.update_window(from)


## Stepping onto broken glass (J08): a crunch heard close by; barefoot, a cut foot.
func _glass_steps() -> void:
	if game.grid.floor_glass.is_empty():
		glass_feet.clear()
		return
	for p in game.people_alive():
		var id: int = p.get_instance_id()
		var cell := FieldGrid.cell_of(p.position)
		if game.level_of(p.position) != 0 or not game.grid.floor_glass.has(cell):
			glass_feet.erase(id)
			continue
		if glass_feet.get(id, Vector2i(-1, -1)) == cell:
			continue
		glass_feet[id] = cell
		game.make_sound(p.position, SimNoise.Level.QUIET, "glass_step", p)
		if Wear.barefoot(p) and game.rng.randf() < BuildingRules.BAREFOOT_GLASS_CUT:
			p.body.apply_cut(false, game.clock.elapsed, game.combat.wound_side("leg"))
			game.telemetry.injury(game.clock.elapsed, p.pid, "glass")
			if p.team != "raider":
				game.say(p, "%s 유리에 발을 베였다." % p.display_name, true, "cut")


## The player walking into a frame with glass still in it is stopped once and
## asked (WindowRules.holds_for_choice); running, or a companion, goes straight in.
func can_vault_window(p, c: Vector2i) -> bool:
	var w: Dictionary = game.grid.windows.get(c, {})
	if not (p.can_act() and p.action == "" and _in_reach(p, FieldGrid.center(c), true) and WindowRules.can_cross(w, p.carry_state())):
		return false
	if p == game.player and WindowRules.holds_for_choice(w, p.running, glass_asked.has(c), float(glass_asked.get(c, 0.0)), game.clock.elapsed):
		if not glass_asked.has(c):
			p.stop()
			_ask_glass(p, c)
		return false
	return true


## Called once on actual entry, not once per frame or once per window lifetime.
func vault_window(p, c: Vector2i) -> void:
	if _wait_blow(p, vault_window.bind(p, c)):
		return
	if not can_vault_window(p, c):
		return
	release_sled(p, false, "썰매는 밖에 두었다")
	var w: Dictionary = game.grid.windows[c]
	if game.audio != null:
		game.audio.window_vault(c, WindowRules.can_clear(w), p == game.player)   # the ear's; climbing through is quiet to the rules
	if game.rng.randf() < WindowRules.cross_cut_chance(w, p.gloves):
		p.body.apply_cut(false, game.clock.elapsed, game.combat.wound_side("leg"))
		game.telemetry.injury(game.clock.elapsed, p.pid, "glass")
		if p.team != "raider":
			game.say(p, "%s 유리에 베였다." % p.display_name, true, "cut")
		if p == game.player and not game.glass_warned:
			game.glass_warned = true
			game.hud.toast("창틀 유리를 먼저 치우면 안 베인다")


# ---------------------------------------------------------------- searching

func search_time(p, c: Dictionary) -> float:
	return SearchRules.seconds(SearchRules.box_seconds(c), int(p.skills["search"]))


func _container_at(c: Dictionary) -> Vector3:
	return game.lift(c["cell"], int(c.get("level", 0)))


func search(p, id: String) -> void:
	if _wait_blow(p, search.bind(p, id)):
		return
	var c: Dictionary = game.data["containers"].get(id, {})
	if c.is_empty() or not _can_start(p, _container_at(c)) or bool(c.get("busy", false)):
		return
	if c["locked"]:
		if c.has("pick"):
			# A record box of this stop's goal: quiet and slow, or quick and loud.
			if p == game.player:
				game.mission_play.lock_card(p, id)
			return
		if has_pry(p):
			if _begin_work(p, "pry", "금고 따기", PRY_TIME + DoorRules.SAFE_EXTRA_SECONDS, _unlock.bind(id, p), "container", id, _container_at(c), true):
				game.make_sound(_container_at(c), SimNoise.Level.NORMAL, "pry", p)
		elif p == game.player:
			game.hud.toast("잠긴 금고 · 쇠지렛대 없음")
		return
	if c["searched"]:
		if p == game.player:
			game.hud.loot(id)
		else:
			_companion_take(p, c)
		return
	if not SearchRules.can_search(c):
		return
	if p != game.player and p.team == "squad":
		var helpers := 0
		for other in game.squad:
			if other != p and other != game.player and other.is_alive() and other.action == "search":
				helpers += 1
		if helpers >= SearchRules.COMPANION_LIMIT:
			return
	if not _begin_work(p, "search", "뒤지기", search_time(p, c), _search_work_done.bind(p, id), "container", id, _container_at(c)):
		return
	game.shout(p, "search_start")
	# The first rummage is heard at once, then one every SEARCH_NOISE_EVERY (user decision 407 B4)
	# — a big box's only (card R3 가, SearchRules.rummage_heard).
	p.action_noise_t = 0.0
	if SearchRules.rummage_heard(c):
		game.make_sound(_container_at(c), SimNoise.Level.QUIET, "search", p)


func _unlock(id: String, p = null) -> void:
	if p != null and not _finished_work(p, "pry"):
		return
	if not game.data["containers"].has(id):
		return
	game.data["containers"][id]["locked"] = false
	game.view.update_container(id)


## Called each frame of a container search: the quiet rummage when it is due.
func search_noise(p, delta: float) -> void:
	if p.action != "search" or p.action_busy.is_empty() or not SearchRules.rummage_heard(p.action_busy):
		return
	p.action_noise_t += delta
	if p.action_noise_t < SEARCH_NOISE_EVERY:
		return
	p.action_noise_t = fmod(p.action_noise_t, SEARCH_NOISE_EVERY)
	game.make_sound(_container_at(p.action_busy), SimNoise.Level.QUIET, "search", p)


func _search_work_done(p, id: String) -> void:
	if _finished_work(p, "search"):
		_searched(p, id)


## A completed search notification; timed work reaches it only through its ticket.
func _searched(p, id: String) -> void:
	var c: Dictionary = game.data["containers"].get(id, {})
	if c.is_empty() or c["searched"]:
		return
	c["searched"] = true
	c["busy"] = false
	game.view.update_container(id)
	game.mission_play.searched(id)
	if p == game.player:
		game.hud.loot(id)
		return
	_companion_take(p, c)


func _companion_take(p, c: Dictionary) -> void:
	# A companion takes what fits in the bag without going over the limit.
	var keep: Array = []
	var took: Array = []
	for item in c["items"]:
		# Clothes are put on, not bagged (wear.gd): a companion leaves them.
		if Wear.is_garment(String(item)) or (p.sled_weapon_stowed and W.is_known(String(item))):
			keep.append(item)
		elif AMMO_ITEMS.has(item) or p.weight() + Carry.item_weight(item) <= p.carry_limit():
			_receive(p, item, 1)
			took.append(game.item_name(item))
		else:
			keep.append(item)
	c["items"] = keep
	if not took.is_empty():
		game.say(p, "%s: %s 챙겼다." % [p.display_name, ", ".join(took)], false, "found")
	elif not keep.is_empty():
		game.say(p, "%s: 가방이 차서 못 챙겼다." % p.display_name, false, "bag_full")
	else:
		game.shout(p, "empty")


## Take one item from a searched container into the player's bag. `asked`:
## the player has seen what putting a garment on takes (field_hud.gd wear_pane).
## It takes its weight's time (card R1 가, SearchRules.take_seconds), standing
## at the box: the stick or a blow lets it go, the thing stays in the box.
func take(p, id: String, index: int, asked: bool = false) -> void:
	var c: Dictionary = game.data["containers"].get(id, {})
	if not SearchRules.can_take(c) or not _can_start(p, _container_at(c)):
		return
	if index < 0 or index >= c["items"].size():
		return
	var item: String = c["items"][index]
	if Wear.is_garment(item) and _asks(p, item, asked):
		game.hud.wear_pane({"box": id, "i": index, "id": item})
		return
	take_queue.erase(p.get_instance_id())
	# A garment is put on, not bagged (wear.gd): laid at the feet as found, then
	# worn — the putting on is its time.
	if Wear.is_garment(item):
		c["items"].remove_at(index)
		_put_down_garment(p, Wear.make(item))
		dress(p, game.ground_items.size() - 1)
		game.view.update_container(id)
		return
	if _begin_take(p, id, item) and p == game.player and game.audio != null:
		game.audio.box_sound(c, "take")


## 「모두 담기」: everything but clothes, the heaviest first, one after another,
## each its own weight's time; the stick or a blow stops the rest.
func take_all(p, id: String) -> void:
	var c: Dictionary = game.data["containers"].get(id, {})
	if not SearchRules.can_take(c) or not _can_start(p, _container_at(c)):
		return
	# Clothes stay in the box: each is put on by itself (wear.gd).
	var left: Array = []
	for item in SearchRules.take_order(c["items"]):
		if not Wear.is_garment(String(item)):
			left.append(item)
	_take_these(p, id, c, left)


## A box's stack held open, 「모두 ×n」 (결정 550): every thing showing as `key`
## (FieldItems.shown_as — a hidden twin goes with its plain one), in the box's
## order, as 「모두 담기」 takes them: each its own weight's time, the stick or a
## blow stops the rest. Clothes are put on one at a time and stay.
func take_kind(p, id: String, key: String) -> void:
	var c: Dictionary = game.data["containers"].get(id, {})
	if not SearchRules.can_take(c) or not _can_start(p, _container_at(c)):
		return
	var left: Array = []
	for item in c["items"]:
		if FieldItems.shown_as(String(item)) == key and not Wear.is_garment(String(item)):
			left.append(item)
	_take_these(p, id, c, left)


## The queue 「모두 담기」 and a stack's 「모두」 share: `left` out of box `id` one
## after another (_take_next), with one sound as the taking starts, however many
## come out (card R3 가).
func _take_these(p, id: String, c: Dictionary, left: Array) -> void:
	if left.is_empty():
		return
	take_queue[p.get_instance_id()] = {"box": id, "left": left}
	_take_next(p, id)
	if p == game.player and p.action == "take" and game.audio != null:
		game.audio.box_sound(c, "take")


## The seconds 「모두 담기」 would take from this box (the pane shows them).
static func take_all_seconds(c: Dictionary) -> float:
	var total := 0.0
	for item in c.get("items", []):
		if not Wear.is_garment(String(item)):
			total += SearchRules.take_seconds(String(item))
	return total


## The thing `p` is taking out of a box now ("" when none).
func taking_item(p) -> String:
	return String(taking.get(p.get_instance_id(), "")) if p.action == "take" else ""


func _begin_take(p, id: String, item: String) -> bool:
	if p.sled_weapon_stowed and W.is_known(item):
		return false
	var c: Dictionary = game.data["containers"].get(id, {})
	if not _begin_work(p, "take", "챙기기", SearchRules.take_seconds(item), _take_done.bind(p, id, item), "container", id, _container_at(c)):
		return false
	taking[p.get_instance_id()] = item
	return true


## The next of 「모두 담기」 that is still in the box; none left ends it.
func _take_next(p, id: String) -> void:
	var pid: int = p.get_instance_id()
	var queue: Dictionary = take_queue.get(pid, {})
	if queue.is_empty() or String(queue["box"]) != id:
		return
	var c: Dictionary = game.data["containers"].get(id, {})
	var left: Array = queue["left"]
	while not left.is_empty():
		var item: String = left.pop_front()
		if p.sled_weapon_stowed and W.is_known(item):
			continue
		if c.get("items", []).has(item):
			if _begin_take(p, id, item):
				return
			break
	take_queue.erase(pid)


func _take_done(p, id: String, item: String) -> void:
	var pid: int = p.get_instance_id()
	taking.erase(pid)
	if not _finished_work(p, "take"):
		take_queue.erase(pid)
		return
	if p.sled_weapon_stowed and W.is_known(item):
		take_queue.erase(pid)
		return
	var c: Dictionary = game.data["containers"].get(id, {})
	var index: int = c.get("items", []).find(item)
	if index >= 0:
		c["items"].remove_at(index)
		# Something to hit with goes straight into a free hand (P23), and so does a
		# gun from the rare store (card F), empty until it is loaded.
		if not (W.breaks(item) or W.is_ranged(item)) or not _into_hand(p, item):
			_receive(p, item, 1)
		if item == "symbol_bell":
			game.make_sound(_container_at(c), SimNoise.Level.NORMAL, "bell", p)
			game.hud.toast("종이 흔들려 울렸다.")
		game.view.update_container(id)
	_take_next(p, id)
	if p == game.player:
		game.hud.took(id)


func _receive(p, item: String, n: int) -> void:
	if AMMO_ITEMS.has(item) and p.team != "raider":
		var row: Array = AMMO_ITEMS[item]
		game.ammo[row[0]] = int(game.ammo.get(row[0], 0)) + int(row[1]) * n
		return
	p.add_item(item, n)


## Through the pockets of a fallen one (the dead now and then have a small
## thing; a raider has what it carried). Most have nothing: the three seconds
## are the price. If it gets up meanwhile the hands come away empty.
func search_body(p, zid: int) -> void:
	if _wait_blow(p, search_body.bind(p, zid)):
		return
	var z: Dictionary = game.zombies.find(zid)
	if p.action != "" or not game.zombies.lootable(z):
		return
	p.start_action("loot", "품 뒤지기", game.zombies.search_time(z), _body_searched.bind(p, zid))


func _body_searched(p, zid: int) -> void:
	var z: Dictionary = game.zombies.find(zid)
	if not game.zombies.lootable(z):
		if p == game.player:
			game.hud.toast("일어났다. 손을 뗐다.")
		return
	z["searched"] = true
	var loot: Array = z["loot"]
	z["loot"] = []
	game.telemetry.body(not loot.is_empty())
	var names: Array = []
	for row in loot:
		var n: int = int(row["n"])
		if row.has("ammo"):
			game.ammo[row["ammo"]] = int(game.ammo.get(row["ammo"], 0)) + n
			names.append("%s %d발" % [ROUND_NAMES.get(row["ammo"], row["ammo"]), n])
		elif row.has("weapon"):
			names.append(String(W.get_data(row["id"]).get("name", row["id"])))
			game.ground_items.append({"pos": p.position, "id": row["id"], "n": 1, "weapon": row["weapon"]})
			pick_up(p, game.ground_items.size() - 1)
		elif p.sled_weapon_stowed and W.is_known(String(row["id"])):
			# Keep a counted weapon at the feet until the hands are available.
			names.append(game.item_name(row["id"]))
			game.ground_items.append({"pos": p.position, "id": row["id"], "n": n})
		else:
			names.append(game.item_name(row["id"]) + (" %d" % n if n > 1 else ""))
			_receive(p, row["id"], n)
	if p == game.player:
		game.hud.toast("찾았다: %s." % ", ".join(names) if not names.is_empty() else "아무것도 없다.")
	_body_seen(p)


## One of the dead gone through (decision 423 card 12): the nearest companion
## who sees it says a line (`event`: its pockets, or its clothes taken), and
## the train hears of it from those who saw (the receipt's witnessed row
## "body_search"; their car minds it or not).
func _body_seen(p, event: String = "body_search") -> void:
	var seen: Array = []
	var nearest = null
	var best := BODY_SEEN_M
	for q in game.squad:
		if q == p or not q.is_alive() or game.level_of(q.position) != game.level_of(p.position):
			continue
		var d: float = q.position.distance_to(p.position)
		if d > BODY_SEEN_M or not game.sight_clear(q.position, p.position):
			continue
		seen.append(String(q.pid))
		if q != game.player and d < best:
			best = d
			nearest = q
	if nearest != null:
		game.shout(nearest, event)
	if not seen.is_empty():
		game.body_searches.append({"who": String(p.pid), "seen": seen})


func pick_up(p, idx: int, asked: bool = false) -> void:
	if idx < 0 or idx >= game.ground_items.size():
		return
	var g: Dictionary = game.ground_items[idx]
	if p.sled_weapon_stowed and (g.has("weapon") or W.is_known(String(g["id"]))):
		return
	if not _can_start(p, g["pos"]) or int(g.get("n", 0)) <= 0:
		return
	if g.has("garment"):
		if _asks(p, String(g["id"]), asked) and Wear.wearable(g["garment"]):
			game.hud.wear_pane({"ground": g, "id": String(g["id"])})
			return
		dress(p, idx)
		return
	if g.has("weapon"):
		# The bag stores counts, not weapon condition/ammunition. Keep a full-handed pickup intact.
		if p.hands.size() >= 2:
			return
		var h: Dictionary = g["weapon"]
		game.ground_items.remove_at(idx)
		p.hands.append(h)
		p.set_weapon_slots(p.hands)
		game.say(p, "%s 주웠다." % W.get_data(h["id"]).get("name", h["id"]))
		return
	game.ground_items.remove_at(idx)
	_receive(p, g["id"], int(g["n"]))


# ---------------------------------------------------------------- clothes

## Changing clothes is a chain of steps (decision 434, clothing.md 7장,
## wear.gd dress_plan): the layers over a place off, the garment on, them back
## on, each step a job of the hands as long as its motion, one after the
## other. A layer taken off for the while lies at the feet until it goes back
## on; cut short (the stick, a blow, a grab), the steps done stay done and what
## was taken off stays at the feet. The head, the neck, the face and the hands
## go on and off at a walk (Wear.WALKABLE, field_game.gd). Never saved: what
## a chain holds is on the body or on the ground. Keyed by the body's instance.
var wear_chains: Dictionary = {}


## Put on the garment lying at `idx` (decision 434); what was in its place, or
## a whole suit it puts aside, is put down at the feet as it is. One worn
## through to rags is not put on (3.3).
func dress(p, idx: int) -> void:
	if idx < 0 or idx >= game.ground_items.size():
		return
	var g: Dictionary = game.ground_items[idx]
	if not g.has("garment") or not _can_start(p, g["pos"]):
		return
	if not Wear.wearable(g["garment"]):
		if p == game.player:
			game.hud.toast("너덜너덜해서 못 입는다.")
		return
	_begin_chain(p, Wear.dress_plan(p, String(g["id"])), g)


## Take off what is in `slot` (the layers over it off and back on); it is put
## down at the feet as it is.
func undress(p, slot: String) -> void:
	if Wear.occupant(p, slot).is_empty() or not p.can_act() or p.action != "" or striking(p):
		return
	_begin_chain(p, Wear.undress_plan(p, slot), {})


func _begin_chain(p, plan: Array, lay: Dictionary) -> void:
	if plan.is_empty():
		return
	var chain := {"plan": plan, "at": 0, "lay": lay, "held": {}, "walk": Wear.plan_walks(plan), "injured_at": p.body.injured_at, "wounds": p.body.wounds.size()}
	_next_step(p, chain)


func _next_step(p, chain: Dictionary) -> void:
	var id: int = p.get_instance_id()
	var plan: Array = chain["plan"]
	var at: int = int(chain["at"])
	if at >= plan.size():
		wear_chains.erase(id)
		return
	var step: Dictionary = plan[at]
	var off: bool = Wear.step_off(step)
	var label: String = "갈아입기" if plan.size() > 1 else ("벗기" if off else "입기")
	p.start_action("wear", label, float(step["t"]), _step_done.bind(p, chain))
	if p.action != "wear":
		wear_chains.erase(id)
		return
	p.action_busy = {"slot": String(step["slot"]), "off": off, "walk": bool(chain["walk"])}
	wear_chains[id] = chain


## One step done: its garment off (laid down for the while, or for good) or on.
func _step_done(p, chain: Dictionary) -> void:
	var step: Dictionary = chain["plan"][int(chain["at"])]
	var slot: String = String(step["slot"])
	match String(step["op"]):
		"off":
			chain["held"][slot] = _put_down_garment(p, Wear.take_off(p, slot))
		"aside", "drop":
			_put_down_garment(p, Wear.take_off(p, slot))
		"on":
			var lay: Dictionary = chain["lay"]
			if _lift_garment(lay):
				var state: Dictionary = (lay["garment"] as Dictionary).duplicate(true)
				for old: Dictionary in Wear.put_on(p, state):
					_put_down_garment(p, old)
				if p == game.player:
					game.hud.toast("%s 입었다." % String(state.get("name", game.item_name(String(lay["id"])))))
		"back":
			var held: Dictionary = chain["held"].get(slot, {})
			chain["held"].erase(slot)
			# Rags are not put back on (3.3): it stays where it lies.
			if not held.is_empty() and Wear.wearable(held["garment"]) and _lift_garment(held):
				for old: Dictionary in Wear.put_on(p, (held["garment"] as Dictionary).duplicate(true)):
					_put_down_garment(p, old)
	chain["at"] = int(chain["at"]) + 1
	_next_step(p, chain)


## A chain whose step was cut short ends there (called each frame before the
## body's tick, validate_work): what it took off stays where it lies. A wound
## cuts it as it cuts other work (_work_valid).
func _check_chain(p) -> void:
	var id: int = p.get_instance_id()
	if not wear_chains.has(id):
		return
	var chain: Dictionary = wear_chains[id]
	if p.action == "wear" and (p.body.injured_at != float(chain["injured_at"]) or p.body.wounds.size() > int(chain["wounds"])):
		p.cancel_action()
	if p.action != "wear":
		wear_chains.erase(id)


## A round a vest stopped is no wound, but it knocks the hands off a change
## of clothes all the same (clothing.md 7장).
func struck(p) -> void:
	if p.action == "wear":
		p.cancel_action()


## The player is shown the change first when it takes layers off and back on
## (7장: what comes off and how long), once: `asked` is the answer.
func _asks(p, id: String, asked: bool) -> bool:
	return not asked and p == game.player and game.hud != null and Wear.dress_plan(p, id).size() > 1


## Is this one going on and off at a walk (field_game.gd lets the stick walk
## it, and a run cuts it).
func walk_work(p) -> bool:
	return p.action == "wear" and bool(p.action_busy.get("walk", false))


## Take a garment lying on the ground up again (true if it was still there).
func _lift_garment(g: Dictionary) -> bool:
	if g.is_empty():
		return false
	for i in game.ground_items.size():
		if is_same(game.ground_items[i], g):
			game.ground_items.remove_at(i)
			return true
	return false


## Lay a garment down at the feet as it is; returns what lies there ({} for
## nothing). By the train it goes aboard soon after (_load_garments), unless a
## change of clothes under way will take it up again.
func _put_down_garment(p, state: Dictionary) -> Dictionary:
	if state.is_empty():
		return {}
	var g := {"pos": p.position, "id": String(state["id"]), "n": 1, "garment": state}
	game.ground_items.append(g)
	return g


## Clothes put down by the train are not left lying there (clothing.md 7장):
## they go aboard as they are, all but those a change of clothes under way
## will take up again (and the one it is putting on).
func _load_garments() -> void:
	var held: Array = []
	for chain: Dictionary in wear_chains.values():
		held.append(chain["lay"])
		held.append_array((chain["held"] as Dictionary).values())
	var put: Array = []
	for i in range(game.ground_items.size() - 1, -1, -1):
		var g: Dictionary = game.ground_items[i]
		if not g.has("garment") or held.any(func(h: Dictionary) -> bool: return is_same(h, g)):
			continue
		if not game.FieldMaps.by_train(game.data, FieldGrid.cell_of(g["pos"]), "unloading"):
			continue
		game.loaded_wear.append(g["garment"])
		put.append(String((g["garment"] as Dictionary).get("name", game.item_name(String(g["id"])))))
		game.ground_items.remove_at(i)
	if not put.is_empty():
		game.say(game.player, "실었다: %s" % ", ".join(put))


# ---------------------------------------------------------------- the dead's clothes

## Take `slot`'s garment off one of the fallen (decision 434, clothing.md 8장):
## as long as its weight says (Wear.strip_time), kneeling at the body as for
## its pockets (the same job, "loot"); it is put down by the body as it is,
## worn and holed. If it gets up meanwhile the hands come away empty. Seen,
## it is as going through the pockets is (card 12).
func strip_body(p, zid: int, slot: String) -> void:
	if _wait_blow(p, strip_body.bind(p, zid, slot)):
		return
	var z: Dictionary = game.zombies.find(zid)
	if not game.zombies.strippable(z) or not _can_start(p, z["pos"]):
		return
	var g: Dictionary = game.zombies.worn_of(z).get(slot, {})
	if g.is_empty():
		return
	p.start_action("loot", "옷 가져오기", Wear.strip_time(String(g["id"])), _body_stripped.bind(p, zid, slot))


func _body_stripped(p, zid: int, slot: String) -> void:
	var z: Dictionary = game.zombies.find(zid)
	if not game.zombies.strippable(z):
		if p == game.player:
			game.hud.toast("일어났다. 손을 뗐다.")
		return
	if not _in_reach(p, z["pos"]):
		return
	var worn: Dictionary = game.zombies.worn_of(z)
	if not worn.has(slot):
		return
	var g: Dictionary = worn[slot]
	worn.erase(slot)
	var lay := _put_down_garment(p, g)
	lay["pos"] = z["pos"]
	if p == game.player:
		game.hud.toast("%s 가져왔다." % String(g.get("name", "")))
	# Seen once a body, however many it takes off it (the pockets are their own).
	if not bool(z.get("stripped", false)):
		z["stripped"] = true
		_body_seen(p, "body_strip")


## Arrows and small things right under the player's feet go in by themselves.
func _auto_pickup() -> void:
	var p = game.player
	for i in range(game.ground_items.size() - 1, -1, -1):
		var g: Dictionary = game.ground_items[i]
		if g["id"] == "ammo_craft" and p.position.distance_to(g["pos"]) < 1.0:
			pick_up(p, i)


# ---------------------------------------------------------------- salvage, spots

func spot_default(p, id: String, verb: String) -> void:
	if _wait_blow(p, spot_default.bind(p, id, verb)):
		return
	var spot: Dictionary = game.data["spots"][id]
	match spot["kind"]:
		"salvage":
			if spot["state"] == "intact":
				game.make_sound(FieldGrid.center(spot["cell"]), salvage_level(id), "salvage", p)
				p.start_action("salvage", "뜯어내기", SALVAGE_TIME, _salvaged.bind(p, id))
		"water_tower":
			water_tower_card(p)
		"ladder":
			ladder(p, verb)
		"inspect", "deep":
			game.mission_play.spot(p, id)
		"conveyor":
			game.mission_play.conveyor_card(p)
		"work_site":
			if game.work.phase(id) in ["working", "hold", "retreat"]:
				game.work.active_site = id
				game.hud.work_panel()
			else:
				start_work(p, id)
		"core":
			core_scene(p, id)


## A freight yard's or works' stopped machine (decision 426, core_scenes.gd). A core left in it
## comes away in half a minute of normal noise, start and end; a stripped one is a short look.
## A hidden core looks stripped: without the engine hand it stays where it is.
func core_scene(p, id: String) -> void:
	var spot: Dictionary = game.data["spots"][id]
	match String(spot["state"]):
		"core":
			game.make_sound(FieldGrid.center(spot["cell"]), SimNoise.Level.NORMAL, "salvage", p)
			p.start_action("salvage", "떼어 내기", CoreScenes.DETACH_SECONDS, _core_taken.bind(p, id))
		"bare", "hidden", "seen", "seen_hidden":
			if spot["state"] == "bare":
				spot["state"] = "seen"
			elif spot["state"] == "hidden":
				spot["state"] = "seen_hidden"
			game.view.update_spot(id)
			game.say(p, "쓸 만한 건 이미 뜯겨 나갔다.")


func _core_taken(p, id: String) -> void:
	var spot: Dictionary = game.data["spots"][id]
	if spot["state"] != "core":
		return
	spot["state"] = "taken"
	game.make_sound(FieldGrid.center(spot["cell"]), SimNoise.Level.NORMAL, "salvage", p)
	p.add_item(spot["item"])
	game.view.update_spot(id)
	game.say(p, "%s를 떼어 냈다." % game.item_name(spot["item"]))


func _salvaged(p, id: String) -> void:
	var spot: Dictionary = game.data["spots"][id]
	spot["state"] = "taken"
	game.make_sound(FieldGrid.center(spot["cell"]), salvage_level(id), "salvage", p)
	p.add_item(spot["material"], int(spot["amount"]))
	game.view.update_spot(id)
	game.say(p, "%s %d 얻었다." % [game.item_name(spot["material"]), int(spot["amount"])])
	if id.begins_with(DRIVE_PREFIX) and drives_left() == 0:
		# The last drive off: the core comes away, and the scrap that held it
		# lies there in a heap, to be taken as any box's things are.
		p.add_item(CORE_ITEM)
		var heap: Array = []
		heap.resize(CORE_SCRAP)
		heap.fill("scrap")
		game.data["containers"][CORE_HEAP] = {"id": CORE_HEAP, "name": "뜯어낸 고철 더미", "cell": spot["cell"], "level": 0, "building": game.grid.building_at(spot["cell"]), "search": 5, "items": heap, "locked": false, "searched": false}
		game.view.add_container(CORE_HEAP)
		game.say(p, "%s를 떼어 냈다. 고철 더미가 나왔다." % game.item_name(CORE_ITEM))


## Taking a plough's drive apart is loud work, start and end (user decision
## 176: six points a drive, so two are still quiet and the third is not).
static func salvage_level(id: String) -> int:
	return SimNoise.Level.LOUD if id.begins_with(DRIVE_PREFIX) else SimNoise.Level.NORMAL


## How many of the plough's drives are still on it.
func drives_left() -> int:
	var n := 0
	for id: String in game.data["spots"]:
		if id.begins_with(DRIVE_PREFIX) and game.data["spots"][id]["state"] == "intact":
			n += 1
	return n


# ---------------------------------------------------------------- water tower

## Frozen water tower: burn coal (2 min, smoke calls each minute) or shovel
## snow in (4 min, quiet, one person's hands are tied). s2_station 2.4.
func water_tower_card(p) -> void:
	var tower: Dictionary = game.data["spots"]["water_tower"]
	if tower["state"] != "frozen":
		game.hud.toast("급수탑: %s" % {"fire": "불이 타는 중", "snow": "눈을 퍼 넣는 중", "thawed": "녹았다"}.get(tower["state"], tower["state"]))
		return
	game.hud.card("water_tower", "급수탑이 얼어 있다. 물이 없으면 기관이 오래 못 간다.", [
		{"id": "fire", "label": "불을 피운다", "say": "\"석탄 셋을 태워. 연기는 감수한다!\"", "cost": "석탄 −3 · 2분 · 1분마다 보통 소리"},
		{"id": "snow", "label": "눈을 퍼 넣는다", "say": "\"조용히 하자. 손으로 퍼 넣는다.\"", "cost": "4분 · 조용함 · 한 사람이 묶인다"},
		{"id": "leave", "label": "그냥 둔다", "say": "\"물은 다음 정차에서 구한다.\"", "cost": "없음"},
	], Callable(self, "_tower_choice").bind(p))


func _tower_choice(choice: String, p) -> void:
	if _wait_blow(p, _tower_choice.bind(choice, p)):
		return
	var tower: Dictionary = game.data["spots"]["water_tower"]
	game.decisions.append({"id": "water_tower", "choice": choice})
	match choice:
		"fire":
			p.start_action("fire", "불 피우기", FIRE_LIGHT_TIME, _light_tower)
		"snow":
			var who = _nearest_companion(FieldGrid.center(tower["cell"]), 12.0)
			if who == null:
				who = p
			tower["state"] = "snow"
			game.view.update_spot("water_tower")
			who.stop()
			var at := FieldGrid.center(tower["cell"]) + Vector3(1.0, 0, 0.6)
			release_sled(who, false)
			who.position = Vector3(at.x, who.position.y, at.z) if who.position.distance_to(at) < 3.0 else who.position
			who.start_action("snow", "눈 퍼 넣기", SNOW_TIME, _thawed)
			game.say(who, "%s 눈을 퍼 넣는다." % who.display_name)
		"leave":
			pass


func _light_tower() -> void:
	var tower: Dictionary = game.data["spots"]["water_tower"]
	tower["state"] = "fire"
	coal_spent += 3.0
	fire_left = FIRE_BURN
	fire_noise_t = 0.0
	game.view.update_spot("water_tower")


func _thawed() -> void:
	var tower: Dictionary = game.data["spots"]["water_tower"]
	tower["state"] = "thawed"
	game.view.update_spot("water_tower")
	game.set_radio("기관사: 급수탑 물이 나옵니다. 넣겠습니다.", "reply")


func _tower(delta: float) -> void:
	if fire_left <= 0.0:
		return
	fire_left -= delta
	fire_noise_t -= delta
	if fire_noise_t <= 0.0:
		fire_noise_t = 60.0
		game.make_sound(FieldGrid.center(game.data["spots"]["water_tower"]["cell"]), SimNoise.Level.NORMAL, "smoke")
	if fire_left <= 0.0:
		_thawed()


func _nearest_companion(at: Vector3, r: float):
	var best = null
	var best_d := r
	for p in game.squad:
		if p == game.player or not p.is_alive() or not p.can_act():
			continue
		var d: float = p.position.distance_to(at)
		if d < best_d:
			best_d = d
			best = p
	return best


# ---------------------------------------------------------------- signal box ladder

## Up the signal box ladder (the only way down from there is the ladder): the
## top of the building whose role is the lookout (J08, R09).
func on_signal_top(p) -> bool:
	return p.upstairs and BuildingRules.role_of(game.data, game.grid_at(p.position).building_at(FieldGrid.cell_of(p.position))) == "lookout"


## Up the ladder: fast is a normal sound, careful is quiet but slow. Upstairs
## the forecast gets sharper and the view wider (s2_station 2.2).
func ladder(p, verb: String) -> void:
	if _wait_blow(p, ladder.bind(p, verb)):
		return
	if on_signal_top(p):
		p.start_action("climb", "내려가기", CLIMB_CAREFUL if verb == "careful" else CLIMB_FAST, _climbed.bind(p, false))
		return
	if verb == "":
		game.hud.offer([
			{"label": "빨리 오른다", "call": ladder.bind(p, "fast")},
			{"label": "조심히 오른다", "call": ladder.bind(p, "careful")},
		])
		return
	if verb == "fast":
		game.make_sound(p.position, SimNoise.Level.NORMAL, "ladder", p)
	p.brain["on_ladder"] = true
	p.start_action("climb", "오르기", CLIMB_CAREFUL if verb == "careful" else CLIMB_FAST, _climbed.bind(p, true))


func _climbed(p, up: bool) -> void:
	p.brain["on_ladder"] = false
	p.position.y = UPSTAIRS_Y if up else 0.0
	if p == game.player:
		if up:
			game.forecast_precision = 1
			game.set_radio("신호소 위: " + game.director.forecast(game.clock.elapsed, 1, game.clock), "say")
		else:
			game.hud.toast("내려왔다.")


# ---------------------------------------------------------------- rooftop ladders

## A rooftop's skylight ladder (stairs with "roof", house_layout.md 6.1): the signal box
## ladder's rule as it is. Fast is a normal sound, careful is quiet but slow; grabbed on
## it, 30% to fall (_ladder_falls). Up or down the same. The dead cannot climb it (paths
## skip ladders), and the companions wait at its foot.
func climb_ladder(p, s: Dictionary, verb: String = "") -> void:
	if not p.can_act():
		return
	var up: bool = game.level_of(p.position) == int(s["low"])
	if verb == "":
		game.hud.offer([
			{"label": "빨리 오른다" if up else "빨리 내려간다", "call": climb_ladder.bind(p, s, "fast")},
			{"label": "조심히 오른다" if up else "조심히 내려간다", "call": climb_ladder.bind(p, s, "careful")},
		])
		return
	if verb == "fast":
		game.make_sound(p.position, SimNoise.Level.NORMAL, "ladder", p)
	p.brain["on_ladder"] = true
	p.start_action("climb", "오르기" if up else "내려가기", CLIMB_CAREFUL if verb == "careful" else CLIMB_FAST, _ladder_done.bind(p, s, up))


func _ladder_done(p, s: Dictionary, up: bool) -> void:
	p.brain["on_ladder"] = false
	p.position = game.lift(s["cell"], int(s["high"]) if up else int(s["low"]))
	if p == game.player and up and not game.roof_seen:
		# Up on a roof the forecast gets sharper, once a stop (6.2, the signal box's rule).
		game.roof_seen = true
		game.forecast_precision = 1
		game.set_radio("옥상: " + game.director.forecast(game.clock.elapsed, 1, game.clock), "say")


## Grabbed on the ladder: 30% to fall and break a leg (body_injury 3.2).
func _ladder_falls() -> void:
	for p in game.people_alive():
		if p.brain.get("on_ladder", false) and not p.grabbers.is_empty():
			p.brain["on_ladder"] = false
			if game.rng.randf() < 0.3:
				game.combat.fall(p, "사다리에서 떨어졌다", 1.0, true)


# ---------------------------------------------------------------- over the train

## The two ends of a way over the train: the ground cell above its first cell
## and the one below its last.
static func crossing_ends(crossing: Dictionary) -> Array:
	var cells: Array = crossing["cells"].duplicate()
	cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.y < b.y)
	return [cells[0] + Vector2i(0, -1), cells[cells.size() - 1] + Vector2i(0, 1)]


## A way written over ground one walks (the wayside maps mark the way round
## the train's ends so) is no climb: there is nothing to go over.
func walked_round(crossing: Dictionary) -> bool:
	for c: Vector2i in crossing["cells"]:
		if game.grid.people_can_walk(c):
			return true
	return false


## The way over the train p stands at: {"i", "from", "to"}, or {} if none.
func crossing_at(p) -> Dictionary:
	if game.level_of(p.position) != 0:
		return {}
	var ways: Array = game.data.get("crossings", [])
	for i in ways.size():
		if walked_round(ways[i]):
			continue
		var ends: Array = crossing_ends(ways[i])
		for k in 2:
			if FieldGrid.center(ends[k]).distance_to(p.position) < CROSS_NEAR:
				return {"i": i, "from": ends[k], "to": ends[1 - k]}
	return {}


## Hurt enough that the climb is beyond them (as the end of a stop counts the hurt).
func too_hurt_to_cross(p) -> bool:
	return p.body.bleed >= 2 or p.body.leg_fracture or p.body.arm_fracture or p.body.downed


## Why p cannot go over there now ("" if they can): the way is for people on
## foot, one at a time; the hurt and whoever carries someone go round.
func cross_refused(p, way: Dictionary) -> String:
	var who: Dictionary = game.data["crossings"][int(way["i"])].get("who", {})
	if not bool(who.get("person", true)):
		return "여기로는 못 넘는다."
	if too_hurt_to_cross(p) and not bool(who.get("wounded", false)):
		return "다친 몸으로는 못 넘는다. 열차 끝으로 돌아야 한다."
	if p.carrying_wounded != null:
		return "사람을 업고는 못 넘는다."
	if p.carry_state() >= 1 and not bool(who.get("carrying", true)):
		return "짐을 들고는 못 넘는다."
	for o in game.people_alive():
		if o != p and o.action == "climb" and int(o.brain.get("crossing", -1)) == int(way["i"]):
			return "앞사람이 넘는 중이다."
	return ""


func cross_seconds(p) -> float:
	return CROSS_LOADED if p.carry_state() >= 1 else CROSS_TIME


## Over the train: hands full of the climb for its seconds, then down on the
## other side. The companions who follow come over after, one by one.
func cross_train(p, way: Dictionary) -> bool:
	if striking(p):
		return false
	var no: String = cross_refused(p, way)
	if no != "":
		if p == game.player:
			game.hud.toast(no)
		return false
	p.aim.stop()
	p.brain["crossing"] = int(way["i"])
	p.start_action("climb", "넘는 중", cross_seconds(p), _crossed.bind(p, way))
	game.make_sound(p.position, SimNoise.Level.QUIET, "ladder", p)
	return true


func _crossed(p, way: Dictionary) -> void:
	p.brain.erase("crossing")
	p.brain.erase("cross")
	p.position = FieldGrid.center(way["to"])
	p.stop()
	if p != game.player:
		return
	for o in game.squad:
		if o != p and o.is_alive() and o.command == "follow" and o.position.distance_to(FieldGrid.center(way["from"])) < CROSS_FOLLOW:
			o.brain["cross"] = way


## Grabbed half way over: down they come, on the side they started from.
func _crossing_falls() -> void:
	for p in game.people_alive():
		if p.brain.has("crossing") and (p.action != "climb" or not p.grabbers.is_empty()):
			var held: bool = not p.grabbers.is_empty()
			p.brain.erase("crossing")
			if held:
				game.combat.fall(p, "넘다가 떨어졌다", 0.05, true)


# ---------------------------------------------------------------- work site

## The crew comes down only when nothing awake stands near the wagons
## (the frozen ones under the snow don't count: that is the trap).
func site_clear() -> bool:
	var site: Vector3 = FieldGrid.center(game.data["spots"]["work_site"]["cell"])
	for z in game.zombies.in_radius(site, 16.0):
		if game.zombies.active(z) and z["state"] != "downed" and z["state"] != "waking":
			return false
	return true


## The train's safety call opens the work site; its escort comes down first.
func start_work(_p, id: String = "work_site") -> void:
	if not game.mission_play.crew_allowed():
		game.hud.toast("살피기만 · 작업조 안 부름")
		return
	if not game.work.start(id):
		return
	# A depot's crew comes down to the conveyor card (field_mission.gd crew_down) instead of the panel, as before.
	if game.mission_play.mission.kind != "depot":
		game.hud.work_panel()


## Called by the work clock once a second, using the site's job template.
func _dig_noise(delta: float) -> void:
	if work_started:
		game.work.noise(delta, game.mission_play.belt_noise(delta))


func coal_left() -> float:
	var n := 0.0
	for w in game.data["wagons"]:
		n += float(w.get("coal", 0.0))
	return n


# ---------------------------------------------------------------- sewer lid

## Put something heavy on the street manhole: one plank or scrap, 8 s, a
## normal sound. The culvert can't be closed (field_unified 6 하수도).
func block_lid(p, key: String) -> void:
	if _wait_blow(p, block_lid.bind(p, key)):
		return
	if not game.FieldMaps.lid(key):
		if p == game.player:
			game.hud.toast("%s 막을 수 없다." % ("암거는" if key == "culvert" else "이 구멍은"))
		return
	if not game.director.is_open(key):
		return
	var mat := ""
	for m in ["plank", "scrap", "wood"]:
		if int(p.items.get(m, 0)) > 0:
			mat = m
			break
	if mat == "":
		if p == game.player:
			game.hud.toast("판자나 고철 없음")
		return
	game.make_sound(p.position, SimNoise.Level.NORMAL, "lid", p)
	p.start_action("lid", "뚜껑 막기", BLOCK_LID_TIME, _lid_blocked.bind(p, key, mat))


func _lid_blocked(p, key: String, mat: String) -> void:
	if not p.take_item(mat):
		return
	game.director.block(key)
	game.view.update_manhole(key, true)
	game.receipt.place_note("manholeBlocked", true)
	game.hud.toast("맨홀을 막았다. 막힌 무리는 %s 나온다." % ("암거로" if game.data["manholes"].has("culvert") else "다른 길로"))


# ---------------------------------------------------------------- treatment, crafting

## A medic (or anyone) treats another person: kit for heavy bleeding, bandages
## otherwise; a medic within 2 min of the wound eases it one more step.
func treat(medic, o) -> void:
	if _wait_blow(medic, treat.bind(medic, o)):
		return
	if medic.action != "" or o.body.bleed <= 0:
		return
	var src = medic if (medic.items.has("medkit") or medic.items.has("bandage")) else o
	var heavy: bool = o.body.bleed >= 2
	var t := 6.0 if medic.medical == "none" else 4.0
	medic.face_point(o.position)
	medic.start_action("treat", "치료", t, _treated.bind(medic, o, src, heavy))
	_note_care(medic, o, "", t, "치료")


func _treated(medic, o, src, heavy: bool) -> void:
	if heavy and src.take_item("medkit"):
		o.body.use_kit()
	elif heavy and int(src.items.get("bandage", 0)) >= 2:
		# Only what was really wound on is taken.
		o.body.bandage(2)
		var used: int = o.body.last_bandages_used
		if medic.medical != "none" and o.body.quick_treat_ok(game.clock.elapsed) and int(src.items.get("bandage", 0)) > used:
			o.body.bandage(1)
			used += o.body.last_bandages_used
		if used > 0:
			src.take_item("bandage", used)
	elif int(src.items.get("bandage", 0)) >= 1:
		o.body.bandage(1)
		if o.body.last_bandages_used > 0:
			src.take_item("bandage", o.body.last_bandages_used)
	else:
		game.say(medic, "붕대가 없다.")
		return
	game.say(medic, "%s → %s 치료했다." % [medic.display_name, o.display_name])
	if o != medic:
		game.shout(o, "treated")


func self_bandage(p) -> void:
	if p.body.bleed <= 0:
		game.hud.toast("피가 나지 않는다.")
		return
	treat(p, p)


## What the two of them carry between them: the tools of the treatment plan.
func care_tools(medic, o) -> Dictionary:
	var have := {}
	for who in ([medic] if medic == o else [medic, o]):
		for id in who.items:
			have[id] = int(have.get(id, 0)) + int(who.items[id])
	return have


## Your own body, or someone within arm's reach.
func in_care_reach(medic, o) -> bool:
	return medic == o or medic.position.distance_to(o.position) <= CARE_REACH


## The plan for one wound with what the two carry (body picture, body_injury 4.6).
func care_plan(medic, o, wound: Dictionary, mode: String) -> Array:
	return Treatment.plan(wound, care_tools(medic, o), mode)


## Care for one chosen wound: first aid (blood only) or every step the tools
## allow, one timed step after another. Moving away cuts it short like any
## other slow work; what was done stays done. False when nothing can be done.
func treat_wound(medic, o, wound: Dictionary, mode: String) -> bool:
	if medic.action != "" or not medic.can_act() or not in_care_reach(medic, o):
		return false
	return _care_next(medic, o, wound, mode)


func _care_next(medic, o, wound: Dictionary, mode: String) -> bool:
	if o.body.index_of(wound) < 0 or not medic.can_act() or striking(medic) or not in_care_reach(medic, o):
		return false
	var steps: Array = Treatment.runnable(care_plan(medic, o, wound, mode))
	if steps.is_empty():
		return false
	var step: Dictionary = steps[0]
	if medic != o:
		medic.face_point(o.position)
	var seconds: float = Treatment.seconds(step, medic.medical)
	medic.start_action("treat", String(step["label"]), seconds, _care_done.bind(medic, o, wound, mode, step))
	_note_care(medic, o, String(wound.get("part", "")), seconds, String(step["label"]))
	return true


## For the drawing only: whom the treatment just begun is for and where.
func _note_care(medic, o, part: String, seconds: float, label: String) -> void:
	if medic.action == "treat":
		medic.set_meta(Pose.CARE, {"of": o, "part": part, "total": seconds, "label": label})


func _care_done(medic, o, wound: Dictionary, mode: String, step: Dictionary) -> void:
	var index: int = o.body.index_of(wound)
	if index < 0:
		return
	if Treatment.apply(o.body, index, String(step["id"])) <= 0:
		return
	# A medic's splint inside the first two minutes (body_injury 4 「빠른 처치」): the train
	# counts that break as a light wound (s3 contract 4).
	if String(step["id"]) == "splint" and medic.medical != "none" and game.clock.elapsed - float(wound.get("at", -INF)) <= o.body.QUICK_TREAT:
		wound["quick"] = true
	# What it takes comes from the one who treats first, then from the one treated.
	for item: String in step["uses"]:
		var used: int = int(step["uses"][item])
		var from_first: int = mini(used, int(medic.items.get(item, 0)))
		if from_first > 0:
			medic.take_item(item, from_first)
		if used > from_first:
			o.take_item(item, used - from_first)
	if not _care_next(medic, o, wound, mode):
		game.say(medic, "%s: 처치했다." % Treatment.wound_text(wound))


## Cutting off a bitten or scratched arm or leg (body_injury 2.2): the plan
## (amputation.gd) names what it takes or what stops it. The one cut screams
## as it starts and the whole map hears it. It is slow work of the hands, so
## moving off or a blow cuts it short as it does treating; both must still be
## there when it is done, or it was for nothing but the time. False when it
## does not start.
func amputate(medic, o, part: String) -> bool:
	if _wait_blow(medic, amputate.bind(medic, o, part)):
		return false
	if medic.action != "" or not medic.can_act() or not in_care_reach(medic, o):
		return false
	var plan: Dictionary = Amputation.plan(medic, o, part, care_tools(medic, o))
	if not bool(plan["ok"]):
		return false
	if medic != o:
		medic.face_point(o.position)
	var seconds: float = float(plan["seconds"])
	medic.start_action("treat", "절단", seconds, _amputated.bind(medic, o, part))
	if medic.action != "treat":
		return false
	_note_care(medic, o, part, seconds, "절단")
	game.make_sound(o.position, Amputation.SCREAM, "scream", o)
	return true


## The cut done: the tools are asked again (they may have gone meanwhile), not
## the window: a slow hand that let it close lost the limb for nothing
## (body_injury 2.2). Then the shock, by who cut and how strong the body is.
## The one who cuts can act here: the work only runs out while they can
## (field_game.gd _update_person stops it while grabbed, fallen or down).
func _amputated(medic, o, part: String) -> void:
	if not o.is_alive() or not o.grabbers.is_empty() or not in_care_reach(medic, o):
		game.say(medic, "자르지 못했다. 그 자리를 떠났다.")
		return
	var t: Dictionary = Amputation.tools(medic, o, care_tools(medic, o))
	if String(t["why"]) != "":
		game.say(medic, "자르지 못했다. %s." % t["why"])
		return
	# What it takes comes from the one who cuts first, then from the one cut.
	for item: String in t["uses"]:
		var used: int = int(t["uses"][item])
		var from_first: int = mini(used, int(medic.items.get(item, 0)))
		if from_first > 0:
			medic.take_item(item, from_first)
		if used > from_first:
			o.take_item(item, used - from_first)
	var bite_there: bool = o.body.bitten_limbs().has(part)
	var in_time: bool = o.body.window_left > 0.0
	o.body.amputate(part, Amputation.stump_kind(String(medic.medical)), game.clock.elapsed)
	game.telemetry.injury(game.clock.elapsed, o.pid, "amputation")
	# The blood of it on both (body_injury 2.2 「피 냄새」), as a coat soaked from close kills.
	for who in [medic, o]:
		if not who.blood_soaked:
			who.blood_soaked = true
			who.smell = mini(who.smell + 1, 2)
	if game.rng.randf() < Amputation.shock_chance(String(medic.medical), int(o.skills["strength"]), bool(t["kit"])):
		game.say(o, "%s 쇼크로 숨이 멎었다." % o.display_name)
		game.on_person_died(o)
		return
	var what: String = "%s의 %s 잘랐다." % [o.display_name, BodyState._eul(String(Treatment.PART_NAMES[part]))]
	if not in_time:
		what += " 자를 수 있는 시간이 이미 지나 소용없었다."
	elif o.body.infection == "bite":
		what += " 물린 데가 더 남았다."
	elif bite_there:
		what += " 물림은 막았다."
	else:
		what += " 긁힌 데가 감염됐어도 막았다."
	game.say(medic, what)


func splint(p) -> void:
	if _wait_blow(p, splint.bind(p)):
		return
	if not (p.body.arm_fracture or p.body.leg_fracture) or p.body.splinted:
		game.hud.toast("부목 댈 데 없음")
		return
	if int(p.items.get("plank", 0)) <= 0 and int(p.items.get("wood", 0)) <= 0:
		game.hud.toast("판자 없음")
		return
	p.start_action("splint", "부목", 10.0, _splinted.bind(p))


func _splinted(p) -> void:
	if p.take_item("plank") or p.take_item("wood"):
		p.body.splint()


func tear_bandage(p) -> void:
	if _wait_blow(p, tear_bandage.bind(p)):
		return
	if int(p.items.get("cloth", 0)) <= 0:
		game.hud.toast("천이 없다.")
		return
	p.start_action("craft", "붕대 만들기", 5.0, _torn.bind(p))


func _torn(p) -> void:
	if p.take_item("cloth"):
		p.add_item("bandage", 2)


func rub_snow(p) -> void:
	if _wait_blow(p, rub_snow.bind(p)):
		return
	p.start_action("rub", "눈으로 문지르기", RUB_SNOW_TIME, p.rub_snow)


## Things the player can do right here, for the context buttons.
# ---------------------------------------------------------------- objects (J08)

const ObjectRules = preload("res://game/sim/object_rules.gd")


func push_furniture(p, c: Vector2i) -> void:
	if not _wait_blow(p, push_furniture.bind(p, c)):
		ObjectRules.for_game(game).push(p, c)


func remove_furniture(p, c: Vector2i) -> void:
	if not _wait_blow(p, remove_furniture.bind(p, c)):
		ObjectRules.for_game(game).remove(p, c)


func break_furniture(p, prop: Dictionary) -> void:
	if not _wait_blow(p, break_furniture.bind(p, prop)):
		ObjectRules.for_game(game).smash(p, prop)


func light_stove(p, stove: Dictionary) -> void:
	if not _wait_blow(p, light_stove.bind(p, stove)):
		ObjectRules.for_game(game).light(p, stove)


func topple_furniture(prop: Dictionary, c: Vector2i) -> void:
	ObjectRules.for_game(game).topple(prop, c)


func furniture_blocked() -> void:
	game.hud.toast("반대편 가구가 문을 받치고 있다 · 그쪽에서 치워야 한다")


func _object_context(p) -> Array:
	var rows: Array = []
	var props := ObjectRules.objects(game)
	var g = game.grid_at(p.position)
	var here := FieldGrid.cell_of(p.position)
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			var c := here + Vector2i(dx, dy)
			if not g.doors.has(c):
				continue
			if ObjectRules.can_remove(game, p, c):
				rows.append({"label": "가구 치우기", "call": remove_furniture.bind(p, c)})
			elif not ObjectRules.push_plan(game, p, c).is_empty():
				rows.append({"label": "가구로 문 막기", "call": push_furniture.bind(p, c)})
	for prop: Dictionary in props:
		if ObjectRules.can_break(game, p, prop):
			rows.append({"label": "부수기", "call": break_furniture.bind(p, prop)})
			break
	for stove: Dictionary in game.data["stoves"]:
		if ObjectRules.can_light(game, p, stove):
			rows.append({"label": "난로 피우기", "call": light_stove.bind(p, stove)})
			break
	return rows


func context(p) -> Array:
	var out: Array = _near_things(p)
	if Sled.can_craft(game, p):
		out.append({"label": "썰매 엮기", "call": craft_sled.bind(p)})
	out.append_array(_object_context(p))
	if p.body.bleed > 0 and (p.items.has("bandage") or p.items.has("medkit")):
		out.append({"label": "붕대", "call": self_bandage.bind(p)})
	if (p.body.arm_fracture or p.body.leg_fracture) and not p.body.splinted:
		out.append({"label": "부목", "call": splint.bind(p)})
	if p.blood_soaked:
		out.append({"label": "눈으로 문지름", "call": rub_snow.bind(p)})
	if p.items.has("cloth") and int(p.items.get("bandage", 0)) < 2:
		out.append({"label": "붕대 만들기", "call": tear_bandage.bind(p)})
	# Made there and then (P22, J08): a door or a window boarded up, a plank
	# taken off one's own face of it, a stake from a plank.
	if game.level_of(p.position) == 0:
		var board_row: Dictionary = {}
		var unboard_row: Dictionary = {}
		var here := FieldGrid.cell_of(p.position)
		for dy in range(-2, 3):
			for dx in range(-2, 3):
				var bc: Vector2i = here + Vector2i(dx, dy)
				if FieldGrid.center(bc).distance_to(p.position) >= NEAR_USE:
					continue
				var braced := BuildingRules.has_brace(game.grid.doors.get(bc, {}))
				if board_row.is_empty() and not braced and can_board(p, bc):
					board_row = {"label": "문 막기", "call": board_door.bind(p, bc)}
				elif board_row.is_empty() and can_board_window(p, bc):
					board_row = {"label": "창 막기", "call": board_window.bind(p, bc)}
				if unboard_row.is_empty() and not braced and can_unboard(p, bc):
					unboard_row = {"label": "판자 뜯기", "call": unboard.bind(p, bc)}
		for row: Dictionary in [board_row, unboard_row]:
			if not row.is_empty():
				out.append(row)
	if p.items.has("plank") and p.hands.size() < 2:
		out.append({"label": "말뚝 깎기", "call": whittle_stake.bind(p)})
	for key in game.data["manholes"]:
		if game.FieldMaps.lid(key) and game.director.is_open(key) and p.position.distance_to(FieldGrid.center(game.data["manholes"][key])) < 2.5:
			out.append({"label": "맨홀 막기", "call": block_lid.bind(p, key)})
	var wall: Dictionary = game.holdout.wall_row(p)
	if not wall.is_empty():
		out.append(wall)
	if on_signal_top(p):
		out.append({"label": "내려가기", "call": ladder.bind(p, "fast")})
	var way: Dictionary = crossing_at(p)
	if not way.is_empty():
		out.append({"label": "열차 넘기 %d초" % int(cross_seconds(p)), "call": cross_train.bind(p, way)})
	for o in game.allies_alive():
		if o != p and o.body.bleed > 0 and o.position.distance_to(p.position) < 1.8:
			out.append({"label": "%s 치료" % o.display_name, "call": treat.bind(p, o)})
			break
	# Leaving is not in this list: it has a pad of its own (hud.depart_button),
	# so that whatever lies next to the leader it is one press away.
	return out


const NEAR_USE: float = 1.7


## The situation pad (field_unified 10): what is within a step of the player
## on their floor, closest first. Keep sled commands alongside the usual two.
func _near_things(p) -> Array:
	var rows: Array = []
	var lv: int = game.level_of(p.position)
	if p == game.player:
		if p.sled_id != 0:
			rows.append([-2.0, "놓는다", release_sled.bind(p)])
		for sled_id: int in near_sleds(p):
			var sled: Dictionary = Sled.find(game, sled_id)
			rows.append([-0.5, "썰매 짐", open_sled.bind(p, sled_id)])
			if Sled.can_pull(game, p, sled):
				rows.append([-1.0, "끈다", pull_sled.bind(p, sled_id)])
	# By the train with something to put aboard: that comes first.
	if at_unloading(p) and has_load(p):
		rows.append([(-1.5 if p.sled_id != 0 else -1.25) if not game.sleds.is_empty() else 0.0, "열차에 싣기", load_train.bind(p)])
	for s in game.stairs:
		if not (s["low"] == lv or s["high"] == lv):
			continue
		if s["ladder"] and not s.has("roof"):
			continue
		var at: Vector3 = game.lift(s["cell"], lv)
		var d: float = at.distance_to(p.position)
		if d < NEAR_USE:
			var up: bool = s["low"] == lv
			if s["ladder"]:
				rows.append([d, "옥상으로" if up else "사다리 내려가기", climb_ladder.bind(p, s, "")])
			else:
				rows.append([d, "올라가기" if up else "내려가기", take_stairs.bind(p, s)])
	for id in game.data["containers"]:
		var c: Dictionary = game.data["containers"][id]
		var at: Vector3 = game.lift(c["cell"], int(c.get("level", 0)))
		var d: float = at.distance_to(p.position)
		if d < NEAR_USE and not c["searched"]:
			rows.append([d, "뒤지기", go_and_do.bind(p, "container", id, at)])
	for i in range(game.ground_items.size()):
		var g: Dictionary = game.ground_items[i]
		var d: float = g["pos"].distance_to(p.position)
		if d < NEAR_USE:
			rows.append([d, "입기" if g.has("garment") else "줍기", go_and_do.bind(p, "item", i, g["pos"])])
	# The nearest one lying there whose pockets nobody has been through.
	var body: Dictionary = {}
	var body_d: float = NEAR_USE
	for z in game.zombies.list:
		if game.zombies.lootable(z) and game.level_of(z["pos"]) == lv:
			var d: float = z["pos"].distance_to(p.position)
			if d < body_d:
				body_d = d
				body = z
	if not body.is_empty():
		rows.append([body_d, "품 뒤지기", go_and_do.bind(p, "body", int(body["id"]), body["pos"])])
	# The nearest one lying there with clothes still on it (decision 434): just
	# behind its pockets, so with both to do the pockets come first.
	var clad: Dictionary = {}
	var clad_d: float = NEAR_USE
	for z in game.zombies.list:
		if z["state"] in ["dead", "downed", "rising"] and game.level_of(z["pos"]) == lv:
			var d: float = z["pos"].distance_to(p.position)
			if d < clad_d and game.zombies.strippable(z):
				clad_d = d
				clad = z
	if not clad.is_empty():
		rows.append([clad_d + 0.01, "옷 가져오기", go_and_do.bind(p, "strip", int(clad["id"]), clad["pos"])])
	if lv == 0:
		var cell := FieldGrid.cell_of(p.position)
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var c: Vector2i = cell + Vector2i(dx, dy)
				var at := FieldGrid.center(c)
				var d: float = at.distance_to(p.position)
				if game.grid.doors.has(c):
					var st: String = game.grid.doors[c]["state"]
					if BuildingRules.has_brace(game.grid.doors[c]):
						if not ObjectRules.can_remove(game, p, c):
							rows.append([d, "가구로 막힌 문", furniture_blocked])
					elif BuildingRules.planks_total(game.grid.doors[c]) > 0:
						rows.append([d, "막힌 문", go_and_do.bind(p, "door", c, at)])
					elif st != "broken":
						rows.append([d, "문 닫기" if st == "open" else ("문 따기" if st == "locked" else "문 열기"), go_and_do.bind(p, "door", c, at)])
				elif game.grid.windows.has(c):
					var w: Dictionary = game.grid.windows[c]
					if WindowRules.can_clear(w):
						rows.append([d, "유리 치우기", go_and_do.bind(p, "window", c, at, "glass")])
					elif bool(w.get("broken", false)) and WindowRules.can_cross(w, p.carry_state()):
						rows.append([d, "넘어가기", go_and_do.bind(p, "window", c, at, "cross")])
					else:
						rows.append([d, "창", go_and_do.bind(p, "window", c, at)])
				elif game.grid.floor_glass.has(c):
					rows.append([d, "유리 치우기", sweep_glass.bind(p, c)])
		for id in game.data["spots"]:
			var spot: Dictionary = game.data["spots"][id]
			var at := FieldGrid.center(spot["cell"])
			var d: float = at.distance_to(p.position)
			if spot["kind"] == "work_site" and d < NEAR_USE + 0.5:
				var working: bool = game.work.phase(String(id)) in ["working", "hold", "retreat"]
				if game.work.phase(String(id)) != "done":
					rows.append([d, "작업조" if working else "작업 시작", go_and_do.bind(p, "spot", id, at), working or spot["state"] == "ready"])
			var usable: bool = spot["kind"] in ["ladder", "water_tower", "salvage", "inspect", "deep", "conveyor"] or spot["kind"] == "core" and spot["state"] != "taken"
			if d < NEAR_USE + 0.5 and usable:
				rows.append([d, spot["name"], go_and_do.bind(p, "spot", id, at)])
	rows.sort_custom(func(a, b): return a[0] < b[0])
	var out: Array = []
	var ordinary: int = 0
	for row: Array in rows:
		if String(row[1]) not in ["끈다", "썰매 짐", "놓는다"]:
			if ordinary >= 2:
				continue
			ordinary += 1
		var choice: Dictionary = {"label": row[1], "call": row[2]}
		if row.size() > 3:
			choice["work_ready"] = row[3]
		out.append(choice)
	return out


## Up or down the stair under (or next to) the player.
func take_stairs(p, s: Dictionary) -> void:
	var lv: int = game.level_of(p.position)
	var other: int = s["high"] if s["low"] == lv else s["low"]
	var path: PackedVector3Array = game.find_path(p.position, game.lift(s["cell"], other), false)
	if not path.is_empty():
		release_sled(p, false, "썰매는 밖에 두었다")
		p.brain.erase("goal")
		p.drive_speed = 0.0
		p.go_to(path, p.running)


# ---------------------------------------------------------------- platform

func on_platform(p) -> bool:
	return game.FieldMaps.by_train(game.data, FieldGrid.cell_of(p.position))


## Anything put down on the platform counts as loaded (s2_station 2.4).
## The companions load what they carry by themselves; the player does it with
## the key (load_train, decision 448-13: what goes aboard is a choice to see).
func _auto_unload() -> void:
	for p in game.squad:
		if p != game.player and p.is_alive() and at_unloading(p):
			load_train(p)


## Standing where loads are put aboard (the platform's unloading cells).
func at_unloading(p) -> bool:
	return game.FieldMaps.by_train(game.data, FieldGrid.cell_of(p.position), "unloading")


## What of one's bag goes aboard: all but a key, an empty tin and the can
## opener, a weapon, and the field's own stores (bandages, cloth, tools).
static func goes_to_train(id: String) -> bool:
	return not (UNLOAD_KEEP.has(id) or W.is_known(id) or FieldItems.stays_on_body(id))


func loadable(p) -> Array:
	var out: Array = []
	for id: String in p.items.keys():
		if goes_to_train(id):
			out.append(id)
	return out


## Put aboard what one carries (s2_station 2.4: what is aboard is the train's,
## whatever comes of the one who brought it), all of it or the one kind `only`.
## True if anything went.
func load_train(p, only: String = "") -> bool:
	if not at_unloading(p):
		return false
	var put: Array = []
	for id in loadable(p):
		if only != "" and id != only:
			continue
		var n: int = int(p.items[id])
		game.unloaded[id] = int(game.unloaded.get(id, 0)) + n
		put.append("%s %d" % [game.item_name(id), n])
		p.items.erase(id)
	# Only an explicit whole-load press by the player touches the sled (sled.md 2.1).
	if only == "":
		for sled_id: int in unloading_sleds(p):
			var sled: Dictionary = Sled.find(game, sled_id)
			var cargo: Dictionary = sled["items"]
			for item: String in cargo.keys():
				if not goes_to_train(item):
					continue
				var count: int = int(cargo[item])
				if count > 0:
					game.unloaded[item] = int(game.unloaded.get(item, 0)) + count
					put.append("%s %d" % [game.item_name(item), count])
				cargo.erase(item)
	if put.is_empty():
		return false
	game.telemetry.trip()
	game.say(p, "%s 실었다: %s" % [p.display_name, ", ".join(put)])
	return true


# ---------------------------------------------------------------- the bag and what is near

## The field sled is a place in the existing bag, never a searched box (sled.md 4).
func near_sleds(p: Variant) -> Array[int]:
	var out: Array[int] = []
	for row: Dictionary in game.sleds:
		if Sled.reachable(game, p, row):
			out.append(int(row["id"]))
	return out


func open_sled(p: Variant, sled_id: int) -> void:
	if not Sled.reachable(game, p, Sled.find(game, sled_id)):
		return
	game.hud.sled_panel(sled_id)


func pull_sled(p: Variant, sled_id: int) -> bool:
	return Sled.pull(game, p, sled_id)


func release_sled(p: Variant, _rearm: bool = true, message: String = "") -> void:
	# Keep the legacy flag for callers; detaching now starts an independent timer.
	if not Sled.detach(game, p):
		return
	if message != "" and p == game.player:
		game.hud.toast(message)


## Emitted only after start_action's refusal checks, never by opening a menu.
func _sled_hands_work(p: Variant, action: String) -> void:
	release_sled(p, false, "썰매는 밖에 두었다" if action == "climb" else "")


func craft_sled(p: Variant) -> bool:
	if not Sled.can_craft(game, p) or Sled.placement(game, p) == null:
		return false
	var token: int = p.sled_serial + 1
	var sled_id: int = game.next_sled_id
	p.start_action("craft", "썰매 엮기", Sled.CRAFT_SECONDS, _sled_crafted.bind(p, token, sled_id))
	p.sled_serial = token
	p.sled_job = {"kind": "craft", "token": token, "sled_id": sled_id, "at": p.position,
		"injured_at": p.body.injured_at, "wounds": p.body.wounds.size(), "ready": false}
	return true


func _sled_job_valid(p: Variant, job: Dictionary, finishing: bool = false) -> bool:
	if game.ended or not p.can_act() or int(job["token"]) != p.sled_serial:
		return false
	return (job["kind"] == "craft" and p == game.player and (finishing or p.action == "craft") and int(job["sled_id"]) == game.next_sled_id
		and game.sleds.is_empty() and Sled.outside(game, p.position) and _in_reach(p, job["at"]) and Sled.materials(p)
		and p.body.injured_at == job["injured_at"] and p.body.wounds.size() == int(job["wounds"]))


func _validate_sled_work(p: Variant) -> void:
	if p.sled_id != 0 and (not p.can_act() or p != game.player or p.carrying_wounded != null or Carry.has_big(p.items)):
		release_sled(p, false)
	if not p.sled_job.is_empty() and not _sled_job_valid(p, p.sled_job):
		p.sled_job = {}
		p.cancel_action()


## Completion consumes the ticket first; stale, cancelled and repeated calls do nothing.
func _sled_crafted(p: Variant, token: int, sled_id: int) -> void:
	var job: Dictionary = p.sled_job
	if job.is_empty() or int(job["token"]) != token or int(job["sled_id"]) != sled_id or not bool(job["ready"]) or job["kind"] != "craft":
		return
	p.sled_job = {}
	if not _sled_job_valid(p, job, true):
		return
	var at: Variant = Sled.placement(game, p)
	if at == null:
		return
	# All requirements are checked before either material changes.
	p.take_item("plank", 2)
	p.take_item("cloth", 1)
	game.sleds.append({"id": sled_id, "level": 0, "pos": at, "items": {}, "puller": ""})
	game.next_sled_id += 1


func move_sled(p: Variant, sled_id: int, item: String, into_sled: bool) -> bool:
	sled_move_serial += 1
	var ticket: int = sled_move_serial
	sled_moves[ticket] = {"pid": String(p.pid), "sled_id": sled_id, "item": item, "into": into_sled}
	return _sled_moved(p, ticket)


func _sled_moved(p: Variant, ticket: int) -> bool:
	if not sled_moves.has(ticket):
		return false
	var job: Dictionary = sled_moves[ticket]
	sled_moves.erase(ticket)
	var sled: Dictionary = Sled.find(game, int(job["sled_id"]))
	if String(job["pid"]) != String(p.pid) or not Sled.reachable(game, p, sled):
		return false
	var item: String = String(job["item"])
	var into_sled: bool = bool(job["into"])
	if into_sled and not goes_to_train(item):
		game.hud.toast("이건 가방에 둔다")
		return false
	if not into_sled and p.sled_weapon_stowed and W.is_known(item):
		return false
	var cargo: Dictionary = sled["items"]
	var have: int = int(cargo.get(item, 0))
	var count: int = move_count(p, item) if into_sled else (have if Carry.item_weight(item) <= SMALL_THING else mini(have, 1))
	if count <= 0:
		return false
	if into_sled:
		if not p.take_item(item, count):
			return false
		cargo[item] = have + count
	else:
		if have == count:
			cargo.erase(item)
		else:
			cargo[item] = have - count
		_receive(p, item, count)
		if p.sled_id != 0 and Carry.has_big(p.items):
			release_sled(p)
	return true


func unloading_sleds(p: Variant) -> Array[int]:
	var out: Array[int] = []
	if p != game.player or not p.can_act() or game.ended or game.level_of(p.position) != 0 or not at_unloading(p):
		return out
	for row: Dictionary in game.sleds:
		if int(row["level"]) != 0 or game.level_of(row["pos"]) != 0 or (row["items"] as Dictionary).is_empty():
			continue
		for area: Rect2i in game.data["unloading"]:
			if area.has_point(FieldGrid.cell_of(row["pos"])):
				out.append(int(row["id"]))
				break
	return out


func has_load(p: Variant) -> bool:
	return not loadable(p).is_empty() or not unloading_sleds(p).is_empty()


## How many of `id` a press on its row moves: the whole of a small thing
## (a handful of nails, a box of matches), else one (inventory.md 3절).
func move_count(p, id: String) -> int:
	var n: int = int(p.items.get(id, 0))
	return n if Carry.item_weight(id) <= SMALL_THING else mini(n, 1)


## The boxes searched and within reach of `p`, nearest first.
func near_boxes(p) -> Array:
	var rows: Array = []
	for id in game.data["containers"]:
		var c: Dictionary = game.data["containers"][id]
		var at := _container_at(c)
		# The box `p` is taking out of is busy with it, and still theirs to show.
		var own: bool = p.action == "take" and is_same(p.action_busy, c)
		if (SearchRules.can_take(c) or own) and _in_reach(p, at):
			rows.append([p.position.distance_to(at), String(id)])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	return rows.map(func(r: Array) -> String: return r[1])


## The things lying within reach of `p` (indices into game.ground_items).
func near_ground(p) -> Array:
	var out: Array = []
	for i in game.ground_items.size():
		var g: Dictionary = game.ground_items[i]
		if int(g.get("n", 0)) > 0 and _in_reach(p, g["pos"]):
			out.append(i)
	return out


## Put `id` from the bag into a searched box within reach (as many as a press
## moves and the box still takes, Carry.box_room).
func store(p, box: String, id: String) -> bool:
	var c: Dictionary = game.data["containers"].get(box, {})
	var n: int = mini(move_count(p, id), Carry.box_room(c, id))
	if n <= 0 or not SearchRules.can_take(c) or not _in_reach(p, _container_at(c)):
		return false
	p.take_item(id, n)
	for i in n:
		c["items"].append(id)
	game.view.update_container(box)
	if p == game.player and game.audio != null:
		game.audio.box_sound(c, "put")
	return true


## Put `id` from the bag down at the feet (as many as a press moves).
func put_down(p, id: String) -> bool:
	var n: int = move_count(p, id)
	if n <= 0:
		return false
	p.take_item(id, n)
	game.ground_items.append({"pos": p.position + Vector3(0.4, 0, 0.4), "id": id, "n": n})
	return true
