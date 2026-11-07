import { riotTick } from './riot';
import { addCard, COUNCIL_LINK, END_LINK } from './state';
import { noteDrop, noteInjury, noteRelief, rebalanceBeds, reconcileRoster, woundTick } from './wounds';
import { budgetNextSeg } from './budget';
import { lateNextSeg } from './late';
import { blizzardActive, disasterCoal, disasterDepart, disasterSettle } from './disaster';
import { AR, arrivalsAfterStop, arrivalsArrive, arrivalsAway, arrivalsSettle, arrivalsTravel } from './arrivals';
import { crewShortNow, crewShortSpent, deathEmergCost } from './death_weight';
import { climateDepart, climateSettle, freezeCoal, freezeDepart, freezeFood, stageAt, tempMult } from './climate';
import { CALM, calmCoal, calmNight, calmSettle, calmTension, potRunning } from './calm';
import { bump, bumpParts, bumpRel, put } from './ledger';
import { addSupplies, SUP_YIELD, suppliesRelations, suppliesUse } from './supplies';
import { drawTravelEvent } from './cards';
import { addContentCard, contentAwayTick, contentFollowupTick, contentPool } from './content';
import { locoCoal } from './loco';
import { enterStranded, reapplyAway, segKmOf, stallKm, strandedDepart, strandedSettle, tripTick } from './stranded';
import { onDeath, strangerCorpse, takeKinBody } from './death';
import { arriveHub, hubLeakTick, hubOmenTick } from './hub';
import { josa } from './josa';
import { needTick } from './needs';
import { noteBroken } from './council_log';
import { mourners, peopleCardRecent, peopleTick, pickVictims, raisedLines } from './people';
import { hash, markSeen, rollStopView } from './omens';
import type { RiskLevel } from './omens';
import { BRIBE_EXPOSE, CHORE_COMMS, COMMS, COMM_NAME, CREW, CREW_COST, CREW_COST_REF, CREW_HAUL, CREW_HAUL_OVER, FETCH_WANT, LAWS, LOOT_KEYS, LOOT_NAME, P, PLACES, PROTEST, REST_FLOOR, ROUTE, STAY } from './data';
import type { Comm, CrewCurve, LootKey, PlaceDef, StayId } from './data';
import { agendaOptions, agendaTitle, canDecree, dealHolds, isLawAgenda, sameAgenda, dropUnratified, endEmergencyPowers, exposeBribe, finishPreVote, offend, openCouncil, preVote, stance, aiAgendaPick } from './politics';
import {
  addSecret, clamp, CREW_BUSY, CREW_EXTRAS, isGone, isSessionSeg, journal, lawActive, PROFILES, rnd, seats, situation, stageOf, storyOf,
} from './state';
import type { Game, StopResult, StopState } from './state';
// S1c 내정 훅(domestic/hooks.ts). g.dom이 없으면 모두 S1a 그대로 돌려준다.
import {
  domesticBroadcast, domesticDepart, domesticForecast, domesticPyreWood, domesticHaulMult, domesticPromise, domesticRiskMult, domesticSettle,
  domesticStop, domesticStrikeLine, domesticStrikeRuns, domesticThawMult,
} from './domestic/hooks';
import { D } from './domestic/data';
import { insulatedShare, lawTechRes } from './domestic/lawtech';
import { personById, techMult } from './domestic/state';
import { childHaul, childSettle, countHands, handsNote } from './domestic/classroom';
import { heatAllocSettle } from './domestic/heat_alloc';
import { reconcileStore } from './domestic/decor_data';
import { applyScoutGear, effThreat, scoutHaulNow, scoutNowText, scoutPlan, threatStep } from './domestic/scout_gear';
// S1b 어두운 길 훅(dark/hooks.ts). g.dark가 없으면 아무 일도 안 한다.
import './decree'; // 비상대권 중 카드의 '포고로 정한다'(모든 판, 불러오면 등록된다)
import { voiceKept } from './promise_voice';
import { rationCutFood } from './ration_cut';
import { handsCoal, handsSettle, handsWatchMult } from './hands';
import { trailAfterStop } from './trail';
import { countCoalStop, trackLookback, writeLookback } from './lookback';
import { darkFinish, darkHaulMult, darkPowersEnd, darkPrep, darkSettle, darkStop, darkStopTarget, darkTravel } from './dark/hooks';
import { darkPyreWeights, darkStoredWeight } from './dark/corpses';

// 한 구간의 다섯 단계: 출발 전 운영 → 이동 → 정차 → 의회(회기일 때) → 정산(S1 기획서 3장).

export const PHASES = ['prep', 'travel', 'stop', 'council', 'settle'] as const;
export const PHASE_NAME: Record<string, string> = {
  prep: '출발 전 운영', travel: '이동', stop: '정차', council: '의회', settle: '정산', end: '끝',
};

export function pendingCards(g: Game): number {
  return g.cards.length;
}

export interface Primary { label: string; ok: boolean; why?: string }

export function primaryAction(g: Game): Primary {
  if (g.phase === 'end') return { label: '끝', ok: false };
  if (g.cards.length > 0) return { label: `서류 ${g.cards.length}장`, ok: false, why: '먼저 서류를 처리한다' };
  switch (g.phase) {
    case 'prep': return { label: '출발', ok: true };
    case 'travel': return g.inStrike || g.stranded || stallsEnRoute(g) ? { label: isSessionSeg(g.seg) ? '식당칸으로' : '정산으로', ok: true } : { label: '정차', ok: true };
    case 'stop': return g.stop?.done ? { label: isSessionSeg(g.seg) ? '식당칸으로' : '정산으로', ok: true } : { label: '정차 결정', ok: false, why: '정차 카드를 고른다' };
    case 'council': {
      const council = g.council;
      if (council?.pre && !council.pre.result && council.result) return { label: '다음 안건', ok: true };
      if (council && !council.martial && (council.options.length > 0 || preVote(g)) && !council.result) return { label: '표결', ok: false, why: '표결을 한다' };
      return { label: council?.special ? '회기를 닫는다' : '정산으로', ok: true };
    }
    case 'settle': return { label: g.seg >= P.segments && !g.stranded ? (g.hub?.plan ? '열차를 돌린다' : '라이프치히 도착') : '다음 구간', ok: true };
    default: return { label: '', ok: false };
  }
}

/** 주 단추. 단계를 하나 넘긴다. */
export function advance(g: Game): void {
  if (!primaryAction(g).ok) return;
  switch (g.phase) {
    case 'prep':
      depart(g);
      if ((g.phase as Game['phase']) === 'travel') darkTravel(g);
      return;
    case 'travel': return runTravel(g);
    case 'stop': return afterStop(g);
    // 특별 회기(field_council.ts)는 구간 정산으로 가지 않고 연 단계로 돌아간다. 정규 회기 규칙은 그 뒤에 평소대로 돈다.
    case 'council': return preVote(g) ? finishPreVote(g) : g.council?.special ? void COUNCIL_LINK.leaveSpecial(g) : settle(g);
    case 'settle': return nextSegment(g);
    default: return;
  }
}

// ---- 출발 전 운영 ----
export function setLever(g: Game, c: Comm, which: 'heat' | 'ration', value: number): void {
  // S1b 계엄 중엔 경비대 배급 레버를 계엄이 올린 값 아래로 못 내린다(5.3 유지비). 거절이면 값은 그대로다.
  const lock = g.dark?.martial;
  if (lock && c === 'guard' && which === 'ration' && Math.round(value) < lock.rationLocked) return;
  const floor = which === 'heat' ? lawFloor(g, 'heatFloor') : lawFloor(g, 'rationFloor');
  g.comms[c][which] = clamp(Math.round(value), floor, 4);
}

export function lawFloor(g: Game, key: 'heatFloor' | 'rationFloor'): number {
  let floor = 0;
  for (const law of Object.keys(g.passed) as (keyof typeof LAWS)[]) floor = Math.max(floor, lawTechRes(g, law)[key] ?? 0);
  return floor;
}

function applyFloors(g: Game): void {
  const hf = lawFloor(g, 'heatFloor');
  const rf = lawFloor(g, 'rationFloor');
  for (const c of COMMS) {
    g.comms[c].heat = Math.max(g.comms[c].heat, hf);
    g.comms[c].ration = Math.max(g.comms[c].ration, rf);
  }
}

/** 배급장에게 맡기기: 시뮬레이터의 돌보는 정책과 같은 규칙으로 레버를 움직인다. */
export function autoLevers(g: Game): string[] {
  const changes: string[] = [];
  const hf = lawFloor(g, 'heatFloor');
  const rf = lawFloor(g, 'rationFloor');
  for (const c of COMMS) {
    const s = g.comms[c];
    const [w, r] = situation(g, c);
    if (w < 45 && g.coal > 50 && s.heat < 4) { s.heat += 1; changes.push(`${COMM_NAME[c]} 난방 +1`); }
    if (r < 45 && g.food > 50 && s.ration < 4) { s.ration += 1; changes.push(`${COMM_NAME[c]} 배급 +1`); }
    if (w > 65 && g.coal < 40 && s.heat > Math.max(1, hf)) { s.heat -= 1; changes.push(`${COMM_NAME[c]} 난방 −1`); }
    if (r > 65 && g.food < 40 && s.ration > Math.max(1, rf, c === 'guard' ? g.dark?.martial?.rationLocked ?? 0 : 0)) { s.ration -= 1; changes.push(`${COMM_NAME[c]} 배급 −1`); }
  }
  return changes;
}

/** 배급장 맡기기가 열리는 조건(s1c_domestic 6.4, 제안): 지나온 정차 6번 이상, 배급장이 사는 공동체가 호의(+15) 이상이고 적의가 없다.
 * 지지가 떨어져 꺼진 뒤 다시 켜는 선은 +20이다(공방장과 같다, J10 6번). 켜 둔 동안 끄는 선은 +15 그대로다.
 * 인구 조건은 S1에서 인구가 거의 늘지 않아 빼 두었다(S1c 시험판에서 '시작 인구 + 5'로 다시 본다). */
export const DELEGATE_AFTER = 6;
export const DELEGATE_ON = 15;
export const DELEGATE_RE_ON = 20;
/** 배급장이 사는 공동체. S1b 판이면 정해 둔 배급장의 칸, 아니면 앞칸(S1a 6장 #3: 앞칸이거나 기술·의무진). */
export function rationComm(g: Game): Comm {
  const id = g.dark?.staff.ration;
  return (id ? PROFILES.find(p => p.id === id)?.community : undefined) ?? 'front';
}
export function autoLeverStatus(g: Game): { ok: boolean; why?: string } {
  if (g.seg - 1 < DELEGATE_AFTER) return { ok: false, why: `정차 ${DELEGATE_AFTER}번을 지나면 맡길 수 있다` };
  const c = rationComm(g);
  const s = g.comms[c];
  const line = !g.autoLevers && g.autoDropped ? DELEGATE_RE_ON : DELEGATE_ON;
  if (s.rel < line || s.grudge > 0) {
    return { ok: false, why: `배급장이 사는 ${COMM_NAME[c]}${josa(COMM_NAME[c], '이/가')} 열차장을 따르지 않는다${line > DELEGATE_ON ? `(한 번 내려놓아서 관계 +${line}부터)` : ''}` };
  }
  return { ok: true };
}

export function setAutoLevers(g: Game, on: boolean): void {
  if (on && !autoLeverStatus(g).ok) return;
  g.autoLevers = on;
  if (on) g.autoDropped = false;
  if (on) {
    const changes = autoLevers(g);
    if (changes.length > 0) journal(g, `배급장이 레버를 움직였다: ${changes.join(', ')}.`);
  }
}

