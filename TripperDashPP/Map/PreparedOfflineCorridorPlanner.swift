//
//  PreparedOfflineCorridorPlanner.swift
//  TripperDashPP
//
//  Deterministic tile-address planning only: no downloads, no changes
//  to the original author's tile cache or online navigation.
//

import CoreLocation
import Foundation
import TripperDevelopmentCore

enum PreparedOfflineCorridorError: Error {
    case invalidInput
    case tooManyTiles
}

/// Produces a deduplicated, complete tile set around a GPX polyline.
/// Separate segments MUST be passed separately to avoid bridging gaps.
enum PreparedOfflineCorridorPlanner {
    /// Limits accidental worldwide plans before any network operation.
    static let maximumTiles = 100_000

    /// Convert the original GPX track segments directly into map coverage.
    /// Track-segment boundaries remain intact: no artificial bridge is added.
    /// This only computes required addresses and never downloads tiles.
    static func requiredTiles(
        forGPX data: Data,
        namespace: String,
        zoomLevels: [Int] = [13, 15, 16],
        bufferMeters: Double = 1_500
    ) throws -> [PreparedTileKey] {
        let track = try ExactGPXImporter.parse(data)
        let segments = track.segments.map { segment in
            segment.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        }
        return try requiredTiles(segments: segments, namespace: namespace,
                                 zoomLevels: zoomLevels, bufferMeters: bufferMeters)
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
                    let dx = b.x - a.x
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
