extends "res://addons/gut/test.gd"
## Laying the ground things again after a pick-up, a drop or a moved piece of
## furniture (코디 11-07 23:5x 「바뀐 칸만 다시 짓기」): a warm layout reuses every
## thing whose own spot, earlier neighbours and walls are as they were, searches
## only the rest, and always comes out exactly as a cold full lay
## (GroundLook.pieces). The layout lives in ground_layout.gd; it is loaded, not
## preloaded, so this file still runs (and fails) before that script exists.

const GroundLook = preload("res://game/world/ground_look.gd")
const FieldGrid = preload("res://game/world/field_grid.gd")
const LAYOUT_PATH: String = "res://game/world/ground_layout.gd"
const THINGS: Array[String] = [
	"knife", "shirt_cotton", "can_beans", "coat_long", "plank", "oats", "jar_jam", "axe",
	"cloth", "note_map", "bottle_spirit", "core_engine", "ammo_craft", "food_pack",
]

var _walls: Dictionary = {}  # Vector3i(x, y, lv) -> true


func before_each() -> void:
	_walls = {}


func _blocked(cell: Vector2i, lv: int) -> bool:
	return _walls.has(Vector3i(cell.x, cell.y, lv))


func _layout() -> Object:
	assert_true(ResourceLoader.exists(LAYOUT_PATH), "ground_layout.gd lays the ground things and keeps what it laid")
	if not ResourceLoader.exists(LAYOUT_PATH):
		return null
	var script: Script = load(LAYOUT_PATH)
	return script.new() if script != null else null


## Groups of things four cells apart (no group can reach another), on two floors:
## a triple, a pair, a single, a cell of four (the fourth stays off the ground),
## and walls round some of them.
func _rows() -> Array:
	var rows: Array = []
	var index: int = 0
	for lv: int in [0, 1]:
		for group: int in 6:
			var cell := Vector2i(4 + (group % 3) * 4, 4 + floori(float(group) / 3.0) * 4)
			var count: int = [3, 2, 1, 4, 3, 1][group]
			for k: int in count:
				var pos: Vector3 = FieldGrid.center(cell) + Vector3(0, lv * GroundLook.LEVEL_H, 0)
				rows.append({"id": THINGS[index % THINGS.size()], "n": 1, "pos": pos})
				index += 1
			if group % 2 == 1:
				_walls[Vector3i(cell.x + 1, cell.y, lv)] = true
	return rows


func _cold(rows: Array) -> Array:
	return GroundLook.pieces(rows, _blocked)


func test_a_cold_build_is_the_full_lay() -> void:
	var layout: Object = _layout()
	if layout == null:
		return
	var rows: Array = _rows()
	var cold: Array = _cold(rows)
	assert_eq(layout.build(rows, _blocked), cold)
	assert_eq(cold.size(), 26, "13 a floor: the fourth of four is never laid")
	assert_eq(int(layout.searched.size()), cold.size(), "every laid thing searched once")
	assert_eq(int(layout.widened), cold.size(), "every rim worked out once")


func test_the_same_list_again_searches_nothing() -> void:
	var layout: Object = _layout()
	if layout == null:
		return
	var rows: Array = _rows()
	layout.build(rows, _blocked)
	assert_eq(layout.build(rows, _blocked), _cold(rows))
	assert_eq(layout.searched.size(), 0, "nothing moved, nothing searched")
	assert_eq(int(layout.widened), 0, "no rim width worked out again")


func test_warm_builds_match_cold_after_each_pick_in_three_orders() -> void:
	for order: int in 3:
		var layout: Object = _layout()
		if layout == null:
			return
		_walls = {}
		var rows: Array = _rows()
		layout.build(rows, _blocked)
		var rng := RandomNumberGenerator.new()
		rng.seed = 550 + order
		while not rows.is_empty():
			var at: int = 0 if order == 0 else (rows.size() - 1 if order == 1 else rng.randi_range(0, rows.size() - 1))
			rows.remove_at(at)
			assert_eq(layout.build(rows, _blocked), _cold(rows), "order %d, %d left" % [order, rows.size()])


