extends RefCounted
## 573/581 PR-A, 설계 2·3·6·8·9. 현장 초만 받고 장면·시계·난수를 읽지 않는다.
## heat.cold_stage가 단계의 주인이다. 추위는 몸 손상·쓰러짐·죽음을 만들지 않는다.

const WARM := 96.0
const COLD := 88.0
const HYPO := 58.0
const ENTER := [WARM, COLD, HYPO]
const LEAVE := [99.0, 91.0, 61.0]
const MAX_HEAT := 100.0
const BASE_LOSS := 0.11
const MOVING_MULT := 0.8 # 03 G는 제외: 종전 이동 보정 유지.
const REF_AMBIENT := -14.0
const NO_LOSS_AT := 10.0
const DEFAULT_WARMTH := 1.0 # W기준을 생략한 순수 입력은 U 단위.
const LOSS_WITHOUT_INSULATION := 1.25
const BASE_INSULATION_LOSS := 0.77
const INSULATION_K := LOSS_WITHOUT_INSULATION / BASE_INSULATION_LOSS - 1.0
const ACTUAL_WARMTH_SCALE := 0.8
const SMALL_SHORTFALL := 0.2
const REQUIRED_MIN := 0.2
const REQUIRED_MAX := 0.8
const REQUIRED_PER_C := 0.02
# 581 OK-9, 설계 6.1. 순회복이므로 냉각을 다시 빼지 않는다.
const STOVE_GAIN := 0.20
const SMALL_FIRE_GAIN := 0.18
const INDOOR_GAIN := 0.11
const RECOVERY_MAX := 4.5
const RECOVERY_SLOPE := 0.035
const HOUSE_C := 20.0
const POWERED_C := 21.0
const STOVE_C := 32.0
const SMALL_FIRE_C := 24.0
const INDOOR_NIGHT := 0.4
const INDOOR_DAY := 0.6
const UPPER_FLOOR_SHARE := 0.85
const DRY_STOVE := 0.125 / 60.0
const DRY_SLOW := 0.06 / 60.0 # 실내 6%/분, 바깥의 종전 느린 마름도 유지.
const FIRE_SECONDS := 60.0
const Carry = preload("res://game/sim/carry.gd")
const FIRE_MAX := 3
const FIRE_CUT := 0.2
# 581 OK-2, 설계 3.3. 젖은 보호 장갑은 0.3에 0.7을 곱하지 않는다.
const PROTECTIVE_GLOVE := 0.3
const HAND_RISE := 8.0 / 60.0
const GLOVE_DRY_FACTOR := 0.3
const GLOVE_WET_FACTOR := 0.7
const HAND_FIRE_RECOVER := 20.0 / 60.0
const HAND_RUB_RECOVER := 10.0 / 60.0
const HAND_POCKET_RECOVER := 2.0 / 60.0
const RISK_SECONDS := 180.0
const WET_RISK_AT := 0.75
# 수치 오차만 다룬다. 놀이 문턱·시간 단위가 아니다.
const EPS := 0.000000001
const LOG_SERIES_AT := 0.001
const ROOT_STEPS := 48
const SAVED_DEFAULTS := {
	"heat": 100.0, "wet": 0.0, "cold_stage": 0, "hand_risk": 0.0,
	"fire_warm_stacks": 0, "fire_charge_s": 0.0, "fire_decay_s": 0.0,
	"cold_frozen_s": 0.0, "cold_risk_units": 0.0,
	"frozen_risk_block_s": 0.0, "frozen_block_weighted_s": 0.0,
	"wet_risk_block_s": 0.0, "wet_block_weighted_s": 0.0, "wet_risk_given": false,
}

var heat: float = 100.0
var wet: float = 0.0
var cold_stage: int = 0
var hand_risk: float = 0.0
var fire_warm_stacks: int = 0
var fire_charge_s: float = 0.0
var fire_decay_s: float = 0.0
var cold_frozen_s: float = 0.0
var cold_risk_units: float = 0.0
var frozen_risk_block_s: float = 0.0
var frozen_block_weighted_s: float = 0.0
var wet_risk_block_s: float = 0.0
var wet_block_weighted_s: float = 0.0
var wet_risk_given: bool = false


