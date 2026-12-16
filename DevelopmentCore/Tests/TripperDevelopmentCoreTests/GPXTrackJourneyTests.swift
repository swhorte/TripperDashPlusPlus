import XCTest
@testable import TripperDevelopmentCore

final class GPXTrackJourneyTests: XCTestCase {
    func testDisjointSegmentsHaveNoImaginaryConnector() throws {
        let gpx = """
        <gpx><trk>
          <trkseg><trkpt lat="0" lon="0"/><trkpt lat="0" lon="0.01"/></trkseg>
          <trkseg><trkpt lat="1" lon="1"/><trkpt lat="1" lon="1.01"/></trkseg>
        </trk></gpx>
        """
        let imported = try ExactGPXImporter.parse(Data(gpx.utf8))
        let journey = try GPXTrackJourney(source: imported)
        XCTAssertEqual(journey.navigableSegments.count, 2)
        XCTAssertEqual(journey.totalMeters, 2223.9, accuracy: 30)
        let match = try XCTUnwrap(journey.match(.init(latitude: 1, longitude: 1.005)))
        XCTAssertEqual(match.trackSegmentIndex, 1)
        XCTAssertEqual(match.distanceAlongJourneyMeters, journey.totalMeters * 0.75,
                       accuracy: 30)
    }

    func testSinglePointSegmentPreservedButNotNavigated() throws {
        let gpx = """
        <gpx><trk>
          <trkseg><trkpt lat="0" lon="0"/></trkseg>
          <trkseg><trkpt lat="0" lon="0"/><trkpt lat="0" lon="0.01"/></trkseg>
        </trk></gpx>
        """
        let source = try ExactGPXImporter.parse(Data(gpx.utf8))
        XCTAssertEqual(source.pointCount, 3)
        let journey = try GPXTrackJourney(source: source)
        XCTAssertEqual(journey.navigableSegments.count, 1)
        XCTAssertEqual(journey.match(.init(latitude: 0, longitude: 0.005))?.trackSegmentIndex, 1)
    }
}