func test_a_pick_searches_only_its_own_group() -> void:
	var layout: Object = _layout()
	if layout == null:
		return
	var rows: Array = _rows()
	layout.build(rows, _blocked)
	# The first row: list numbers behind it all move up one, the things do not.
	var cell: Vector2i = FieldGrid.cell_of(rows[0]["pos"])
	rows.remove_at(0)
	assert_eq(layout.build(rows, _blocked), _cold(rows))
	assert_gt(layout.searched.size(), 0, "the two left on that cell are laid again")
	assert_lte(layout.searched.size(), 2)
	for entry: Dictionary in layout.searched:
		assert_eq(entry["cell"], cell, "only that cell's things are searched")
		assert_eq(entry["lv"], 0, "never the other floor's")


func test_drops_one_and_a_dead_mans_gear_match_cold() -> void:
	var layout: Object = _layout()
	if layout == null:
		return
	var rows: Array = _rows()
	layout.build(rows, _blocked)
	rows.append({"id": "can_beans", "n": 1, "pos": FieldGrid.center(Vector2i(20, 20))})
	assert_eq(layout.build(rows, _blocked), _cold(rows))
	assert_eq(layout.searched.size(), 1, "one dropped alone: one searched")
	for id: String in ["coat_long", "shirt_cotton", "knife", "can_beans", "plank"]:
		rows.append({"id": id, "n": 1, "pos": FieldGrid.center(Vector2i(8, 4))})
	assert_eq(layout.build(rows, _blocked), _cold(rows), "a fallen man's things on a busy cell")


func test_a_wall_change_matches_cold_and_searches_only_near_it() -> void:
	var layout: Object = _layout()
	if layout == null:
		return
	var rows: Array = _rows()
	layout.build(rows, _blocked)
	_walls[Vector3i(4, 5, 0)] = true
	assert_eq(layout.build(rows, _blocked), _cold(rows), "furniture moved next to the first triple")
	for entry: Dictionary in layout.searched:
		assert_eq(entry["cell"], Vector2i(4, 4))
		assert_eq(entry["lv"], 0)
	_walls.erase(Vector3i(4, 5, 0))
	assert_eq(layout.build(rows, _blocked), _cold(rows), "and moved away again")


func test_identical_things_on_one_cell_keep_their_own_places() -> void:
	var layout: Object = _layout()
	if layout == null:
		return
	var rows: Array = []
	for i: int in 4:
		rows.append({"id": "can_beans", "n": 1, "pos": FieldGrid.center(Vector2i(6, 6))})
	layout.build(rows, _blocked)
	rows.remove_at(1)
	assert_eq(layout.build(rows, _blocked), _cold(rows), "the fourth comes onto the ground in the gap")
	rows.clear()
	assert_eq(layout.build(rows, _blocked), [], "an empty list lays nothing")
	assert_eq(layout.searched.size(), 0)


func test_glints_and_rim_widths_follow_the_cold_lay() -> void:
	var layout: Object = _layout()
	if layout == null:
		return
	var rows: Array = _rows()
	rows.append({"id": "knife", "n": 1, "pos": FieldGrid.center(Vector2i(4, 4)), "glint": true})
	layout.build(rows, _blocked)
	rows[rows.size() - 1].erase("glint")
	assert_eq(layout.build(rows, _blocked), _cold(rows), "a glint found where three lie: the cell stays at three")
	# Narrowed rims next to a removed thing widen again, as the cold lay has them.
	rows.remove_at(1)
	var warm: Array = layout.build(rows, _blocked)
	var cold: Array = _cold(rows)
	assert_eq(warm.size(), cold.size())
	for i: int in mini(warm.size(), cold.size()):
		assert_eq(float(warm[i]["rim"]), float(cold[i]["rim"]), "rim %d" % i)
	assert_gt(int(layout.widened), 0, "the removed thing's neighbours worked out again")
	assert_lt(int(layout.widened), warm.size(), "not every rim")
