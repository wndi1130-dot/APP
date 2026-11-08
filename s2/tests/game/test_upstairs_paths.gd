extends GutTest
## Upstairs in one house, a tap on another house's upper floor walks down this
## house's stairs, across the ground and up the other house's (find_path once
## looked only at the stairs of the house it started in, and on the same floor
## not at stairs at all: the walk stopped at the wall). A tap on a box stands on a
## side of it the walker can get to, the nearest by the walk (go_and_do once took
## the side nearest in a straight line, a pocket boxed in by furniture).

const FieldGame = preload("res://game/field_game.gd")
const FieldGrid = preload("res://game/world/field_grid.gd")
const SearchRules = preload("res://game/sim/search_rules.gd")

const A_STAIR := Vector2i(3, 3)    # house A, ground <-> first floor
const B_STAIR := Vector2i(21, 3)   # house B, ground <-> first floor
const B_UP := Vector2i(26, 8)      # house B, first <-> second floor

var game


func before_each() -> void:
	game = FieldGame.new()
	game.opts = {"seed": 17, "raiders": false, "auto_pause": false}
	add_child_autofree(game)
	game.set_process(false)
	game.zombies.list.clear()
	game.pending_spawn.clear()


## Two houses on open ground (A: x 2..9, B: x 20..27, y 2..9), each with a first
## floor reached by its own stair; B goes up once more. Upstairs, outside the
## houses, is open air. A room on A's level with no stair (x 12..16) is reached by
## nothing.
func _two_houses() -> void:
	var size := Vector2i(32, 12)
	var ground := FieldGrid.new(size.x, size.y)
	var first := FieldGrid.new(size.x, size.y)
	var second := FieldGrid.new(size.x, size.y)
	for g: FieldGrid in [first, second]:
		for y in size.y:
			for x in size.x:
				g.set_solid(Vector2i(x, y), FieldGrid.Solid.AIR)
	for y in range(2, 10):
		for x in range(2, 10):
			first.set_solid(Vector2i(x, y), FieldGrid.Solid.NONE)
		for x in range(12, 17):
			first.set_solid(Vector2i(x, y), FieldGrid.Solid.NONE)
		for x in range(20, 28):
			first.set_solid(Vector2i(x, y), FieldGrid.Solid.NONE)
			second.set_solid(Vector2i(x, y), FieldGrid.Solid.NONE)
	for g: FieldGrid in [ground, first, second]:
		g.refresh_paths()
	game.grid = ground
	game.levels.clear()
	game.levels[0] = ground
	game.levels[1] = first
	game.levels[2] = second
	game.stairs.clear()
	game.stairs.append({"cell": A_STAIR, "low": 0, "high": 1, "ladder": false})
	game.stairs.append({"cell": B_STAIR, "low": 0, "high": 1, "ladder": false})
	game.stairs.append({"cell": B_UP, "low": 1, "high": 2, "ladder": false})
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


func test_upstairs_to_another_houses_upstairs_goes_down_and_up() -> void:
	_two_houses()
	var to: Vector3 = game.lift(Vector2i(24, 6), 1)
	var path: PackedVector3Array = game.find_path(game.lift(Vector2i(6, 6), 1), to)
	assert_true(_reaches(path, to), "the walk gets there")
	assert_eq(_stairs_taken(path), [[A_STAIR, 1, 0], [B_STAIR, 0, 1]], "down A's stair, up B's")


func test_upstairs_to_a_floor_higher_in_another_house() -> void:
	_two_houses()
	var to: Vector3 = game.lift(Vector2i(22, 7), 2)
	var path: PackedVector3Array = game.find_path(game.lift(Vector2i(6, 6), 1), to)
	assert_true(_reaches(path, to))
	assert_eq(_stairs_taken(path), [[A_STAIR, 1, 0], [B_STAIR, 0, 1], [B_UP, 1, 2]])


func test_from_the_top_down_to_another_houses_first_floor() -> void:
	_two_houses()
	var to: Vector3 = game.lift(Vector2i(5, 8), 1)
	var path: PackedVector3Array = game.find_path(game.lift(Vector2i(23, 5), 2), to)
	assert_true(_reaches(path, to))
	assert_eq(_stairs_taken(path), [[B_UP, 2, 1], [B_STAIR, 1, 0], [A_STAIR, 0, 1]])


func test_ground_to_the_top_takes_the_same_stairs_as_before() -> void:
	_two_houses()
	var to: Vector3 = game.lift(Vector2i(22, 7), 2)
	var path: PackedVector3Array = game.find_path(game.lift(Vector2i(14, 10), 0), to)
	assert_true(_reaches(path, to))
	assert_eq(_stairs_taken(path), [[B_STAIR, 0, 1], [B_UP, 1, 2]])


func test_a_room_no_stair_reaches_still_ends_as_near_as_the_floor_allows() -> void:
	_two_houses()
	var to: Vector3 = game.lift(Vector2i(14, 6), 1)
	var path: PackedVector3Array = game.find_path(game.lift(Vector2i(6, 6), 1), to)
	assert_false(_reaches(path, to))
	assert_eq(_stairs_taken(path), [], "no stair leads there: no stairs taken")
	for point: Vector3 in path:
		assert_eq(game.level_of(point), 1, "it stays on the floor it started on")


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
	var walk: PackedVector3Array = game.find_path(p.position, game.lift(stand, 0))
	assert_true(_reaches(walk, game.lift(stand, 0)), "a side the walk gets to")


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


## The boxes upstairs in other houses that a tap walks to, from `start`: the walk
## ends near enough to open each (houses_03, the stop the play bot runs).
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
		if not p.path.is_empty() and town.level_of(p.path[-1]) == lv and p.path[-1].distance_to(at) <= town.actions.REACH:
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
