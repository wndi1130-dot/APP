extends SceneTree
## 봇 놀이 기록 모아 보기. --in 아래(하위 폴더 포함) 봇 기록 JSON(wide_proto_record.gd summary() 꼴)을
## 지도·씨앗별로 묶어 --out에 summary.md·summary.svg·summary.png를 쓴다. 놀이 코드·기록 꼴은 건드리지 않는다.
## 쓰는 법: godot --headless --path s2 -s res://tools/_wide_bot_summary.gd -- --in=<절대 폴더> --out=<절대 폴더>
## 판단(읽기·묶기·평균·비율·SVG 글)은 정적 함수다. 디스크를 만지는 것은 list_json_files·read_entries·write_atomic·run뿐이다.
## 종료 값: 0 판 1개 이상, 2 인자, 3 입력 폴더 없음, 4 출력 쓰기 실패, 5 읽은 판 없음(그래도 세 파일은 쓴다).
## 마지막 줄: WIDE_SUMMARY_DONE runs=<남긴 판> maps=<지도> skipped=<읽지 못한 파일 + 버린 중복>

const MAP_ORDER := ["houses_03", "_town_wide_proto"]
const MAX_DEPTH := 16
const MAX_FILE_BYTES := 1048576
const MISSING := "기록 없음"
const NO_DIVIDE := "-(뒤지기 0초)"
const RATIO_KEY := "walk_search_ratio"
## 기타 = stop_s - walk_s - search_s (기록에는 없는 칸, 세 칸이 다 있을 때만 여기서 셈한다).
const OTHER_KEY := "other_s"
## 네 번째 그림 칸(정차 시간 쌓은 막대): [값 칸, 범례 글, 색]. 아래에서 위로 쌓는다. 걷기 세 갈래는
## wide_proto_record.gd(코디 12 확정): ① 정차 첫·끝 토막과 하역이 낀 바깥 토막, ② 하역 없는 집 사이, ③ 건물 칸 안.
const STACK := [
	["train_walk_s", "① 열차", "#3E5C7E"],
	["between_walk_s", "② 집 사이", "#6F93B8"],
	["inside_walk_s", "③ 집 안", "#A7C0DA"],
	["search_s", "뒤지기", "#B8743A"],
	[OTHER_KEY, "기타", "#AEB6BF"],
]
const STACK_TITLE := "정차 시간 쌓은 막대 (지도 평균, 게임 초)"
## 표 칸: [기록 칸 이름, 머리글, 판 줄 소수 자리]. 이름은 wide_proto_record.gd summary()의 칸 그대로이고,
## walk_search_ratio만 walk_s / search_s로 여기서 셈한다(기록에는 없는 칸).
const COLUMNS := [
	["entered_houses", "뒤진 집", 0],
	["opened_boxes", "뒤진 상자", 0],
	["unloaded_items", "가져온 물건", 0],
	["walk_s", "걷기 초", 1],
	["search_s", "뒤지기 초", 1],
	[RATIO_KEY, "걷기:뒤지기", 2],
	["stop_s", "정차 초", 1],
	["late", "늦음", 0],
	["left_houses", "남긴 집", 0],
	["train_walk_s", "걷기① 열차 초", 1],
	["between_walk_s", "걷기② 집 사이 초", 1],
	["inside_walk_s", "걷기③ 집 안 초", 1],
	[OTHER_KEY, "기타 초", 1],
	["upper_search_s", "위층 뒤지기 초", 1],
	["upper_rooms_entered", "위층 방", 0],
	["upper_boxes_opened", "위층 상자", 0],
	["unload_trips", "하역 번", 0],
	["train_round_trips", "열차 왕복 번", 0],
	["inside_per_box", "③ 초/상자", 1],
	["between_per_house", "② 초/집", 1],
	# 분모는 하역 번. 끝 토막이 하역으로 끝나는 판과 집에서 끝나는 판이 섞여 「왕복 번」을 정확히 셀 수 없어
	# 하역 번 그대로 두고, 첫·끝 토막도 분자에 들어 있음을 칸 이름에 적는다(코디 12, 11-08).
	["train_per_trip", "① 초/하역(첫·끝 토막 포함)", 1],
	["train_per_round", "① 초/왕복", 1],
]
## 나눈 값(코디 12, 11-08): 지도끼리 집·상자 수가 달라도 맞대게 판마다 나눈다. [칸, 분자, 분모].
## 분모가 0이거나 둘 중 하나가 기록에 없으면 그 판은 「기록 없음」(평균에서 빠짐).
const DERIVED := [
	["inside_per_box", "inside_walk_s", "opened_boxes"],
	["between_per_house", "between_walk_s", "entered_houses"],
	["train_per_trip", "train_walk_s", "unload_trips"],
	# 왕복 번은 기록기의 train_round_trips(11-08 뒤 판만). 옛 판은 「기록 없음」.
	["train_per_round", "train_walk_s", "train_round_trips"],
]
## 그림 칸: [값 칸, 판 제목]
const METRICS := [
	["entered_houses", "판당 뒤진 집 수 (entered_houses)"],
	[RATIO_KEY, "걷기:뒤지기 비율 (walk_s / search_s)"],
	["unloaded_items", "판당 가져온 물건 수 (unloaded_items)"],
]
const WIDTH := 2000
const HEIGHT := 650
const PANEL_TOP := 110.0
const PANEL_BOTTOM := 590.0
const PLOT_TOP := 175.0
const PLOT_BASE := 525.0
const BAR_COLORS := ["#4C6A8C", "#B8743A", "#5E8C6A", "#8C5E7A"]
const INK := "#24292F"
const MUTED := "#57606A"
const GRID := "#D0D7DE"
## PNG 글자용 글꼴. Godot의 SVG 래스터(ThorVG)는 <text>를 그리지 않아 PNG만 글꼴 윤곽 path로 바꾼다.
const FONT_NAMES := ["Malgun Gothic", "Noto Sans CJK KR", "Noto Sans KR", "sans-serif"]
var fonts := {}
var outlined := 0
var fallback := 0


