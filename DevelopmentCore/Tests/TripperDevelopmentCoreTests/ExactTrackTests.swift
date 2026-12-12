import XCTest
@testable import TripperDevelopmentCore

final class ExactTrackTests: XCTestCase {
    func testTrackPreservesAllPointsAndComputesProgress() throws {
        let points = [
            TrackCoordinate(latitude: -34.9, longitude: -54.95),
            TrackCoordinate(latitude: -34.9, longitude: -54.94),
            TrackCoordinate(latitude: -34.9, longitude: -54.93)
        ]
        let track = try ExactTrack(points: points)
        XCTAssertEqual(track.points, points)
        let fix = TrackCoordinate(latitude: -34.9, longitude: -54.945)
        let result = try XCTUnwrap(track.match(fix))
        XCTAssertEqual(result.segmentIndex, 0)
        XCTAssertEqual(result.fraction, 0.5, accuracy: 0.01)
        XCTAssertEqual(result.remainingMeters, track.totalMeters * 0.75, accuracy: 15)
        XCTAssertFalse(result.isOffTrack)
    }

    func testOffTrackDetection() throws {
        let track = try ExactTrack(points: [
            .init(latitude: 0, longitude: 0),
            .init(latitude: 0, longitude: 0.01)
        ])
        let fix = try XCTUnwrap(track.match(.init(latitude: 0.002, longitude: 0.005)))
        XCTAssertTrue(fix.isOffTrack)
        XCTAssertGreaterThan(fix.distanceFromTrackMeters, 200)
    }

    func testRejectsInvalidCoordinates() {
        XCTAssertThrowsError(try ExactTrack(points: [
            .init(latitude: .nan, longitude: 0),
            .init(latitude: 0, longitude: 0)
        ]))
    }

    func testContinuityAtOverlappingTrack() throws {
        let track = try ExactTrack(points: [
            .init(latitude: 0, longitude: 0),
            .init(latitude: 0, longitude: 0.01),
            .init(latitude: 0.0001, longitude: 0.01),
            .init(latitude: 0.0001, longitude: 0),
            .init(latitude: 0, longitude: 0)
        ])
        let first = try XCTUnwrap(track.match(.init(latitude: 0, longitude: 0.002)))
        let second = try XCTUnwrap(track.match(.init(latitude: 0, longitude: 0.0021), previous: first))
        XCTAssertEqual(second.segmentIndex, 0)
    }
}

final class OfflineRegionStoreTests: XCTestCase {
    func testInstallAndRemoveArchive() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = folder.appendingPathComponent("sample.pmtiles")
        try Data([80,77,84,105,108,101,115,3,0,0,0,0]).write(to: source)
        let store = try OfflineRegionStore(directory: folder.appendingPathComponent("installed"))
        try await store.install(archive: source, id: "uruguay",
                                bounds: (-35, -59, -30, -53))
        let installed = try await store.installed()
        XCTAssertEqual(installed.count, 1)
        let matches = try await store.regions(containing: .init(latitude: -34.9, longitude: -54.95))
        XCTAssertEqual(matches.first?.id, "uruguay")
        try await store.remove(id: "uruguay")
        let remaining = try await store.installed()
        XCTAssertTrue(remaining.isEmpty)
    }
}