/** 난방 석탄. 단열한 칸이 있는 공동체는 몫만큼 덜 든다(결정 217·225). 바깥 기온을 켠 판은 단계 곱이 붙는다(climate.ts). 예고와 정산이 같이 부른다. */
export function heatCost(g: Game): number {
  return COMMS.reduce((sum, c) => sum + ((g.comms[c].heat * g.comms[c].pop) / 40) * (1 - D.insulateHeat * insulatedShare(g, c)), 0) * P.coalHeatPerLever * tempMult(g);
}
export function foodCost(g: Game): number {
  return COMMS.reduce((sum, c) => sum + g.comms[c].pop * g.comms[c].ration, 0) * P.foodPerPersonLever;
}

function lawSum(g: Game, key: 'tensionAdd' | 'foodAdd' | 'coalAdd' | 'fearAdd'): number {
  let sum = 0;
  for (const law of Object.keys(g.passed) as (keyof typeof LAWS)[]) {
    const v = lawTechRes(g, law)[key] ?? 0;
    // 비상식량감축법에서 꼬리칸을 빼면 덜 아낀다(ration_cut.ts)
    sum += law === 'emergency_ration' && key === 'foodAdd' ? rationCutFood(g, v) : v;
  }
  return sum;
}
function lawMult(g: Game, key: 'heatMult' | 'haulMult' | 'medMult' | 'deathMult'): number {
  let m = 1;
  for (const law of Object.keys(g.passed) as (keyof typeof LAWS)[]) {
    const v = lawTechRes(g, law)[key] ?? 1;
    m *= key === 'haulMult' ? childHaul(g, law, v) : v; // 수업과 같이 서면 아동 노동의 덤은 반이다(결정 205)
  }
  return m;
}

/** 꼬리칸이 작업을 거부 중인가(열기 1 이상, 관계 −40 이하). 누구를 보내도 산출이 깎이고 기관이 더 먹는다(결정 059). */
export function tailIdle(g: Game): boolean {
  const tail = g.comms.tail;
  return tail.fervor >= 1 && tail.rel <= -40;
}
const tailIdleCoal = (g: Game): number => (tailIdle(g) ? P.tailIdleCoal : 0);

/** 이번 구간에 들 석탄과 식량(정차 제외). 화면의 예고에 쓴다. */
export function forecast(g: Game): { coal: number; food: number } {
  const coal = heatCost(g) * lawMult(g, 'heatMult') + lawSum(g, 'coalAdd') + calmCoal(g) + (g.inStrike ? P.coalStrike : P.coalRun) - (g.forcedRun ? 2 : 0) + tailIdleCoal(g) + disasterCoal(g) + locoCoal(g) + freezeCoal(g) + handsCoal(g);
  const food = foodCost(g) * (1 + freezeFood(g)) + lawSum(g, 'foodAdd');
  const dom = domesticForecast(g); // S1c 내정 훅
  // 선 열차는 탈 석탄이 없다(난방도 난로에 든 것만). 식량은 평소대로 든다.
  return { coal: g.stranded ? 0 : coal + dom.coal, food: food * dom.foodMult + dom.food };
}

/**
 * 출발 전 예고(멈춘 열차 3.3): 이대로 가면 석탄이 모자라 어디서 서는지. 재난 석탄은 빼고 셈하니(예고는 늘 더 늦게 서는 쪽으로만 틀린다),
 * 실제로는 재난이 끼면 예고보다 앞에서 선다. 서지 않거나 이미 선 열차면 null.
 */
export function predictStall(g: Game): { atKm: number; toNextKm: number; segKm: number } | null {
  if (g.stranded) return null;
  const need = forecast(g).coal - disasterCoal(g);
  if (need <= 0 || g.coal > need) return null;
  const segKm = segKmOf(g);
  const atKm = stallKm(segKm, g.coal, need);
  return { atKm, toNextKm: segKm - atKm, segKm };
}

/**
 * 이 구간 도중에 석탄이 다하는가(멈춘 열차 3.3). 이동 사건이 석탄을 주고 뺀 뒤, 달리는 순간의 실제 석탄과 이 구간 전체 셈(재난 포함)으로 가른다.
 * 서면 역은 들르지 않는다. 그 구간의 역은 다시 떠나 닿은 뒤에 치른다(선 동안 구간은 역 없이 흐른다).
 */
export function stallsEnRoute(g: Game): boolean {
  if (g.stranded || g.inStrike) return false;
  return g.coal - forecast(g).coal <= 0;
}

/** 이동 단계에서 달린다: 석탄이 다하면 역 사이 선로에서 서고(enterStranded) 정차를 건너뛰며, 아니면 역에 닿는다. */
function runTravel(g: Game): void {
  if (g.inStrike || g.stranded) return afterStop(g);
  if (stallsEnRoute(g)) {
    enterStranded(g, g.coal, forecast(g).coal);
    return afterStop(g);
  }
  return arriveStop(g);
}

/** 구간 정산이 한꺼번에 빼는 석탄·식량을 까닭별 무게로 나눈다. forecast의 항을 그대로 풀어 쓴 것이고, 비율로만 쓰므로 합은 forecast와 달라도 된다. */
function forecastWeights(g: Game): { coal: [string, number][]; food: [string, number][] } {
  const dom = domesticForecast(g);
  return {
    coal: [
      ['run', (g.inStrike ? P.coalStrike : P.coalRun) - (g.forcedRun ? 2 : 0)],
      ['idle', tailIdleCoal(g)],
      ['heat', heatCost(g) * lawMult(g, 'heatMult') + lawSum(g, 'coalAdd')],
      ['calm.pot', calmCoal(g)],
      ['disaster', disasterCoal(g)],
      ['loco', locoCoal(g)],
      // 결빙(climate.ts)은 켠 판의 결빙 구간에만 줄이 생긴다(꺼진 판의 장부는 그대로)
      ...(freezeCoal(g) ? [['freeze', freezeCoal(g)] as [string, number]] : []),
      // 손 몫(hands.ts)도 화실 교대가 빈 구간에만 줄이 생긴다
      ...(handsCoal(g) ? [['hands', handsCoal(g)] as [string, number]] : []),
      ['upkeep', dom.coal],
    ],
    food: [
      ['ration', (foodCost(g) + lawSum(g, 'foodAdd')) * dom.foodMult],
      ...(freezeFood(g) ? [['freeze', foodCost(g) * freezeFood(g) * dom.foodMult] as [string, number]] : []),
      ['upkeep', dom.food],
    ],
  };
}

function depart(g: Game): void {
  delete g.platform; // 승강장에 남은 사람은 떠나면서 일지에 그어졌다(5b.5)
  if (g.stranded) return strandedDepart(g); // 선 열차: 달리지 않는다. 겨울 하락은 멈춘 정산의 온기 하락이 대신한다
  // 바깥 기온을 켠 판은 계절표가 정기 한파를 대신한다(climate.ts, 결정 370 1). 결빙은 재난 한파가 이번 출발에 닥치는지도 본다.
  const coldStart = !!g.disasters && g.disaster?.kind === 'cold' && g.disaster.stage === 'warn';
  const shift = climateDepart(g);
  if (!g.climate && g.seg % P.winterEvery === 0) {
    for (const c of COMMS) g.comms[c].base[0] -= P.winterDrop;
    journal(g, '추위가 한 단계 깊어졌다. 모든 칸 온기 −5.', 'bad');
  }
  disasterDepart(g);
  freezeDepart(g, shift, coldStart);
  // S1c 내정 훅: 기관 숙련자가 없으면 선다(매뉴얼도 없으면 끝), 고장 판정.
  const domStall = domesticDepart(g);
  if (domStall === 'end') return finish(g, 'stranded');
  if (domStall === 'stall') {
    g.inStrike = true;
    g.lostSegments += 1;
    journal(g, '기관을 아는 사람이 없다. 열차가 섰다.', 'bad');
    g.phase = 'travel';
    return;
  }
  const engine = g.comms.engine;
  const striking = engine.fervor >= 1 && engine.rel <= domesticStrikeLine(g, P.strikeRel);
  if (striking && lawActive(g, 'strike_ban')) {
    engine.fervor = 0;
    bumpRel(g, 'engine', -10, 'strike');
    g.fear = clamp(g.fear + 10, 0, 100);
    journal(g, '파업 금지법을 내밀자 화부들이 말없이 불 앞으로 돌아갔다.', 'dark');
  } else if (striking && !domesticStrikeRuns(g)) {
    if (!g.inStrike) g.strikes += 1;
    g.inStrike = true;
    g.lostSegments += 1;
    addCard(g, { kind: 'strike', comm: 'engine' });
    journal(g, '기관실이 파업했다. 열차가 섰다.', 'bad');
    g.phase = 'travel';
    return;
  }
  g.inStrike = false;
  // 서막을 거친 판의 첫 출발: 열차 안 첫 거래가 이 구간의 사건이다(first_leg_story 5장 서막 흐름 6번, prologue.ts).
  if (g.seg === 1 && storyOf(g).flags.depot_promise) {
    addCard(g, { kind: 'pro_deal', comm: 'tail' });
    g.phase = 'travel';
    return;
  }
  // 사람 카드가 막 왔으면 이동 사건을 쉰다(사람의 무게 6.0: 카드 수를 늘리지 않는다).
  contentAwayTick(g);
  contentFollowupTick(g);
  // 사람이 들어오는 사건(arrivals.ts)은 이동 사건 하나를 대신한다(카드 수가 늘지 않는다). 꺼진 판은 굴리지 않는다.
  const event = peopleCardRecent(g) || (g.arrivals && arrivalsTravel(g, crewNames(g, 'tail', AR.escortSize))) ? null : drawTravelEvent(g, contentPool(g).map(e => `content:${e.id}`));
  if (event?.startsWith('content:')) addContentCard(g, event.slice('content:'.length));
  else if (event) addCard(g, { kind: 'travel', text: event });
  g.phase = 'travel';
}

/** 장작불을 기다리는 시신 수(냉동칸 + 살던 칸). */
export function pyreCount(g: Game): number {
  return (g.pyre ?? 0) + Object.values(g.pyreKin ?? {}).reduce((a, b) => a + (b ?? 0), 0);
}

/** 장작불 법: 내린 정차에서 기다리던 시신을 태운다. 불쏘시개로 석탄을 쓴다. */
export function burnPyre(g: Game): void {
  const n = pyreCount(g);
  if (n <= 0) return;
  const byWood = domesticPyreWood(g, n); // S1c 내정 훅: 목재 먼저(4.1)
  bump(g, 'coal', -Math.min(Math.max(0, g.coal), P.pyreCoal * (n - byWood)), 'pyre');
  g.pyre = 0;
  darkPyreWeights(g, 0, 0); // S1b: 태운 시신의 확인 수도 비운다
  while (pyreCount(g) > 0) takeKinBody(g);
  journal(g, `선로 옆 장작불에 시신 ${n}구를 태웠다.`, 'dark');
}

// ---- 정차(S1 기획서 7장, 필드 결정 카드) ----
export function crewNames(g: Game, c: Comm, size: number): string[] {
  // 먼저 다녀온 정찰조는 작업조에 다시 넣지 않는다.
  const scouts = g.stop?.scoutReport?.names ?? [];
  // 앓아누운 원래 대표도 내보내지 않는다(사람의 무게 A2).
  const sickRep = g.comms[c].sick?.rep.name;
  // 근신 중이거나 경비를 서는 사람도 못 나간다(S1b, K02 5).
  const busy = CREW_BUSY.flatMap(f => f(g));
  const alive = PROFILES.filter(p => p.community === c && !isGone(g, p.name) && p.age >= 16 && p.age <= 65 && !scouts.includes(p.name) && p.name !== sickRep && !busy.includes(p.name));
  if (alive.length === 0) return [];
  const start = (g.seg * 7) % alive.length;
  return Array.from({ length: Math.min(size, alive.length) }, (_, i) => alive[(start + i) % alive.length].name);
}

