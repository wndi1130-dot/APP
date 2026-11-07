extends "res://addons/gut/test.gd"

const Heat = preload("res://game/sim/body_heat.gd")

# 581 OK-9: 보온은 마른 기본 차림 U=1을 기준으로 한다.
const OUTSIDE := {"ambient_c": -14.0, "indoor": false, "stove": false, "warmth": 1.0, "windproof": 0.0, "moving": false, "wind": 0.0}


func _time_to_level(h: Heat, target: int, ctx: Dictionary) -> float:
	var t := 0.0
	while h.level() < target and t < 7200.0:
		h.tick(1.0, ctx)
		t += 1.0
	return t


func test_level_boundaries() -> void:
	# 573/581 설계 2.1: 들어가는 문턱 96·88·58.
	assert_eq(Heat.level_of(100.0), 0)
	assert_eq(Heat.level_of(96.0), 0)
	assert_eq(Heat.level_of(95.999), 1)
	assert_eq(Heat.level_of(88.0), 1)
	assert_eq(Heat.level_of(87.999), 2)
	assert_eq(Heat.level_of(58.0), 2)
	assert_eq(Heat.level_of(57.999), 3)
	assert_eq(Heat.level_of(0.0), 3)
	var h := Heat.new()
	assert_eq(h.level(), 0)


func test_calibration_standing_outside_normal_clothes() -> void:
	# 581의 새 문턱과 U=1 손실 0.11*0.77. 1초 표본의 오차만 허용한다.
	var h := Heat.new()
	var t_cold := _time_to_level(h, 1, OUTSIDE)
	assert_between(t_cold, 4.0 / 0.0847, 4.0 / 0.0847 + 1.0)
	var t_hypo := t_cold + _time_to_level(h, 2, OUTSIDE)
	assert_between(t_hypo, 12.0 / 0.0847, 12.0 / 0.0847 + 1.0)


func test_moving_wind_wet_change_speed() -> void:
	var base := Heat.loss_rate(OUTSIDE, 0.0)
	var mv := OUTSIDE.duplicate()
	mv["moving"] = true
	assert_almost_eq(Heat.loss_rate(mv, 0.0), base * 0.8, 0.00001)
	var windy := OUTSIDE.duplicate()
	windy["wind"] = 1.0
	assert_almost_eq(Heat.loss_rate(windy, 0.0), base * 2.0, 0.00001)
	windy["windproof"] = 1.0
	assert_almost_eq(Heat.loss_rate(windy, 0.0), base, 0.00001)
	assert_almost_eq(Heat.loss_rate(OUTSIDE, 1.0), base * 2.0, 0.00001)
	var warm := OUTSIDE.duplicate()
	warm["warmth"] = 1.2
	assert_lt(Heat.loss_rate(warm, 0.0), base)


func test_ambient_scales_loss() -> void:
	var mild := OUTSIDE.duplicate()
	mild["ambient_c"] = 10.0
	assert_eq(Heat.loss_rate(mild, 0.0), 0.0)
	mild["ambient_c"] = -2.0
	assert_almost_eq(Heat.loss_rate(mild, 0.0), Heat.loss_rate(OUTSIDE, 0.0) * 0.5, 0.00001)


func test_indoor_temperature_and_stove_curve() -> void:
	# 581 OK-9: 자리 기온을 사용하고 종전 실내 0.25를 중복 곱하지 않는다.
	var a := Heat.new()
	var b := Heat.new()
	var inside := OUTSIDE.duplicate()
	inside["indoor"] = true
	inside["resting"] = false
	a.tick(100.0, OUTSIDE)
	b.tick(100.0, inside)
	assert_almost_eq(100.0 - b.heat, (100.0 - a.heat) * 7.0 / 24.0, 0.0001)
	var stove := inside.duplicate()
	stove["stove"] = true
	a.heat = 40.0
	a.tick(10.0, stove)
	assert_almost_eq(a.heat, 4.5 / 0.035 - (4.5 / 0.035 - 40.0) * exp(-0.007 * 10.0), 0.0001)
	a.tick(1000.0, stove)
	assert_eq(a.heat, 100.0)


func test_heat_never_below_zero() -> void:
	var h := Heat.new()
	h.tick(100000.0, OUTSIDE)
	assert_eq(h.heat, 0.0)
	assert_eq(h.level(), 3)


func test_soak_and_drying() -> void:
	# 581 OK-9: 불 곁 12.5%/분, 실내·종전 느린 마름 6%/분.
	var h := Heat.new()
	h.soak(0.7)
	h.soak(0.7)
	assert_eq(h.wet, 1.0)
	h.soak(-2.0)
	assert_eq(h.wet, 0.0)
	h.soak(1.0)
	var stove := OUTSIDE.duplicate()
	stove["stove"] = true
	h.tick(10.0, stove)
	assert_almost_eq(h.wet, 1.0 - 0.125 / 6.0, 0.0001)
	h.tick(10.0, OUTSIDE)
	assert_almost_eq(h.wet, 1.0 - 0.125 / 6.0 - 0.01, 0.0001)
	h.tick(1000.0, stove)
	assert_eq(h.wet, 0.0)


func test_wet_cools_twice_as_fast() -> void:
	var dry := Heat.new()
	var soaked := Heat.new()
	soaked.soak(1.0)
	var t_dry := _time_to_level(dry, 1, OUTSIDE)
	var t_wet := _time_to_level(soaked, 1, OUTSIDE)
	assert_between(t_wet / t_dry, 0.48, 0.56)


func test_ctx_wet_applies_and_soaks_the_clothes() -> void:
	var a := Heat.new()
	var b := Heat.new()
	var sleet := OUTSIDE.duplicate()
	sleet["wet"] = 1.0
	a.tick(10.0, OUTSIDE)
	b.tick(10.0, sleet)
	# 581 긴 틱: 같은 (1+w) 식을 틱 중 마르는 w에 대해 적분한다.
	assert_almost_eq(100.0 - b.heat, (100.0 - a.heat) * (2.0 - 0.5 * Heat.DRY_SLOW * 10.0), 0.0001)
	# Sleet wets the clothes and they stay wet till dried (body_injury 8.3: 옷이 젖는다).
	assert_almost_eq(b.wet, 1.0 - Heat.DRY_SLOW * 10.0, 0.0001)
