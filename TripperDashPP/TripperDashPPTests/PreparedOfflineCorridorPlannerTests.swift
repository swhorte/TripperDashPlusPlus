import CoreLocation
import Foundation
import Testing
import UIKit
@testable import TripperDashPP

struct PreparedOfflineCorridorPlannerTests {
    private let namespace = "testtiles"

    private func validTileData() -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256))
        return renderer.pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        }
    }

    private func point(_ lat: Double, _ lon: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    @Test func ridingCacheDefaultsToStandardAndRequiresExplicitLicensedSource() {
        let standard = RouteTileCache(style: .light)
        #expect(standard.preparedSource == .standard)
        let licensed = RouteTileCache(style: .light, preparedSource: .thunderforestOutdoors)
        #expect(licensed.preparedSource == .thunderforestOutdoors)
        #expect(licensed.preparedSource.namespace == ThunderforestOfflineDownloader.namespace)
        // Separate cache instances prevent provider bitmaps from sharing
        // the index-keyed in-memory composite cache.
        #expect(standard !== licensed)
    }

    @Test func decodedTileCacheIsolatedByProviderButSharedAcrossPalettes() throws {
        let cache = DecodedTileCache()
        let png = validTileData()
        let image = try #require(DecodedTileCache.decode(png))
        cache.insert(image, namespace: "osm", z: 13, x: 2000, y: 3000)
        #expect(cache.image(namespace: "osm", z: 13, x: 2000, y: 3000) != nil)
        #expect(cache.image(namespace: ThunderforestOfflineDownloader.namespace,
                            z: 13, x: 2000, y: 3000) == nil)
        // Palette is intentionally not part of the key: light and dark
        // use the same OSM source pixels before composite recolouring.
        let licensed = try #require(DecodedTileCache.decode(png))
        cache.insert(licensed, namespace: ThunderforestOfflineDownloader.namespace,
                     z: 13, x: 2000, y: 3000)
        #expect(cache.image(namespace: "osm", z: 13, x: 2000, y: 3000) != nil)
        #expect(cache.image(namespace: ThunderforestOfflineDownloader.namespace,
                            z: 13, x: 2000, y: 3000) != nil)
        #expect(cache.image(namespace: "osm", z: 13, x: 2000, y: 3001) == nil)
    }

    @Test func emptyRouteDoesNotReportReady() async throws {
        #expect(throws: PreparedOfflineCorridorError.self) {
            try PreparedOfflineCorridorPlanner.requiredTiles(
                segments: [], namespace: namespace, zoomLevels: [13], bufferMeters: 0)
        }
        let tiles: [PreparedTileKey] = []
        let store = PreparedOfflineTileStore(baseDirectory:
            FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let coverage = await store.coverage(for: tiles)
        #expect(!coverage.isComplete)
        #expect(coverage.required == 0)
    }

    @Test func overlappingSegmentsAreDeduplicated() throws {
        let route = [point(-34.9, -54.95), point(-34.91, -54.94)]
        let once = try PreparedOfflineCorridorPlanner.requiredTiles(
            segments: [route], namespace: namespace, zoomLevels: [15], bufferMeters: 0)
        let twice = try PreparedOfflineCorridorPlanner.requiredTiles(
            segments: [route, route], namespace: namespace, zoomLevels: [15], bufferMeters: 0)
        #expect(once == twice)
        #expect(!once.isEmpty)
    }

    @Test func disconnectedSegmentsDoNotFillTheGap() throws {
        let first = point(-34.9, -54.95)
        let second = point(-34.9, -54.70)
        let separated = try PreparedOfflineCorridorPlanner.requiredTiles(
            segments: [[first], [second]], namespace: namespace,
            zoomLevels: [15], bufferMeters: 0)
        let joined = try PreparedOfflineCorridorPlanner.requiredTiles(
            segments: [[first, second]], namespace: namespace,
            zoomLevels: [15], bufferMeters: 0)
        #expect(joined.count > separated.count)
    }

    @Test func sparseLongLegIsSampledContinuously() throws {
        let tiles = try PreparedOfflineCorridorPlanner.requiredTiles(
            segments: [[point(-34.9, -54.95), point(-34.9, -54.85)]],
            namespace: namespace, zoomLevels: [15], bufferMeters: 0)
        #expect(tiles.count > 2)
        #expect(Set(tiles.map(\.x)).count > 2)
    }

    @Test func dateLineCrossingDoesNotPlanWholeWorld() throws {
        let tiles = try PreparedOfflineCorridorPlanner.requiredTiles(
            segments: [[point(0, 179.99), point(0, -179.99)]],
            namespace: namespace, zoomLevels: [13], bufferMeters: 0)
        #expect(tiles.count < 20)
        #expect(tiles.contains(where: { $0.x == 0 }))
        #expect(tiles.contains(where: { $0.x == (1 << 13) - 1 }))
    }

    @Test func invalidInputsAreRejected() {
        #expect(throws: PreparedOfflineCorridorError.self) {
            try PreparedOfflineCorridorPlanner.requiredTiles(
                segments: [[point(95, 0)]], namespace: namespace)
        }
        #expect(throws: PreparedOfflineCorridorError.self) {
            try PreparedOfflineCorridorPlanner.requiredTiles(
                segments: [[point(0, 0)]], namespace: "../escape")
        }
    }

    @Test func missingTileAuditIsDeduplicatedAndDeterministic() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("offline-audit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PreparedOfflineTileStore(baseDirectory: folder)
        let first = PreparedTileKey(namespace: namespace, z: 13, x: 2000, y: 3000)
        let second = PreparedTileKey(namespace: namespace, z: 13, x: 2001, y: 3000)
        let initial = await store.audit(for: [second, first, second])
        #expect(initial.coverage.required == 2)
        #expect(initial.missingKeys == [first, second])
        try await store.store(validTileData(), for: first)
        let partial = await store.audit(for: [second, first, second])
        #expect(partial.coverage.present == 1)
        #expect(partial.missingKeys == [second])
        try await store.store(validTileData(), for: second)
        let final = await store.audit(for: [first, second])
        #expect(final.coverage.isComplete)
        #expect(final.missingKeys.isEmpty)
    }

    @Test func corruptedTileIsRejectedAndNotCountedAsCoverage() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("offline-corrupt-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PreparedOfflineTileStore(baseDirectory: folder)
        let key = PreparedTileKey(namespace: namespace, z: 13, x: 2000, y: 3000)
        do {
            try await store.store(Data([1, 2, 3]), for: key)
            Issue.record("Corrupt tile was accepted")
        } catch PreparedTileStoreError.invalidImage {
            // Expected: invalid image cannot be retained.
        }
        let file = folder.appendingPathComponent("\(namespace)/13/2000/3000.png")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: file)
        #expect(await store.read(key) == nil)
        let audit = await store.audit(for: [key])
        #expect(audit.coverage.present == 0)
        #expect(audit.missingKeys == [key])
        // A PNG signature and IHDR dimensions do not prove the file
        // contains a complete image. Truncation must not count as coverage.
        let valid = validTileData()
        let truncated = Data(valid.prefix(33))
        try truncated.write(to: file, options: .atomic)
        #expect(await store.read(key) == nil)
        #expect(!(await store.audit(for: [key])).coverage.isComplete)
        try await store.store(valid, for: key)
        #expect((await store.audit(for: [key])).coverage.isComplete)
    }

    @Test func explicitLicensedTileSourceFailsClosedWhenNotPrepared() async {
        let fetcher = OSMTileFetcher.shared
        #expect(OSMTileFetcher.PreparedSource.standard.namespace == nil)
        #expect(OSMTileFetcher.PreparedSource.thunderforestOutdoors.namespace ==
                ThunderforestOfflineDownloader.namespace)
        // A never-prepared tile must not trigger a request to OSM or
        // Thunderforest; the renderer can show a missing-tile background.
        let missing = await fetcher.retainedTile(
            source: .thunderforestOutdoors, z: 0, x: 0, y: 0)
        #expect(missing == nil)
        #expect(await fetcher.retainedTile(
            source: .thunderforestOutdoors, z: -1, x: 0, y: 0) == nil)
        #expect(await fetcher.retainedTile(
            source: .thunderforestOutdoors, z: 13, x: 0, y: -1) == nil)
        #expect(await fetcher.retainedTile(
            source: .standard, z: 13, x: 0, y: 0) == nil)
    }

    @Test func providerNamespacesNeverShareRetainedTiles() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("offline-provider-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PreparedOfflineTileStore(baseDirectory: folder)
        let licensed = PreparedTileKey(namespace: ThunderforestOfflineDownloader.namespace,
                                       z: 13, x: 2000, y: 3000)
        let standard = PreparedTileKey(namespace: "osm", z: 13, x: 2000, y: 3000)
        try await store.store(validTileData(), for: licensed)
        #expect(await store.read(licensed) != nil)
        #expect(await store.read(standard) == nil)
        #expect((await store.audit(for: [licensed])).coverage.isComplete)
        #expect(!(await store.audit(for: [standard])).coverage.isComplete)
        #expect((await store.audit(for: [standard])).missingKeys == [standard])
    }

    @Test func fullDayOverlapCountsRetainedTileWithoutEnumeratingMissingArea() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("offline-full-day-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PreparedOfflineTileStore(baseDirectory: folder)
        let center = PreparedTileKey(namespace: namespace, z: 13, x: 4096, y: 4096)
        let outside = PreparedTileKey(namespace: namespace, z: 13, x: 1000, y: 1000)
        try await store.store(validTileData(), for: center)
        try await store.store(validTileData(), for: outside)
        let bounds = OfflineMapBounds(south: -1, west: -1, north: 1, east: 1)
        let count = try await store.retainedTileCount(
            namespace: namespace, bounds: bounds, zoomLevels: [13])
        #expect(count == 1)
        // A damaged file at a valid XYZ address must not inflate full-day coverage.
        let centerFile = folder.appendingPathComponent("\(namespace)/13/4096/4096.png")
        try Data([1, 2, 3]).write(to: centerFile, options: .atomic)
        let damagedCount = try await store.retainedTileCount(
            namespace: namespace, bounds: bounds, zoomLevels: [13])
        #expect(damagedCount == 0)
        try await store.store(validTileData(), for: center)
        let restoredCount = try await store.retainedTileCount(
            namespace: namespace, bounds: bounds, zoomLevels: [13])
        #expect(restoredCount == 1)
        let otherZoom = try await store.retainedTileCount(
            namespace: namespace, bounds: bounds, zoomLevels: [14])
        #expect(otherZoom == 0)
    }

    @Test func incrementalEstimateCountsOnlyMissingUniqueTiles() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("offline-incremental-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PreparedOfflineTileStore(baseDirectory: folder)
        let first = PreparedTileKey(namespace: namespace, z: 13, x: 2000, y: 3000)
        let second = PreparedTileKey(namespace: namespace, z: 13, x: 2001, y: 3000)
        try await store.store(validTileData(), for: first)
        let estimate = await store.incrementalRasterEstimate(for: [first, second, second])
        #expect(estimate.missing == 1)
        #expect(estimate.minimumBytes == 15_000)
        #expect(estimate.maximumBytes == 60_000)
        #expect(try await store.retainedBytes() == Int64(validTileData().count))
    }

    @Test func retainedTileCoverageReflectsActualFiles() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("offline-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PreparedOfflineTileStore(baseDirectory: folder)
        let first = PreparedTileKey(namespace: namespace, z: 13, x: 2000, y: 3000)
        let second = PreparedTileKey(namespace: namespace, z: 13, x: 2001, y: 3000)
        let before = await store.coverage(for: [first, second, first])
        #expect(before.required == 2)
        #expect(before.present == 0)
        try await store.store(validTileData(), for: first)
        let partial = await store.coverage(for: [first, second])
        #expect(partial.present == 1)
        #expect(!partial.isComplete)
        try await store.store(validTileData(), for: second)
        let complete = await store.coverage(for: [first, second])
        #expect(complete.isComplete)
        try await store.removeAll()
        let cleared = await store.coverage(for: [first, second])
        #expect(cleared.present == 0)
    }

    @Test func importedGPXTrackBreaksArePreservedInOfflineCoverage() throws {
        let gpx = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="test">
          <trk><name>Two segments</name>
            <trkseg><trkpt lat="-34.9" lon="-54.95"/></trkseg>
            <trkseg><trkpt lat="-34.9" lon="-54.70"/></trkseg>
          </trk>
        </gpx>
        """
        let route = try GPXImporter.importRoute(from: Data(gpx.utf8),
                                                filename: "segments.gpx")
        let actual = try PreparedOfflineCorridorPlanner.requiredTiles(
            for: route, namespace: namespace, zoomLevels: [15], bufferMeters: 0)
        let expected = try PreparedOfflineCorridorPlanner.requiredTiles(
            segments: [[point(-34.9, -54.95)], [point(-34.9, -54.70)]],
            namespace: namespace, zoomLevels: [15], bufferMeters: 0)
        let wronglyBridged = try PreparedOfflineCorridorPlanner.requiredTiles(
            segments: [[point(-34.9, -54.95), point(-34.9, -54.70)]],
            namespace: namespace, zoomLevels: [15], bufferMeters: 0)
        #expect(actual == expected)
        #expect(actual.count < wronglyBridged.count)
    }


    @Test func savedRouteAuditReportsMissingRetainedTiles() async throws {
        let gpx = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="test">
          <trk><trkseg>
            <trkpt lat="-34.9" lon="-54.95"/>
            <trkpt lat="-34.901" lon="-54.949"/>
          </trkseg></trk>
        </gpx>
        """
        let route = try GPXImporter.importRoute(from: Data(gpx.utf8),
                                                filename: "audit.gpx")
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("route-audit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PreparedOfflineTileStore(baseDirectory: folder)
        let before = try await PreparedOfflineCorridorPlanner.audit(
            for: route, namespace: namespace, zoomLevels: [13],
            bufferMeters: 0, store: store)
        #expect(before.coverage.required > 0)
        #expect(before.coverage.present == 0)
        #expect(!before.coverage.isComplete)
        for key in before.missingKeys {
            try await store.store(validTileData(), for: key)
        }
        let after = try await PreparedOfflineCorridorPlanner.audit(
            for: route, namespace: namespace, zoomLevels: [13],
            bufferMeters: 0, store: store)
        #expect(after.coverage.isComplete)
        #expect(after.missingKeys.isEmpty)
    }

    @Test func importedGPXRetainedCoverageRequiresMatchingRidingProvider() async throws {
        let gpx = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="integration-test">
          <trk><trkseg>
            <trkpt lat="-34.900" lon="-54.950"/>
            <trkpt lat="-34.901" lon="-54.949"/>
          </trkseg></trk>
        </gpx>
        """
        let imported = try GPXImporter.importRoute(from: Data(gpx.utf8),
                                                   filename: "licensed-ride.gpx")
        let licensedNamespace = ThunderforestOfflineDownloader.namespace
        let required = try PreparedOfflineCorridorPlanner.requiredTiles(
            for: imported, namespace: licensedNamespace,
            zoomLevels: [13], bufferMeters: 0)
        #expect(!required.isEmpty)
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("gpx-provider-integration-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PreparedOfflineTileStore(baseDirectory: folder)
        let initial = await store.audit(for: required)
        #expect(initial.coverage.present == 0)
        #expect(!initial.coverage.isComplete)

        // Retaining only part of the imported corridor must not claim readiness.
        let first = try #require(required.first)
        try await store.store(validTileData(), for: first)
        let partial = await store.audit(for: required)
        #expect(partial.coverage.present == 1)
        #expect(partial.missingKeys.count == required.count - 1)

        // A Standard ride must never interpret licensed imagery as OSM.
        let standard = RouteTileCache(style: .light)
        let licensed = RouteTileCache(style: .light,
                                      preparedSource: .thunderforestOutdoors)
        #expect(standard.preparedSource == .standard)
        #expect(standard.preparedSource.namespace == nil)
        #expect(licensed.preparedSource.namespace == licensedNamespace)
        let osmKeys = required.map {
            PreparedTileKey(namespace: "osm", z: $0.z, x: $0.x, y: $0.y)
        }
        #expect((await store.audit(for: osmKeys)).coverage.present == 0)

        for key in partial.missingKeys {
            try await store.store(validTileData(), for: key)
        }
        let complete = try await PreparedOfflineCorridorPlanner.audit(
            for: imported, namespace: licensedNamespace, zoomLevels: [13],
            bufferMeters: 0, store: store)
        #expect(complete.coverage.isComplete)
        #expect(complete.missingKeys.isEmpty)
        #expect((await store.audit(for: osmKeys)).coverage.present == 0)
    }


}

 
struct OfflineTravelAreaPlannerTests {
    private func point(_ lat: Double, _ lon: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    @Test func travelDayStopsAtRequestedDistance() throws {
        let bounds = try OfflineTravelAreaPlanner.travelDayBounds(
            segments: [[point(0, 0), point(0, 1)]],
            distanceMeters: 10_000, bufferMeters: 0)
        #expect(bounds.east > 0.08 && bounds.east < 0.10)
        #expect(bounds.west == 0)
    }

    @Test func bufferExpandsTravelDayEnvelope() throws {
        let tight = try OfflineTravelAreaPlanner.travelDayBounds(
            segments: [[point(-34.9, -54.95), point(-34.8, -54.8)]],
            distanceMeters: 500_000, bufferMeters: 0)
        let expanded = try OfflineTravelAreaPlanner.travelDayBounds(
            segments: [[point(-34.9, -54.95), point(-34.8, -54.8)]],
            distanceMeters: 500_000, bufferMeters: 75_000)
        #expect(expanded.south < tight.south)
        #expect(expanded.north > tight.north)
        #expect(expanded.west < tight.west)
        #expect(expanded.east > tight.east)
    }

    @Test func datelineCrossingUsesWrappedBounds() throws {
        let bounds = try OfflineTravelAreaPlanner.bufferedBounds(
            points: [point(0, 179.9), point(0, -179.9)], bufferMeters: 0)
        #expect(bounds.west > bounds.east)
        #expect(bounds.contains(point(0, 180)))
        #expect(bounds.contains(point(0, -180)))
        #expect(!bounds.contains(point(0, 0)))
    }

    @Test func invalidAndEmptyPlansAreRejected() {
        #expect(throws: OfflineTravelAreaError.self) {
            try OfflineTravelAreaPlanner.travelDayBounds(
                segments: [], distanceMeters: 500_000, bufferMeters: 75_000)
        }
        #expect(throws: OfflineTravelAreaError.self) {
            try OfflineTravelAreaPlanner.radiusBounds(
                center: point(0, 0), meters: -1)
        }
    }
    @Test func licensedDownloaderRejectsMixedProviderPlanBeforeNetwork() async {
        let valid = PreparedTileKey(namespace: ThunderforestOfflineDownloader.namespace,
                                    z: 13, x: 2000, y: 3000)
        let foreign = PreparedTileKey(namespace: "osm", z: 13, x: 2000, y: 3000)
        do {
            try await ThunderforestOfflineDownloader.shared.download(
                required: [valid, foreign],
                apiKey: String(repeating: "a", count: 32),
                paidOfflinePlanConfirmed: true,
                progress: { _, _ in })
            Issue.record("Mixed-provider download plan was accepted")
        } catch PreparedTileStoreError.invalidKey {
            // Expected: fail before making any provider request.
        } catch {
            Issue.record("Unexpected validation error: \\(error)")
        }
    }

}