/** 이번 정차에 실제로 나가는 명단: 작업조 + 붙는 사람(CREW_EXTRAS). 인원 셈(crewSize)과 위험 굴림은 작업조만 본다. */
export function stopCrew(g: Game): string[] {
  const stop = g.stop;
  if (!stop) return [];
  const names = crewNames(g, stop.crewComm, stop.crewSize);
  for (const n of CREW_EXTRAS.flatMap(f => f(g))) if (!names.includes(n)) names.push(n);
  return names;
}

/** 노리는 갈래의 후보 차례(결정 482, 469 V1): 계절 추위가 앞 구간에서 오르면 석탄, 약속 장부에 걸린 갈래를 앞에 두고,
 * 그 뒤로 열차가 모자란 차례(석탄·식량, 의약품은 8 아래일 때만). 그 장소에 하나도 없는 갈래는 뺀다. */
export function targetCandidates(g: Game, loot: Record<LootKey, number>): LootKey[] {
  const need: Partial<Record<LootKey, number>> = { coal: g.coal / 252, food: g.food / 240 };
  if (g.med < 8) need.medicine = g.med / 20;
  const sorted = (Object.keys(need) as LootKey[]).sort((a, b) => (need[a] ?? 1) - (need[b] ?? 1));
  const front: LootKey[] = [];
  if (g.climate && stageAt(g.seg + 1) > stageAt(g.seg)) front.push('coal');
  for (const c of COMMS) {
    const p = g.comms[c].promise;
    if (!p || p.due < g.seg) continue;
    if (p.kind === 'fetch') front.push(FETCH_WANT[c].target);
    else if (p.cond.kind === 'target' && p.cond.target) front.push(p.cond.target);
  }
  return [...new Set([...front, ...sorted])].filter(k => loot[k] > 0);
}

/** 세 번째 연속은 처음 갈래가 열차에 이만큼 구간 치 예고보다 많이 남았을 때만 넘긴다(결정 484, 482 글의 2에서 바뀜). */
export const ROTATE_GUARD = 8;

/** 결정 482·484: 남은 양이 ROTATE_GUARD 구간 치 예고보다 적은 갈래(석탄·식량만). 이 갈래는 세 번째 연속이어도 넘기지 않는다. */
export function targetCritical(g: Game, k: LootKey): boolean {
  const f = forecast(g);
  if (k === 'coal') return g.coal < ROTATE_GUARD * f.coal;
  if (k === 'food') return g.food < ROTATE_GUARD * f.food;
  return false;
}

/** 처음 갈래 first의 세 번째 연속이 넘어갈 갈래: 그 장소에 25 이상 있는 다른 것 중 가장 많은 것(병원 의약품·교회 상징물·
 * 관청 기밀, 결정 484). 같으면 LOOT_KEYS 차례로 앞의 것. 없으면 undefined. */
export function rotateTo(loot: Record<LootKey, number>, first: LootKey): LootKey | undefined {
  let best: LootKey | undefined;
  for (const k of LOOT_KEYS) if (k !== first && loot[k] >= 25 && (best === undefined || loot[k] > loot[best])) best = k;
  return best;
}

/** 정차마다 처음 노리는 갈래(플레이어가 정차 카드에서 바꿀 수 있다). 후보 중 그 장소에 25 이상 있는 첫 갈래, 없으면 예전대로
 * 석탄·식량 중 하나. 그 갈래가 사람을 내보낸 정차의 세 번째 연속이 되면 rotateTo로 넘긴다 — 처음 갈래가 모자라면
 * (targetCritical) 넘기지 않는다(결정 482·484). */
export function suggestTarget(g: Game, loot: Record<LootKey, number>): LootKey {
  const cands = targetCandidates(g, loot);
  const first = cands.find(k => loot[k] >= 25) ?? (loot.coal / (g.coal + 1) > loot.food / (g.food + 1) ? 'coal' : 'food');
  const run = g.targetRun;
  if (run && run.target === first && run.n >= 2 && !targetCritical(g, first)) return rotateTo(loot, first) ?? first;
  return first;
}

/** 사람을 내보낸 정차가 노린 갈래를 줄에 센다(결정 482). 지나친 정차는 부르지 않는다. */
export function noteTarget(g: Game, target: LootKey | null): void {
  if (!target) return;
  g.targetRun = g.targetRun?.target === target ? { target, n: g.targetRun.n + 1 } : { target, n: 1 };
}

/** 이 구간의 정차 장소를 뽑는다(결정 136). 묶음의 무게로 뽑고, 풀어 주는 구간이면 그 목록에서 뽑는다. 주사위는 한 번만 굴린다(뒤의 주사위 순서가 안 밀리게).
 * exclude: 수동차 후보는 지금 장소를 뺀다. 풀어 주는 구간에선 목록의 다른 곳이 있으면 그것, 없으면 무게로 뽑는다. */
export function pickPlace(g: Game, exclude?: string): PlaceDef {
  const r = rnd(g);
  const band = ROUTE.find(b => g.seg <= b.to) ?? ROUTE[ROUTE.length - 1];
  if (g.seg === band.relief.seg) {
    const ids = band.relief.places.filter(id => id !== exclude);
    if (ids.length > 0) return PLACES.find(p => p.id === ids[Math.floor(r * ids.length)]) ?? PLACES[0];
  }
  const cands = PLACES.filter(p => p.id !== exclude && (band.w[p.id] ?? 0) > 0);
  const sum = cands.reduce((a, p) => a + band.w[p.id], 0);
  let acc = 0;
  for (const p of cands) { acc += band.w[p.id]; if (r * sum < acc) return p; }
  return cands[cands.length - 1] ?? PLACES[0];
}

function arriveStop(g: Game): void {
  const place = pickPlace(g);
  const tail = g.comms.tail.promise?.cond.kind === 'skip_dispatch';
  // 같은 장소라도 정차마다 바깥 기척이 다르다. 무리 흔적이 있으면 기본 준비로도 죽음 줄이 뜰 수 있다.
  const roll = rnd(g);
  const threat = roll < 0.25 ? 0.8 : roll < 0.8 ? 1 : 1.4;
  g.stop = {
    place: place.id, target: suggestTarget(g, place.loot), stay: 'normal',
    crewComm: tail ? 'guard' : 'tail', crewSize: 4, threat, done: false, result: null,
  };
  countCoalStop(g, place.id);
  rollStopView(g, g.stop, 1 + P.thrownHorde * g.thrown > 1.2);
  // 수동차 정찰(X2): 장소 후보가 하나 더 있다(7.3, J10 3번). X2가 없으면 주사위를 더 굴리지 않는다.
  if (g.dom) {
    g.dom.altPlace = null;
    if (techMult(g, 'x2') > 0) {
      g.dom.altPlace = pickPlace(g, place.id).id;
    }
  }
  arrivalsArrive(g); // 데리러 나갔던 수색대가 이 역에서 돌아온다(arrivals.ts). 꺼진 판은 아무 일도 안 한다
  g.phase = 'stop';
}

/** 수동차가 본 다른 곳으로 간다. 정찰을 보내기 전에 한 번만 고른다(되돌리면 바깥 기척을 다시 뽑게 되니 막는다). */
export function takeAltPlace(g: Game): void {
  const stop = g.stop;
  const alt = g.dom?.altPlace;
  if (!stop || stop.done || stop.scoutReport || !alt) return;
  const place = PLACES.find(p => p.id === alt);
  if (!place) return;
  g.dom!.altPlace = null;
  countCoalStop(g, stop.place, -1);
  stop.place = place.id;
  countCoalStop(g, place.id);
  stop.target = suggestTarget(g, place.loot);
  rollStopView(g, stop, 1 + P.thrownHorde * g.thrown > 1.2);
  journal(g, `수동차가 본 ${place.name}에 섰다.`);
}

export function setStop(g: Game, patch: Partial<{ target: LootKey; stay: StayId; crewComm: Comm; crewSize: number; scout: boolean }>): void {
  if (!g.stop || g.stop.done) return;
  // 정찰은 끄고 켜는 단추가 아니라 먼저 보내는 일이다(sendScouts). 옛 재현 기록의 scout: true는 보내기로 읽는다.
  const { scout, ...rest } = patch;
  // 기관실은 화부가 빠지면 열차가 못 가서 작업조로 못 낸다(first_leg_story 6.4).
  if (rest.crewComm && !CREW_COMMS.includes(rest.crewComm)) delete rest.crewComm;
  Object.assign(g.stop, rest);
  g.stop.crewSize = clamp(g.stop.crewSize, 2, 8);
  if (scout) sendScouts(g);
}

/** 정찰조 2명을 먼저 보낸다(2026-10-07 사용자). 정찰조도 다치거나 못 돌아올 수 있다. 하나라도 돌아오면 바깥 기척을 알고
 * 위험 줄이 약속이 된다. 아무도 못 돌아오면 기척은 모른 채로 남는다. 정찰조는 이번 회기 표결에 빠지고, 작업 시간이 줄어 산출이 준다.
 * 결과는 사람마다 정해 둔 난수라 난수 흐름을 건드리지 않는다. */
export function sendScouts(g: Game): StopState['scoutReport'] | null {
  const stop = g.stop;
  if (!stop || stop.done || stop.scoutReport) return null;
  const place = PLACES.find(p => p.id === stop.place) ?? PLACES[0];
  const c = stop.crewComm;
  // 정찰 장비(결정 371·373): 수신호면 한 명, 망원경·발동기면 정찰조 위험이 준다. 장비가 없으면 2명·곱 1이라 지금과 같다.
  const plan = scoutPlan(g, stop);
  const names = crewNames(g, c, stop.crewSize + plan.size).slice(stop.crewSize);
  const pool = names.length ? names : crewNames(g, c, plan.size);
  const guard = g.comms.guard;
  const danger = place.risk * (stop.threat ?? 1) * Math.min(1.5, 1 + P.thrownHorde * g.thrown) * (guard.fervor >= 1 && guard.rel <= -40 ? 1.5 : 1);
  // 바깥이 실제로 고요하면(기척 0.8) 정찰조도 다치지 않는다. 다쳐 돌아온 정찰조 옆에 '괜찮을 것 같다'가 뜨면 정찰한 곳의 정직이 깨진다(파밍 스레드 17:11, 제안).
  const calm = (stop.threat ?? 1) <= 0.8;
  const qd = calm ? 0 : P.scoutDeath * danger * plan.risk;
  const qh = calm ? 0 : Math.min(0.5, P.scoutHurt * danger * plan.risk);
  const dead = pool.filter(n => fateRoll(g, n, 'sd') < qd);
  const hurt = pool.filter(n => !dead.includes(n) && fateRoll(g, n, 'sh') < qh);
  stop.scoutReport = { comm: c, names: pool, hurt, dead };
  stop.scout = dead.length < pool.length;
  if (stop.scout && stop.omen) markSeen(g, stop.omen);
  g.injured += hurt.length;
  noteInjury(g, hurt.length, 'stop', '정찰', { names: hurt, comm: c });
  if (dead.length > 0) onDeath(g, c, dead, 'other');
  journal(g, `${place.name}에 정찰조(${pool.join(', ')})를 먼저 보냈다.${stop.scout ? ' 돌아왔다.' : ' 아무도 돌아오지 않았다.'}${hurt.length ? ` ${hurt.join(', ')}이(가) 크게 다쳤다.` : ''}${dead.length && stop.scout ? ` ${dead.join(', ')}은(는) 돌아오지 못했다.` : ''}`, dead.length || hurt.length ? 'bad' : undefined);
  applyScoutGear(g, stop, plan);
  const now = scoutNowText(stop);
  if (now) journal(g, now);
  return stop.scoutReport;
}

