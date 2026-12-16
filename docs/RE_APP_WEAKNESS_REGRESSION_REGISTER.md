# Royal Enfield App Weakness & TripperDash++ Regression Register

Updated: 2026-12-12. Development branch: `feature/offline-gpx-navigation`.

## Evidence and completion rules

**Reported** means a complaint is documented but not necessarily reproduced. **Confirmed** requires a reproducible defect, documented platform limitation, or direct observation. **Implemented** means source code exists; **CI verified** means relevant automated tests/builds passed; **field verified** requires a real motorcycle and locked iPhone. Never equate these statuses.

The original TripperDash++ README explicitly states that Royal Enfield's stock app stops streaming when the phone locks. This is a developer claim, not an independent controlled comparison. Other weaknesses below are product requirements/hypotheses until evidence is collected. Keep links, device models, app versions, iOS versions, and reproduction steps with every new finding.

| ID | Problem / desired behavior | Evidence level | Current TripperDash++ status | Required regression |
| --- | --- | --- | --- | --- |
| RE-001 | Factory app stops map streaming when phone locks | Original upstream README claim | Background location/audio declared; upstream documents screen-off streaming; not field verified on this branch | Ride with phone locked 60+ minutes; check continuous TFT updates, calls, interruptions, battery |
| RE-002 | Cellular dependence during riding | Our product requirement; current README describes cellular maps/routing | Route corridor tile preparation exists; full offline routing/search **not implemented** | Airplane mode with motorcycle Wi-Fi manually enabled; change destination and recalculate within installed region |
| RE-003 | GPX track must not silently become a different calculated route | Rider requirement | GPX import and segment-preserving tile planner exist; full ride validation pending | GPX with loops, overlaps, gaps and off-route detours |
| RE-004 | Bike Wi-Fi and phone audio/connection disruptions | Hypothesis; field reports to collect | Not verified | Wi-Fi drop/rejoin, incoming call, Cardo/Garmin combinations |
| RE-005 | Excessive phone battery consumption | Screen-on complaint motivates measurement; quantitative evidence pending | Screen-off capability documented; efficiency not measured | Same route and phone: screen on/off, charging disconnected, battery percentage and thermal observations |
| RE-006 | Offline region preparation too restrictive | Rider diversity requirement | Editable travel-day distance and buffer preferences added; region planning/download not wired | Small/large regions, storage forecast, interrupted download and resume |
| RE-007 | Poor readability or controls while riding | Upstream README critiques stock map; independent rider reports needed | No new verification | Sunlight, gloves, TFT glance time, turn-card clarity |
| RE-008 | Unexpected subscription requirements | Free-first product principle | Provider-neutral model added; commercial Thunderforest is opt-in and not active renderer | Install and navigate using free packages with no account or subscription |
| RE-009 | Recovery after iOS lifecycle interruptions | Reliability requirement | Background modes declared; runtime verification pending | Lock/unlock, app background/foreground, call, low-power mode, phone reboot |
| RE-010 | Legal and sustainable distribution | Repository license and map-data terms require review | README displays PolyForm Noncommercial license; no licensing conclusion yet | Review upstream license and redistribution rights before public/community release; map provider attribution and download policy |

## Field test protocol (initial)

Record: iPhone model, iOS version, app build SHA, motorcycle model/TFT firmware, phone battery start/end, whether plugged in, connection topology, cellular/Wi-Fi state, route/GPX, ride duration, outcome and any interruption timestamp.

1. Begin a route with motorcycle TFT connected; lock the iPhone and leave it locked for at least 60 minutes.
2. Verify TFT map position, turns, distance and route progress continue changing.
3. Receive an incoming call; confirm navigation resumes without manually reopening the app.
4. Briefly interrupt and restore motorcycle Wi-Fi; verify reconnect behavior and whether route state survives.
5. With suitable offline packages installed, disable cellular and repeat route-following, destination search and recalculation tests **only once those capabilities are implemented**.
6. Compare battery consumption and thermal behavior under matched screen-on/screen-off conditions.

## Engineering priorities

P0: screen-off continuity; bike link recovery; correct GPX geometry; no false offline-readiness claims.
P1: provider-independent offline maps, route graph and search; downloads with storage estimates and resumability.
P2: battery instrumentation, usability/readability and optional premium provider integrations.

## Licensing gate

The upstream README advertises **PolyForm Noncommercial**. A free-to-download app is not automatically unrestricted for commercial distribution or derivative licensing. Before any public release, review the full LICENSE and any third-party code/data terms, and obtain permission where necessary. No assumption that this fork can be relicensed or monetized.

## Next research intake

For every outside complaint, capture the exact source URL, quote/paraphrase, date, RE app version, phone OS, bike model and whether multiple riders independently reproduce it. Distinguish stock RE app complaints from TripperDash++ defects. Prioritize reproducible defects over popularity alone.
