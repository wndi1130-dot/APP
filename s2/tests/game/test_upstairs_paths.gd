extends GutTest
## Upstairs in one house, a tap on another house's upper floor walks down this
## house's stairs, across the ground and up the other house's (find_path once
## looked only at the stairs of the house it started in, and on the same floor
## not at stairs at all: the walk stopped at the wall). The dead and the squad
## take the same way after a target. A way whose walk to a stair is shut (a locked
## house) is tried once more without that house's stairs (its cellar's hatch outside),
## else the walk ends where it stopped, never on through a wall. A goal no run of
## stairs reaches is given up before any floor is searched. The four sides of a box
## share the walk down and up the stairs: one search of the ground for a tap. A tap on a box stands on a side of it the walker can get to, the
## nearest by the walk (go_and_do once took the side nearest in a straight line, a
## pocket boxed in by furniture); a door or a window is still used from the
## walker's side.

const FieldGame = preload("res://game/field_game.gd")
const FieldGrid = preload("res://game/world/field_grid.gd")
const SearchRules = preload("res://game/sim/search_rules.gd")

const A_STAIR := Vector2i(3, 3)    # house A, ground <-> first floor
const B_STAIR := Vector2i(21, 3)   # house B, ground <-> first floor
const B_UP := Vector2i(26, 8)      # house B, first <-> second floor
const A_CELLAR := Vector2i(5, 5)   # house A, cellar <-> ground
const B_CELLAR := Vector2i(23, 5)  # house B, cellar <-> ground
const B_HATCH := Vector2i(24, 11)  # house B's cellar <-> the yard outside its wall (only with `hatch`)

var game


## The engine's A* with its neighbour cost counted: one call per neighbour looked
## at from a cell being opened. The same octile cost as the native default.
class CountingAStar:
	extends AStarGrid2D
	var calls := 0

	func _compute_cost(a: Vector2i, b: Vector2i) -> float:
		calls += 1
		var dx := absf(a.x - b.x)
		var dy := absf(a.y - b.y)
		return maxf(dx, dy) + (sqrt(2.0) - 1.0) * minf(dx, dy)


func before_each() -> void:
	game = FieldGame.new()
	game.opts = {"seed": 17, "raiders": false, "auto_pause": false}
	add_child_autofree(game)
	game.set_process(false)
	game.zombies.list.clear()
	game.pending_spawn.clear()


