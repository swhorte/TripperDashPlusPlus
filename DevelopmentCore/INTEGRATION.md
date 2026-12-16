# Exact GPX / offline mapping implementation notes

Status: **experimental**, draft PR #1. This is not yet a TFT-ready navigation mode.

## Committed behavior

- Existing iOS GPX importer stores original `<trkseg>` offsets in optional
  `SavedRoute.trackSegmentStarts`. Previously saved routes decode with nil.
- Imported track distance sums individual recorded segments without
  fabricating a straight-line connector across a GPS recording gap.
- Standalone `DevelopmentCore` implements strict recorded GPX parsing,
  exact geometry matching, segment-aware progress, off-track detection,
  a session state machine, PMTiles archive storage, and bounding-box
  coverage reports.
- Existing `beginPlanningFromSavedRoute` **still reduces tracks to 40
  via-points and uses MKDirections**. No claim of exact TFT navigation yet.

## Integration sequence

1. Verify Swift package tests and iOS app tests in GitHub Actions.
2. Expose `DevelopmentCore` to the Xcode app target as a local Swift package.
3. Introduce a user-selectable `Follow Recorded GPX` action in the
   saved-route detail screen, distinct from `Navigate with MapKit`.
4. For exact mode, reconstruct source segments from `trackSegmentStarts`
   and saved full-resolution points. Reject malformed segment indices;
   never silently merge disconnected segments.
5. Feed successive `LocationService` fixes into `RecordedTrackSession`.
   Display distance-to-track, remaining recorded distance, and a visible
   off-track state. Do not automatically call `MKDirections` or reroute.
6. Draw full recorded geometry and traveled/ahead portions in the existing
   Core Graphics map frame pipeline. Retain existing TFT audio, calls,
   joystick, and connection lifecycle.
7. Prove a local PMTiles reader and MapLibre/Metal-to-frame feasibility
   on a real iPhone before replacing the existing raster tile path.
8. Add install/download/resume/checksum, local style/glyph/sprite assets,
   multi-region boundary handling, disk-space checks, and attribution.

## Important limits

- CoverageAnalyzer checks *sampled GPX points against region bounding boxes*.
  It does not guarantee road corridors, tile availability at every zoom,
  correct rendering, or complete coverage between widely spaced points.
- OfflineRegionStore checks the PMTiles v3 magic header, not archive integrity
  or checksums. It accepts user-provided archives; a trusted downloader is
  still needed.
- Matching uses a local tangent-plane approximation and currently scans
  all segments. Long trips will need a spatial index and more robust
  intersection/loop disambiguation.
- No production rerouting, voice turn instructions, or cross-track gap
  bridging has been implemented.
- GitHub build/test status must be checked separately. Committed code is
  not evidence of a passing iOS build.

## Validation scenarios

- Multiple daily recordings in a single GPX, including long breaks.
- Loops and self-intersections without progress jumping to a later lap.
- Out-and-back routes sharing the same roadway.
- Dense mountain switchbacks, GPS noise, tunnels and temporary signal loss.
- Offline navigation across Uruguay / Argentina / Chile boundaries.
- iPhone locked and screen off while TFT projection remains active.
- Cardo/other headset communication, Siri, calls and TFT joystick unchanged.
