extends "res://addons/gut/test.gd"
## 573/581 PR-A. 새 정적 API는 Script로 호출해 이전 판에서도 시험이 수집된다.

const Heat = preload("res://game/sim/body_heat.gd")
const Body = preload("res://game/sim/body_state.gd")
const Person = preload("res://game/actors/person.gd")
const Wear = preload("res://game/sim/wear.gd")
const Carry = preload("res://game/sim/carry.gd")


func _heat(method: String, args: Array) -> Variant:
	var script: Script = Heat
	var found := false
	for entry: Dictionary in script.get_script_method_list():
		if String(entry.get("name", "")) == method:
			found = true
			break
	if not found:
		fail_test("581 정적 함수 없음: " + method)
		return null
	return script.callv(method, args)


func test_stage_hysteresis_boundaries() -> void:
	for row in [[96.0, 0, 0], [95.999, 0, 1], [98.999, 1, 1], [99.0, 1, 0],
		[88.0, 1, 1], [87.999, 1, 2], [90.999, 2, 2], [91.0, 2, 1],
		[58.0, 2, 2], [57.999, 2, 3], [60.999, 3, 3], [61.0, 3, 2], [100.0, 3, 0]]:
		assert_eq(_heat("stage_at", [row[0], row[1]]), row[2], str(row))


func test_three_stages_and_wet_is_not_an_instant_stage() -> void:
	var p := Person.new()
	p.heat.heat = 10.0
	assert_eq(p.cold_level(), 3)
	p.heat.heat = 100.0
	p.heat.wet = 0.01
	assert_eq(p.cold_level(), 0)
	p.free()


func test_preparation_temperature_and_shortfall_boundaries() -> void:
	for row in [[0.6, 0.0], [0.45, 0.5], [0.4, 0.5], [0.2, 1.0]]:
		var value: Variant = _heat("preparation", [{"ambient_c": -20.0, "warmth": row[0] / 0.8, "warmth_reference": 1.0}, 0.0])
		if value == null:
			return
		assert_true(value["valid"])
		assert_almost_eq(value["severity"], row[1], 0.0000001)
	for row in [[20.0, 0.2], [0.0, 0.2], [-5.0, 0.3], [-10.0, 0.4], [-20.0, 0.6], [-30.0, 0.8], [-50.0, 0.8]]:
		assert_almost_eq(float(_heat("required_warmth", [row[0]])), row[1], 0.0000001)
	assert_almost_eq(float(_heat("felt_temperature", [-10.0, 1.0, 0.5])), -20.0, 0.0000001)
	assert_almost_eq(float(_heat("felt_temperature", [15.0, 1.0, 0.0])), 15.0, 0.0000001)


func test_unbounded_layers_and_diminishing_positive_loss() -> void:
	var p := Person.new()
	p.worn.clear()
	Wear.put_on(p, Wear.make("undershirt_cotton"))
	assert_almost_eq(Wear.warmth(p, 0.0), 0.04, 0.0000001, "원보온 0인 실제 겹도 0.04")
	Wear.put_on(p, Wear.make("jacket_short"))
	assert_almost_eq(Wear.warmth(p, 0.0), pow(0.7, 1.5) + 0.08, 0.0000001)
	Wear.put_on(p, Wear.make("coat_long"))
	assert_gt(Wear.warmth(p, 0.0), 1.2)
	p.free()
	var losses: Array = []
	for u in [0.0, 1.0, 2.0, 3.0, 1000000.0]:
		var value: Variant = _heat("warmth_loss", [u])
		if value == null:
			return
		assert_true(is_finite(float(value)))
		assert_gt(float(value), 0.0)
		losses.append(float(value))
	assert_almost_eq(losses[1], 0.77, 0.0000001)
	assert_gt(losses[0] - losses[1], losses[1] - losses[2])
	assert_gt(losses[1] - losses[2], losses[2] - losses[3])
	var invalid: Variant = _heat("preparation", [{"warmth_reference": 0.0}, 0.0])
	if invalid != null:
		assert_false(invalid["valid"], "W기준 0은 데이터 오류")


