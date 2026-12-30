<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/brand/hero-dark.svg">
  <img src=".github/brand/hero-light.svg" alt="아포칼립스 열차. 열차 안 의회를 굴리며 겨울을 건너는 생존 게임. 화면 밖까지 이어지는 열차의 옆모습에서 의회가 열린 한 칸의 창에만 호박색 불이 켜져 있음." width="100%">
</picture>

# 아포칼립스 열차 생존 게임 (가칭)

[![S1 web checks](https://github.com/wndi1130-dot/APP/actions/workflows/s1-web.yml/badge.svg)](https://github.com/wndi1130-dot/APP/actions/workflows/s1-web.yml)

겨울이 끝나지 않는 중부 유럽을 증기기관차 한 대가 망자 떼 사이로 달림. 열차 안 다섯 공동체가 의석을 나눠 갖고 있어서, 열차장은 표를 사고 약속하고 협박해 가며 법을 통과시켜야 함. 정차하면 직접 내려 물자를 찾는데, 거기서 얻고 잃은 것이 고스란히 의회 싸움으로 이어짐. 폰 가로 화면으로 하는 생존·정치 게임으로 만들고 있고, 지금은 설계 문서와 시제품 두 개(S1 정치 웹판, S2 필드 회색 상자)까지 있음.

[문서 목록](docs/README.md) · [개발 현황](docs/handbook/README.md) · [설계 결정](docs/design/decisions.md) · [English](README.en.md)

![S1 의회 화면. 반원 의석표에 칸별 찬성·미정·반대 표가 찍혀 있고, 오른쪽에서 꼬리칸 대표와 거래 조건을 고름](s1/screenshots/11-council-open-deal.png)

## 지금 어디까지 왔나

단계마다 "이게 재미있나"를 묻는 관문을 두고, 직접 해 본 다음 통과인지 판정함. 아래 표는 [핸드북](docs/handbook/README.md)의 2026-10-10 기준이라, 그 뒤에 무엇부터 할지는 [세션 시작 안내](docs/handoff/session_start.md)를 보는 게 더 정확함.

| 단계 | 묻는 것 | 상태 |
|---|---|---|
| S1a 정치 거래 | 정치 거래가 잡무로 느껴지지 않고 재미있는가 | 통과 (2026-10-07) |
| S2 필드 회색 상자 | 파밍 한 번이 짧고 긴장되는가 | 통과 (2026-10-10, 갤럭시 S22에서 빌드 47로) |
| S1c 내정 | 꼭 해야 하는 내정이 10분 안에 끝나면서도 고민할 거리가 있는가 | 손질 필요, 다시 판정 기다림 |
| S1b 어두운 길 | 어두운 수단이 위기를 풀어 주면서도 쓰기 전에 망설이게 하는가 | 코드는 있는데 판에서는 꺼 둠, 판정 전 |
| S3 정차 한 번 | 필드에서 한 선택이 열차 정치로 되돌아오는가 | 시작 전 |

성능은 갤럭시 S22에서 회색 상자로 쟀음. 좀비 150마리에 시야·안개·비·그림자를 켜고 10분 돌렸을 때 109~111fps가 나왔고, 열 때문에 느려지지도 않았음. 엔진은 이 결과를 보고 Godot 4.7.2로 정했음.

## 해 보는 법

S1 정치 웹판을 돌리려면 Node.js 20.19 이상(20 계열)이나 22.12 이상이 있어야 함.

```sh
cd s1
npm ci
npm run dev
```

같은 와이파이의 폰으로 보려면 `npm run dev -- --host`로 띄우고 폰을 가로로 듦. 주소 뒤에 `?s1c=1`을 붙이면 내정을 켠 판이 열리고, `?seed=글자`를 붙이면 같은 판을 다시 할 수 있음. 자세한 옵션은 [s1/README.md](s1/README.md)와 [빌드와 해 보는 법](docs/handbook/builds.md)에 있음.

S2 필드 회색 상자는 GitHub Actions의 **S2 Android field graybox** 성공 실행에서 `s2-android-debug-<번호>`를 내려받아 안의 `s2-field-debug.apk`를 폰에 깔면 됨. 디버그 빌드라 서명 키가 바뀌는 때가 있음. 새로 안 깔리면 이전 앱부터 지우면 됨. 받은 파일은 2주쯤 지나면 만료됨. 조작은 [s2/README.md](s2/README.md)에 표로 있음.

## 한 판의 흐름 (S1)

<table><tr>
<td><img src="s1/screenshots/03-overview.png" alt="출발 전 운영 화면. 칸 목록에서 꼬리칸을 골라 난방·배급 레버를 맞춤"></td>
<td><img src="s1/screenshots/06-card.png" alt="이동 중 서류 카드. 배급 줄에서 생긴 일에 두 가지 답 가운데 하나를 고름"></td>
</tr></table>

```mermaid
flowchart LR
  A[출발 전: 칸마다 난방·배급 레버] --> B[이동: 서류 카드 처리]
  B --> C[정차: 노릴 것·머물 시간·보낼 사람]
  C --> D[3구간마다 의회: 거래하고 표결]
  D --> A
  D --> E[24구간 도착 또는 좌초·축출·반란]
```

S1 규칙은 `s1/src/game/`의 코드를 기준으로 삼아서, 수치 문서와 다르면 코드 쪽이 맞음. S1은 S3(Godot)에 들어가기 전에 규칙만 확인하려고 만든 시제품이라 이 화면 코드를 제품까지 끌고 가지는 않음. S3에서는 정치 규칙을 GDScript로 옮기고, 열차에서 내렸다가 돌아오는 정차 한 번을 처음부터 끝까지 이어 볼 생각임.

## 아직 안 되는 것

- 스토어에 낸 판은 없음. S2 APK는 시험용 디버그 빌드임.
- S1b 어두운 길은 판에서 꺼 뒀고, S1c 내정은 손보는 중임.
- 성능은 회색 상자로만 쟀음. 텍스처와 뼈대가 붙은 실제 모델로는 아직 안 잼(핸드북 2026-10-10 기준).
- 점검표와 판 사진 일부는 저장소 밖 비공개 인계 묶음에 들어 있어서 여기서는 열리지 않음.
- 게임 안 글과 문서는 거의 다 한국어임.

## 더 보기

- [문서 목록](docs/README.md): 설계 로그, 기획서, 조사 보고서, 인계 문서를 한곳에 모았음
- [개발 현황 핸드북](docs/handbook/README.md): 단계와 관문, 기다리는 것, 다음 할 일
- [영역별로 만든 것](docs/handbook/areas.md), [일하는 방식과 문서 지도](docs/handbook/working.md)
- [설계 결정](docs/design/decisions.md): 확정 사항, 검토 중인 제안, 열린 질문

## 라이선스

라이선스를 아직 정하지 않았음. 저장소에 라이선스 파일이 없음.

<sub>[귀제비](https://wndi1130-dot.github.io/)가 만들었음</sub>