func _initialize() -> void:
	quit(run(OS.get_cmdline_user_args()))


## text_fn 꼴. 시스템 글꼴로 모양을 잡아 글자 윤곽 path 하나를 낸다. 못 하면 ""(부르는 쪽이 <text>로 돌아감).
func _glyph_text(x: float, y: float, text: String, size: int, anchor: String, bold: bool, fill: String) -> String:
	var server := TextServerManager.get_primary_interface()
	if server == null or text.is_empty():
		fallback += 1
		return ""
	if not fonts.has(bold):
		var font := SystemFont.new()
		font.font_names = PackedStringArray(FONT_NAMES)
		font.font_weight = 700 if bold else 400
		fonts[bold] = font
	var system_font: SystemFont = fonts[bold]
	var shaped := server.create_shaped_text()
	server.shaped_text_add_string(shaped, text, system_font.get_rids(), size)
	var glyphs: Array = server.shaped_text_get_glyphs(shaped)
	var width := server.shaped_text_get_size(shaped).x
	server.free_rid(shaped)
	var pen := x
	if anchor == "middle":
		pen -= width / 2.0
	elif anchor == "end":
		pen -= width
	var d := PackedStringArray()
	for glyph: Dictionary in glyphs:
		var font_rid: RID = glyph.get("font_rid", RID())
		var offset: Vector2 = glyph.get("offset", Vector2.ZERO)
		for _repeat in maxi(int(glyph.get("repeat", 1)), 1):
			if font_rid.is_valid():
				var outline := server.font_get_glyph_contours(font_rid, int(glyph.get("font_size", size)), int(glyph.get("index", 0)))
				if outline.has("points") and outline.has("contours"):
					d.append(outline_path(outline["points"], outline["contours"], pen + offset.x, y + offset.y))
			pen += float(glyph.get("advance", 0.0))
	var body := "".join(d)
	if body.is_empty():
		fallback += 1
		return ""
	outlined += 1
	return "<path d=\"%s\" fill=\"%s\"/>" % [body, fill]


## 판단만 하는 인자 읽기. 경로는 디스크 절대 경로만 받고 역슬래시는 /로 바꾼다.
static func arguments(args: PackedStringArray) -> Dictionary:
	var out := {"in": "", "out": ""}
	var seen := {}
	for arg in args:
		var pair := arg.trim_prefix("--").split("=", true, 1)
		if not arg.begins_with("--") or pair.size() != 2 or not out.has(pair[0]) or seen.has(pair[0]):
			return {"error": "인자가 잘못되었거나 겹칩니다: " + arg}
		var path := pair[1].strip_edges().replace("\\", "/")
		if path.is_empty() or not path.is_absolute_path() or path.begins_with("res://") or path.begins_with("user://"):
			return {"error": "--%s는 디스크 절대 경로여야 합니다(res://, user:// 안 됨): %s" % [pair[0], pair[1]]}
		if path.length() > 3:
			path = path.trim_suffix("/")
		out[pair[0]] = path
		seen[pair[0]] = true
	if not seen.has("in") or not seen.has("out"):
		return {"error": "--in=<폴더> --out=<폴더>를 주십시오"}
	return out


static func _is_number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))


## 걷기:뒤지기 비율 = walk_s / search_s. 칸이 없거나 뒤지기가 0초 이하면 null(나눌 수 없음).
static func ratio(walk: Variant, search: Variant) -> Variant:
	if not _is_number(walk) or not _is_number(search):
		return null
	var walk_s := float(walk)
	var search_s := float(search)
	if walk_s < 0.0 or search_s <= 0.0:
		return null
	return walk_s / search_s