func save_of() -> Dictionary:
	cold_stage = stage_at(heat, cold_stage)
	var saved := {}
	for key: String in SAVED_DEFAULTS:
		saved[key] = get(key)
	return saved


func restore(saved: Dictionary) -> bool:
	if not saved_ok(saved):
		return false
	for key: String in SAVED_DEFAULTS:
		var value: Variant = saved.get(key, SAVED_DEFAULTS[key])
		set(key, int(value) if SAVED_DEFAULTS[key] is int else value)
	if not saved.has("cold_stage"):
		cold_stage = level_of(heat)
	return true


func level() -> int:
	cold_stage = stage_at(heat, cold_stage)
	return cold_stage


static func level_of(h: float) -> int:
	return stage_at(h, 0)


static func stage_at(h: float, previous: int) -> int:
	var stage := clampi(previous, 0, 3)
	if not is_finite(h):
		return stage
	while stage < 3 and h < float(ENTER[stage]):
		stage += 1
	while stage > 0 and h >= float(LEAVE[stage - 1]):
		stage -= 1
	return stage


static func _number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))


static func saved_ok(saved: Dictionary) -> bool:
	for key: String in SAVED_DEFAULTS:
		if not saved.has(key):
			continue
		var value: Variant = saved[key]
		if key == "wet_risk_given":
			if not value is bool:
				return false
			continue
		if not _number(value) or float(value) < 0.0:
			return false
		var n := float(value)
		if key in ["cold_stage", "fire_warm_stacks"] and (n > 3.0 or n != floorf(n)):
			return false
		if key in ["heat", "hand_risk"] and n > MAX_HEAT:
			return false
		if key == "wet" and n > 1.0:
			return false
		if key in ["fire_charge_s", "fire_decay_s"] and n >= FIRE_SECONDS:
			return false
		if key in ["frozen_risk_block_s", "frozen_block_weighted_s", "wet_risk_block_s", "wet_block_weighted_s"] and n >= RISK_SECONDS:
			return false
	for prefix: String in ["frozen", "wet"]:
		if float(saved.get(prefix + "_block_weighted_s", 0.0)) > float(saved.get(prefix + "_risk_block_s", 0.0)):
			return false
	return true


static func _context_ok(ctx: Dictionary) -> bool:
	for key: String in ["ambient_c", "wind", "windproof", "warmth", "warmth_reference", "warmth_dry", "warmth_wet_loss", "wet", "cold_severity", "indoor_ratio", "glove_warmth"]:
		if ctx.has(key) and not _number(ctx[key]):
			return false
	for key: String in ["indoor", "stove", "small_fire", "powered", "upper_floor", "resting", "moving", "working", "warming_hands", "rubbing_arms", "hands_in_pockets"]:
		if ctx.has(key) and not ctx[key] is bool:
			return false
	var dry := float(ctx.get("warmth_dry", ctx.get("warmth", DEFAULT_WARMTH)))
	var wet_loss := float(ctx.get("warmth_wet_loss", 0.0))
	var reference := float(ctx.get("warmth_reference", 1.0))
	return reference > 0.0 and dry >= 0.0 and wet_loss >= 0.0 and wet_loss <= dry and is_finite(dry / reference)


static func severity(ctx: Dictionary) -> float:
	var value: Variant = ctx.get("cold_severity", 0.0)
	return clampf(float(value), 0.0, 1.0) if _number(value) else 0.0


static func cold_factor(ctx: Dictionary, values: Array) -> float:
	var level: Variant = ctx.get("cold_level", 0)
	var stage := clampi(int(level), 0, 3) if _number(level) else 0
	return 1.0 + severity(ctx) * (float(values[stage]) - 1.0)


static func warmth_loss(u: float) -> float:
	if not is_finite(u) or u < 0.0:
		return LOSS_WITHOUT_INSULATION
	return LOSS_WITHOUT_INSULATION / (1.0 + INSULATION_K * u)


