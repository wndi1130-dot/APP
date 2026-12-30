<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/brand/hero-dark.svg">
  <img src=".github/brand/hero-light.svg" alt="Apocalypse Train. A survival game where you run the council inside a train through an endless winter. A long train seen from the side runs off the edge of the frame, and only the windows of the one car holding a council meeting glow amber." width="100%">
</picture>

# Apocalypse Train Survival Game (working title)

[![S1 web checks](https://github.com/wndi1130-dot/APP/actions/workflows/s1-web.yml/badge.svg)](https://github.com/wndi1130-dot/APP/actions/workflows/s1-web.yml)

A steam train crosses Central Europe through a winter that never ends, with the dead outside. Five communities on board split the council seats between them, so as the train chief you buy votes, make promises and threaten people to get laws passed. At each stop you get off yourself to scavenge, and whatever you bring back or lose goes straight back into the council's politics. This repo holds the design for a landscape phone game built on that idea, plus two prototypes: S1, a web build of the politics, and S2, a graybox of the field.

[Document index](docs/README.md) · [Development handbook](docs/handbook/README.md) · [Design decisions](docs/design/decisions.md) · [한국어](README.md)

![The S1 council screen. A half-circle seat chart shows each car's yes, undecided and no votes, and on the right you pick deal terms with the tail car's representative](s1/screenshots/11-council-open-deal.png)

The game text and almost all of the docs are in Korean.

## Where it stands

Every stage ends at a gate that asks whether the thing is actually fun. I play it myself and decide whether it passes. The table follows the [handbook](docs/handbook/README.md) as of 2026-10-10; the later order of work is in the [session start notes](docs/handoff/session_start.md).

| Stage | The question | Status |
|---|---|---|
| S1a political deals | Are the deals fun rather than busywork? | Passed (2026-10-07) |
| S2 field graybox | Is one scavenging run short and tense? | Passed (2026-10-10, build 47 on a Galaxy S22) |
| S1c domestic affairs | Do the required chores stay under 10 minutes and still hold real choices? | Needs work, waiting for another verdict |
| S1b the dark path | Do the dark options solve a crisis yet make you hesitate to use them? | Code is in but switched off; not judged yet |
| S3 one full stop | Does a choice in the field come back into train politics? | Not started yet |

Performance was measured on a Galaxy S22 with the graybox: 150 zombies with sight, fog, rain and shadows on held 109 to 111 fps for 10 minutes, with no thermal slowdown. That result is why the engine is Godot 4.7.2.

## Try it

The S1 web build needs Node.js 20.19 or later on the 20 line, or 22.12 or later.

```sh
cd s1
npm ci
npm run dev
```

To play on a phone on the same Wi-Fi, start it with `npm run dev -- --host` and hold the phone sideways. Add `?s1c=1` to the URL for a run with domestic affairs on, or `?seed=text` to replay the same run. More options are in [s1/README.md](s1/README.md) and [builds.md](docs/handbook/builds.md).

For the S2 field graybox, open a successful **S2 Android field graybox** run in GitHub Actions, download `s2-android-debug-<number>` and install the `s2-field-debug.apk` inside it. It's a debug build and the signing key can change between builds. If it won't install, uninstall the old app first. The download expires after about two weeks. Controls are listed in [s2/README.md](s2/README.md).

## One S1 run

<table><tr>
<td><img src="s1/screenshots/03-overview.png" alt="The pre-departure screen. You pick the tail car from the car list and set its heating and rationing levers"></td>
<td><img src="s1/screenshots/06-card.png" alt="A paperwork card while moving. Something happened in the ration line and you pick one of two answers"></td>
</tr></table>

```mermaid
flowchart LR
  A[Before departure: heating and ration levers per car] --> B[On the move: paperwork cards]
  B --> C[At a stop: target, time to stay, who to send]
  C --> D[Council every 3 legs: deal, then vote]
  D --> A
  D --> E[Reach leg 24, or stall, get ousted, or face a revolt]
```

The rules live in the code under `s1/src/game/`, and when it disagrees with the number docs, the code wins. S1 is only there to test the rules until S3 in Godot, so this screen code won't become the product. The plan for S3 is to port the political rules to GDScript and play one stop there and back.

## What it can't do yet

- There's no store release. The S2 APK is a debug build for testing.
- S1b, the dark path, is off in the playable build, and S1c domestic affairs is being reworked.
- Performance has only been measured with the graybox, not with real textured and rigged models (as of the 2026-10-10 handbook).
- Some checklists and play photos live in a private handoff bundle outside this repo, so they can't be opened here.

## More

- [Document index](docs/README.md): design log, prototype specs, research reports and handoff notes in one list
- [Development handbook](docs/handbook/README.md): stages and gates, what's waiting, what's next
- [What each area has](docs/handbook/areas.md), [how the work runs](docs/handbook/working.md)
- [Design decisions](docs/design/decisions.md): settled items, open proposals, open questions

## License

No license has been chosen yet, and the repo has no license file.

<sub>Made by [Gwijebi](https://wndi1130-dot.github.io/).</sub>