## 기록 글 하나를 표 줄 사전으로. {"row": {...}} 또는 {"error": 까닭}. 기록에 있는 칸만 줄에 담는다.
static func parse_record(text: String) -> Dictionary:
	var body := text.trim_prefix("﻿")
	if body.strip_edges().is_empty():
		return {"error": "empty"}
	var json := JSON.new()
	if json.parse(body) != OK:
		return {"error": "json_line_%d" % json.get_error_line()}
	if not json.data is Dictionary:
		return {"error": "not_object"}
	var data: Dictionary = json.data
	var place: Variant = data.get("place_id")
	if not place is String or String(place).is_empty():
		return {"error": "place_id_missing"}
	if data.get("driver") != "bot":
		return {"error": "not_bot"}
	var seed_value: Variant = data.get("seed")
	if not _is_number(seed_value) or float(seed_value) != floorf(float(seed_value)):
		return {"error": "seed_invalid"}
	var row := {"place_id": String(place), "seed": int(seed_value)}
	for column: Array in COLUMNS:
		var key: String = column[0]
		if key == RATIO_KEY or key == OTHER_KEY or DERIVED.any(func(d: Array) -> bool: return d[0] == key):
			continue
		if key == "late":
			if data.get("late") is bool:
				row["late"] = data["late"]
		elif _is_number(data.get(key)):
			row[key] = float(data[key])
	var value: Variant = ratio(row.get("walk_s"), row.get("search_s"))
	if value != null:
		row[RATIO_KEY] = value
	if row.has("stop_s") and row.has("walk_s") and row.has("search_s"):
		row[OTHER_KEY] = float(row["stop_s"]) - float(row["walk_s"]) - float(row["search_s"])
	for derived: Array in DERIVED:
		if row.has(derived[1]) and row.has(derived[2]) and float(row[derived[2]]) > 0.0:
			row[derived[0]] = float(row[derived[1]]) / float(row[derived[2]])
	return {"row": row}


## 파일 이름 wide_<YYYY-MM-DDTHH-MM-SS>_<pid>_<usec>.json의 시각 부분. 꼴이 다르면 "".
static func file_stamp(path: String) -> String:
	var found := RegEx.create_from_string("^wide_(\\d{4}-\\d{2}-\\d{2}T\\d{2}-\\d{2}-\\d{2})_").search(path.get_file())
	return found.get_string(1) if found != null else ""


## a가 b보다 새 기록인가: 파일 이름 시각 → 수정 시각 → 경로 순으로 큰 쪽이 새 것.
static func is_newer(a: Dictionary, b: Dictionary) -> bool:
	var path_a := String(a.get("path", ""))
	var path_b := String(b.get("path", ""))
	if file_stamp(path_a) != file_stamp(path_b):
		return file_stamp(path_a) > file_stamp(path_b)
	if int(a.get("mtime", 0)) != int(b.get("mtime", 0)):
		return int(a.get("mtime", 0)) > int(b.get("mtime", 0))
	return path_a > path_b


## 같은 지도·씨앗은 가장 새 기록 하나만 남긴다. {"rows": 남긴 줄, "dropped": 버린 항목({path, mtime, row})}.
static func dedupe(entries: Array) -> Dictionary:
	var keep := {}
	var dropped: Array = []
	for entry: Dictionary in entries:
		var row: Dictionary = entry["row"]
		var key: String = "%s|%d" % [row["place_id"], int(row["seed"])]
		if not keep.has(key):
			keep[key] = entry
		elif is_newer(entry, keep[key]):
			dropped.append(keep[key])
			keep[key] = entry
		else:
			dropped.append(entry)
	var rows: Array = []
	for key: String in keep:
		rows.append(keep[key]["row"])
	return {"rows": rows, "dropped": dropped}


## houses_03, _town_wide_proto 순서가 먼저, 그 밖의 지도는 이름 순.
static func place_before(a: String, b: String) -> bool:
	var rank_a := MAP_ORDER.find(a)
	var rank_b := MAP_ORDER.find(b)
	rank_a = rank_a if rank_a >= 0 else MAP_ORDER.size()
	rank_b = rank_b if rank_b >= 0 else MAP_ORDER.size()
	if rank_a != rank_b:
		return rank_a < rank_b
	return a < b


## [{"place_id": 지도, "rows": [씨앗 순 줄...]}...]를 지도 순으로.
static func group_by_map(rows: Array) -> Array:
	var groups: Array = []
	var index := {}
	for row: Dictionary in rows:
		var place: String = row["place_id"]
		if not index.has(place):
			index[place] = groups.size()
			groups.append({"place_id": place, "rows": []})
		(groups[int(index[place])]["rows"] as Array).append(row)
	groups.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return place_before(String(a["place_id"]), String(b["place_id"])))
	for group: Dictionary in groups:
		(group["rows"] as Array).sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["seed"]) < int(b["seed"]))
	return groups


## 칸 값이 있는 줄만 센 평균·최소·최대. 값이 하나도 없으면 {"n": 0}.
static func column_stats(rows: Array, key: String) -> Dictionary:
	var count := 0
	var total := 0.0
	var low := INF
	var high := -INF
	for row: Dictionary in rows:
		if not row.has(key) or not _is_number(row[key]):
			continue
		var value := float(row[key])
		count += 1
		total += value
		low = minf(low, value)
		high = maxf(high, value)
	if count == 0:
		return {"n": 0}
	return {"n": count, "mean": total / count, "min": low, "max": high}


static func fmt(value: float, decimals: int) -> String:
	if decimals <= 0:
		return str(int(roundf(value)))
	return ("%." + str(decimals) + "f") % value


static func _md(text: String) -> String:
	return text.replace("|", "\\|")


static func run_cell(row: Dictionary, column: Array) -> String:
	var key: String = column[0]
	if key == "late":
		if not row.has("late"):
			return MISSING
		return "예" if bool(row["late"]) else "아니오"
	if row.has(key):
		return fmt(float(row[key]), int(column[2]))
	if key == RATIO_KEY and row.has("walk_s") and row.has("search_s"):
		return NO_DIVIDE
	return MISSING