static func felt_temperature(ambient: float, wind: float, windproof: float) -> float:
	if ambient >= NO_LOSS_AT:
		return ambient
	return NO_LOSS_AT - (NO_LOSS_AT - ambient) * (1.0 + clampf(wind, 0.0, 1.0) * (1.0 - clampf(windproof, 0.0, 1.0)))


static func required_warmth(felt: float) -> float:
	return clampf(REQUIRED_MIN - felt * REQUIRED_PER_C, REQUIRED_MIN, REQUIRED_MAX)


static func preparation(ctx: Dictionary, wet_now: float = 0.0) -> Dictionary:
	if not _context_ok(ctx) or not is_finite(wet_now):
		return {"valid": false, "severity": 0.0, "actual": 0.0, "required": 0.0, "felt": 0.0}
	var felt := felt_temperature(float(ctx.get("ambient_c", REF_AMBIENT)), float(ctx.get("wind", 0.0)), float(ctx.get("windproof", 0.0)))
	var w := float(ctx.get("warmth_dry", ctx.get("warmth", DEFAULT_WARMTH))) - float(ctx.get("warmth_wet_loss", 0.0)) * clampf(wet_now, 0.0, 1.0)
	var actual := ACTUAL_WARMTH_SCALE * w / float(ctx.get("warmth_reference", 1.0))
	if not is_finite(felt) or not is_finite(actual):
		return {"valid": false, "severity": 0.0, "actual": 0.0, "required": 0.0, "felt": 0.0}
	var required := required_warmth(felt)
	var missing := required - actual
	var strength := 0.0 if missing <= EPS else (0.5 if missing <= SMALL_SHORTFALL + EPS else 1.0)
	return {"valid": true, "severity": strength, "actual": actual, "required": required, "felt": felt}


static func place_temperature(ctx: Dictionary) -> float:
	if bool(ctx.get("stove", false)):
		return STOVE_C
	if bool(ctx.get("small_fire", false)):
		return SMALL_FIRE_C
	var ambient := float(ctx.get("ambient_c", REF_AMBIENT))
	if not bool(ctx.get("indoor", false)):
		return ambient
	if bool(ctx.get("powered", false)):
		return POWERED_C
	var share := clampf(float(ctx.get("indoor_ratio", 0.5)), INDOOR_NIGHT, INDOOR_DAY)
	if bool(ctx.get("upper_floor", false)):
		share *= UPPER_FLOOR_SHARE
	return ambient + (HOUSE_C - ambient) * share


static func recovery_rate(h: float, base: float) -> float:
	return base * (RECOVERY_MAX - RECOVERY_SLOPE * clampf(h, 0.0, MAX_HEAT))


## 지수해는 나눠 계산해도 같다. 음수 초는 수학적 역함수로만 쓴다.
static func recovery_heat(h: float, base: float, seconds: float) -> float:
	var equilibrium := RECOVERY_MAX / RECOVERY_SLOPE
	return clampf(equilibrium - (equilibrium - h) * exp(-base * RECOVERY_SLOPE * seconds), 0.0, MAX_HEAT)


static func _recovery_base(ctx: Dictionary) -> float:
	if bool(ctx.get("stove", false)):
		return STOVE_GAIN
	if bool(ctx.get("small_fire", false)):
		return SMALL_FIRE_GAIN
	var resting := bool(ctx.get("resting", not bool(ctx.get("moving", false)) and not bool(ctx.get("working", false))))
	return INDOOR_GAIN if bool(ctx.get("indoor", false)) and resting else 0.0