## Two houses on open ground (A: x 2..9, B: x 20..27, y 2..9), each with a first
## floor reached by its own stair; B's second floor (x 23..27) by another. Upstairs,
## outside the rooms, is open air. A room on A's level with no stair (x 12..16) is
## reached by nothing. `first` stairs go into the list before the usual three (so a
## search taking the first way it finds takes them); `locked` walls B's ground
## floor in all round; `cellars` digs a cellar under each house with a stair down,
## and `hatch` a hatch from the yard into B's.
func _two_houses(first: Array = [], locked: bool = false, cellars: bool = false, hatch: bool = false) -> void:
	var size := Vector2i(32, 12)
	var ground := FieldGrid.new(size.x, size.y)
	var floor1 := FieldGrid.new(size.x, size.y)
	var floor2 := FieldGrid.new(size.x, size.y)
	var cellar := FieldGrid.new(size.x, size.y)
	for g: FieldGrid in [floor1, floor2, cellar]:
		for y in size.y:
			for x in size.x:
				g.set_solid(Vector2i(x, y), FieldGrid.Solid.AIR)
	for y in range(2, 10):
		for x in range(2, 10):
			floor1.set_solid(Vector2i(x, y), FieldGrid.Solid.NONE)
			cellar.set_solid(Vector2i(x, y), FieldGrid.Solid.NONE)
		for x in range(12, 17):
			floor1.set_solid(Vector2i(x, y), FieldGrid.Solid.NONE)
		for x in range(20, 28):
			floor1.set_solid(Vector2i(x, y), FieldGrid.Solid.NONE)
			cellar.set_solid(Vector2i(x, y), FieldGrid.Solid.NONE)
		for x in range(23, 28):
			floor2.set_solid(Vector2i(x, y), FieldGrid.Solid.NONE)
	# B's cellar runs out under its wall to a hatch in the yard (B_HATCH).
	for y in range(10, 12):
		cellar.set_solid(Vector2i(B_HATCH.x, y), FieldGrid.Solid.NONE)
	if locked:
		for i in range(19, 29):
			ground.set_solid(Vector2i(i, 1), FieldGrid.Solid.WALL)
			ground.set_solid(Vector2i(i, 10), FieldGrid.Solid.WALL)
		for i in range(1, 11):
			ground.set_solid(Vector2i(19, i), FieldGrid.Solid.WALL)
			ground.set_solid(Vector2i(28, i), FieldGrid.Solid.WALL)
	for g: FieldGrid in [ground, floor1, floor2, cellar]:
		g.refresh_paths()
	game.grid = ground
	game.levels.clear()
	game.levels[0] = ground
	game.levels[1] = floor1
	game.levels[2] = floor2
	if cellars:
		game.levels[-1] = cellar
	game.stairs.clear()
	for s: Dictionary in first:
		game.stairs.append(s)
	game.stairs.append({"cell": A_STAIR, "low": 0, "high": 1, "ladder": false})
	game.stairs.append({"cell": B_STAIR, "low": 0, "high": 1, "ladder": false})
	game.stairs.append({"cell": B_UP, "low": 1, "high": 2, "ladder": false})
	if cellars:
		game.stairs.append({"cell": A_CELLAR, "low": -1, "high": 0, "ladder": false})
		game.stairs.append({"cell": B_CELLAR, "low": -1, "high": 0, "ladder": false})
	if hatch:
		game.stairs.append({"cell": B_HATCH, "low": -1, "high": 0, "ladder": false})
	game._rooms_of.clear()


func _reaches(path: PackedVector3Array, to: Vector3) -> bool:
	return not path.is_empty() and path[-1].distance_to(to) < 0.01


## The stairs a path takes, in order: each pair of points on one cell, one level apart.
func _stairs_taken(path: PackedVector3Array) -> Array:
	var out: Array = []
	for i in range(1, path.size()):
		if FieldGrid.cell_of(path[i]) == FieldGrid.cell_of(path[i - 1]) and game.level_of(path[i]) != game.level_of(path[i - 1]):
			out.append([FieldGrid.cell_of(path[i]), game.level_of(path[i - 1]), game.level_of(path[i])])
	return out


## Every step of a path, from `start`, is walked: on one floor a straight walk the
## floor allows (clear_walk), between floors a stair on one cell, a floor apart.
static func _walked(field, path: PackedVector3Array, start: Vector3) -> bool:
	var last := start
	for point: Vector3 in path:
		var la: int = field.level_of(last)
		var lb: int = field.level_of(point)
		var ca := FieldGrid.cell_of(last)
		var cb := FieldGrid.cell_of(point)
		if la != lb:
			if ca != cb or absi(la - lb) != 1:
				return false
		elif ca != cb and not field.levels[la].clear_walk(ca, cb, false):
			return false
		last = point
	return true


func _go(from: Vector3, to: Vector3) -> PackedVector3Array:
	var path: PackedVector3Array = game.find_path(from, to)
	assert_true(_walked(game, path, from), "every step walked")
	return path


func test_upstairs_to_another_houses_upstairs_goes_down_and_up() -> void:
	_two_houses()
	var to: Vector3 = game.lift(Vector2i(24, 6), 1)
	var path := _go(game.lift(Vector2i(6, 6), 1), to)
	assert_true(_reaches(path, to), "the walk gets there")
	assert_eq(_stairs_taken(path), [[A_STAIR, 1, 0], [B_STAIR, 0, 1]], "down A's stair, up B's")


func test_upstairs_to_a_floor_higher_in_another_house() -> void:
	_two_houses()
	var to: Vector3 = game.lift(Vector2i(25, 7), 2)
	var path := _go(game.lift(Vector2i(6, 6), 1), to)
	assert_true(_reaches(path, to))
	assert_eq(_stairs_taken(path), [[A_STAIR, 1, 0], [B_STAIR, 0, 1], [B_UP, 1, 2]])