## which는 "mean"·"min"·"max". 일부 판에만 있는 칸은 뒤에 (n판)을 붙인다. 늦음 평균 줄은 늦은 판/적힌 판.
static func stat_cell(rows: Array, column: Array, which: String) -> String:
	var key: String = column[0]
	if key == "late":
		var known := 0
		var late_count := 0
		for row: Dictionary in rows:
			if row.has("late"):
				known += 1
				late_count += 1 if bool(row["late"]) else 0
		if known == 0:
			return MISSING
		return "%d/%d" % [late_count, known] if which == "mean" else "-"
	var stats := column_stats(rows, key)
	var count := int(stats["n"])
	if count == 0:
		return MISSING
	var decimals := int(column[2])
	var text := fmt(float(stats[which]), maxi(decimals, 1) if which == "mean" else decimals)
	if count < rows.size():
		text += " (%d판)" % count
	return text


static func markdown(groups: Array, info: Dictionary) -> String:
	var lines := PackedStringArray()
	var run_count := 0
	for group: Dictionary in groups:
		run_count += (group["rows"] as Array).size()
	var skipped: Array = info.get("skipped", [])
	var dropped: Array = info.get("dropped", [])
	var names := PackedStringArray(["지도=`place_id`", "씨앗=`seed`"])
	var header := PackedStringArray(["지도", "씨앗"])
	for column: Array in COLUMNS:
		header.append(String(column[1]))
		if column[0] == RATIO_KEY:
			names.append("걷기:뒤지기=`walk_s` / `search_s`")
		elif column[0] == OTHER_KEY:
			names.append("기타=`other_s`(= `stop_s` - `walk_s` - `search_s`)")
		else:
			names.append("%s=`%s`" % [column[1], column[0]])
	lines.append("# 봇 놀이 기록 모아 보기")
	lines.append("")
	lines.append("- 읽은 폴더: `%s` (JSON %d개)" % [info.get("in_dir", ""), int(info.get("files", 0))])
	lines.append("- 판 %d개, 지도 %d개, 건너뜀 %d개(읽지 못함·봇 기록 아님 %d개, 같은 지도·씨앗 중복으로 버림 %d개)" % [
		run_count, groups.size(), skipped.size() + dropped.size(), skipped.size(), dropped.size()])
	lines.append("- 칸 이름(기록 그대로): " + ", ".join(names))
	lines.append("- 걷기:뒤지기 = walk_s / search_s. 뒤지기 0초 판은 나눌 수 없어 `%s`로 적고 평균·최소·최대에서 뺀다." % NO_DIVIDE)
	lines.append("- 걷기 세 갈래(합 = walk_s): ① `train_walk_s` = 정차 첫 토막(열차 -> 첫 집)·끝 토막(열차로)·하역이 낀 바깥 토막, ② `between_walk_s` = 하역 없이 집에서 집, ③ `inside_walk_s` = 건물 칸 안. 기타 = stop_s - walk_s - search_s.")
	lines.append("- 기록에 없는 칸은 `%s`. 지도별 줄에서 일부 판에만 있는 칸은 값 뒤에 (n판)을 붙인다. 늦음의 평균 줄은 늦은 판/늦음이 적힌 판이다." % MISSING)
	lines.append("- 같은 지도·씨앗이 여럿이면 파일 이름 시각(wide_<시각>_...)이 가장 늦은 것 하나만 남긴다(같으면 수정 시각, 경로 순).")
	lines.append("")
	lines.append("## 판마다")
	lines.append("")
	if run_count == 0:
		lines.append("읽은 판 없음 (%s)." % MISSING)
	else:
		lines.append("| " + " | ".join(header) + " |")
		lines.append("|" + "---|".repeat(header.size()))
		for group: Dictionary in groups:
			for row: Dictionary in group["rows"]:
				var cells := PackedStringArray([_md(String(row["place_id"])), str(int(row["seed"]))])
				for column: Array in COLUMNS:
					cells.append(run_cell(row, column))
				lines.append("| " + " | ".join(cells) + " |")
	lines.append("")
	lines.append("## 지도별 평균·최소·최대")
	lines.append("")
	if groups.is_empty():
		lines.append("읽은 판 없음 (%s)." % MISSING)
	else:
		var stat_header := PackedStringArray(["지도", "줄", "판 수"])
		for column: Array in COLUMNS:
			stat_header.append(String(column[1]))
		lines.append("| " + " | ".join(stat_header) + " |")
		lines.append("|" + "---|".repeat(stat_header.size()))
		for group: Dictionary in groups:
			var rows: Array = group["rows"]
			for pair: Array in [["mean", "평균"], ["min", "최소"], ["max", "최대"]]:
				var cells := PackedStringArray([_md(String(group["place_id"])), String(pair[1]), str(rows.size())])
				for column: Array in COLUMNS:
					cells.append(stat_cell(rows, column, String(pair[0])))
				lines.append("| " + " | ".join(cells) + " |")
	if not skipped.is_empty():
		lines.append("")
		lines.append("## 건너뛴 파일")
		lines.append("")
		for item: Dictionary in skipped:
			lines.append("- `%s`: %s" % [item.get("path", ""), item.get("reason", "")])
	if not dropped.is_empty():
		lines.append("")
		lines.append("## 버린 중복(더 새 기록이 있음)")
		lines.append("")
		for item: Dictionary in dropped:
			var row: Dictionary = item["row"]
			lines.append("- %s 씨앗 %d: `%s`" % [_md(String(row["place_id"])), int(row["seed"]), item.get("path", "")])
	return "\n".join(lines) + "\n"


