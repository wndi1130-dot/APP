extends "res://addons/gut/test.gd"
## The ground things' meshes in chunks of MapView.GROUND_CHUNK cells a side (코디
## 11-07 23:5x: per chunk a body and a rim mesh, instead of one a floor): a pick-up,
## a drop or moved furniture makes again only the chunks whose things changed, and
## what is drawn is always what a fresh full build draws (ground_fingerprint). A
## thing across a chunk edge is drawn once, whole, with its whole rim. The new
## names are read with get()/has_method(), so this file still runs (and fails)
## before map_view.gd has them.

const FieldGame = preload("res://game/field_game.gd")
const FieldGrid = preload("res://game/world/field_grid.gd")
const GroundLook = preload("res://game/world/ground_look.gd")
const GroundModels = preload("res://game/world/ground_models.gd")

var game


func before_each() -> void:
	game = FieldGame.new()
	game.opts = {"seed": 17, "raiders": false, "auto_pause": false}
	add_child_autofree(game)
	game.set_process(false)
	game.zombies.list.clear()
	game.pending_spawn.clear()
	game.ground_items.clear()
	# Open floor four chunks wide, independent of this stop's furniture.
	game.view.grid = FieldGrid.new(64, 40)
	game.view.levels = {0: game.view.grid}


func _ready_api() -> bool:
	var ok: bool = game.view.get("ground_chunk_nodes") is Dictionary and game.view.get("ground_rebuild") is Dictionary \
		and game.view.has_method("ground_fingerprint") and game.view.has_method("reset_ground") and int(game.view.get("GROUND_CHUNK")) > 0
	assert_true(ok, "map_view draws the ground things in chunks (ground_chunk_nodes, ground_rebuild, ground_fingerprint, reset_ground, GROUND_CHUNK)")
	return ok


func _row(id: String, cell: Vector2i, lv: int = 0) -> Dictionary:
	return {"id": id, "n": 1, "pos": game.lift(cell, lv)}


## A triple in each of three chunks and a pair in a fourth.
func _spread() -> Array:
	var rows: Array = []
	for cell: Vector2i in [Vector2i(5, 5), Vector2i(21, 5), Vector2i(5, 21)]:
		for id: String in ["knife", "shirt_cotton", "can_beans"]:
			rows.append(_row(id, cell))
	for id: String in ["coat_long", "plank"]:
		rows.append(_row(id, Vector2i(37, 21)))
	return rows


## The fingerprint after the same list is drawn by a fresh full build.
func _fresh_fingerprint() -> int:
	game.view.reset_ground()
	game.view.update_ground(game.ground_items)
	return int(game.view.ground_fingerprint())


func _chunk_meshes() -> Dictionary:
	var out: Dictionary = {}
	var nodes: Dictionary = game.view.get("ground_chunk_nodes")
	for key: Variant in nodes:
		var node: MeshInstance3D = nodes[key]
		out[key] = [node.mesh, (node.get_node("Rim") as MeshInstance3D).mesh]
	return out


func test_one_pick_makes_one_chunk_again_and_leaves_the_others() -> void:
	if not _ready_api():
		return
	game.ground_items.assign(_spread())
	game.view.update_ground(game.ground_items)
	assert_eq((game.view.get("ground_chunk_nodes") as Dictionary).size(), 4, "four chunks hold things")
	var before: Dictionary = _chunk_meshes()
	game.ground_items.remove_at(4)  # the shirt of the second triple
	game.view.update_ground(game.ground_items)
	assert_eq(int(game.view.ground_rebuild["chunks"]), 1, "one chunk made again")
	var after: Dictionary = _chunk_meshes()
	var kept: int = 0
	for key: Variant in before:
		if after.has(key) and is_same(before[key][0], after[key][0]) and is_same(before[key][1], after[key][1]):
			kept += 1
	assert_eq(kept, 3, "the other three chunks keep their meshes")
	var fingerprint: int = int(game.view.ground_fingerprint())
	assert_eq(_fresh_fingerprint(), fingerprint, "as a fresh full build draws it")


func test_a_drop_and_a_fallen_mans_gear_make_one_chunk_each() -> void:
	if not _ready_api():
		return
	game.ground_items.assign(_spread())
	game.view.update_ground(game.ground_items)
	game.ground_items.append(_row("jar_jam", Vector2i(50, 35)))
	game.view.update_ground(game.ground_items)
	assert_eq(int(game.view.ground_rebuild["chunks"]), 1, "a drop on an empty chunk")
	for id: String in ["coat_long", "shirt_cotton", "knife", "can_beans", "plank"]:
		game.ground_items.append(_row(id, Vector2i(22, 6)))
	game.view.update_ground(game.ground_items)
	assert_eq(int(game.view.ground_rebuild["chunks"]), 1, "five at once next to a triple")
	var fingerprint: int = int(game.view.ground_fingerprint())
	assert_eq(_fresh_fingerprint(), fingerprint)