## K*(1+w)/(a-b*w). 옷의 종전 젖음식과 몸의 (1+w)를 각각 한 번 적용한다.
static func _loss_shape(ctx: Dictionary) -> PackedFloat64Array:
	var reference := float(ctx.get("warmth_reference", 1.0))
	var dry := float(ctx.get("warmth_dry", ctx.get("warmth", DEFAULT_WARMTH)))
	var wet_loss := float(ctx.get("warmth_wet_loss", 0.0))
	var wind := 0.0 if bool(ctx.get("indoor", false)) else clampf(float(ctx.get("wind", 0.0)), 0.0, 1.0)
	var k := BASE_LOSS * maxf(0.0, (NO_LOSS_AT - place_temperature(ctx)) / (NO_LOSS_AT - REF_AMBIENT)) * LOSS_WITHOUT_INSULATION
	k *= 1.0 + wind * (1.0 - clampf(float(ctx.get("windproof", 0.0)), 0.0, 1.0))
	if bool(ctx.get("moving", false)):
		k *= MOVING_MULT
	return PackedFloat64Array([k, dry / reference, wet_loss / reference])


static func loss_rate(ctx: Dictionary, wet_now: float) -> float:
	if not _context_ok(ctx) or not is_finite(wet_now):
		return 0.0
	var shape := _loss_shape(ctx)
	var w := clampf(wet_now, 0.0, 1.0)
	return shape[0] * (1.0 + w) / (1.0 + INSULATION_K * maxf(0.0, shape[1] - shape[2] * w))


## log(1+x)/x와 (1-log(1+x)/x)/x. 작은 x에서 뺄셈 오차를 피한다.
static func _log_means(x: float) -> PackedFloat64Array:
	if absf(x) < LOG_SERIES_AT:
		return PackedFloat64Array([1.0 + x * (-0.5 + x * (1.0 / 3.0 + x * (-0.25 + x / 5.0))),
			0.5 + x * (-1.0 / 3.0 + x * (0.25 + x * (-0.2 + x / 6.0)))])
	var first := log(1.0 + x) / x
	return PackedFloat64Array([first, (1.0 - first) / x])


static func _cooling(shape: PackedFloat64Array, w: float, drying: float, seconds: float, residue: float) -> float:
	# 먼저 마른 합에서 젖은 몫을 뺀다. 큰 U끼리 뺄 때도 분모의 1을 잃지 않는다.
	var denominator := 1.0 + INSULATION_K * maxf(0.0, shape[1] - shape[2] * w)
	var means := _log_means(INSULATION_K * shape[2] * drying * seconds / denominator)
	return maxf(0.0, shape[0] * residue * seconds / denominator * ((1.0 + w) * means[0] - drying * seconds * means[1]))


static func _cooling_time(shape: PackedFloat64Array, w: float, drying: float, seconds: float, residue: float, loss: float) -> float:
	if drying == 0.0:
		return linear_crossing_seconds(0.0, loss, _cooling(shape, w, 0.0, 1.0, residue))
	var lo := 0.0
	var hi := seconds
	for i in ROOT_STEPS:
		var mid := (lo + hi) * 0.5
		if _cooling(shape, w, drying, mid, residue) < loss:
			lo = mid
		else:
			hi = mid
	return hi


## 일정 속도 구간의 경계 시각. 방향이 반대이거나 멈췄으면 이번 구간에 경계가 없다.
static func linear_crossing_seconds(start: float, target: float, rate: float) -> float:
	if not is_finite(start) or not is_finite(target) or not is_finite(rate) or rate == 0.0:
		return INF
	var seconds := (target - start) / rate
	return seconds if seconds >= 0.0 else INF


static func hand_warmth(risk: float) -> float:
	return MAX_HEAT - clampf(risk, 0.0, MAX_HEAT)


## Gloves count as wet from the game's existing soaked line (Carry.SOAKED_THRESHOLD, where wet clothes
## gain weight) until 3-1-18 sets wet stages. Sweat stops below it (Wear.SWEAT_MOST), so only rain or
## sleet soaks them. At the line itself a body that is drying is already on its way to dry gloves.
static func gloves_wet(wet_now: float, drying: bool = false) -> bool:
	return wet_now > Carry.SOAKED_THRESHOLD or (wet_now >= Carry.SOAKED_THRESHOLD and not drying)