func test_from_the_top_down_to_another_houses_first_floor() -> void:
	_two_houses()
	var to: Vector3 = game.lift(Vector2i(5, 8), 1)
	var path := _go(game.lift(Vector2i(25, 5), 2), to)
	assert_true(_reaches(path, to))
	assert_eq(_stairs_taken(path), [[B_UP, 2, 1], [B_STAIR, 1, 0], [A_STAIR, 0, 1]])


func test_ground_to_the_top_takes_the_same_stairs_as_before() -> void:
	_two_houses()
	var to: Vector3 = game.lift(Vector2i(25, 7), 2)
	var path := _go(game.lift(Vector2i(14, 10), 0), to)
	assert_true(_reaches(path, to))
	assert_eq(_stairs_taken(path), [[B_STAIR, 0, 1], [B_UP, 1, 2]])


func test_cellar_to_another_houses_cellar_goes_up_and_down() -> void:
	_two_houses([], false, true)
	var to: Vector3 = game.lift(Vector2i(25, 8), -1)
	var path := _go(game.lift(Vector2i(6, 8), -1), to)
	assert_true(_reaches(path, to))
	assert_eq(_stairs_taken(path), [[A_CELLAR, -1, 0], [B_CELLAR, 0, -1]])


func test_a_ladder_is_never_taken_even_when_shorter() -> void:
	# A ladder up into B right under the goal: shorter than B's stair, never a path.
	_two_houses([{"cell": Vector2i(26, 9), "low": 0, "high": 1, "ladder": true}])
	var to: Vector3 = game.lift(Vector2i(26, 8), 1)
	var path := _go(game.lift(Vector2i(6, 6), 1), to)
	assert_true(_reaches(path, to))
	assert_eq(_stairs_taken(path), [[A_STAIR, 1, 0], [B_STAIR, 0, 1]])


func test_of_two_stairs_up_the_nearer_walk_is_taken() -> void:
	# A second stair up into B at its far corner, listed first.
	_two_houses([{"cell": Vector2i(27, 9), "low": 0, "high": 1, "ladder": false}])
	var to: Vector3 = game.lift(Vector2i(24, 6), 1)
	var path := _go(game.lift(Vector2i(6, 6), 1), to)
	assert_true(_reaches(path, to))
	assert_eq(_stairs_taken(path), [[A_STAIR, 1, 0], [B_STAIR, 0, 1]], "B's near stair, not the far one")


func test_stair_ends_off_every_room_join_nothing() -> void:
	# Two stairs up into open air (no floor within two cells of their tops): no walk
	# goes from one top to the other through the air.
	_two_houses([{"cell": Vector2i(8, 8), "low": 1, "high": 2, "ladder": false},
		{"cell": Vector2i(20, 8), "low": 1, "high": 2, "ladder": false}])
	var to: Vector3 = game.lift(Vector2i(24, 6), 1)
	var path := _go(game.lift(Vector2i(6, 6), 1), to)
	assert_true(_reaches(path, to))
	assert_eq(_stairs_taken(path), [[A_STAIR, 1, 0], [B_STAIR, 0, 1]])


## The walk keeps out of B's walled ground floor and ends on the ground beside it.
func _stops_outside_b(path: PackedVector3Array) -> void:
	for point: Vector3 in path:
		var c := FieldGrid.cell_of(point)
		assert_false(game.level_of(point) == 0 and c.x >= 19 and c.x <= 28 and c.y >= 1 and c.y <= 10, "not into B's walls")
	assert_false(path.is_empty(), "it sets off")
	if path.is_empty():
		return
	var end := FieldGrid.cell_of(path[-1])
	assert_eq(game.level_of(path[-1]), 0, "it ends on the ground")
	assert_lte(Vector2(end).distance_to(Vector2(B_STAIR)), 6.0, "beside B, as near its stair as the walk gets")