export interface StopRisk {
  /** 기대 부상자 수(중상) */
  lam: number;
  pDeath: number;
  /** 이 준비로 가면 크게 다칠 사람 수. 정찰하든 안 하든 같다(정찰은 드러내기만 한다). */
  maxHurt: number;
  /** 이 준비로 가면 죽을 사람 수. */
  maxDead: number;
  /** 정해 둔 결과: 누가 죽고 누가 크게 다치나. */
  fate: { dead: string[]; hurt: string[] };
  guardRefused: boolean;
  horde: boolean;
  /** 이번 정차에 무리 흔적이 새롭다 */
  fresh: boolean;
  /** 태울 시신이 있어 장작불이 무리를 끈다 */
  pyre: boolean;
  /** 정찰 장비 소리가 기척을 한 단계 이상 올렸다(결정 371) */
  noisy: boolean;
  /** 정찰로 바깥 기척을 안다. 모르면 줄 대신 '위험 모름'이 뜨고, 결과는 정찰했을 때와 같다. */
  known: boolean;
  /** 알맞은 인원(결정 341). 화면에는 정찰 뒤에만 쓴다 */
  need: number;
  /** 인원 / 알맞은 인원 */
  ratio: number;
  band: CrewBand;
}

/** 인원 밴드(결정 341): 모자람·빠듯·충분 */
export type CrewBand = 'short' | 'tight' | 'enough';

/** 한 사람당 위험에 곱하는 인원 곡선 m(r). m(1)=1이고 r에 대해 늘지 않는다(결정 341, 명세 2-2). off면 늘 1이다. */
export function crewMult(r: number, curve: CrewCurve = CREW.curve): number {
  if (curve === 'off') return 1;
  if (curve === 'A') return clamp(Math.pow(Math.max(r, 1e-6), -P.crewAPow), P.crewAFloor, P.crewACeil);
  if (r <= 0.5) return P.crewBCeil;
  if (r <= 1) return P.crewBCeil + (1 - P.crewBCeil) * (r - 0.5) / 0.5;
  if (r < 2) return 1 + (P.crewBFloor - 1) * (r - 1);
  return P.crewBFloor;
}

export function crewBand(r: number): CrewBand {
  return r < P.crewBandShort ? 'short' : r < P.crewBandEnough ? 'tight' : 'enough';
}

/** 알맞은 인원. 정찰 뒤 화면에 보이는 것(장소 위험·체류·기척·경계 거부·무리·호위)만 넣는다. 장작불·내정·지침·칸 피로는 넣지 않는다. */
export function crewNeed(g: Game): number {
  return stopRisk(g).need;
}

/** 이 정차에서 이 사람에게 정해 둔 난수(0~1). 난수 흐름을 건드리지 않게 판 씨앗으로 만든다. */
function fateRoll(g: Game, name: string, kind: 'd' | 'h' | 'sd' | 'sh'): number {
  return hash(`${g.seed}|${g.seg}|${g.stop?.place ?? ''}|${name}|${kind}${g.stop?.again ? '|again' : ''}`) / 4294967296;
}

/** 작업조로 내보낼 칸의 노출이 정차에서 다칠·죽을 확률에 곱하는 값. 노출 50까지는 1이고 그 위로 점마다 +1%. */
export function exposeMult(g: Game, c: Comm): number {
  return 1 + Math.max(0, situation(g, c)[3] - P.exposeFrom) * P.exposeHurt;
}

/** 정차 위험. 장소 위험도, 체류, 인원, 던진 시신이 키운 무리, 경비대의 경계 거부와 호위로 정해진다.
 * 준비(무엇을·얼마나·누구를·몇 명)를 바꾸면 바로 다시 계산되고, 결과는 이 줄이 약속한 범위를 벗어나지 않는다. */

export function stopRisk(g: Game): StopRisk {
  const stop = g.stop;
  const place = PLACES.find(p => p.id === stop?.place) ?? PLACES[0];
  const stay = STAY[stop?.stay ?? 'normal'];
  // 고른 인원이 아니라 실제로 나갈 수 있는 명단 수로 센다(검수 PR 395 보통 1). 나갈 사람이 모자라면 고른 수보다 적다.
  const crewList = stop ? crewNames(g, stop.crewComm, stop.crewSize) : [];
  const crew = stop ? crewList.length : 4;
  const guard = g.comms.guard;
  const guardRefused = guard.fervor >= 1 && guard.rel <= -40;
  const guardMult = guardRefused ? 1.5 : 1;
  const horde = Math.min(1.5, 1 + P.thrownHorde * g.thrown);
  const escort = g.guardEscort ? 0.5 : 1;
  // 장작불의 불빛과 연기가 무리를 끈다(s1c_domestic 4.1). 태울 시신이 있으면 내리는 정차에 붙는다.
  // 정찰 장비 소리가 옮긴 기척(effThreat). 소음이 없으면 stop.threat 그대로다.
  const now = effThreat(stop);
  // 지붕 보초가 빈 만큼(손 몫, hands.ts) 무리가 다가오는 걸 늦게 본다.
  const threat = now * (pyreCount(g) > 0 ? P.pyreLight : 1) * handsWatchMult(g);
  const dm = domesticRiskMult(g); // S1c 내정 훅
  // 내보낸 칸이 지쳐 있을수록 다치고 죽기 쉽다(결정 060 가).
  const tired = stop ? exposeMult(g, stop.crewComm) : 1;
  // 인원이 알맞은 인원보다 많을수록 한 사람당 위험이 준다(결정 341). 부하에는 정찰 뒤 화면에 보이는 것만 넣는다.
  const need = Math.max(P.crewNeedMin, P.crewNeed * place.risk * stay.risk * now * guardMult * horde * escort);
  const ratio = crew / need;
  const m = crewMult(ratio);
  const lam = place.risk * P.injuryRate * guardMult * horde * stay.risk * (crew / 4) * escort * threat * dm.injury * tired * m;
  const pDeath = place.risk * P.deathRate * guardMult * horde * lawMult(g, 'deathMult') * stay.risk * escort * threat * dm.death * tired * m;
  // 결과는 사람마다 정해 둔 난수로 먼저 정한다. 정찰은 이 결과를 드러내기만 해서 정찰 여부가 피해를 바꾸지 않는다
  // (07_outside_eye_triage N2). 준비를 바꾸면 같은 난수로 다시 계산하니 다시 굴리는 길도 없다.
  // 사람 하나의 죽을 확률은 pDeath/4(4명 기준 기대 사망 pDeath), 크게 다칠 확률은 lam/인원(기대 중상 lam).
  const fate = { dead: [] as string[], hurt: [] as string[] };
  if (stop) {
    const names = crewList;
    const qd = pDeath / 4;
    const qh = Math.min(0.9, lam / Math.max(1, names.length));
    // 한 명은 반드시 살아 돌아온다.
    fate.dead = names.filter(n => fateRoll(g, n, 'd') < qd).slice(0, Math.max(0, names.length - 1));
    fate.hurt = names.filter(n => !fate.dead.includes(n) && fateRoll(g, n, 'h') < qh);
  }
  return {
    lam, pDeath, maxHurt: fate.hurt.length, maxDead: fate.dead.length, fate,
    guardRefused, horde: horde > 1.2, fresh: (stop?.threat ?? 1) > 1, known: !!stop?.scout && !blizzardActive(g), pyre: pyreCount(g) > 0,
    noisy: threatStep(now) > threatStep(stop?.threat ?? 1),
    need, ratio, band: crewBand(ratio),
  };
}

/** 약속 단계. dead와 hurt면 그 피해가 1명 이상 반드시 일어나고 내부 최악을 넘지 않는다.
 * light와 calm이면 죽음과 중상은 없다(light는 긁히고 삐는 정도가 있다). */
export function riskLevel(r: StopRisk): RiskLevel {
  if (r.maxDead > 0) return 'dead';
  if (r.maxHurt > 0) return 'hurt';
  return r.lam >= 0.2 ? 'light' : 'calm';
}

/** 정찰 여부와 상관없이 알 수 있는 까닭(정치가 키운 위험). */
export function riskWhy(r: StopRisk): string[] {
  const why: string[] = [];
  if (r.guardRefused) why.push('경비대가 경계를 서지 않는다');
  if (r.horde) why.push('던진 시신에 무리가 몰려 있다');
  if (r.pyre) why.push('장작불 불빛이 무리를 끈다');
  if (r.noisy) why.push('정찰 장비 소리가 망자를 끌었다');
  return why;
}

/** 작업조 인원이 올리는 노출과 그 상한(결정 359). 옛 식(off)은 +crewGain, 상한 crewCap. */
export function crewGainOf(size: number): { gain: number; cap: number } {
  const k = CREW_COST[CREW.cost];
  const gain = P.crewGain * (k.pow ? (size / CREW_COST_REF) ** k.pow : 1);
  return { gain, cap: P.crewCap + Math.max(0, gain - P.crewGain) };
}

/** 정차 산출의 인원 항(결정 372). 옛 식(flat)은 0.7 + 0.075×인원, half·none은 알맞은 인원을 넘는 사람이 절반만·안 보탠다. 알맞은 인원이 8 이상이면 세 식이 같다. */
export function crewHaulMult(size: number, need: number): number {
  if (CREW.haul === 'flat') return 0.7 + 0.075 * size;
  return 0.7 + 0.075 * Math.min(size, need) + 0.075 * CREW_HAUL_OVER[CREW.haul] * Math.max(0, size - need);
}

/** 살아 돌아온 작업조가 이번 회기 표결에서 빠지는 사람 수(결정 359). 옛 식(off)은 돌아온 사람 수 그대로. */
export function crewAwayOf(returned: number): number {
  return Math.round(returned * CREW_COST[CREW.cost].away);
}

/** 작업조를 낸 칸이 지친다: 노출 +gain, 늘 하던 일이 아닌 칸(의무진·앞칸)은 관계 −3(first_leg_story 6.4). 반감 줄을 돌려준다. */
export function crewWork(g: Game, c: Comm, gain: number, cap: number = P.crewCap): string | null {
  const s = g.comms[c];
  // 이미 한계 위면 그대로 두고, 아래면 한계까지만 오른다.
  s.base[3] = Math.max(s.base[3], Math.min(cap, s.base[3] + gain));
  if (!CHORE_COMMS.includes(c)) return null;
  bumpRel(g, c, P.choreRel, 'stop.loot');
  return `${COMM_NAME[c]}${josa(COMM_NAME[c], '은/는')} 손에 안 익은 짐을 날랐다. 불만이 나온다.`;
}

/** 안 나간 칸은 쉰다: 노출 −10, 쉼 바닥(꼬리칸 35, 의무진 25, 앞칸 10) 아래로는 안 내려간다. 지나친 정차면 모두 쉰다. */
export function crewRest(g: Game, busy: Comm | null): void {
  for (const c of COMMS) {
    const floor = REST_FLOOR[c];
    if (floor === undefined || c === busy) continue;
    const b = g.comms[c].base;
    b[3] = Math.max(Math.min(floor, b[3]), b[3] - P.crewRest);
  }
}

/** 작업조로 낼 수 있는 칸. 기관실은 못 낸다(6.4). */
export const CREW_COMMS: readonly Comm[] = COMMS.filter(c => CREW_HAUL[c] !== undefined);