func test_recovery_curve_and_place_temperatures() -> void:
	var low: Variant = _heat("recovery_rate", [0.0, 0.2])
	if low == null:
		return
	assert_almost_eq(float(low) / float(_heat("recovery_rate", [100.0, 0.2])), 4.5, 0.0000001)
	for row in [[0.0, 73.066], [58.0, 98.105]]:
		var h := Heat.new()
		h.heat = row[0]
		h.tick(120.0, {"stove": true})
		assert_almost_eq(h.heat, row[1], 0.002)
	for row in [[{"indoor": true, "ambient_c": 20.0}, 20.0],
		[{"indoor": true, "powered": true}, 21.0], [{"stove": true}, 32.0], [{"small_fire": true}, 24.0],
		[{"indoor": true, "ambient_c": -20.0, "indoor_ratio": 0.5}, 0.0]]:
		assert_almost_eq(float(_heat("place_temperature", [row[0]])), row[1], 0.0000001)


func test_cooling_boundary_counts_only_frozen_seconds() -> void:
	# 마른 U=1에서 정확히 0.1/초가 되는 기온. 58.1 -> 58까지 1초.
	var ctx := {"ambient_c": 10.0 - 24.0 * 0.1 / (0.11 * 0.77), "warmth": 1.0, "cold_severity": 1.0}
	var h := Heat.new()
	h.heat = 58.1
	h.tick(2.0, ctx)
	assert_almost_eq(h.heat, 57.9, 0.0000001)
	assert_almost_eq(float(h.get("cold_frozen_s")), 1.0, 0.000001)
	assert_eq(h.level(), 3)
	# 회복 경계 시각도 먼저 구한 뒤 그 시각 전의 3단계 초만 센다.
	var start: Variant = _heat("recovery_heat", [61.0, 0.2, -1.0])
	if start == null:
		return
	h.heat = float(start)
	h.set("cold_stage", 3)
	h.set("cold_frozen_s", 0.0)
	h.tick(2.0, {"stove": true, "cold_severity": 1.0})
	assert_almost_eq(float(h.get("cold_frozen_s")), 1.0, 0.000001)
	assert_eq(h.level(), 2)


func test_linear_boundary_times_for_two_second_cooling_and_recovery() -> void:
	var enter: Variant = _heat("linear_crossing_seconds", [58.1, 58.0, -0.1])
	var leave: Variant = _heat("linear_crossing_seconds", [60.9, 61.0, 0.1])
	if enter == null or leave == null:
		return
	assert_almost_eq(2.0 - float(enter), 1.0, 0.000001, "식는 2초 중 경계 뒤 1초")
	assert_almost_eq(minf(2.0, float(leave)), 1.0, 0.000001, "데우는 2초 중 경계 앞 1초")
	assert_eq(_heat("linear_crossing_seconds", [60.9, 61.0, 0.0]), INF)


func test_small_fire_and_indoor_dry_the_existing_wet_value() -> void:
	var h := Heat.new()
	h.wet = 1.0
	h.heat = 0.0
	h.tick(60.0, {"small_fire": true})
	assert_almost_eq(h.wet, 0.875, 0.000001)
	assert_almost_eq(h.heat, 4.5 / 0.035 * (1.0 - exp(-0.18 * 0.035 * 60.0)), 0.000001)
	h.wet = 1.0
	h.tick(60.0, {"indoor": true})
	assert_almost_eq(h.wet, 0.94, 0.000001)


func _same_heat(a, b) -> void:
	var first: Dictionary = a.save_of()
	var second: Dictionary = b.save_of()
	for key in first:
		if first[key] is float:
			assert_almost_eq(first[key], second.get(key, -1.0), 0.000001, key)
		else:
			assert_eq(first[key], second.get(key), key)


func test_large_delta_matches_partitions_with_wet_clothes_and_fire_clocks() -> void:
	for ctx in [{"ambient_c": -30.0, "warmth_dry": 1.0, "warmth_wet_loss": 0.6, "cold_severity": 0.5},
		{"stove": true, "cold_severity": 1.0}, {"indoor": true, "resting": true, "cold_severity": 0.5}]:
		var a := Heat.new()
		a.heat = 57.0
		a.wet = 1.0
		a.set("cold_stage", 3)
		a.set("fire_warm_stacks", 3)
		a.set("fire_decay_s", 37.0)
		a.set("fire_charge_s", 12.0)
		var b := Heat.new()
		b.restore(a.save_of())
		a.tick(3600.0, ctx)
		for i in 3600:
			b.tick(1.0, ctx)
		_same_heat(a, b)