func test_a_locked_house_upstairs_is_walked_to_its_wall_and_no_further() -> void:
	_two_houses([], true)
	var to: Vector3 = game.lift(Vector2i(24, 6), 1)
	var path := _go(game.lift(Vector2i(6, 6), 1), to)
	assert_false(_reaches(path, to), "B's ground floor is shut: no way up")
	assert_eq(_stairs_taken(path), [[A_STAIR, 1, 0]], "down A's stair, then as near as the walk gets")
	_stops_outside_b(path)
	# From the ground too (the way straight up was cut the same way): it stops outside.
	path = _go(game.lift(Vector2i(14, 10), 0), to)
	assert_false(_reaches(path, to))
	assert_eq(_stairs_taken(path), [])
	_stops_outside_b(path)


func test_a_locked_houses_cellar_is_walked_to_by_its_hatch_outside() -> void:
	_two_houses([], true, true, true)
	var to: Vector3 = game.lift(Vector2i(25, 5), -1)
	# The stair inside B is nearer in a line; its walk stops at B's wall.
	var path := _go(game.lift(Vector2i(14, 10), 0), to)
	assert_true(_reaches(path, to), "round by the hatch in the yard")
	assert_eq(_stairs_taken(path), [[B_HATCH, 0, -1]])
	path = _go(game.lift(Vector2i(6, 6), 1), to)
	assert_true(_reaches(path, to), "from A's first floor too")
	assert_eq(_stairs_taken(path), [[A_STAIR, 1, 0], [B_HATCH, 0, -1]])


func test_a_box_tap_searches_the_ground_once_for_its_four_sides() -> void:
	_two_houses()
	var box := Vector2i(24, 6)
	var floor1: FieldGrid = game.levels[1]
	floor1.set_solid(box, FieldGrid.Solid.LOW)
	floor1.refresh_paths()
	game._rooms_of.clear()
	var ground := _counting(game.grid)
	var from: Vector3 = game.lift(Vector2i(6, 6), 1)
	var one := _go(from, game.lift(box + Vector2i(-1, 0), 1))
	assert_true(_reaches(one, game.lift(box + Vector2i(-1, 0), 1)))
	var for_one := ground.calls
	assert_gt(for_one, 0, "one walk searches the ground once")
	ground.calls = 0
	var p = game.player
	p.position = from
	var stand: Dictionary = game.actions._stand_for(p, "container", game.lift(box, 1))
	assert_true(_reaches(stand["path"], stand["at"]), "the walk to the side it stands on")
	assert_true(_walked(game, stand["path"], from))
	assert_lte(ground.calls, for_one + for_one / 2, "four sides, the ground searched about once")


func test_a_room_nothing_leads_to_is_given_up_without_searching_the_ground() -> void:
	_two_houses()
	var counts: Dictionary = {}
	for lv: int in game.levels:
		counts[lv] = _counting(game.levels[lv])
	var to: Vector3 = game.lift(Vector2i(14, 6), 1)
	var path := _go(game.lift(Vector2i(6, 6), 1), to)
	assert_false(_reaches(path, to))
	assert_eq(_stairs_taken(path), [], "no stair leads there: no stairs taken")
	for point: Vector3 in path:
		assert_eq(game.level_of(point), 1, "it stays on the floor it started on")
	assert_eq((counts[0] as CountingAStar).calls, 0, "not a cell of the ground searched")
	assert_eq((counts[2] as CountingAStar).calls, 0)
	assert_lte((counts[1] as CountingAStar).calls, 8 * 8 * 8, "upstairs, only A's room (8 x 8 cells, 8 neighbours)")


func test_a_stair_added_later_is_taken() -> void:
	_two_houses()
	var to: Vector3 = game.lift(Vector2i(14, 6), 1)
	assert_false(_reaches(game.find_path(game.lift(Vector2i(6, 6), 1), to), to))
	game.stairs.append({"cell": Vector2i(15, 9), "low": 0, "high": 1, "ladder": false})
	var path := _go(game.lift(Vector2i(6, 6), 1), to)
	assert_true(_reaches(path, to), "the new stair leads there")
	assert_eq(_stairs_taken(path), [[A_STAIR, 1, 0], [Vector2i(15, 9), 0, 1]])