/** 정차 카드에 미리 적는 작업조 값(6.4): 이 칸을 내면 노출이 얼마가 되고, 무엇을 잃고, 누가 쉬나. */
export function crewPreview(g: Game, c: Comm): { from: number; to: number; rel: number; haul: number; rest: Comm[]; risk: number } {
  const from = Math.round(situation(g, c)[3]);
  const { gain, cap } = crewGainOf(g.stop ? crewNames(g, g.stop.crewComm, g.stop.crewSize).length : CREW_COST_REF);
  const to = Math.round(situation(g, c)[3] + Math.max(0, Math.min(cap, g.comms[c].base[3] + gain) - g.comms[c].base[3]));
  const rest = COMMS.filter(o => o !== c && REST_FLOOR[o] !== undefined && g.comms[o].base[3] > REST_FLOOR[o]!);
  return { from, to, rel: CHORE_COMMS.includes(c) ? P.choreRel : 0, haul: CREW_HAUL[c] ?? 1, rest, risk: exposeMult(g, c) };
}

export function resolveStop(g: Game, go: boolean): StopResult | null {
  const stop = g.stop;
  if (!stop || stop.done) return null;
  const place = PLACES.find(p => p.id === stop.place) ?? PLACES[0];
  stop.done = true;
  // 위험은 어두운 길 훅이 사람을 빼기 전에 정한다(K01 4와 같은 까닭). 하차나 정차 명령으로 사람이 빠지면 작업조 명단이 돌고,
  // 시신이 생기면 불빛 배수가 붙어 정찰이 약속한 피해와 달라진다. stopRisk는 난수 흐름을 쓰지 않는다.
  const risk = stopRisk(g);
  const orderTarget = darkStopTarget(g);
  // 출발 명단도 훅 전에 한 번만 뽑아 끝까지 쓴다(명령으로 사람이 빠져도 영수증 이름과 자리 비움이 실제 나간 사람과 같다).
  const names = crewNames(g, stop.crewComm, stop.crewSize);
  const injuredBefore = g.injured;
  const darkNotes = darkStop(g, !!(go && stop.target), go && stop.target ? stopCrew(g) : []);
  // 먼저 다녀온 정찰조는 지쳐 쓰러져 이번 회기 표결에 빠진다(지나쳐도 마찬가지). 하차로 내린 사람은 빼니 훅 뒤에 센다.
  const sr = stop.scoutReport;
  const scoutsBack = sr ? sr.names.filter(n => !sr.dead.includes(n) && !isGone(g, n)).length : 0;
  if (sr) g.comms[sr.comm].away += scoutsBack;
  // 나갈 사람이 한 명도 없으면 파견할 수 없으니 지나친다(검수 PR 395 보통 1: 빈 명단에 산출만 남던 길).
  const nobody = go && !!stop.target && names.length === 0;
  if (!go || !stop.target || nobody) {
    stop.result = { passed: true, gains: {}, injured: [], dead: [], notes: [nobody ? '나갈 수 있는 사람이 없어 정차하지 않고 지나쳤다.' : '정차하지 않고 지나쳤다.'] };
    journal(g, `${place.name}을(를) 지나쳤다.`);
    crewRest(g, null);
    stop.result.notes.push(...domesticStop(g, true, 0)); // S1c 내정 훅
    checkStopPromises(g, null, {});
    return stop.result;
  }
  // 위험은 위에서 정차 상태를 바꾸기 전에 정했다(K01 4). 장작불이 시신을 태우면 불빛 배수가 빠져 예고한 피해와 달라진다.
  const stay = STAY[stop.stay];
  bump(g, 'coal', -stay.coal, 'stop.stay');
  burnPyre(g);
  const weights = Object.fromEntries(LOOT_KEYS.map(k => [k, place.loot[k] * (k === stop.target ? P.targetBoost : 1)])) as Record<LootKey, number>;
  const tot = LOOT_KEYS.reduce((sum, k) => sum + weights[k], 0);
  let haul = P.haulTotal * (0.7 + rnd(g) * 0.6) * stay.mult * crewHaulMult(Math.max(1, names.length - crewShortNow(g)), risk.need) * lawMult(g, 'haulMult') * scoutHaulNow(stop) * domesticHaulMult(g) * darkHaulMult(g)
    * (CREW_HAUL[stop.crewComm] ?? 1);
  crewShortSpent(g); // 죽음의 무게: 이번 정차가 작업조 증감을 썼다
  // 정차로 정한 명령의 결과는 정찰이 약속한 위험 밖이라 영수증에 따로 한 줄로 적는다(s1b 4.7, K02 3).
  const notes: string[] = [...darkNotes];
  // 꼬리칸 작업 거부: 꼬리칸을 보내면 −30%, 다른 칸을 보내도 손이 빠진 만큼 더디다(결정 059).
  if (tailIdle(g)) {
    const own = stop.crewComm === 'tail';
    haul *= own ? 0.7 : P.tailIdleHaul;
    notes.push(own ? '꼬리칸이 작업을 거부했다(−30%).' : `꼬리칸이 손을 놓아 일이 더디다(−${Math.round((1 - P.tailIdleHaul) * 100)}%).`);
  }
  // 상중인 사람은 손이 느리다(사람의 무게 A1).
  const grieving = names.filter(n => !isGone(g, n) && mourners(g).includes(n));
  if (grieving.length > 0) { haul *= 1 - 0.1 * grieving.length; notes.push(`${grieving.join(', ')}은(는) 상중이라 손이 느렸다.`); }
  // 아이 손이 보탠 몫(결정 205): 수업만 서 있으면 +0%, 아동 노동만이면 +15%, 같이 서면 반반.
  const hands = handsNote(g);
  if (hands) notes.push(hands);
  countHands(g);
  const gains: Partial<Record<LootKey, number>> = {};
  for (const k of LOOT_KEYS) {
    const amt = (haul * weights[k]) / tot;
    if (k === 'coal' || k === 'food' || k === 'medicine') {
      const v = Math.round(amt * (k === 'coal' ? P.coalHaul : 1)); // 결정 257: 석탄만 곱한 뒤 한 번 반올림해 영수증과 장부가 같은 정수가 된다
      if (v > 0) gains[k] = v;
    } else if (k === 'luxury') {
      const v = Math.round(amt / 3);
      if (v > 0) gains[k] = v;
    } else {
      const v = Math.min(2, Math.floor(amt / 10) + (rnd(g) < (amt % 10) / 10 ? 1 : 0));
      if (v > 0) gains[k] = v;
    }
  }
  bump(g, 'coal', gains.coal ?? 0, 'stop.loot');
  bump(g, 'food', gains.food ?? 0, 'stop.loot');
  bump(g, 'med', gains.medicine ?? 0, 'stop.loot');
  bump(g, 'lux', gains.luxury ?? 0, 'stop.loot');
  g.symbols += gains.symbol ?? 0;
  for (let i = 0; i < (gains.secret ?? 0); i += 1) {
    const s = addSecret(g);
    notes.push(`문서에서 ${COMM_NAME[s.about]} 대표의 약점을 찾았다.`);
  }
  if (risk.guardRefused) notes.push('경비대가 경계를 거부했다.');
  // 정해 둔 결과 그대로. 정찰했으면 위험 줄이 이걸 미리 보여 줬다.
  // 정차 명령이나 하차로 이미 열차에 없는 사람은 약속한 피해에서 뺀다(같은 사람이 두 번 죽지 않는다).
  const dead = risk.fate.dead.filter(n => !isGone(g, n));
  // 정차 명령이 실행돼 대상이 이미 다쳤으면(runOrder가 셌다) 약속한 부상에서 또 세지 않는다.
  // darkStop 안에서 g.injured를 바꾸는 건 runOrder 실패 갈래뿐이다. 취소된 명령은 부상을 세지 않았다.
  const orderHit = orderTarget && g.injured > injuredBefore ? orderTarget : null;
  const hurt = risk.fate.hurt.filter(n => !isGone(g, n) && n !== orderHit);
  if (!hurt.length && !dead.length && risk.lam >= 0.2) notes.push('몇이 긁히고 삐었다. 크게 다친 사람은 없다.');
  const injuredOnly = hurt.filter(n => !dead.includes(n));
  g.injured += injuredOnly.length;
  noteInjury(g, injuredOnly.length, 'stop', place.name, { names: injuredOnly, comm: stop.crewComm });
  // 명령에 다친 대상이 약속대로 죽으면 runOrder가 센 부상을 되돌린다.
  if (orderHit && dead.includes(orderHit)) { g.injured = Math.max(0, g.injured - 1); noteDrop(g, orderHit); }
  // 열차장 명령으로 나갔다가 크게 다쳤다(body_injury 4.3, 제안).
  if (injuredOnly.length > 0) bumpRel(g, stop.crewComm, P.hurtRel * injuredOnly.length, 'stop.loot');
  // '매우 불길하다'를 보고도 보냈으면 열차장이 고른 죽음이다.
  if (dead.length > 0) onDeath(g, stop.crewComm, dead, risk.known && risk.maxDead > 0 ? 'warned' : 'other');
  const scouts = scoutsBack;
  const returned = names.filter(n => !isGone(g, n)); // 살아 돌아온 작업조(명령으로 죽은 사람도 뺀다)
  g.comms[stop.crewComm].away += crewAwayOf(returned.length);
  const cost = crewGainOf(names.length);
  const chore = crewWork(g, stop.crewComm, cost.gain, cost.cap);
  if (chore) notes.push(chore);
  crewRest(g, stop.crewComm);
  g.lastCrew = stop.crewComm;
  if (g.supOn) {
    // domesticStop이 동행자를 돌려보내기 전에 목재·고철과 같은 배율을 읽는다.
    const escort = personById(g, g.dom?.escort);
    const mult = STAY[stop.stay].mult * lawMult(g, 'haulMult')
      * (escort?.field === 'craft' ? D.escortMaterials : 1) * domesticHaulMult(g);
    const beforeSup = g.sup ?? 0;
    addSupplies(g, (SUP_YIELD[stop.place] ?? 0) * mult, 'stop.loot');
    // 맡긴 수색의 고정 덤은 체류와 무관하게 +1. 감축법의 산출 벌은 덤에도 붙는다.
    const cut = lawActive(g, 'emergency_ration') ? lawTechRes(g, 'emergency_ration').haulMult ?? 1 : 1;
    addSupplies(g, P.supSearch * cut, 'sup.search');
    const gotSup = Math.round((g.sup ?? 0) - beforeSup);
    if (gotSup > 0) notes.push(`생필품 ${gotSup}을(를) 실어 왔다.`);
  }
  notes.push(...domesticStop(g, false, dead.length)); // S1c 내정 훅
  stop.result = { passed: false, gains, injured: injuredOnly, dead, notes };
  const got = (Object.keys(gains) as LootKey[]).map(k => `${LOOT_NAME[k]} ${gains[k]}`).join(', ');
  journal(g, `${place.name}에 ${stay.name} 머물렀다(${COMM_NAME[stop.crewComm]} ${names.length}명${scouts ? `, 정찰 ${scouts}명` : ''}). ${got || '빈손'}.${injuredOnly.length ? ` 부상 ${injuredOnly.length}.` : ''}`);
  // 도덕 카드: 부상자 발견, 물림.
  // 같은 도덕 카드가 정차마다 나오지 않게 간격을 둔다(2026-10-07 사용자 후기).
  const since = (key: string) => g.seg - (g.eventLog?.[key]?.seg ?? -99);
  // 사람이 들어오는 사건(arrivals.ts): 피난민 무리가 뜨면 이 정차의 부상자 카드는 건너뛴다. 부상자 굴림(rnd)은 그대로 굴려 난수 흐름을 끈 판과 맞춘다.
  // 두고 떠난 사람의 흔적(prologue.ts, 결정 425 카드 3)이 뜬 정차엔 사람 들어옴·부상자 카드를 얹지 않는다. 부상자 굴림(rnd)은 그대로 굴린다.
  const trail = trailAfterStop(g);
  const arrived = !trail && g.arrivals ? arrivalsAfterStop(g, stop.crewComm, crewNames(g, stop.crewComm, stop.crewSize + P.scoutSize + AR.fetchSize).filter(n => !names.includes(n) && !(sr?.names ?? []).includes(n)), returned[0]) : false;
  if (since('rescue') >= 4 && rnd(g) < P.rescueRate && !arrived && !trail) addCard(g, { kind: 'rescue', comm: stop.crewComm, who: returned[0] });
  if (since('bitten') >= 3 && injuredOnly.length > 0 && rnd(g) < 0.35) addCard(g, { kind: 'bitten', comm: stop.crewComm, who: injuredOnly[0] });
  checkStopPromises(g, stop.target, gains);
  noteTarget(g, stop.target);
  return stop.result;
}