static func xml_escape(text: String) -> String:
	return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")


static func svg_text(x: float, y: float, text: String, size: int, anchor: String = "start", bold: bool = false, fill: String = INK) -> String:
	return "<text x=\"%.1f\" y=\"%.1f\" font-size=\"%d\" text-anchor=\"%s\" font-weight=\"%s\" fill=\"%s\">%s</text>" % [
		x, y, size, anchor, "bold" if bold else "normal", fill, xml_escape(text)]


## 글 하나를 그린다. text_fn(x, y, 글, 크기, 맞춤, 굵게, 색) -> String이 주어지고 빈 글이 아니면 그것을, 아니면 <text>를 쓴다.
static func _text(text_fn: Callable, x: float, y: float, text: String, size: int, anchor: String = "start", bold: bool = false, fill: String = INK) -> String:
	if text_fn.is_valid():
		var drawn: Variant = text_fn.call(x, y, text, size, anchor, bold, fill)
		if drawn is String and not String(drawn).is_empty():
			return drawn
	return svg_text(x, y, text, size, anchor, bold, fill)


static func _pt(at: Vector2) -> String:
	return "%.2f,%.2f" % [at.x, at.y]


## 글꼴 윤곽을 SVG path 글로. points의 z는 FreeType 꼴(1 곡선 위 점, 0 2차 조절점, 2 3차 조절점),
## ends는 윤곽마다 마지막 점 번호. 곡선 위 점이 없는 윤곽은 첫·끝 조절점의 가운데에서 시작한다.
static func outline_path(points: PackedVector3Array, ends: PackedInt32Array, ox: float, oy: float) -> String:
	var d := PackedStringArray()
	var start := 0
	for end in ends:
		var ring: Array = []
		for i in range(start, mini(end, points.size() - 1) + 1):
			ring.append([Vector2(points[i].x + ox, points[i].y + oy), int(points[i].z) & 3])
		start = end + 1
		if ring.size() < 2:
			continue
		var first := -1
		for i in ring.size():
			if int(ring[i][1]) == 1:
				first = i
				break
		if first == -1:
			var last_point: Vector2 = ring[ring.size() - 1][0]
			var first_point: Vector2 = ring[0][0]
			ring.insert(0, [(last_point + first_point) * 0.5, 1])
			first = 0
		var order: Array = ring.slice(first) + ring.slice(0, first)
		var origin: Vector2 = order[0][0]
		var n := order.size()
		d.append("M" + _pt(origin))
		var i := 1
		while i < n:
			var tag := int(order[i][1])
			var here: Vector2 = order[i][0]
			if tag == 1:
				d.append("L" + _pt(here))
				i += 1
			elif tag == 0 and i + 1 < n and int(order[i + 1][1]) == 0:
				var next_control: Vector2 = order[i + 1][0]
				d.append("Q" + _pt(here) + " " + _pt((here + next_control) * 0.5))
				i += 1
			elif tag == 0:
				var target: Vector2 = order[i + 1][0] if i + 1 < n else origin
				d.append("Q" + _pt(here) + " " + _pt(target))
				i += 2
			else:
				var control_2: Vector2 = order[i + 1][0] if i + 1 < n else origin
				var target_c: Vector2 = order[i + 2][0] if i + 2 < n else origin
				d.append("C" + _pt(here) + " " + _pt(control_2) + " " + _pt(target_c))
				i += 3
		d.append("Z")
	return "".join(d)


static func svg_line(x1: float, y1: float, x2: float, y2: float, stroke: String) -> String:
	return "<line x1=\"%.1f\" y1=\"%.1f\" x2=\"%.1f\" y2=\"%.1f\" stroke=\"%s\" stroke-width=\"1\"/>" % [x1, y1, x2, y2, stroke]


## 눈금 끝값: 1·2·2.5·5·10 × 10^n 가운데 value 이상인 가장 작은 값. 0 이하·무한이면 1.
static func nice_max(value: float) -> float:
	if not is_finite(value) or value <= 0.0:
		return 1.0
	var magnitude := pow(10.0, floorf(log(value) / log(10.0)))
	for step: float in [1.0, 2.0, 2.5, 5.0, 10.0]:
		if step * magnitude >= value * (1.0 - 1e-9):
			return step * magnitude
	return 10.0 * magnitude


static func fmt_tick(value: float) -> String:
	if absf(value - roundf(value)) < 0.0005:
		return str(int(roundf(value)))
	if absf(value * 10.0 - roundf(value * 10.0)) < 0.005:
		return "%.1f" % value
	return "%.2f" % value