func test_the_dead_upstairs_follow_up_another_houses_stairs() -> void:
	_two_houses()
	var to: Vector3 = game.lift(Vector2i(24, 6), 1)
	var z: Dictionary = game.zombies.spawn("dead", game.lift(Vector2i(6, 6), 1), {"target": to})
	game.zombies._move(z, 0.05)
	var path: PackedVector3Array = z["path"]
	assert_true(_reaches(path, to), "a way after the target")
	assert_eq(_stairs_taken(path), [[A_STAIR, 1, 0], [B_STAIR, 0, 1]])
	assert_eq(float(z.get("no_way_t", 0.0)), 0.0)


func test_the_dead_before_a_locked_house_wait_and_look_again_later() -> void:
	_two_houses([], true)
	var to: Vector3 = game.lift(Vector2i(24, 6), 1)
	var z: Dictionary = game.zombies.spawn("dead", game.lift(Vector2i(6, 6), 1), {"target": to})
	game.zombies._move(z, 0.05)
	assert_false(_reaches(z["path"], to))
	assert_gt(float(z.get("no_way_t", 0.0)), 0.0, "no way: it waits before it asks again")


## A box on the ground between furniture (north and south of it), its west side a
## pocket shut in by walls, so only its east side is walked to. The walker comes
## from the west, where the pocket is nearer in a straight line. The cells by the
## pocket's corners stay open: a walk that cannot get into the pocket stops there,
## out of reach of the box. With `north_open` the north side is open too but is
## walked to only round the box, from the east (a wall runs along its north).
func _box_by_a_pocket(north_open: bool = false) -> Dictionary:
	_two_houses()
	var g: FieldGrid = game.grid
	var box := Vector2i(14, 6)
	g.set_solid(box, FieldGrid.Solid.LOW)
	g.set_solid(Vector2i(14, 7), FieldGrid.Solid.LOW)
	g.set_solid(Vector2i(14, 5), FieldGrid.Solid.NONE if north_open else FieldGrid.Solid.LOW)
	for c: Vector2i in [Vector2i(12, 6), Vector2i(13, 5), Vector2i(13, 7)]:
		g.set_solid(c, FieldGrid.Solid.WALL)
	if north_open:
		for x in range(10, 18):
			g.set_solid(Vector2i(x, 4), FieldGrid.Solid.WALL)
		g.set_solid(Vector2i(17, 5), FieldGrid.Solid.WALL)
	g.refresh_paths()
	game._rooms_of.clear()
	game.data["containers"]["pocket_box"] = {"id": "pocket_box", "cell": box, "level": 0, "items": []}
	return {"key": "pocket_box", "cell": box, "pocket": Vector2i(13, 6), "east": Vector2i(15, 6)}


func test_a_box_tap_stands_on_a_side_the_walk_reaches() -> void:
	var site := _box_by_a_pocket()
	var p = game.player
	p.position = game.lift(Vector2i(4, 6), 0)
	game.actions.go_and_do(p, "container", site["key"], game.lift(site["cell"], 0))
	assert_false(p.path.is_empty(), "it sets off")
	if p.path.is_empty():
		return
	var stand: Vector2i = FieldGrid.cell_of(p.path[-1])
	assert_ne(stand, site["pocket"], "not into the shut-in pocket")
	assert_eq(absi(stand.x - site["cell"].x) + absi(stand.y - site["cell"].y), 1, "beside the box")
	assert_lte(p.path[-1].distance_to(game.lift(site["cell"], 0)), game.actions.REACH, "near enough to open it")
	assert_true(_walked(game, p.path, p.position), "a side the walk gets to")


func test_a_box_tap_takes_the_side_nearest_by_the_walk() -> void:
	var site := _box_by_a_pocket(true)
	var p = game.player
	# From the west the north side is nearer in a line, but the walk there goes
	# round by the east side, which is nearer to walk to.
	p.position = game.lift(Vector2i(4, 6), 0)
	game.actions.go_and_do(p, "container", site["key"], game.lift(site["cell"], 0))
	assert_false(p.path.is_empty())
	if p.path.is_empty():
		return
	assert_eq(FieldGrid.cell_of(p.path[-1]), site["east"])


