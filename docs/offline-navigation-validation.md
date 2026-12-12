# Offline GPX navigation — validation gates

This document records the acceptance criteria for the offline-navigation workstream. It does not claim that the criteria are implemented or field-tested.

## Verified baseline

- GitHub Actions iOS Simulator run [48892371362](https://github.com/swhorte/TripperDashPlusPlus/actions/runs/48892371362), retry job 150527735091, completed successfully on 2026-12-12.
- Linux Swift package diagnostic run [48892371667](https://github.com/swhorte/TripperDashPlusPlus/actions/runs/48892371667) completed successfully.
- Existing `Navigation/GPXParser.swift` retains full imported geometry and track segment boundaries; navigation-time reduction is separate.
- Existing `Map/TileDiskCache.swift` stores OSM tiles under iOS Caches, with age-based and 200 MB size-based eviction. This is **not** a guarantee of durable offline coverage.

## Acceptance criteria (not yet verified)

1. **GPX fidelity:** Imported track points remain ordered; duplicate coordinates, intentional overlaps, switchbacks, and separate track segments remain distinguishable. No synthetic straight line is drawn across segment gaps. Full source geometry remains available independently of navigation simplification.
2. **Offline coverage:** A user can explicitly prepare a selected GPX corridor, inspect coverage completeness, and retain required map tiles in non-purgeable application storage with explicit user-controlled deletion and an understandable storage budget. Do not equate opportunistic cache hits with guaranteed offline readiness.
3. **Disconnected navigation:** After preparation, turn off cellular and Wi-Fi; map, track, position, and progress continue functioning. Features requiring network access should fail visibly and gracefully, not silently replace the GPX trace.
4. **Route deviation:** A rider leaving and rejoining the track receives understandable feedback without corrupting the imported trace or accidentally jumping to an overlapping section.
5. **Day boundaries:** Multi-day recordings retain segment/day separation when present; do not infer calendar-day breaks from coordinates alone.
6. **On-device reliability:** Validate GPS accuracy, background/locked-phone behavior, power consumption, gloved controls, and the TFT display on physical hardware.

## Development order

1. Audit current GPX import, saved-route display, track matching, and tile-fetch paths against these gates.
2. Implement explicit offline corridor preparation and a durable tile store without changing existing cache semantics unexpectedly.
3. Add deterministic automated tests for GPX segment gaps, overlapping geometry, and offline tile coverage.
4. Confirm simulator CI; then produce a signed physical-device build using an authorized Apple signing/distribution path.
5. Conduct stationary/offline tests before any on-road validation.

## Safety / integration boundaries

- Preserve original GPX geometry even when a reduced path is used transiently for route calculation.
- Do not assume Apple MapKit directions or live traffic work offline.
- Do not claim a simulator success proves physical-device GPS, TFT streaming, or background execution.
- Keep Cardo/audio integration outside this milestone.