## 한 칸 그림: 지도마다 평균 막대 하나 + 씨앗별 점. 값이 없는 지도는 막대 대신 「기록 없음」.
static func panel_svg(groups: Array, metric: Array, x0: float, panel_w: float, text_fn: Callable = Callable()) -> String:
	var key: String = metric[0]
	var out := PackedStringArray()
	out.append("<rect x=\"%.1f\" y=\"%.1f\" width=\"%.1f\" height=\"%.1f\" fill=\"#F6F8FA\" stroke=\"%s\"/>" % [
		x0, PANEL_TOP, panel_w, PANEL_BOTTOM - PANEL_TOP, GRID])
	out.append(_text(text_fn, x0 + 16.0, PANEL_TOP + 32.0, String(metric[1]), 18, "start", true))
	var per_group: Array = []
	var high := 0.0
	for group: Dictionary in groups:
		var values: Array[float] = []
		for row: Dictionary in group["rows"]:
			if row.has(key) and _is_number(row[key]):
				values.append(float(row[key]))
				high = maxf(high, float(row[key]))
		per_group.append(values)
	var top_value := nice_max(high)
	var plot_x0 := x0 + 60.0
	var plot_w := panel_w - 80.0
	for t in 6:
		var y := PLOT_BASE - (PLOT_BASE - PLOT_TOP) * t / 5.0
		out.append(svg_line(plot_x0, y, plot_x0 + plot_w, y, MUTED if t == 0 else GRID))
		out.append(_text(text_fn, plot_x0 - 8.0, y + 5.0, fmt_tick(top_value * t / 5.0), 13, "end", false, MUTED))
	var slot := plot_w / groups.size()
	var bar_w := minf(110.0, slot * 0.5)
	for g in groups.size():
		var group: Dictionary = groups[g]
		var values: Array[float] = per_group[g]
		var rows: Array = group["rows"]
		var cx := plot_x0 + slot * (g + 0.5)
		out.append(_text(text_fn, cx, PLOT_BASE + 26.0, String(group["place_id"]), 15, "middle", true))
		var note := "%d판" % rows.size() if values.size() == rows.size() else "점 %d개 (%d판 중)" % [values.size(), rows.size()]
		out.append(_text(text_fn, cx, PLOT_BASE + 48.0, note, 13, "middle", false, MUTED))
		if values.is_empty():
			out.append(_text(text_fn, cx, PLOT_BASE - 16.0, MISSING, 15, "middle", false, MUTED))
			continue
		var total := 0.0
		for value in values:
			total += value
		var mean := total / values.size()
		var bar_top := PLOT_BASE - (PLOT_BASE - PLOT_TOP) * mean / top_value
		out.append("<rect x=\"%.1f\" y=\"%.1f\" width=\"%.1f\" height=\"%.1f\" fill=\"%s\" fill-opacity=\"0.85\"/>" % [
			cx - bar_w / 2.0, bar_top, bar_w, PLOT_BASE - bar_top, BAR_COLORS[g % BAR_COLORS.size()]])
		var highest := bar_top
		for k in values.size():
			var spread := 0.0 if values.size() == 1 else (k / float(values.size() - 1) - 0.5) * bar_w * 0.6
			var y := PLOT_BASE - (PLOT_BASE - PLOT_TOP) * values[k] / top_value
			highest = minf(highest, y)
			out.append("<circle cx=\"%.1f\" cy=\"%.1f\" r=\"6\" fill=\"%s\" stroke=\"#FFFFFF\" stroke-width=\"2\"/>" % [cx + spread, y, INK])
		out.append(_text(text_fn, cx, highest - 12.0, "평균 " + fmt(mean, 2 if key == RATIO_KEY else 1), 16, "middle", true))
	return "\n".join(out)


## 지도 비교 막대그림 SVG 글. 판이 없으면 제목과 「기록 없음」만.
static func chart_svg(groups: Array, info: Dictionary, text_fn: Callable = Callable()) -> String:
	var parts := PackedStringArray()
	parts.append("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"%d\" height=\"%d\" viewBox=\"0 0 %d %d\">" % [WIDTH, HEIGHT, WIDTH, HEIGHT])
	parts.append("<rect x=\"0\" y=\"0\" width=\"%d\" height=\"%d\" fill=\"#FFFFFF\"/>" % [WIDTH, HEIGHT])
	parts.append(_text(text_fn, 40.0, 50.0, "봇 놀이 비교 - 막대는 지도 평균, 점은 씨앗별 한 판", 26, "start", true))
	var counts := PackedStringArray()
	for group: Dictionary in groups:
		counts.append("%s %d판" % [group["place_id"], (group["rows"] as Array).size()])
	var sub := "판 수: " + (", ".join(counts) if not counts.is_empty() else "0")
	sub += ", 건너뜀 %d개" % int(info.get("skipped_total", 0))
	parts.append(_text(text_fn, 40.0, 82.0, sub, 16, "start", false, MUTED))
	if groups.is_empty():
		parts.append(_text(text_fn, WIDTH / 2.0, HEIGHT / 2.0, MISSING + " - 읽은 판이 없습니다", 30, "middle", true, MUTED))
	else:
		var gap := 40.0
		var panel_w := (WIDTH - 2.0 * gap - METRICS.size() * gap) / (METRICS.size() + 1)
		for i in METRICS.size():
			parts.append(panel_svg(groups, METRICS[i], gap + i * (panel_w + gap), panel_w, text_fn))
		parts.append(stack_panel_svg(groups, gap + METRICS.size() * (panel_w + gap), panel_w, text_fn))
		var legend_y := PANEL_BOTTOM + 34.0
		parts.append("<rect x=\"40\" y=\"%.1f\" width=\"18\" height=\"18\" fill=\"%s\" fill-opacity=\"0.85\"/>" % [legend_y - 14.0, BAR_COLORS[0]])
		parts.append(_text(text_fn, 66.0, legend_y, "막대 = 지도 평균", 15))
		parts.append("<circle cx=\"249\" cy=\"%.1f\" r=\"6\" fill=\"%s\"/>" % [legend_y - 5.0, INK])
		parts.append(_text(text_fn, 262.0, legend_y, "점 = 씨앗별 한 판", 15))
		parts.append(_text(text_fn, 440.0, legend_y, "걷기:뒤지기 평균은 뒤지기 0초 판을 뺀다. 쌓은 막대 ① 정차 첫·끝·하역 토막 ② 집 사이 ③ 집 안 걷기. 숫자 표는 summary.md", 15, "start", false, MUTED))
	parts.append("</svg>")
	return "\n".join(parts) + "\n"


