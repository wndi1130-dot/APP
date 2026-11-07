extends RefCounted
## The short breath and the stop's accumulated fatigue use separate clocks.

const Heat = preload("res://game/sim/body_heat.gd")

const RUN_FATIGUE := 0.004
const OVERLOAD_FATIGUE := 1.6
const COLD_FATIGUE := 1.25
# 573/581, 설계 4.1·4.2 B7. 단계는 중복 곱하지 않고 S는 한 번만 섞는다.
const COLD_FATIGUE_BY_STAGE := [1.0, 1.0, 1.25, 1.80]
const COLD_BREATH_BY_STAGE := [1.0, 1.0, 1.10, 1.15]
const COLD_REST_BY_STAGE := [1.0, 1.0, 0.75, 0.50]
const REST_RECOVER := 1.0 / 120.0
const BREATH_RUN := 0.12
const MELEE_BREATH_PER_SECOND := BREATH_RUN # reserved for the combat owner
const BREATH_REST := 0.25
const RUN_BREATH_MIN := 0.15
const RUN_BREATH_RESUME := 0.25
const FATIGUE_LIGHT := 0.5
const FATIGUE_HEAVY := 0.8
const WALK_RECOVERY_MULT := 0.25
const CROUCH_EFFORT_MULT := 1.5
## Past half the load a run (or a climb) costs half as much breath again (card G 가).
const LOAD_BREATH_MULT := [1.0, 1.5, 1.5, 2.8]
## Under the emergency ration law (decision 430) the underfed body has this
## much of its breath and of its stop's stamina: it tires that much sooner.
const RATION_CUT_STAMINA := 0.85


static func fatigue_mult(ctx: Dictionary) -> float:
	var value := OVERLOAD_FATIGUE if int(ctx.get("carry_state", 0)) >= 2 else 1.0
	return value * Heat.cold_factor(ctx, COLD_FATIGUE_BY_STAGE)


static func breath_mult(ctx: Dictionary) -> float:
	var value: float = LOAD_BREATH_MULT[clampi(int(ctx.get("carry_state", 0)), 0, 3)]
	value *= Heat.cold_factor(ctx, COLD_BREATH_BY_STAGE)
	if bool(ctx.get("crouched", false)):
		value *= CROUCH_EFFORT_MULT
	return value * maxf(1.0, float(ctx.get("torso_effort", 1.0)))


static func advance(exhaustion: float, breath: float, delta: float, ctx: Dictionary) -> Vector2:
	if delta <= 0.0:
		return Vector2(exhaustion, breath)
	var running := bool(ctx.get("running", false))
	var moving := bool(ctx.get("moving", running))
	var working := bool(ctx.get("swinging", false)) or bool(ctx.get("working", false))
	var fatigue := clampf(exhaustion, 0.0, 1.0)
	var air := clampf(breath, 0.0, 1.0)
	if running:
		fatigue += RUN_FATIGUE * delta * fatigue_mult(ctx) * maxf(1.0, float(ctx.get("torso_effort", 1.0)))
		air -= BREATH_RUN * delta * breath_mult(ctx)
	elif not working:
		# At rest the breath comes back in full whatever the stop's fatigue: no
		# decision or brief line slows it (body_injury 4: 숨은 몇 초 쉬면 돌아온다).
		var recovery := 1.0
		if moving:
			recovery = maxf(0.0, 1.0 - fatigue) * WALK_RECOVERY_MULT
		if not moving or int(ctx.get("carry_state", 0)) < 2:
			air += BREATH_REST * delta * recovery
		if bool(ctx.get("indoor_rest", false)) and not moving:
			fatigue -= REST_RECOVER * delta * Heat.cold_factor(ctx, COLD_REST_BY_STAGE)
	return Vector2(clampf(fatigue, 0.0, 1.0), clampf(air, 0.0, 1.0))


## A climb pays its equivalent active seconds on entry, even when cut short.
static func climb_cost(seconds: float, ctx: Dictionary) -> Vector2:
	var duration := maxf(0.0, seconds)
	return Vector2(RUN_FATIGUE * duration * fatigue_mult(ctx), BREATH_RUN * duration * breath_mult(ctx))