func test_hand_risk_uses_one_glove_factor_and_explicit_recovery() -> void:
	for risk in [0.0, 50.0, 75.0, 100.0]:
		assert_eq(_heat("hand_warmth", [risk]), 100.0 - risk)
	for row in [[0.0, 0.0, 8.0], [0.3, 0.0, 2.4], [0.3, 1.0, 5.6]]:
		var next: Variant = _heat("advance_hand_risk", [0.0, 60.0, {"ambient_c": -15.0, "glove_warmth": row[0]}, row[1]])
		if next == null:
			return
		assert_almost_eq(float(next), row[2], 0.000001)
	for row in [["warming_hands", 30.0], ["rubbing_arms", 40.0], ["hands_in_pockets", 48.0]]:
		var ctx := {"ambient_c": -15.0}
		ctx[row[0]] = true
		assert_almost_eq(float(_heat("advance_hand_risk", [50.0, 60.0, ctx, 0.0])), row[1], 0.000001)


## Review faad2ee6 L1 (coordinator 11-08): gloves count as wet only from the soaked line
## (Carry.SOAKED_THRESHOLD 0.5), so sweat (which stops at 0.4) does not take their protection away.
func test_wet_gloves_start_at_the_soaked_line() -> void:
	var glove := {"ambient_c": -15.0, "glove_warmth": 0.3}
	for row in [[0.004, 2.4], [0.4, 2.4], [0.49, 2.4], [0.5, 5.6], [0.8, 5.6]]:
		var next: Variant = _heat("advance_hand_risk", [0.0, 60.0, glove, row[0]])
		if next == null:
			return
		assert_almost_eq(float(next), row[1], 0.000001, "젖음 %s" % str(row[0]))


## A long tick that dries through the soaked line counts wet gloves only until the line.
func test_drying_through_the_soaked_line_splits_the_glove_rate() -> void:
	var ctx := {"ambient_c": -15.0, "glove_warmth": 0.3, "warmth": 1.0}
	var whole := Heat.new()
	whole.wet = 0.6
	whole.tick(120.0, ctx)
	var steps := Heat.new()
	steps.wet = 0.6
	for i in 120:
		steps.tick(1.0, ctx)
	# 0.6 -> 0.5 drying at 6%/min takes 100 s at x0.7, then 20 s at x0.3.
	var expected := 100.0 * Heat.HAND_RISE * 0.7 + 20.0 * Heat.HAND_RISE * 0.3
	assert_almost_eq(float(whole.get("hand_risk")), expected, 0.0001)
	assert_almost_eq(float(steps.get("hand_risk")), float(whole.get("hand_risk")), 0.0001)


func test_fire_residue_charges_decays_and_preserves_partial_clocks() -> void:
	var h := Heat.new()
	h.tick(180.0, {"stove": true})
	assert_eq(h.get("fire_warm_stacks"), 3)
	var ctx := {"ambient_c": -14.0, "warmth": 1.0}
	var before := h.heat
	h.tick(60.0, ctx)
	assert_almost_eq(before - h.heat, 60.0 * 0.11 * 0.77 * 0.4, 0.000001)
	assert_eq(h.get("fire_warm_stacks"), 2)
	h.tick(120.0, ctx)
	assert_eq(h.get("fire_warm_stacks"), 0)
	before = h.heat
	h.tick(1.0, ctx)
	assert_almost_eq(before - h.heat, 0.11 * 0.77, 0.000001)
	h.tick(35.0, {"stove": true})
	var restored := Heat.new()
	restored.restore(h.save_of())
	restored.tick(25.0, {"stove": true})
	assert_eq(restored.get("fire_warm_stacks"), 1)
	restored.tick(25.0, ctx)
	restored.tick(1.0, {"stove": true})
	assert_almost_eq(float(restored.get("fire_decay_s")), 25.0, 0.000001)
	restored.tick(35.0, ctx)
	assert_eq(restored.get("fire_warm_stacks"), 0)


