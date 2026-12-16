# Offline GPX navigation — validation gates

This document records the acceptance criteria for the offline-navigation workstream. It does not claim that the criteria are implemented or field-tested.

## Verified baseline

- GitHub Actions iOS Simulator run [48892371362](https://github.com/swhorte/TripperDashPlusPlus/actions/runs/48892371362), retry job 150527735091, completed successfully on 2026-12-12.
- Linux Swift package diagnostic run [48892371667](https://github.com/swhorte/TripperDashPlusPlus/actions/runs/48892371667) completed successfully.
- Existing `Navigation/GPXParser.swift` retains full imported geometry and track segment boundaries; navigation-time reduction is separate.
- Existing `Map/TileDiskCache.swift` stores OSM tiles under iOS Caches, with age-based and 200 MB size-based eviction. This is **not** a guarantee of durable offline coverage.

## Acceptance criteria (not yet verified)

1. **GPX fidelity:** Imported track points remain ordered; duplicate coordinates, intentional overlaps, switchbacks, and separate track segments remain distinguishable. No synthetic straight line is drawn across segment gaps. Full source geometry remains available independently of navigation simplification.
2. **Optional prepared offline coverage:** Standard mode remains the default and preserves the original author's automatic tile fetching and cache behavior. A user can optionally prepare a selected GPX corridor, inspect coverage completeness, and retain required map tiles in application-support storage (not the purgeable Caches directory), with explicit user-controlled deletion and an understandable storage budget. Prepared tiles may be used automatically when connectivity is absent, without requiring an offline-only navigation switch. Do not equate opportunistic cache hits with guaranteed offline readiness.
3. **Disconnected navigation:** After preparation, turn off cellular and Wi-Fi; map, track, position, and progress continue functioning. Features requiring network access should fail visibly and gracefully, not silently replace the GPX trace.
4. **Route deviation:** A rider leaving and rejoining the track receives understandable feedback without corrupting the imported trace or accidentally jumping to an overlapping section.
5. **Day boundaries:** Multi-day recordings retain segment/day separation when present; do not infer calendar-day breaks from coordinates alone.
6. **On-device reliability:** Validate GPS accuracy, background/locked-phone behavior, power consumption, gloved controls, and the TFT display on physical hardware.

## Development order

1. Audit current GPX import, saved-route display, track matching, and tile-fetch paths against these gates.
2. Implement opt-in offline corridor preparation and a durable tile store as a separate layer, leaving the original automatic cache semantics and default experience intact.
3. Add deterministic automated tests for GPX segment gaps, overlapping geometry, and offline tile coverage.
4. Confirm simulator CI; then produce a signed physical-device build using an authorized Apple signing/distribution path.
5. Conduct stationary/offline tests before any on-road validation.

## Product choice and compatibility

- Standard navigation is the default, including the original author's network fetch and opportunistic caching behavior.
- Prepared Offline is an optional feature in this branch, not a mandatory replacement or a change imposed on the upstream project.
- Preparing offline maps does not automatically disable network access or online routing; prepared map coverage is a fallback resource when connectivity disappears.
- Clearly distinguish downloaded coverage from actual offline route-calculation capability.
- Users can inspect downloaded areas, storage use, and coverage gaps and remove prepared maps explicitly.

## Safety / integration boundaries

- Preserve original GPX geometry even when a reduced path is used transiently for route calculation.
- Do not assume Apple MapKit directions or live traffic work offline.
- Do not claim a simulator success proves physical-device GPS, TFT streaming, or background execution.
- Keep Cardo/audio integration outside this milestone.

## CI and integration checkpoint — 2026-12-16

- Branch head `987323a51c6bd247a981e76848d5abe2276bf2cb` adds imported-GPX/provider-isolation regression coverage. Development Core Swift Tests [49568572006](https://github.com/swhorte/TripperDashPlusPlus/actions/runs/49568572006) and fake_dash CI [49568571905](https://github.com/swhorte/TripperDashPlusPlus/actions/runs/49568571905) passed.
- Current-head iOS Simulator [49568558677](https://github.com/swhorte/TripperDashPlusPlus/actions/runs/49568558677) finished unsuccessfully: latest simulator job was cancelled without executing steps. Earlier successful [49512529252](https://github.com/swhorte/TripperDashPlusPlus/actions/runs/49512529252) belongs to parent commit `7e0c1d8`, **not** this head. Do not label current-head iOS validation clean.
- `PreparedOfflineCorridorPlanner.requiredTiles(for:)` already adapts `SavedRoute.recordedTrackSegments`, preserves GPX segment breaks, and caps plans at 100,000 tiles. `audit(for:)` checks the actual retained tile store. This is implemented planning, not proof of disconnected navigation.
- `PreparedOfflineTileStore` uses Application Support, validates PNG data and isolates provider namespaces. `OSMTileFetcher` already consults the retained store for its matching style namespace before ordinary fetches. Its explicitly licensed Thunderforest lookup is retained-only. Confirm the renderer's selected source and attribution in a simulator and on device before declaring end-to-end support.
- `PreparedOfflineMapsView` exposes corridor audits, storage estimates, travel-day previews, and a licensed-provider download path. Standard remains the default. Never add bulk-download requests to `tile.openstreetmap.org`.

### Next safe validation gates

1. Obtain one **executed** simulator test at the current branch head; distinguish runner acquisition/cancellation from compilation or test failures. Avoid repeated identical retries while runner acquisition is failing.
2. Verify the selected licensed source reaches actual compositing/rendering rather than only the tile fetcher's retained-only API; check missing-tile behavior, attribution, palette, and source isolation. Add focused tests before altering renderer selection.
3. Test import-to-audit with separated GPX segments, overlaps, dateline wrapping, malformed bounds, and corrupt/missing retained PNGs; audit must never imply a complete pack when a tile is invalid.
4. Validate storage allowance and licensed download authorization before any fetch; preserve Standard defaults and OSM bulk-download restrictions.
5. Only after clean simulator CI, validate locked-phone streaming and offline TFT behavior on a stationary physical setup, then TestFlight distribution/signing.