func test_a_door_or_window_is_still_used_from_the_walkers_side() -> void:
	var site := _box_by_a_pocket()
	var p = game.player
	p.position = game.lift(Vector2i(4, 6), 0)
	var ok: bool = game.actions.has_method("_stand_for")
	assert_true(ok, "go_and_do picks where to stand in _stand_for")
	if not ok:
		return
	var at: Vector3 = game.lift(site["cell"], 0)
	for kind: String in ["door", "window"]:
		assert_eq(FieldGrid.cell_of(game.actions._stand_for(p, kind, at)["at"]), site["pocket"], "%s: the walker's side" % kind)
	for kind: String in ["container", "spot", "manhole"]:
		assert_eq(FieldGrid.cell_of(game.actions._stand_for(p, kind, at)["at"]), site["east"], "%s: the side walked to" % kind)


## The engine's A* of a floor swapped for one that counts what it looks at.
func _counting(g: FieldGrid) -> CountingAStar:
	var native: AStarGrid2D = g.people_path
	var counting := CountingAStar.new()
	counting.region = native.region
	counting.cell_size = native.cell_size
	counting.diagonal_mode = native.diagonal_mode
	counting.default_compute_heuristic = native.default_compute_heuristic
	counting.default_estimate_heuristic = native.default_estimate_heuristic
	counting.update()
	for y in range(native.region.position.y, native.region.end.y):
		for x in range(native.region.position.x, native.region.end.x):
			counting.set_point_solid(Vector2i(x, y), native.is_point_solid(Vector2i(x, y)))
	g.people_path = counting
	return counting


## The boxes upstairs in other houses that a tap walks to, from `start`: every step
## walked and the walk ends near enough to open each (houses_03, the stop the play
## bot runs).
func _tapped_to(town, start: Vector3, own_house: int) -> Array:
	var out: Array = []
	var p = town.player
	var keys: Array = town.data["containers"].keys()
	keys.sort()
	for key in keys:
		var box: Dictionary = town.data["containers"][key]
		var lv: int = int(box.get("level", 0))
		var house: int = int(box.get("building", -1))
		if lv < 1 or house < 0 or house == own_house or not SearchRules.can_search(box) or box.has("pick"):
			continue
		var at: Vector3 = town.lift(box["cell"], lv)
		if start.distance_to(at) <= town.actions.REACH + 1.0:
			continue
		p.position = start
		p.stop()
		town.actions.go_and_do(p, "container", key, at)
		if not p.path.is_empty() and town.level_of(p.path[-1]) == lv and p.path[-1].distance_to(at) <= town.actions.REACH \
				and _walked(town, p.path, start):
			out.append(key)
		p.stop()
		p.brain.erase("goal")
	return out


func test_houses_03_upstairs_taps_reach_what_ground_taps_reach() -> void:
	var town = FieldGame.new()
	town.opts = {"seed": 575, "place": "houses_03", "raiders": false, "auto_pause": false}
	add_child_autofree(town)
	town.set_process(false)
	town.zombies.list.clear()
	town.pending_spawn.clear()
	var stair: Dictionary = {}
	for s: Dictionary in town.stairs:
		if not s["ladder"] and int(s["low"]) == 0 and int(s["high"]) == 1 and town.levels[1].building_at(s["cell"]) >= 0:
			stair = s
			break
	assert_false(stair.is_empty(), "a house with a stair up")
	if stair.is_empty():
		return
	var own: int = town.levels[1].building_at(stair["cell"])
	var from_ground: Array = _tapped_to(town, town.lift(stair["cell"], 0), own)
	var from_upstairs: Array = _tapped_to(town, town.lift(stair["cell"], 1), own)
	assert_gt(from_ground.size(), 20, "boxes upstairs in other houses, reached from the ground")
	assert_eq(from_upstairs, from_ground, "from the top of the stair the same boxes are reached")
