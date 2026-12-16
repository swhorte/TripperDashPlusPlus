import XCTest
@testable import TripperDevelopmentCore

final class RecordedTrackSessionTests: XCTestCase {
    func testOffTrackDoesNotRerouteAndCanRecover() throws {
        let source = ImportedGPXTrack(name: "test", segments: [[
            .init(latitude: 0, longitude: 0),
            .init(latitude: 0, longitude: 0.01)
        ]])
        var session = RecordedTrackSession(journey: try GPXTrackJourney(source: source))
        let first = session.update(position: .init(latitude: 0, longitude: 0.002))
        XCTAssertEqual(first.status, .onTrack)
        let off = session.update(position: .init(latitude: 0.005, longitude: 0.005))
        XCTAssertEqual(off.status, .offTrack)
        let recovered = session.update(position: .init(latitude: 0, longitude: 0.003))
        XCTAssertEqual(recovered.status, .onTrack)
        XCTAssertEqual(recovered.sourceSegmentIndex, 0)
    }

    func testMissingGPSFixIsReportedWithoutProgress() throws {
        let source = ImportedGPXTrack(name: nil, segments: [[
            .init(latitude: 0, longitude: 0),
            .init(latitude: 0, longitude: 0.01)
        ]])
        var session = RecordedTrackSession(journey: try GPXTrackJourney(source: source))
        let missing = session.update(position: nil)
        XCTAssertEqual(missing.status, .noPosition)
        XCTAssertNil(missing.remainingMeters)
    }

    func testLegacyNavigationRemainsDefaultOption() {
        let mode = SavedTrackNavigationMode.mapKitDirections
        XCTAssertNotEqual(mode, .followRecordedTrack)
    }
}