## --in 아래 .json 파일(하위 폴더 포함, 깊이 MAX_DEPTH까지)을 경로 순으로.
static func list_json_files(folder: String, depth: int = 0) -> PackedStringArray:
	var found := PackedStringArray()
	if depth > MAX_DEPTH:
		return found
	var dir := DirAccess.open(folder)
	if dir == null:
		return found
	for file_name in dir.get_files():
		if file_name.get_extension().to_lower() == "json":
			found.append(folder.path_join(file_name))
	for sub in dir.get_directories():
		found.append_array(list_json_files(folder.path_join(sub), depth + 1))
	found.sort()
	return found


## 파일을 읽어 {"entries": [{path, mtime, row}], "skipped": [{path, reason}]}.
static func read_entries(paths: PackedStringArray) -> Dictionary:
	var entries: Array = []
	var skipped: Array = []
	for path in paths:
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			skipped.append({"path": path, "reason": "open_failed"})
			continue
		if file.get_length() > MAX_FILE_BYTES:
			file.close()
			skipped.append({"path": path, "reason": "too_large"})
			continue
		var text := file.get_as_text()
		file.close()
		var parsed := parse_record(text)
		if parsed.has("error"):
			skipped.append({"path": path, "reason": parsed["error"]})
			continue
		entries.append({"path": path, "mtime": FileAccess.get_modified_time(path), "row": parsed["row"]})
	return {"entries": entries, "skipped": skipped}


## 임시 파일에 다 쓴 뒤 이름을 바꾼다. 바꾸기가 막히면 옛 파일을 지우고 한 번 더.
static func write_atomic(path: String, bytes: PackedByteArray) -> Error:
	var tmp := path + ".tmp"
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_buffer(bytes)
	file.flush()
	var err := file.get_error()
	file.close()
	if err != OK:
		DirAccess.remove_absolute(tmp)
		return err
	err = DirAccess.rename_absolute(tmp, path)
	if err != OK and FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
		err = DirAccess.rename_absolute(tmp, path)
	if err != OK:
		DirAccess.remove_absolute(tmp)
	return err


func run(args: PackedStringArray) -> int:
	var config := arguments(args)
	if config.has("error"):
		printerr(config["error"])
		print("WIDE_SUMMARY_FAIL reason=arguments")
		return 2
	var in_dir: String = config["in"]
	var out_dir: String = config["out"]
	if not DirAccess.dir_exists_absolute(in_dir):
		printerr("입력 폴더가 없습니다: " + in_dir)
		print("WIDE_SUMMARY_FAIL reason=in_missing")
		return 3
	if DirAccess.make_dir_recursive_absolute(out_dir) != OK:
		printerr("출력 폴더를 만들 수 없습니다: " + out_dir)
		print("WIDE_SUMMARY_FAIL reason=out_dir")
		return 4
	var paths := list_json_files(in_dir)
	var read := read_entries(paths)
	var picked := dedupe(read["entries"])
	var groups := group_by_map(picked["rows"])
	var skipped: Array = read["skipped"]
	var dropped: Array = picked["dropped"]
	var info := {"in_dir": in_dir, "files": paths.size(), "skipped": skipped, "dropped": dropped, "skipped_total": skipped.size() + dropped.size()}
	var svg := chart_svg(groups, info)
	var image := Image.new()
	var svg_err := image.load_svg_from_string(chart_svg(groups, info, _glyph_text), 1.0)
	var outputs := {"summary.md": markdown(groups, info).to_utf8_buffer(), "summary.svg": svg.to_utf8_buffer()}
	if svg_err == OK:
		outputs["summary.png"] = image.save_png_to_buffer()
	var code := 0 if not (picked["rows"] as Array).is_empty() else 5
	for item: Dictionary in skipped:
		print("WIDE_SUMMARY_SKIP file=%s reason=%s" % [JSON.stringify(item["path"]), item["reason"]])
	for item: Dictionary in dropped:
		var row: Dictionary = item["row"]
		print("WIDE_SUMMARY_DUPLICATE map=%s seed=%d dropped=%s" % [row["place_id"], int(row["seed"]), JSON.stringify(item["path"])])
	print("WIDE_SUMMARY_DUPLICATES dropped=%d" % dropped.size())
	if svg_err != OK:
		printerr("SVG를 PNG로 못 바꿈: %s" % error_string(svg_err))
		print("WIDE_SUMMARY_PNG_FAIL err=%d" % svg_err)
		code = 4
	else:
		print("WIDE_SUMMARY_PNG width=%d height=%d text_outlined=%d text_fallback=%d" % [image.get_width(), image.get_height(), outlined, fallback])
	for file_name: String in outputs:
		var err := write_atomic(out_dir.path_join(file_name), outputs[file_name])
		if err != OK:
			printerr("쓰기 실패 %s: %s" % [file_name, error_string(err)])
			code = 4
		else:
			print("WIDE_SUMMARY_FILE %s" % JSON.stringify(out_dir.path_join(file_name)))
	print("WIDE_SUMMARY_DONE runs=%d maps=%d skipped=%d" % [(picked["rows"] as Array).size(), groups.size(), skipped.size() + dropped.size()])
	return code


