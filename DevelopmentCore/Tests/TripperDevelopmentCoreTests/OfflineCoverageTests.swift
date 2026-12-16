import XCTest
@testable import TripperDevelopmentCore

final class OfflineCoverageTests: XCTestCase {
    func testCrossBorderRegionsAndMissingCoverage() throws {
        let source = ImportedGPXTrack(name: "Border crossing", segments: [[
            .init(latitude: -34, longitude: -58),
            .init(latitude: -33, longitude: -57),
            .init(latitude: -32, longitude: -56),
            .init(latitude: -31, longitude: -55)
        ]])
        let west = OfflineRegion(id: "west", filename: "west.pmtiles",
                                 minLatitude: -35, minLongitude: -59,
                                 maxLatitude: -33, maxLongitude: -57)
        let east = OfflineRegion(id: "east", filename: "east.pmtiles",
                                 minLatitude: -33, minLongitude: -57,
                                 maxLatitude: -32, maxLongitude: -56)
        let report = OfflineCoverageAnalyzer.analyze(source, regions: [west, east])
        XCTAssertEqual(report.totalPoints, 4)
        XCTAssertEqual(report.coveredPoints, 3)
        XCTAssertEqual(report.gaps.count, 1)
        XCTAssertEqual(report.gaps[0].firstPointIndex, 3)
        XCTAssertEqual(report.gaps[0].lastPointIndex, 3)
    }

    func testGapsDoNotMergeAcrossTrackSegments() {
        let source = ImportedGPXTrack(name: nil, segments: [
            [.init(latitude: 0, longitude: 0)],
            [.init(latitude: 1, longitude: 1)]
        ])
        let report = OfflineCoverageAnalyzer.analyze(source, regions: [])
        XCTAssertEqual(report.gaps.count, 2)
        XCTAssertFalse(report.hasCompletePointCoverage)
    }
}


extension OfflineCoverageTests {
    func testMalformedManifestBoundsCannotCrashCoverage() {
        let bad = OfflineRegion(id: "bad", filename: "bad.pmtiles",
                                minLatitude: 40, minLongitude: 20,
                                maxLatitude: 30, maxLongitude: 10)
        XCTAssertFalse(bad.hasValidBounds)
        XCTAssertFalse(bad.contains(.init(latitude: 35, longitude: 15)))
        let source = ImportedGPXTrack(name: nil, segments: [[
            .init(latitude: 35, longitude: 15)
        ]])
        let report = OfflineCoverageAnalyzer.analyze(source, regions: [bad])
        XCTAssertEqual(report.coveredPoints, 0)
        XCTAssertEqual(report.gaps.count, 1)
    }

    func testNonFiniteRegionBoundsAreRejected() {
        let bad = OfflineRegion(id: "bad", filename: "bad.pmtiles",
                                minLatitude: .nan, minLongitude: -60,
                                maxLatitude: -30, maxLongitude: -50)
        XCTAssertFalse(bad.hasValidBounds)
        XCTAssertFalse(bad.contains(.init(latitude: -33, longitude: -55)))
    }
}


extension OfflineCoverageTests {
    /// Exercise the real GPX parser and the offline region coverage planner together.
    /// Track segments must remain separate even when adjacent endpoints overlap.
    func testImportedGPXCoveragePreservesSegmentBoundariesAndGaps() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="coverage-test">
          <trk><name>Two days</name>
            <trkseg>
              <trkpt lat="-34" lon="-58"/>
              <trkpt lat="-33" lon="-57"/>
            </trkseg>
            <trkseg>
              <trkpt lat="-33" lon="-57"/>
              <trkpt lat="-32" lon="-56"/>
            </trkseg>
          </trk>
        </gpx>
        """
        let imported = try ExactGPXImporter.parse(Data(xml.utf8))
        XCTAssertEqual(imported.segmentCount, 2)
        XCTAssertEqual(imported.pointCount, 4)

        let region = OfflineRegion(id: "first-day", filename: "first-day.pmtiles",
                                   minLatitude: -34, minLongitude: -58,
                                   maxLatitude: -33, maxLongitude: -57)
        let report = OfflineCoverageAnalyzer.analyze(imported, regions: [region])
        XCTAssertEqual(report.totalPoints, 4)
        XCTAssertEqual(report.coveredPoints, 3)
        XCTAssertEqual(report.gaps.count, 1)
        XCTAssertEqual(report.gaps[0].segmentIndex, 1)
        XCTAssertEqual(report.gaps[0].firstPointIndex, 1)
        XCTAssertEqual(report.gaps[0].lastPointIndex, 1)
        XCTAssertFalse(report.hasCompletePointCoverage)
    }
}