static func advance_hand_risk(risk: float, seconds: float, ctx: Dictionary, wet_now: float, drying: bool = false) -> float:
	if not is_finite(seconds) or seconds <= 0.0 or not _context_ok(ctx) or not is_finite(risk) or not is_finite(wet_now):
		return risk
	var rate := 0.0
	if bool(ctx.get("warming_hands", false)):
		rate = -HAND_FIRE_RECOVER
	elif bool(ctx.get("rubbing_arms", false)):
		rate = -HAND_RUB_RECOVER
	elif bool(ctx.get("hands_in_pockets", false)):
		rate = -HAND_POCKET_RECOVER
	elif not bool(ctx.get("indoor", false)) and not bool(ctx.get("stove", false)) and not bool(ctx.get("small_fire", false)) and float(ctx.get("ambient_c", REF_AMBIENT)) < 0.0:
		rate = HAND_RISE
		if float(ctx.get("glove_warmth", 0.0)) >= PROTECTIVE_GLOVE:
			rate *= GLOVE_WET_FACTOR if gloves_wet(wet_now, drying) else GLOVE_DRY_FACTOR
	return clampf(risk + rate * seconds, 0.0, MAX_HEAT)


static func _add_block(state: Dictionary, prefix: String, seconds: float, strength: float, once: bool) -> void:
	var elapsed := float(state[prefix + "_risk_block_s"])
	var weighted := float(state[prefix + "_block_weighted_s"])
	var first := RISK_SECONDS - elapsed
	if seconds + EPS < first:
		state[prefix + "_risk_block_s"] = elapsed + seconds
		state[prefix + "_block_weighted_s"] = weighted + seconds * strength
		return
	state["cold_risk_units"] += (weighted + first * strength) / RISK_SECONDS
	var left := maxf(0.0, seconds - first)
	if once:
		state["wet_risk_given"] = true
		left = 0.0
	else:
		var blocks := floorf((left + EPS) / RISK_SECONDS)
		state["cold_risk_units"] += blocks * strength
		left = maxf(0.0, left - blocks * RISK_SECONDS)
	state[prefix + "_risk_block_s"] = left
	state[prefix + "_block_weighted_s"] = left * strength


static func _exposure(state: Dictionary, stage: int, w: float, drying: float, seconds: float, strength: float) -> void:
	if w < WET_RISK_AT or (w <= WET_RISK_AT and drying > 0.0):
		state["wet_risk_block_s"] = 0.0
		state["wet_block_weighted_s"] = 0.0
		state["wet_risk_given"] = false
	if stage == 3:
		state["cold_frozen_s"] += seconds
		_add_block(state, "frozen", seconds, strength, false)
	elif stage == 2 and w >= WET_RISK_AT and (w > WET_RISK_AT or drying == 0.0) and not bool(state["wet_risk_given"]):
		_add_block(state, "wet", seconds, strength, true)


static func _fire_clock(state: Dictionary, seconds: float, fire: bool, outside: bool) -> void:
	if fire:
		var charge := float(state["fire_charge_s"]) + seconds
		var earned := floorf((charge + EPS) / FIRE_SECONDS)
		state["fire_warm_stacks"] = mini(FIRE_MAX, int(state["fire_warm_stacks"]) + int(minf(earned, FIRE_MAX)))
		state["fire_charge_s"] = 0.0 if int(state["fire_warm_stacks"]) == FIRE_MAX else maxf(0.0, charge - earned * FIRE_SECONDS)
	elif outside and int(state["fire_warm_stacks"]) > 0:
		var decay := float(state["fire_decay_s"]) + seconds
		if decay >= FIRE_SECONDS - EPS:
			state["fire_warm_stacks"] -= 1
			decay = maxf(0.0, decay - FIRE_SECONDS)
		state["fire_decay_s"] = decay


