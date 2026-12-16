import XCTest
@testable import TripperDevelopmentCore

final class ExactGPXImporterTests: XCTestCase {
    func testPreservesSegmentsDuplicatesAndOverlaps() throws {
        let xml = """
        <?xml version="1.0"?>
        <gpx version="1.1" creator="test">
          <trk><name>RN40 test</name>
            <trkseg>
              <trkpt lat="-22.1" lon="-65.6"/>
              <trkpt lat="-22.2" lon="-65.7"/>
              <trkpt lat="-22.2" lon="-65.7"/>
            </trkseg>
            <trkseg>
              <trkpt lat="-22.2" lon="-65.7"/>
              <trkpt lat="-22.1" lon="-65.6"/>
            </trkseg>
          </trk>
        </gpx>
        """
        let track = try ExactGPXImporter.parse(Data(xml.utf8))
        XCTAssertEqual(track.name, "RN40 test")
        XCTAssertEqual(track.segmentCount, 2)
        XCTAssertEqual(track.pointCount, 5)
        XCTAssertEqual(track.segments[0][1], track.segments[0][2])
        XCTAssertEqual(track.segments[0][0], track.segments[1][1])
    }

    func testDoesNotMistakeRoutePointsForTrackPoints() {
        let xml = "<gpx><rte><rtept lat=\"1\" lon=\"2\"/></rte></gpx>"
        XCTAssertThrowsError(try ExactGPXImporter.parse(Data(xml.utf8)))
    }

    func testRejectsInvalidTrackCoordinate() {
        let xml = "<gpx><trk><trkseg><trkpt lat=\"91\" lon=\"2\"/></trkseg></trk></gpx>"
        XCTAssertThrowsError(try ExactGPXImporter.parse(Data(xml.utf8)))
    }
}