func test_return_risk_blocks_weight_the_seconds_and_resume_partials() -> void:
	for severity in [0.0, 0.5, 1.0]:
		var h := Heat.new()
		h.heat = 0.0
		h.tick(540.0, {"cold_severity": severity})
		assert_almost_eq(float(h.get("cold_frozen_s")), 540.0, 0.000001)
		assert_almost_eq(float(h.get("cold_risk_units")), 3.0 * severity, 0.000001)
	var first := Heat.new()
	first.heat = 0.0
	first.tick(120.0, {"cold_severity": 0.5})
	var next := Heat.new()
	next.restore(first.save_of())
	next.tick(60.0, {"cold_severity": 1.0})
	assert_almost_eq(float(next.get("cold_risk_units")), 2.0 / 3.0, 0.000001)
	assert_almost_eq(float(next.get("frozen_risk_block_s")), 0.0, 0.000001)


func test_wet_risk_once_per_exposure_and_no_double_frozen_seconds() -> void:
	var h := Heat.new()
	h.heat = 90.0
	h.set("cold_stage", 2)
	h.wet = 1.0
	# 젖음은 매 호출의 입력으로 유지하되, 1초 안의 마름은 그대로 계산한다.
	for i in 360:
		h.tick(1.0, {"ambient_c": 10.0, "wet": 1.0, "cold_severity": 1.0})
	assert_almost_eq(float(h.get("cold_risk_units")), 1.0, 0.000001)
	assert_true(bool(h.get("wet_risk_given")))
	h.heat = 0.0
	h.tick(180.0, {"ambient_c": 10.0, "wet": 1.0, "cold_severity": 1.0})
	assert_almost_eq(float(h.get("cold_risk_units")), 2.0, 0.000001)
	h.wet = 0.0
	h.tick(1.0, {"ambient_c": 10.0})
	assert_false(bool(h.get("wet_risk_given")))
	h.heat = 90.0
	h.set("cold_stage", 2)
	for i in 180:
		h.tick(1.0, {"ambient_c": 10.0, "wet": 1.0, "cold_severity": 0.5})
	assert_almost_eq(float(h.get("cold_risk_units")), 2.5, 0.000001)


func test_wet_partial_block_survives_restore_and_weights_both_outfits() -> void:
	var h := Heat.new()
	h.heat = 90.0
	h.set("cold_stage", 2)
	h.wet = 1.0
	h.tick(120.0, {"ambient_c": 10.0, "cold_severity": 0.5})
	var next := Heat.new()
	next.restore(h.save_of())
	next.tick(60.0, {"ambient_c": 10.0, "cold_severity": 1.0})
	assert_almost_eq(float(next.get("cold_risk_units")), 2.0 / 3.0, 0.000001)
	assert_true(bool(next.get("wet_risk_given")))
	assert_almost_eq(float(next.get("cold_frozen_s")), 0.0, 0.000001)


func test_an_hour_at_zero_cannot_kill_or_down_an_unwounded_body() -> void:
	var p := Person.new()
	p.heat.heat = 0.0
	p.heat.tick(3600.0, {"ambient_c": -40.0, "cold_severity": 1.0})
	p.body.tick(3600.0, {"cold_level": p.cold_level(), "cold_severity": 1.0})
	assert_eq(p.cold_level(), 3)
	assert_eq(p.heat.heat, 0.0)
	assert_false(p.body.downed)
	assert_false(p.body.dead)
	assert_true(p.body.wounds.is_empty())
	assert_eq(p.body.exhaustion, 0.0)
	p.free()


func test_empty_invalid_inputs_and_zero_time_are_defined() -> void:
	var h := Heat.new()
	var before: Dictionary = h.save_of()
	for delta in [0.0, -1.0, NAN, INF]:
		h.tick(delta, {})
		assert_eq(h.save_of(), before)
	for ctx in [{"ambient_c": NAN}, {"ambient_c": INF}, {"ambient_c": "cold"}, {"warmth_reference": 0.0}]:
		h.tick(3600.0, ctx)
		assert_eq(h.save_of(), before)
	h.tick(1.0, {"warmth": 0.0})
	assert_true(is_finite(h.heat))
	assert_lt(h.heat, 100.0)
	var empty: Variant = _heat("preparation", [{"warmth": 0.0}, 0.0])
	if empty != null:
		assert_true(empty["valid"])
		assert_eq(empty["severity"], 1.0)