func test_picks_drops_and_furniture_in_any_order_draw_as_a_full_build() -> void:
	if not _ready_api():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 1107
	game.ground_items.assign(_spread())
	game.view.update_ground(game.ground_items)
	for step: int in 24:
		var roll: int = rng.randi_range(0, 3)
		if roll == 0 and not game.ground_items.is_empty():
			game.ground_items.remove_at(rng.randi_range(0, game.ground_items.size() - 1))
		elif roll == 1:
			var cell := Vector2i(rng.randi_range(1, 62), rng.randi_range(1, 38))
			game.ground_items.append(_row(["knife", "coat_long", "can_beans", "plank", "oats"][rng.randi_range(0, 4)], cell))
		elif roll == 2:
			var c := Vector2i(rng.randi_range(0, 63), rng.randi_range(0, 39))
			var solid: int = FieldGrid.Solid.LOW if game.view.grid.solid_at(c) == FieldGrid.Solid.NONE else FieldGrid.Solid.NONE
			game.view.grid.set_solid(c, solid)
			game.view.grid.refresh_cell(c)
		else:
			# Somebody drops what he carries where three already lie.
			var at: Vector3 = game.ground_items[0]["pos"] if not game.ground_items.is_empty() else game.lift(Vector2i(9, 9), 0)
			for id: String in ["knife", "can_beans"]:
				game.ground_items.append({"id": id, "n": 1, "pos": at})
		game.view.update_ground(game.ground_items)
		var drawn: Dictionary = game.view.drawn_ground(game.ground_items).duplicate(true)
		var fingerprint: int = int(game.view.ground_fingerprint())
		assert_eq(_fresh_fingerprint(), fingerprint, "step %d" % step)
		assert_eq(game.view.drawn_ground(game.ground_items), drawn, "step %d: the same table to pick from" % step)


func test_a_thing_across_a_chunk_edge_is_drawn_once_with_its_whole_rim() -> void:
	if not _ready_api():
		return
	var chunk: int = int(game.view.get("GROUND_CHUNK"))
	# A long coat near the far side of the first chunk's last cell reaches over the edge.
	var near_edge: Dictionary = _row("coat_long", Vector2i(chunk - 1, 5))
	near_edge["pos"] += Vector3(0.4, 0, 0)
	game.ground_items.assign([near_edge])
	game.view.update_ground(game.ground_items)
	var drawn: Dictionary = game.view.drawn_ground(game.ground_items)
	assert_eq(drawn.size(), 1)
	var piece: Dictionary = drawn[0]
	var nodes: Dictionary = game.view.get("ground_chunk_nodes")
	assert_eq(nodes.size(), 1, "one chunk holds it")
	var model: String = piece["model"]
	var expected: int = (GroundModels.template(model)["flat_vertices"] as PackedVector3Array).size() if not model.is_empty() else 36
	var body_vertices: int = 0
	var rim_points := PackedVector3Array()
	for key: Variant in nodes:
		var node: MeshInstance3D = nodes[key]
		if node.mesh != null:
			body_vertices += (node.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		var rim_mesh: Mesh = (node.get_node("Rim") as MeshInstance3D).mesh
		if rim_mesh != null:
			rim_points.append_array(rim_mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array)
	assert_eq(body_vertices, expected, "drawn once, whole")
	assert_eq(rim_points.size(), 6, "one rim quad, whole")
	var lo: float = INF
	var hi: float = -INF
	for point: Vector3 in rim_points:
		var world: Vector3 = (nodes.values()[0] as MeshInstance3D).global_transform * point
		lo = minf(lo, world.x)
		hi = maxf(hi, world.x)
	assert_lt(lo, float(chunk), "the rim starts in the first chunk")
	assert_gt(hi, float(chunk), "and runs over the edge, not cut there")


func test_other_floors_and_far_furniture_leave_their_chunks() -> void:
	if not _ready_api():
		return
	var upper := Node3D.new()
	add_child_autofree(upper)
	game.view.level_roots[1] = upper
	game.view.levels[1] = FieldGrid.new(64, 40)
	var rows: Array = _spread()
	rows.append(_row("can_beans", Vector2i(5, 5), 1))
	rows.append(_row("knife", Vector2i(5, 5), 1))
	game.ground_items.assign(rows)
	game.view.update_ground(game.ground_items)
	game.ground_items.remove_at(game.ground_items.size() - 1)
	game.view.update_ground(game.ground_items)
	assert_eq(int(game.view.ground_rebuild["chunks"]), 1, "a pick upstairs: the upper chunk only")
	var c := Vector2i(22, 5)
	game.view.grid.set_solid(c, FieldGrid.Solid.LOW)
	game.view.grid.refresh_cell(c)
	game.view.update_ground(game.ground_items)
	assert_lte(int(game.view.ground_rebuild["chunks"]), 1, "furniture by the second triple: that chunk at most")
	var fingerprint: int = int(game.view.ground_fingerprint())
	assert_eq(_fresh_fingerprint(), fingerprint)


func test_the_same_list_makes_nothing_again() -> void:
	if not _ready_api():
		return
	game.ground_items.assign(_spread())
	game.view.update_ground(game.ground_items)
	var before: Dictionary = _chunk_meshes()
	game.ground_items.assign(_spread())  # equal rows, new dictionaries
	game.view.update_ground(game.ground_items)
	var after: Dictionary = _chunk_meshes()
	for key: Variant in before:
		assert_true(is_same(before[key][0], after[key][0]), "chunk %s kept" % str(key))
