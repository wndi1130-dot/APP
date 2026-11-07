extends RefCounted
## PC 시험판. FieldMaps.ids()/has()의 노선 등록 규칙 밖에 둔다.
const Join = preload("res://game/world/map_join.gd")
const Lots = preload("res://game/world/town_wide_lots.gd")
const Grid = preload("res://game/world/field_grid.gd")
const West = preload("res://game/world/maps/houses_01.gd")
const East = preload("res://game/world/maps/houses_06.gd")
const PLACE_ID := "_town_wide_proto"
const GAP := 4
const BODY_HEIGHT := 200


static func sources() -> Array:
	return [West.build(), East.build()]


static func layout(raws: Array) -> Array:
	return [Vector2i.ZERO, Vector2i(raws[0]["grid"].width + GAP, 0)]


static func build() -> Dictionary:
	return assemble(sources())


static func assemble(raws: Array) -> Dictionary:
	var positions := layout(raws)
	var d := Join.join(raws, positions)
	if d.has("error"):
		return d
	d["place_id"] = PLACE_ID
	d["place_kind"] = "houses"
	var blocks: Array[Rect2i] = []
	for i in range(raws.size()):
		var source: Grid = raws[i]["grid"]
		blocks.append(Rect2i(positions[i], Vector2i(source.width, source.height)))
	d = Lots.append_rows(d, blocks, BODY_HEIGHT)
	if d.has("error"):
		return d
	var g: Grid = d["grid"]
	var west: Grid = raws[0]["grid"]
	# 블록 사이 빈 4칸만 길로 칠한다. 물은 이 눈 둑에서 끝나고 길은 옆길로 이어진다.
	for y in range(g.height):
		for x in range(west.width, west.width + GAP):
			g.floor[g.index(Vector2i(x, y))] = Grid.Floor.ROAD
	# 역 철길은 동쪽 블록에서 비운 기존 철길 줄을 지나 동쪽 끝까지 연속한다.
	for y in range(west.height):
		if west.floor_at(Vector2i(west.width - 1, y)) == Grid.Floor.RAIL:
			for x in range(west.width, g.width):
				g.floor[g.index(Vector2i(x, y))] = Grid.Floor.RAIL
	return d