/** 정차에서 판정한 약속 하나(S3 P1). 필드가 닫은 정차는 이것으로 귀환 기록 줄을 쓴다. got은 현장 조달만: 정차가 가져온 그 물자의 양. */
export interface StopPromiseVerdict {
  comm: Comm;
  kind: 'fetch' | 'target' | 'skip_dispatch';
  label: string;
  verdict: 'kept' | 'broken';
  got?: number;
}

/** 이번 정차가 기한인 약속을 판정하고 판정 목록을 돌려준다. 다음 정차로 미룬 약속은 판정이 아니라 목록에 없다. */
export function checkStopPromises(g: Game, target: LootKey | null, gains: Partial<Record<LootKey, number>>): StopPromiseVerdict[] {
  const out: StopPromiseVerdict[] = [];
  for (const c of COMMS) {
    const p = g.comms[c].promise;
    if (!p || p.due > g.seg) continue;
    const label = p.label;
    if (p.kind === 'fetch') {
      const want = FETCH_WANT[c];
      const got = gains[want.target] ?? 0;
      if (got >= want.amount) {
        keepPromise(g, c);
        bumpRel(g, c, 10, 'promise');
        out.push({ comm: c, kind: 'fetch', label, verdict: 'kept', got });
      } else {
        breakPromise(g, c);
        out.push({ comm: c, kind: 'fetch', label, verdict: 'broken', got });
      }
    } else if (p.cond.kind === 'target') {
      const kept = target === p.cond.target;
      if (kept) keepPromise(g, c); else breakPromise(g, c);
      out.push({ comm: c, kind: 'target', label, verdict: kept ? 'kept' : 'broken' });
    } else if (p.cond.kind === 'skip_dispatch') {
      // 정차 없이 지나간 구간에는 확인할 파견이 없었다. 지킨 것으로 치지 않고 판정을 다음 정차로 미룬다(파업 때와 같다).
      if (!target) { p.due = g.seg + 1; continue; }
      const kept = g.stop?.crewComm !== 'tail';
      if (kept) keepPromise(g, c); else breakPromise(g, c);
      out.push({ comm: c, kind: 'skip_dispatch', label, verdict: kept ? 'kept' : 'broken' });
    }
  }
  return out;
}

/** 약속을 지켰다(S1a 3.7). label을 주면 거래창 밖의 약속(서막)이다. */
export function keepPromise(g: Game, c: Comm, label = g.comms[c].promise?.label ?? ''): void {
  const s = g.comms[c];
  s.promise = null;
  bump(g, 'trust', 2, 'promise');
  bumpRel(g, c, 5, 'promise');
  if (s.grudge === 1) s.grudge = 0;
  g.stats.promisesKept += 1;
  s.kept = (s.kept ?? 0) + 1;
  if (g.dark) g.dark.kept[c] += 1; // S1b 신임 입장(5.3): 칸마다 지킨 약속
  journal(g, `${COMM_NAME[c]}과(와)의 약속을 지켰다: ${label}.`, 'good');
  voiceKept(g, c);
}

/** 약속을 어겼다(S1a 3.7). label을 주면 거래창 밖의 약속(서막)이다. */
export function breakPromise(g: Game, c: Comm, label = g.comms[c].promise?.label ?? ''): void {
  const s = g.comms[c];
  s.promise = null;
  bump(g, 'trust', -(seats(g)[c] >= 30 ? 12 : 8), 'promise');
  bumpRel(g, c, -20, 'promise');
  s.fervor = Math.min(3, s.fervor + 1);
  bump(g, 'tension', 3, 'promise');
  g.stats.promisesBroken += 1;
  s.broken = (s.broken ?? 0) + 1;
  if (g.dark) g.dark.broken[c] += 1;
  offend(g, c);
  journal(g, `${COMM_NAME[c]}과(와)의 약속을 어겼다: ${label}.`, 'bad');
  noteBroken(g, c);
}

function afterStop(g: Game): void {
  strangerCorpse(g);
  const due = isSessionSeg(g.seg) || !!g.councilOwed;
  if (due && g.stranded?.captainAway) {
    // 열차장이 수동차에 올라 있으면 회기를 못 연다. 돌아온 뒤 다음 정차 뒤에 한 번 연다.
    if (!g.councilOwed) journal(g, '열차장이 돌아오면 회기를 연다.');
    g.councilOwed = true;
    settle(g);
  } else if (due) {
    g.councilOwed = false;
    openCouncil(g);
    g.phase = 'council';
  } else {
    settle(g);
  }
}

// ---- 정산 ----
function settle(g: Game): void {
  const wasStranded = !!g.stranded && g.stranded.since < g.seg; // 이 정산 전부터 서 있던 열차만 멈춘 정산(긴장·온기)을 받는다. 이번 구간에 선 열차는 아직
  const before = { coal: g.coal + (g.stranded && g.stranded.since === g.seg ? g.stranded.burned ?? 0 : 0), food: g.food, med: g.med, trust: g.trust, tension: g.tension, rel: Object.fromEntries(COMMS.map(c => [c, g.comms[c].rel])) as Record<Comm, number> };
  const notes: string[] = [];
  const f = forecast(g);
  const w = forecastWeights(g);
  bumpParts(g, 'coal', -f.coal, w.coal);
  bumpParts(g, 'food', -f.food, w.food);
  if (g.coal <= 0 && !g.stranded) enterStranded(g, before.coal, f.coal); // 처음 석탄 0: 판이 끝나지 않고 선다
  if (g.inStrike) bump(g, 'tension', 3, 'strike');
  else if (wasStranded) { bump(g, 'tension', P.strandedTension, 'stranded'); strandedSettle(g); }
  else g.comms.engine.base[3] += P.engineFatigue;
  // 공간을 내준 칸은 당겨 둔 동안 구간마다 단당 관계 −1(first_leg_story 6.4).
  if (g.space?.giver && g.space.step > 0) {
    bumpRel(g, g.space.giver, P.spaceHoldRel * g.space.step, 'situation');
  }
  g.forcedRun = false;
  g.guardEscort = false;
  medicineTick(g, notes);
  childSettle(g, notes); // 아동 노동이 서 있는 동안 의무진 관계 정산마다 −1(결정 214)
  heatAllocSettle(g, notes); // 난방 배당이 서 있는 동안 관계 −2와 추운 칸의 밤사이 죽음(결정 230~240·276)
  const sup = suppliesUse(g); // 이번 배급 몫을 위생 정산이 읽는다(꺼진 판은 아무 일도 안 함)
  domesticSettle(g, notes); // S1c 내정 훅
  hubLeakTick(g, notes); // 라이프치히 두 구간 전부터 창고 유출
  drift(g);
  suppliesRelations(g, sup); // 처지 회복의 관계 15 천장 밖에서 더한다
  calmSettle(g); // 저녁 솥불·벽 장부
  checkDuePromises(g);
  arrivalsSettle(g, notes); // 늦게 탄 사람의 빈속 몫과 잠자리 다툼(arrivals.ts)
  hungerTick(g, notes);
  biteTick(g);
  needTick(g, notes);
  peopleTick(g, () => rnd(g));
  calmNight(g); // 떠난 사람의 밤: 이번 구간 죽음이 다 난 뒤
  if (g.council && !g.council.emergency && !g.council.martial) dropUnratified(g);
  if (g.council) bribeDetection(g);
  leashTick(g);
  aiLeaders(g, sup?.plenty ?? false);
  darkSettle(g); // S1b 훅: 시신, 군중 시계, 진실, 도둑질, 불씨
  meters(g);
  if (g.phase !== 'end') riotTick(g, notes); // 폭동(riot.ts): 긴장이 문턱을 위로 넘은 정산에 켜진다
  for (const c of COMMS) g.comms[c].away = 0;
  if (wasStranded) tripTick(g); // 수동차 원정: 못 돌아온 열차장은 여기서 판을 끝낸다(앞의 정산 틱들이 끝난 판 위에서 돌지 않게 뒤에 둔다)
  reapplyAway(g); // 나가 있는 수동차 지원자는 자리비움으로 센다
  arrivalsAway(g); // 데리러 나간 수색대도 돌아올 때까지 자리비움으로 센다
  handsSettle(g, notes); // 다음 구간의 손 몫: 자리비움을 다시 센 뒤라야 맞는다
  if (g.phase !== 'end') checkEnd(g); // 정산 도중 쿠데타로 이미 끝났으면 다른 끝이 덮지 않는다
  if (g.phase !== 'end') disasterSettle(g);
  if (g.phase !== 'end') climateSettle(g);
  reconcileStore(g); // 겸용 물건 이름표: 정산에서 쓴 만큼 새것부터 녹는다
  trackLookback(g);
  g.lastSettle = {
    coal: g.coal - before.coal, food: g.food - before.food, med: g.med - before.med,
    trust: g.trust - before.trust, tension: g.tension - before.tension,
    rel: Object.fromEntries(COMMS.map(c => [c, g.comms[c].rel - before.rel[c]])) as Record<Comm, number>, notes,
  };
  if (g.phase !== 'end') g.phase = 'settle';
}

/** 숨긴 물림의 시계(body_injury 4.4, 숫자는 제안). 귀환 검사 법이 있으면 바로, 없으면 열이 올라 구간마다 반쯤 들킨다.
 * 기한까지 안 들키면 그 칸 안에서 일어난다. 따로 눕혔으면 조용히 끝난다. */
function biteTick(g: Game): void {
  const keep: typeof g.hiddenBites = [];
  for (const b of g.hiddenBites ?? []) {
    if (g.seg >= b.due) {
      let bitten = 0;
      if (b.isolated) {
        journal(g, `따로 눕힌 ${b.who}이(가) 숨을 거뒀다. 일어나기 전에 경비대가 처리했다.`, 'dark');
      } else if (!b.found || !g.cards.some(k => k.kind === 'bite_found' && k.who === b.who)) {
        // 숨긴 물림, 또는 드러났는데 아무도 처리하지 않은 채 기한이 온 물림(K02 1 보험: 무기한으로 남지 않는다).
        bitten = 1 + (rnd(g) < 0.5 ? 1 : 0);
        bump(g, 'tension', 8, 'corpse');
        g.fear = clamp(g.fear + 5, 0, 100);
        journal(g, `${b.who}이(가) ${COMM_NAME[b.comm]} 안에서 일어났다. ${bitten}명이 물렸다.`, 'bad');
      } else {
        keep.push(b);
        continue;
      }
      onDeath(g, b.comm, [b.who], 'chosen');
      // 물린 사람은 일어난 사람이 아니라 그 칸의 산 사람이다. 일어난 이는 방금 죽었으니(기록도 같이 빠졌으니) 죽은 뒤에 뽑는다.
      if (bitten > 0) {
        g.injured += bitten;
        noteInjury(g, bitten, 'rise', '물림', { comm: b.comm });
      }
      continue;
    }
    if (!b.found && (lawActive(g, 'patrol') || rnd(g) < 0.5)) {
      b.found = true;
      const how = lawActive(g, 'patrol') ? '귀환 검사에서 드러났다.' : '열이 오르는 걸 의무장이 알아챘다.';
      addCard(g, { kind: 'bite_found', comm: b.comm, who: b.who, text: how });
    }
    keep.push(b);
  }
  g.hiddenBites = keep;
}

