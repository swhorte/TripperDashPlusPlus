//
// OfflineTravelAreaPlanner.swift
// Geographic preparation footprints, independent of tile providers.
//
import CoreLocation
import Foundation

enum OfflineTravelAreaError: Error {
    case invalidInput
    case emptyRoute
}

/// Describes a geographic envelope for package selection, NOT proof that a
/// map package or offline routing graph covers every point inside it.
enum OfflineTravelAreaPlanner {
    private static let earthRadiusMeters = 6_371_008.8

    /// Build a travel-day envelope around the first requested distance of
    /// a GPX route. No bridging across separate GPX track segments.
    /// A route shorter than the requested distance is not extended or guessed.
    static func travelDayBounds(
        segments: [[CLLocationCoordinate2D]],
        distanceMeters: Double,
        bufferMeters: Double
    ) throws -> OfflineMapBounds {
        guard distanceMeters.isFinite, distanceMeters > 0,
              bufferMeters.isFinite, bufferMeters >= 0,
              segments.flatMap({ $0 }).allSatisfy({
                  CLLocationCoordinate2DIsValid($0) && abs($0.latitude) <= 85
              })
        else { throw OfflineTravelAreaError.invalidInput }

        let nonempty = segments.filter { !$0.isEmpty }
        guard !nonempty.isEmpty else { throw OfflineTravelAreaError.emptyRoute }

        var points: [CLLocationCoordinate2D] = []
        var remaining = distanceMeters
        for segment in nonempty {
            guard remaining > 0 else { break }
            points.append(segment[0])
            for i in 1..<segment.count {
                let previous = segment[i - 1], next = segment[i]
                let length = CLLocation(latitude: previous.latitude, longitude: previous.longitude)
                    .distance(from: CLLocation(latitude: next.latitude, longitude: next.longitude))
                if length <= remaining {
                    points.append(next)
                    remaining -= length
                } else {
                    // Interpolate only the terminal portion of the day's track.
                    // Longitude follows the shortest arc across the dateline.
                    let fraction = remaining / max(length, 1)
                    var delta = next.longitude - previous.longitude
                    if delta > 180 { delta -= 360 }
                    if delta < -180 { delta += 360 }
                    let longitude = wrap(previous.longitude + fraction * delta)
                    points.append(.init(latitude: previous.latitude +
                                        fraction * (next.latitude - previous.latitude),
                                        longitude: longitude))
                    remaining = 0
                    break
                }
            }
        }
        return try bufferedBounds(points: points, bufferMeters: bufferMeters)
    }

    static func radiusBounds(center: CLLocationCoordinate2D, meters: Double) throws -> OfflineMapBounds {
        try bufferedBounds(points: [center], bufferMeters: meters)
    }

    /// Conservative latitude/longitude envelope; longitude is represented
    /// as a minimal circular interval, including dateline crossings.
    static func bufferedBounds(
        points: [CLLocationCoordinate2D], bufferMeters: Double
    ) throws -> OfflineMapBounds {
        guard !points.isEmpty, bufferMeters.isFinite, bufferMeters >= 0,
              points.allSatisfy({ CLLocationCoordinate2DIsValid($0) &&
                  abs($0.latitude) <= 85 }) else { throw OfflineTravelAreaError.invalidInput }

        let deltaLatitude = bufferMeters / earthRadiusMeters * 180 / .pi
        let south = max(-85.0511, points.map(\.latitude).min()! - deltaLatitude)
        let north = min(85.0511, points.map(\.latitude).max()! + deltaLatitude)
        let maxAbsLatitude = min(89.999, max(abs(south), abs(north)))
        let longitudePadding = min(180, deltaLatitude / max(0.000001, cos(maxAbsLatitude * .pi / 180)))

        let longitudes = points.map { ($0.longitude + 360).truncatingRemainder(dividingBy: 360) }.sorted()
        var gap = -1.0
        var gapIndex = 0
        for i in longitudes.indices {
            let next = i + 1 < longitudes.count ? longitudes[i + 1] : longitudes[0] + 360
            let size = next - longitudes[i]
            if size > gap { gap = size; gapIndex = i }
        }
        let westIndex = (gapIndex + 1) % longitudes.count
        let span = 360 - gap
        if span + longitudePadding * 2 >= 360 {
            return OfflineMapBounds(south: south, west: -180, north: north, east: 180)
        }
        let west = wrap(longitudes[westIndex] - longitudePadding)
        let east = wrap(longitudes[westIndex] + span + longitudePadding)
        return OfflineMapBounds(south: south, west: west, north: north, east: east)
    }

    private static func wrap(_ degrees: Double) -> Double {
        let shifted = (degrees + 180).truncatingRemainder(dividingBy: 360)
        return (shifted < 0 ? shifted + 360 : shifted) - 180
    }
}
