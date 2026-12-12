//
//  PreparedOfflineCorridorPlanner.swift
//  TripperDashPP
//
//  Deterministic tile-address planning only: no downloads, no changes
//  to the original author's tile cache or online navigation.
//

import CoreLocation
import Foundation

enum PreparedOfflineCorridorError: Error {
    case invalidInput
    case tooManyTiles
}

/// Produces a deduplicated, complete tile set around a GPX polyline.
/// Separate segments MUST be passed separately to avoid bridging gaps.
enum PreparedOfflineCorridorPlanner {
    /// Limits accidental worldwide plans before any network operation.
    static let maximumTiles = 100_000


    /// Adapt the application's saved GPX geometry directly, without importing
    /// DevelopmentCore into the iOS target. Preserve recorded track breaks:
    /// a gap between two <trkseg> elements must never create a tile corridor.
    /// This is a local planning operation only; it does not fetch any tiles.
    static func requiredTiles(
        for route: SavedRoute,
        namespace: String,
        zoomLevels: [Int] = [13, 15, 16],
        bufferMeters: Double = 1_500
    ) throws -> [PreparedTileKey] {
        let coordinates = route.points.map(\.coordinate)
        let segments: [[CLLocationCoordinate2D]]
        if let starts = route.trackSegmentStarts, !starts.isEmpty {
            // Reject inconsistent boundaries rather than silently planning
            // across a malformed segment break.
            guard starts.first == 0,
                  starts.allSatisfy({ $0 >= 0 && $0 < coordinates.count }),
                  zip(starts, starts.dropFirst()).allSatisfy({ $0.0 < $0.1 })
            else { throw PreparedOfflineCorridorError.invalidInput }
            let ends = Array(starts.dropFirst()) + [coordinates.count]
            segments = zip(starts, ends).map { Array(coordinates[$0.0..<$0.1]) }
        } else {
            segments = [coordinates]
        }
        return try requiredTiles(segments: segments, namespace: namespace,
                                 zoomLevels: zoomLevels, bufferMeters: bufferMeters)
    }


    /// One-call route readiness check for the future preparation screen.
    /// Uses the exact retained tile addresses that the renderer can read.
    /// Does not fetch, download, or enable offline mode.
    static func audit(
        for route: SavedRoute,
        namespace: String,
        zoomLevels: [Int] = [13, 15, 16],
        bufferMeters: Double = 1_500,
        store: PreparedOfflineTileStore = .shared
    ) async throws -> PreparedTileAudit {
        let required = try requiredTiles(for: route, namespace: namespace,
                                         zoomLevels: zoomLevels,
                                         bufferMeters: bufferMeters)
        return await store.audit(for: required)
    }

    static func requiredTiles(
        segments: [[CLLocationCoordinate2D]],
        namespace: String,
        zoomLevels: [Int] = [13, 15, 16],
        bufferMeters: Double = 1_500
    ) throws -> [PreparedTileKey] {
        guard bufferMeters.isFinite, (0...20_000).contains(bufferMeters),
              !zoomLevels.isEmpty, zoomLevels.allSatisfy({ (0...22).contains($0) }),
              PreparedTileKey(namespace: namespace, z: 0, x: 0, y: 0).isValid
        else { throw PreparedOfflineCorridorError.invalidInput }

        guard segments.contains(where: { !$0.isEmpty }) else {
            throw PreparedOfflineCorridorError.invalidInput
        }

        var result = Set<PreparedTileKey>()
        for z in Set(zoomLevels).sorted() {
            let n = 1 << z
            for segment in segments {
                guard !segment.isEmpty else { continue }
                guard segment.allSatisfy({ CLLocationCoordinate2DIsValid($0)
                    && abs($0.latitude) <= 85.0511 })
                else { throw PreparedOfflineCorridorError.invalidInput }

                let projected = segment.map { WebMercator.tile(for: $0, zoom: z) }
                // Subdivide in tile space, ensuring long GPX legs do not
                // leave holes between their endpoints. Subdivision spacing
                // <= 0.5 tile keeps the buffered corridor continuous.
                for i in projected.indices {
                    let a = projected[i]
                    let b = projected[min(i + 1, projected.count - 1)]
                    // Web Mercator wraps horizontally. Use the shortest
                    // longitudinal arc across the date line, rather than
                    // accidentally planning nearly the entire world.
                    let rawDX = b.x - a.x
                    let dx = rawDX > Double(n) / 2 ? rawDX - Double(n)
                           : rawDX < -Double(n) / 2 ? rawDX + Double(n)
                           : rawDX
                    let dy = b.y - a.y
                    let steps = max(1, Int(ceil(max(abs(dx), abs(dy)) * 2)))
                    guard steps <= maximumTiles else {
                        throw PreparedOfflineCorridorError.tooManyTiles
                    }
                    for step in 0...steps {
                        let t = Double(step) / Double(steps)
                        let x = a.x + dx * t
                        let y = a.y + dy * t
                        let latitude = WebMercator.coordinate(forTile: x, y: y, zoom: z).latitude
                        let metersPerTile = WebMercator.metersPerPixel(latitude: latitude, zoom: z)
                            * Double(WebMercator.tilePixels)
                        let radius = Int(ceil(bufferMeters / metersPerTile))
                        guard radius <= 100 else {
                            throw PreparedOfflineCorridorError.tooManyTiles
                        }
                        let centerX = Int(floor(x))
                        let centerY = Int(floor(y))
                        for offsetX in -radius...radius {
                            for offsetY in -radius...radius {
                                let ty = centerY + offsetY
                                guard ty >= 0 && ty < n else { continue }
                                let tx = ((centerX + offsetX) % n + n) % n
                                result.insert(PreparedTileKey(namespace: namespace,
                                                              z: z, x: tx, y: ty))
                                guard result.count <= maximumTiles else {
                                    throw PreparedOfflineCorridorError.tooManyTiles
                                }
                            }
                        }
                    }
                }
            }
        }
        return result.sorted {
            if $0.z != $1.z { return $0.z < $1.z }
            if $0.x != $1.x { return $0.x < $1.x }
            return $0.y < $1.y
        }
    }
}