/** 식량이 0이어도 사람들은 얼마간 버틴다. 버틴 구간이 길어지면 굶어 죽는 사람이 나온다(제안, 참고 게임 2식). */
export const HUNGER_GRACE = 3;

export function hungerTick(g: Game, notes: string[]): void {
  if (g.food > 0) { g.hunger = 0; return; }
  g.hunger = (g.hunger ?? 0) + 1;
  if (g.hunger === 1) {
    addCard(g, { kind: 'info', who: '식량이 떨어졌다', text: `사람들은 허리띠를 졸라매고 버틴다. ${HUNGER_GRACE}구간을 넘기면 굶어 죽는 사람이 나온다.` });
    return;
  }
  if (g.hunger <= HUNGER_GRACE) { notes.push(`굶은 지 ${g.hunger}구간째다.`); return; }
  const [p] = pickVictims(g, 1, 'hunger', () => rnd(g));
  if (p) {
    onDeath(g, p.community, [p.name]);
    journal(g, `${COMM_NAME[p.community]}의 ${p.name}(${p.age})이(가) 굶어 죽었다.`, 'bad');
    notes.push('굶어 죽은 사람이 나왔다.');
  }
}

// ---- 비상 소집(2026-10-07 사용자 후기) ----
// 회기가 아닌 구간에도 정차를 마친 뒤 의회를 부를 수 있다. 신임을 쓰고, 최근에 자주 불렀을수록 비싸다(제안).
// 파견 나간 칸의 표는 빠지므로, 반대하는 칸이 밖에 있을 때 부르면 '기습 표결'로 기억된다.
export function emergencyCost(g: Game): number {
  // 대권 중엔 열차장이 바로 부른다(포고하려고). 그 밖엔 신임을 쓴다.
  if (canDecree(g)) return 0;
  const recent = (g.emergencyCalls ?? []).filter(at => g.seg - at < 6).length;
  return 6 + 4 * recent + deathEmergCost(g); // 죽음의 무게(켠 판만): 최근 6구간 죽음 한 명마다 +DW.emerg
}

export function emergencyStatus(g: Game): { show: boolean; ok: boolean; cost: number; why?: string } {
  const cost = emergencyCost(g);
  const show = g.phase === 'stop' && !!g.stop?.done && !isSessionSeg(g.seg);
  if (!show) return { show, ok: false, cost };
  if (g.cards.length > 0) return { show, ok: false, cost, why: '먼저 서류를 처리한다' };
  if (g.dark?.martial) return { show, ok: false, cost, why: '의회가 닫혀 있다' };
  if (g.trust <= cost) return { show, ok: false, cost, why: '신임이 모자라다' };
  if (agendaOptions(g).options.length === 0) return { show, ok: false, cost, why: '올릴 안건이 없다' };
  return { show, ok: true, cost };
}

export function callEmergency(g: Game): boolean {
  const st = emergencyStatus(g);
  if (!st.ok) return false;
  bump(g, 'trust', -st.cost, 'emergency');
  (g.emergencyCalls ??= []).push(g.seg);
  openCouncil(g, true);
  g.phase = 'council';
  const away = COMMS.filter(c => g.comms[c].away > 0).map(c => COMM_NAME[c]);
  journal(g, `열차장이 비상 소집을 불렀다(신임 −${st.cost}).${away.length ? ` ${away.join(', ')}의 작업조는 돌아와 쓰러져 잔다.` : ''}`, 'dark');
  return true;
}

function medicineTick(g: Game, notes: string[]): void {
  // 부상 정산은 명부가 한다(wounds.ts woundTick, 명세 1 2.1). 명부 밖에서 오른 g.injured는 먼저 기록으로 맞춘다.
  reconcileRoster(g);
  rebalanceBeds(g);
  woundTick(g, notes, lawMult(g, 'medMult'));
  rebalanceBeds(g);
  // 장작불을 기다리는 시신도 일어난다. 냉동칸은 안치와 같은 확률, 살던 칸은 따뜻해서 두 배(s1c_domestic 4.1).
  const kinBodies = pyreCount(g) - (g.pyre ?? 0);
  // S1b: 머리를 확인한 시신은 일어나지 않는다(dark/corpses.ts). 칸마다 몫을 나눠 받는다. S1a 판이면 그대로.
  const w = darkPyreWeights(g, g.pyre ?? 0, kinBodies);
  const pyreWeight = w.cold + 2 * w.kin;
  if (pyreWeight > 0 && rnd(g) < Math.min(0.3, P.storeRisk * pyreWeight)) {
    const inKin = w.kin > 0 && rnd(g) < (2 * w.kin) / pyreWeight;
    if (inKin) takeKinBody(g);
    else g.pyre = (g.pyre ?? 0) - 1;
    g.injured += 1;
    noteInjury(g, 1, 'rise', inKin ? '살던 칸' : '냉동칸');
    bump(g, 'tension', 5, 'corpse');
    journal(g, inKin ? '칸에 두었던 시신 하나가 일어났다. 한 명이 다쳤다.' : '냉동칸에서 태우려고 기다리던 시신 하나가 일어났다. 경비 하나가 다쳤다.', 'bad');
  }
  // S1b: 무게를 늘 먼저 셈해 냉동칸이 비면 확인 수도 0으로 돌린다. S1a 판이면 무게가 곧 시신 수다.
  const storedWeight = darkStoredWeight(g, g.stored);
  if (storedWeight > 0 && rnd(g) < Math.min(0.3, P.storeRisk * storedWeight) * domesticThawMult(g)) {
    g.injured += 2;
    noteInjury(g, 2, 'thaw', '냉동칸');
    bump(g, 'tension', 8, 'corpse');
    g.stored = 0;
    darkStoredWeight(g, 0);
    journal(g, '냉동칸의 시신이 녹아 일어났다. 두 명이 다쳤다.', 'bad');
  }
}

/** 처지가 관계를 움직인다(브리프 1.2). 열기도 여기서 오른다(1.6). */
export function drift(g: Game): void {
  for (const c of COMMS) {
    const s = g.comms[c];
    const [w, r, cr, ex] = situation(g, c);
    let dr = -(Math.max(0, 45 - w) / 10) - Math.max(0, 45 - r) / 10 - Math.max(0, cr - 60) / 15 - Math.max(0, ex - 50) / 15;
    if (dr === 0) {
      const surplus = Math.max(0, w - 45) + Math.max(0, r - 45) + Math.max(0, 60 - cr) + Math.max(0, 50 - ex);
      dr = Math.min(P.recoverCap, P.recoverBase + surplus / 30);
      dr = Math.max(0, Math.min(dr, P.naturalCeiling - s.rel));
    }
    if (g.food <= 0) dr -= 5;
    if (c === 'front' && g.lux <= 0) dr -= 1;
    // 결정 080(후보 5): 바닥까지 떨어진 꼬리칸에 레버를 돌려주고 이어 지키면 관계가 빨리 오르고 열기가 내린다.
    if (c === 'tail' && s.rel < P.backBelow && s.heat >= 2 && s.ration >= 2) s.backStreak += 1;
    else if (c === 'tail') s.backStreak = 0;
    const back = c === 'tail' && s.backStreak >= P.backSegs;
    bumpRel(g, c, clamp(dr, -6, P.recoverCap), 'situation');
    if (back) {
      bumpRel(g, c, P.backBonus, 'back');
      if (s.fervor > 0) s.fervor -= 1;
      s.badStreak = 0;
    }
    if (s.rel <= -40) {
      s.badStreak += 1;
      if (s.badStreak >= 3) {
        s.fervor = Math.min(3, s.fervor + 1);
        s.badStreak = 0;
        journal(g, `${COMM_NAME[c]}의 열기가 올랐다. ${PROTEST[c]}이(가) 시작될 수 있다.`, 'bad');
      }
    } else {
      s.badStreak = 0;
    }
    if (s.rel >= 15 && s.fervor > 0) s.fervor -= 1;
  }
}

function checkDuePromises(g: Game): void {
  for (const c of COMMS) {
    const s = g.comms[c];
    const p = s.promise;
    if (!p || p.due > g.seg) continue;
    if (p.kind === 'fetch' || p.cond.kind === 'target' || p.cond.kind === 'skip_dispatch') {
      // 정차가 없었으면(파업) 다음 정차로 미룬다.
      if (g.inStrike) p.due = g.seg + 1;
      continue;
    }
    const dom = domesticPromise(g, c, p); // S1c 내정 훅
    if (dom !== null) { if (dom) keepPromise(g, c); else breakPromise(g, c); continue; }
    let ok = false;
    if (p.cond.kind === 'heat') ok = s.heat >= (p.baseline ?? 0) + 1;
    else if (p.cond.kind === 'ration') ok = s.ration >= (p.baseline ?? 0) + 1;
    else if (p.cond.kind === 'keep_ration') ok = s.ration >= (p.baseline ?? 0);
    else if (p.cond.kind === 'give_med') { ok = g.med >= (p.cond.amount ?? 0); if (ok) bump(g, 'med', -(p.cond.amount ?? 0), 'promise'); }
    else if (p.cond.kind === 'give_lux') { ok = g.lux >= (p.cond.amount ?? 0); if (ok) bump(g, 'lux', -(p.cond.amount ?? 0), 'promise'); }
    else if (p.cond.kind === 'give_sup') { ok = !!g.supOn && (g.sup ?? 0) >= (p.cond.amount ?? 0); if (ok) bump(g, 'sup', -(p.cond.amount ?? 0), 'promise'); }
    else if (p.cond.kind === 'give_fine') { ok = !!g.supOn && (g.supFine ?? 0) >= (p.cond.amount ?? 0); if (ok) g.supFine = (g.supFine ?? 0) - (p.cond.amount ?? 0); }
    if (ok) keepPromise(g, c); else breakPromise(g, c);
  }
}

function bribeDetection(g: Game): void {
  for (const deal of g.council?.deals ?? []) {
    if (deal.tool === 'bribe' && dealHolds(deal)) {
      const s = g.comms[deal.comm];
      if (rnd(g) < BRIBE_EXPOSE[s.leader.trait]) exposeBribe(g, deal.comm);
    } else if (deal.tool === 'favor' && rnd(g) < 0.15) {
      for (const o of COMMS) if (o !== deal.comm) bumpRel(g, o, -5, 'deal');
      journal(g, `${g.comms[deal.comm].leader.name}의 표가 빚 때문이었다는 말이 돈다. 공정성 시비가 붙었다.`, 'bad');
    }
  }
  g.council = null;
}

function leashTick(g: Game): void {
  const keep = [];
  for (const leash of g.leashes) {
    const s = g.comms[leash.comm];
    if (rnd(g) < s.grudge * leash.weight * 0.04) {
      bumpRel(g, leash.comm, -(g.seg - leash.since) * 3, 'deal');
      bump(g, 'trust', -5, 'deal');
      offend(g, leash.comm);
      addCard(g, { kind: 'leash', comm: leash.comm });
      journal(g, `${s.leader.name}이(가) 목줄을 끊었다. 협박이 드러났다.`, 'bad');
    } else {
      keep.push(leash);
    }
  }
  g.leashes = keep;
}