## 경계(단계·젖음·잔열)만 나눈다. 고정 간격 반복이나 새 타이머가 없다.
static func advance(saved: Dictionary, delta: float, ctx: Dictionary) -> Dictionary:
	if not is_finite(delta) or delta <= 0.0 or not saved_ok(saved) or not _context_ok(ctx):
		return saved.duplicate()
	var state: Dictionary = SAVED_DEFAULTS.duplicate()
	state.merge(saved, true)
	if not saved.has("cold_stage"):
		state["cold_stage"] = level_of(float(state["heat"]))
	state["wet"] = maxf(float(state["wet"]), clampf(float(ctx.get("wet", 0.0)), 0.0, 1.0))
	var fire := bool(ctx.get("stove", false)) or bool(ctx.get("small_fire", false))
	var outside := not bool(ctx.get("indoor", false)) and not fire
	var dry_rate := DRY_STOVE if fire else DRY_SLOW
	var gain := _recovery_base(ctx)
	var shape := _loss_shape(ctx)
	var remaining := delta
	while remaining > 0.0:
		var h := float(state["heat"])
		var w := float(state["wet"])
		var stage := stage_at(h, int(state["cold_stage"]))
		var drying := dry_rate if w > 0.0 else 0.0
		var seconds := remaining
		var wet_end := -1.0
		if drying > 0.0:
			# Split where a rule changes: the wet risk line, the wet glove line, dry.
			var target_w := WET_RISK_AT if w > WET_RISK_AT else (Carry.SOAKED_THRESHOLD if w > Carry.SOAKED_THRESHOLD else 0.0)
			var wet_time := (w - target_w) / drying
			if wet_time <= seconds:
				seconds = wet_time
				wet_end = target_w
		if outside and int(state["fire_warm_stacks"]) > 0:
			seconds = minf(seconds, FIRE_SECONDS - float(state["fire_decay_s"]))
		var residue := 1.0 - FIRE_CUT * int(state["fire_warm_stacks"]) if outside else 1.0
		# 식기 시작하는 경계의 순간은 길이 0. 다음 양의 구간은 새 단계다.
		if gain == 0.0 and shape[0] > 0.0 and stage < 3 and h <= float(ENTER[stage]):
			stage += 1
		var target_h := -1.0
		var boundary_time := INF
		if gain > 0.0 and stage > 0:
			target_h = float(LEAVE[stage - 1])
			var equilibrium := RECOVERY_MAX / RECOVERY_SLOPE
			boundary_time = log((equilibrium - h) / (equilibrium - target_h)) / (gain * RECOVERY_SLOPE)
		elif gain == 0.0 and stage < 3 and shape[0] > 0.0:
			target_h = float(ENTER[stage])
			if _cooling(shape, w, drying, seconds, residue) >= h - target_h:
				boundary_time = _cooling_time(shape, w, drying, seconds, residue, h - target_h)
		var reached := boundary_time <= seconds
		if reached:
			seconds = boundary_time
		# 시계 경계가 먼저였으면 젖음 경계를 아직 넘지 않았다.
		if wet_end >= 0.0 and seconds < (w - wet_end) / drying:
			wet_end = -1.0
		_exposure(state, stage, w, drying, seconds, severity(ctx))
		state["hand_risk"] = advance_hand_risk(float(state["hand_risk"]), seconds, ctx, w, drying > 0.0)
		state["heat"] = recovery_heat(h, gain, seconds) if gain > 0.0 else maxf(0.0, h - _cooling(shape, w, drying, seconds, residue))
		if reached:
			state["heat"] = target_h
		state["cold_stage"] = stage_at(float(state["heat"]), stage)
		state["wet"] = wet_end if wet_end >= 0.0 else maxf(0.0, w - drying * seconds)
		_fire_clock(state, seconds, fire, outside)
		remaining = maxf(0.0, remaining - seconds)
	# 유한 입력이라도 덧셈이 넘친 상태는 받아들이지 않는다.
	return state if saved_ok(state) else saved.duplicate()


func soak(x: float) -> void:
	if is_finite(x):
		wet = clampf(wet + x, 0.0, 1.0)


func tick(delta: float, ctx: Dictionary) -> void:
	if not is_finite(delta) or delta <= 0.0 or not _context_ok(ctx):
		return
	restore(advance(save_of(), delta, ctx))