func test_restore_old_defaults_and_reject_bad_heat_without_partial_mutation() -> void:
	var h := Heat.new()
	h.restore({"heat": 90.0, "wet": 0.8, "cold_stage": 2, "hand_risk": 50.0,
		"fire_warm_stacks": 2, "fire_charge_s": 12.0, "fire_decay_s": 41.0,
		"cold_frozen_s": 120.0, "frozen_risk_block_s": 120.0, "frozen_block_weighted_s": 60.0})
	assert_eq(h.level(), 2, "H=90에서 회복 중인 2단계를 보존")
	var before: Dictionary = h.save_of()
	for bad in [{"heat": NAN}, {"cold_stage": 4}, {"hand_risk": -1.0}, {"hand_risk": NAN}, {"wet_risk_given": "false"}]:
		h.restore(bad)
		assert_eq(h.save_of(), before, str(bad))
	h.restore({"heat": 90.0, "wet": 0.0})
	assert_eq(h.level(), 1, "옛 저장은 들어가는 문턱으로 분류")
	for key in ["hand_risk", "fire_warm_stacks", "fire_charge_s", "fire_decay_s", "cold_frozen_s", "cold_risk_units", "frozen_risk_block_s", "frozen_block_weighted_s", "wet_risk_block_s", "wet_block_weighted_s"]:
		assert_almost_eq(float(h.get(key)), 0.0, 0.000001, key)
	assert_false(bool(h.get("wet_risk_given")))
	h.restore({})
	assert_eq(h.heat, 100.0)
	assert_eq(h.level(), 0)


func test_person_shares_one_preparation_value_with_body_and_fatigue() -> void:
	var p := Person.new()
	p.heat.heat = 10.0
	if not p.has_method("refresh_cold"):
		fail_test("581 사람의 방한 입력 도우미 없음")
		p.free()
		return
	p.call("refresh_cold", -20.0, 0.0)
	var full: Dictionary = p.call("fatigue_context")
	assert_eq(full["cold_level"], 3)
	assert_eq(full["cold_severity"], 0.0)
	assert_eq(p.body.cold_level, 3)
	assert_eq(p.mults()["move"], 1.0)
	# Strip everything but the shoes: bare feet carry their own walking penalty
	# (body_state BAREFOOT_MOVE), which is not the 581 cold multiplier under test.
	var shoes_key: String = Wear.holder_slot(p, "shoes")
	assert_ne(shoes_key, "", "기본 차림에 신발이 있다")
	var shoes: Dictionary = p.worn[shoes_key]
	p.worn.clear()
	p.worn[shoes_key] = shoes
	assert_false(Wear.barefoot(p))
	p.call("refresh_cold", -20.0, 0.0)
	var bare: Dictionary = p.call("fatigue_context")
	assert_eq(bare["cold_severity"], 1.0)
	assert_almost_eq(Body.fatigue_mult(bare), 1.80, 0.000001)
	assert_almost_eq(float(p.mults()["move"]), 0.65, 0.000001)
	assert_almost_eq(p.speed(0), Person.WALK * 0.65, 0.000001)
	p.running = true
	assert_almost_eq(p.speed(0), Person.RUN * 0.65, 0.000001)
	assert_eq(p.mult_ctx()["cold_severity"], bare["cold_severity"])
	assert_eq(p.body_context()["cold_severity"], bare["cold_severity"])
	p.free()


func test_carry_factor_is_pure_and_does_not_change_capacity() -> void:
	var script: Script = Carry
	var found := false
	for entry: Dictionary in script.get_script_method_list():
		if String(entry.get("name", "")) == "cold_carry_limit_factor":
			found = true
			break
	if not found:
		fail_test("581 짐 비율 함수 없음")
		return
	var p := Person.new()
	var limit := p.carry_limit()
	for severity in [0.0, 0.5, 1.0]:
		for stage in 4:
			assert_almost_eq(float(script.call("cold_carry_limit_factor", severity, stage)),
				1.0 - severity * [0.0, 0.0, 0.1, 0.2][stage], 0.0000001)
	p.heat.heat = 0.0
	p.set("cold_severity", 1.0)
	assert_eq(p.carry_limit(), limit)
	p.free()