/** AI 지도자: 요구, 부탁, 선동, 안건 올리기, 파업 경고(브리프 4장, 5장). 구간마다 많아야 카드 두 장. */
function aiLeaders(g: Game, supPlenty = false): void {
  let cards = 0;
  // 요구: 처지가 가장 나쁜 집단 하나.
  let worst: Comm | null = null;
  let worstGap = 0;
  for (const c of COMMS) {
    const s = g.comms[c];
    if (s.demandCool > 0) { s.demandCool -= 1; continue; }
    const [w, r, , ex] = situation(g, c);
    // 레버를 이미 끝까지 올렸으면 그 레버로는 요구하지 않는다.
    const gap = c === 'engine' && ex > 50 ? ex - 50 + 5
      : (s.heat < 4 ? Math.max(0, 45 - w) : 0) + (s.ration < 4 ? Math.max(0, 45 - r) : 0);
    if (gap > worstGap) { worst = c; worstGap = gap; }
  }
  if (worst && !g.cards.some(x => x.kind === 'demand') && !(g.lateOn && g.lateCards?.some(x => x.kind === 'demand'))) {
    addCard(g, { kind: 'demand', comm: worst });
    // 같은 요구를 여러 번 받았으면 다음 요구까지 조금 더 뜸하다.
    const seen = Math.max(g.eventLog?.[`demand:${worst}`]?.n ?? 0, worst === 'engine' ? g.eventLog?.['demand:engine_shift']?.n ?? 0 : 0);
    g.comms[worst].demandCool = 3 + Math.min(seen, 2) * 3;
    if (supPlenty) g.comms[worst].demandCool += P.supDemandCool;
    cards += 1;
  }
  // 파업 경고
  const engine = g.comms.engine;
  const [, er, , eex] = situation(g, 'engine');
  if (engine.fervor === 0 && engine.rel <= -8 && (eex > 50 || er < 45) && g.seg - g.strikeWarned >= 4 && cards < 2) {
    g.strikeWarned = g.seg;
    addCard(g, { kind: 'strike_warn', comm: 'engine' });
    cards += 1;
  }
  // 부탁
  for (const c of COMMS) {
    const s = g.comms[c];
    if (s.favorCool > 0) { s.favorCool -= 1; continue; }
    if (cards < 2 && s.rel >= 15 && !s.debt && !g.cards.some(x => x.kind === 'favor') && !(g.lateOn && g.lateCards?.some(x => x.kind === 'favor')) && rnd(g) < 0.3) {
      addCard(g, { kind: 'favor', comm: c });
      s.favorCool = 4;
      cards += 1;
    }
  }
  // 선동
  for (const c of COMMS) {
    const s = g.comms[c];
    if (s.agitateCool > 0) { s.agitateCool -= 1; continue; }
    if (s.rel <= -15 && rnd(g) < 0.25) {
      bump(g, 'tension', 3, 'mood');
      const n = COMMS[(COMMS.indexOf(c) + 1) % COMMS.length];
      bumpRel(g, n, -3, 'mood');
      s.agitateCool = 3;
      journal(g, `밤중에 ${COMM_NAME[c]}에서 수상한 모임이 있었다.`, 'dark');
    }
  }
  // 안건 올리기: 다음 구간이 회기면 한 집단이 안건을 낸다.
  if (isSessionSeg(g.seg + 1)) {
    const saved = g.session;
    g.session += 1; // 다음 회기 기준으로 열린 안건을 본다.
    // AI는 법 안건만 낸다. 법이 아닌 안건은 저마다 나오는 곳이 있다(motions.ts).
    const options = agendaOptions(g).options.filter(isLawAgenda);
    g.session = saved;
    const best = aiAgendaPick(g, options);
    if (best) {
      const { c, idx } = best;
      // 열차장이 약속한 안건(promise)은 AI 발의가 와도 남긴다. 같은 안건을 AI가 고르면 하나로 합치고 약속 표시를 지킨다.
      const promised = g.proposals.filter(p => isLawAgenda(p) && p.promise);
      const pick = options[idx];
      const same = promised.some(p => sameAgenda(p, pick));
      g.proposals = [...promised.filter(p => !sameAgenda(p, pick)), { ...pick, by: c, ...(same ? { promise: true } : {}) }];
      journal(g, `${g.comms[c].leader.name}(${COMM_NAME[c]})이(가) 다음 회기 안건을 냈다: ${agendaTitle(options[idx])}.`);
    }
  }
}

/** 신임과 긴장(브리프 1.4, 1.5). */
export function meters(g: Game): void {
  const seatMap = seats(g);
  const avg = COMMS.reduce((sum, c) => sum + g.comms[c].rel * seatMap[c], 0) / 100;
  bump(g, 'trust', clamp(avg / 40, -2.5, 2.5), 'mood');
  let inc = 0;
  for (const c of COMMS) {
    const s = g.comms[c];
    if (s.rel <= -40) inc += c === 'tail' ? 3 : 2;
    else if (s.rel <= -15) inc += 1;
    const [w, r] = situation(g, c);
    if (w <= 25 || r <= 25) inc += 2;
  }
  const moodInc = inc;
  const foodInc = g.food <= 0 ? 8 : 0;
  inc += foodInc;
  inc += lawSum(g, 'tensionAdd') + calmTension(g);
  const cast = domesticBroadcast(g); // S1c 내정 훅: R2 나 열차 방송
  g.fear = clamp(g.fear + lawSum(g, 'fearAdd') + cast.fear, 0, 100);
  if (inc <= 0) {
    bump(g, 'tension', -2, 'drift');
  } else {
    const potT = potRunning(g) ? CALM.potTension : 0;
    // 경비대를 푼 적이 있으면 공포가 긴장 오름을 늦추지 않는다: 눌러서 번 시간이 거저 쌓이지 않게(결정 059 나).
    const calmed = g.tensionCrisisUsed > 0 ? 1 : 1 - g.fear / 200;
    bumpParts(g, 'tension', Math.max(0, inc - cast.tensionCut) * calmed, [
      ['mood', moodInc], ['short', foodInc], ['law', lawSum(g, 'tensionAdd')], ['calm.pot', potT], ['calm.ledger', calmTension(g) - potT], ['cast', -cast.tensionCut],
    ]);
  }
  g.fear = clamp(g.fear - 1, 0, 100);
}

export function checkEnd(g: Game): void {
  if (g.food < 0) put(g, 'food', 0, 'short');
  // S1b 계엄 중엔 신임 대신 경비대의 충성을 쥔다. 신임 위기로 축출되지 않는다(5.3).
  const martial = !!g.dark?.martial;
  if (!martial && g.trust <= 0 && g.trustCrisis === null) {
    g.trustCrisis = g.seg + 3;
    addCard(g, { kind: 'trust_crisis' });
    journal(g, '신임이 바닥났다. 3구간 안에 25까지 되돌려야 한다.', 'bad');
  } else if (!martial && g.trustCrisis !== null) {
    if (g.trust >= 25) {
      g.trustCrisis = null;
      journal(g, '불신임의 말이 잦아들었다.', 'good');
    } else if (g.seg >= g.trustCrisis) {
      return finish(g, 'ousted');
    }
  }
  if (g.tension >= 60 && !g.tensionWarned) {
    g.tensionWarned = true;
    addCard(g, { kind: 'info', who: '긴장 경고', text: '칸 사이 문마다 사람이 서 있다. 긴장이 100에 닿으면 마지막 기회가 온다.' });
  }
  if (g.tension >= 100) {
    if (g.tensionCrisisUsed < 2) addCard(g, { kind: 'tension_crisis', comm: 'tail' });
    else return finish(g, 'revolt');
  }
}

END_LINK.finish = (g, end) => finish(g, end);
function finish(g: Game, end: Game['end']): void {
  // 먼저 난 끝이 남는다. 한 정산 안에선 쿠데타(darkSettle) → 좌초 → 축출 → 반란 순으로 판정하고, 완주는 다음 구간으로 넘어갈 때다.
  if (g.phase === 'end') return;
  g.end = end;
  g.phase = 'end';
  const text = { complete: '라이프치히 중앙역에 닿았다.', stranded: '석탄이 다 떨어졌다. 열차가 섰다.', ousted: '의회가 열차장을 끌어내렸다. 아무도 소리치지 않았다. 사람들이 길을 비켜 섰다.', revolt: g.stranded ? '솥에 넣을 것이 없었다. 열차장은 끌려 내려왔다.' : '반란이 일어났다. 식당칸 탁자가 엎어지고 고함이 칸을 넘어왔다.', lost_captain: '열차장은 돌아오지 않았다. 선로 끝에 수동차 자국만 남았다.', coup: '경비대장이 열차를 잡았다. 열차장은 열차장실 문을 열어 둔 채 짐을 쌌다.', slice: '둘째 역에 닿았다. 시험판은 여기서 멈춘다.' }[end ?? 'complete'];
  journal(g, text, end === 'complete' ? 'good' : 'bad');
  writeLookback(g);
  for (const line of raisedLines(g)) journal(g, line);
  darkFinish(g);
}

function nextSegment(g: Game): void {
  // 선 열차는 라이프치히에 닿지 못한다. 구간 수를 넘겨도 완주하지 않고 서 있는다(seg는 계속 올라 회기 구간 판정이 그대로 돈다).
  if (g.seg >= P.segments && !g.stranded) {
    // 라이프치히 도착: 먼저 누가 내리는지 고르고(hub.ts), 다 고르면 판을 닫는다.
    if (!g.hub?.plan) {
      arriveHub(g);
      if (g.cards.length > 0) return;
    }
    return finish(g, 'complete');
  }
  g.seg += 1;
  g.lastStop = g.stop;
  g.stop = null;
  budgetNextSeg(g); // 구간 예산(budget.ts): 미뤄 둔 카드를 맨 앞으로 되돌린다. 꺼진 판은 아무 일도 안 한다
  lateNextSeg(g);
  if (g.decreeLeft > 0) {
    g.decreeLeft -= 1;
    // S1b 판이면 대권이 끝나는 카드에서 고른 길(돌려준다·묻는다·연장한다)을 따른다. 아니면 S1a 그대로.
    if (g.decreeLeft === 0 && !darkPowersEnd(g)) endEmergencyPowers(g);
  }
  g.phase = 'prep';
  applyFloors(g);
  hubOmenTick(g); // 라이프치히 두 구간 전: 짐 싸는 징후
  darkPrep(g); // S1b 훅: 단서, 불씨가 오를지(임박 징후)
  if (g.autoLevers && !autoLeverStatus(g).ok) {
    g.autoLevers = false;
    g.autoDropped = true;
    const rc = COMM_NAME[rationComm(g)];
    addCard(g, { kind: 'info', who: '배급장이 장부를 내려놓았다', text: `${rc}의 지지가 떨어지자 배급장이 레버에서 손을 뗐다. 칸마다 레버를 다시 열차장이 잡는다.` });
  }
  if (g.autoLevers) {
    const changes = autoLevers(g);
    if (changes.length > 0) journal(g, `배급장이 레버를 움직였다: ${changes.join(', ')}.`);
  }
  // 열기 1 이상의 항의를 알린다(기관실은 파업으로 따로).
  for (const c of COMMS) {
    const s = g.comms[c];
    if (c !== 'engine' && s.fervor >= 1 && s.rel <= -40) journal(g, `${COMM_NAME[c]}: ${PROTEST[c]}.`, 'bad');
  }
}

export function relStage(g: Game, c: Comm): string {
  return stageOf(g.comms[c].rel).name;
}

/** 불만·지지 띠: 관계 단계를 의석으로 곱해 보여 준다(브리프 1.1). */
export function standings(g: Game): { unrest: number; neutral: number; support: number; byComm: { c: Comm; seats: number; side: -1 | 0 | 1 }[] } {
  const seatMap = seats(g);
  let unrest = 0;
  let neutral = 0;
  let support = 0;
  const byComm = COMMS.map(c => {
    const rel = g.comms[c].rel;
    const side: -1 | 0 | 1 = rel >= 15 ? 1 : rel <= -15 ? -1 : 0;
    if (side > 0) support += seatMap[c]; else if (side < 0) unrest += seatMap[c]; else neutral += seatMap[c];
    return { c, seats: seatMap[c], side };
  });
  return { unrest, neutral, support, byComm };
}