## 네 번째 그림 칸 값: STACK 다섯 값이 다 있는 판만 넣은 지도 평균. {"n": 넣은 판, "parts": 칸별 평균, "total": 음수를 0으로 본 합}.
static func stack_means(rows: Array) -> Dictionary:
	var sums: Array[float] = []
	sums.resize(STACK.size())
	sums.fill(0.0)
	var n := 0
	for row: Dictionary in rows:
		var whole := true
		for part: Array in STACK:
			if not (row.has(part[0]) and _is_number(row[part[0]])):
				whole = false
		if not whole:
			continue
		n += 1
		for k in STACK.size():
			sums[k] += float(row[STACK[k][0]])
	var parts: Array[float] = []
	var total := 0.0
	for k in STACK.size():
		var mean := sums[k] / n if n > 0 else 0.0
		parts.append(mean)
		total += maxf(0.0, mean)
	return {"n": n, "parts": parts, "total": total}


## 네 번째 그림 칸: 지도마다 정차 시간을 걷기 ①②③·뒤지기·기타로 쌓은 평균 막대(게임 초). 막대 아래에 넣은 판 수,
## 위에 쌓은 합(= 평균 정차 초). 음수 평균(기타가 음수인 기록)은 0으로 쌓고 합 글 뒤에 적는다.
static func stack_panel_svg(groups: Array, x0: float, panel_w: float, text_fn: Callable = Callable()) -> String:
	var out := PackedStringArray()
	out.append('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="#F6F8FA" stroke="%s"/>' % [
		x0, PANEL_TOP, panel_w, PANEL_BOTTOM - PANEL_TOP, GRID])
	out.append(_text(text_fn, x0 + 16.0, PANEL_TOP + 32.0, STACK_TITLE, 18, "start", true))
	var lx := x0 + 16.0
	for part: Array in STACK:
		out.append('<rect x="%.1f" y="%.1f" width="12" height="12" fill="%s"/>' % [lx, PANEL_TOP + 45.0, part[2]])
		out.append(_text(text_fn, lx + 16.0, PANEL_TOP + 56.0, String(part[1]), 13, "start", false, MUTED))
		lx += 30.0 + 13.0 * String(part[1]).length()
	var means: Array = []
	var high := 0.0
	for group: Dictionary in groups:
		var summed := stack_means(group["rows"])
		means.append(summed)
		high = maxf(high, float(summed["total"]))
	# 막대 위 글이 범례 줄에 닿지 않도록 눈금 끝에 여유를 둔다.
	var top_value := nice_max(high * 1.08)
	var plot_x0 := x0 + 60.0
	var plot_w := panel_w - 80.0
	for t in 6:
		var tick_y := PLOT_BASE - (PLOT_BASE - PLOT_TOP) * t / 5.0
		out.append(svg_line(plot_x0, tick_y, plot_x0 + plot_w, tick_y, MUTED if t == 0 else GRID))
		out.append(_text(text_fn, plot_x0 - 8.0, tick_y + 5.0, fmt_tick(top_value * t / 5.0), 13, "end", false, MUTED))
	if groups.is_empty():
		return "\n".join(out)
	var slot := plot_w / groups.size()
	var bar_w := minf(110.0, slot * 0.5)
	for g in groups.size():
		var group: Dictionary = groups[g]
		var summed: Dictionary = means[g]
		var rows: Array = group["rows"]
		var n := int(summed["n"])
		var cx := plot_x0 + slot * (g + 0.5)
		out.append(_text(text_fn, cx, PLOT_BASE + 26.0, String(group["place_id"]), 15, "middle", true))
		var note := "쌓기 %d판" % n if n == rows.size() else "쌓기 %d판 (%d판 중)" % [n, rows.size()]
		out.append(_text(text_fn, cx, PLOT_BASE + 48.0, note, 13, "middle", false, MUTED))
		if n == 0:
			out.append(_text(text_fn, cx, PLOT_BASE - 16.0, MISSING, 15, "middle", false, MUTED))
			continue
		var y := PLOT_BASE
		var parts: Array[float] = summed["parts"]
		for k in STACK.size():
			var h := (PLOT_BASE - PLOT_TOP) * maxf(0.0, parts[k]) / top_value
			if h > 0.0:
				out.append('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="%s" stroke="#FFFFFF" stroke-width="1"/>' % [
					cx - bar_w / 2.0, y - h, bar_w, h, STACK[k][2]])
			y -= h
		var label := "정차 " + fmt(float(summed["total"]), 1)
		if parts[STACK.size() - 1] < 0.0:
			label += " (기타 %s)" % fmt(parts[STACK.size() - 1], 1)
		out.append(_text(text_fn, cx, y - 10.0, label, 16, "middle", true))
	return "\n".join(out)
