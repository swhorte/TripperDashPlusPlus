import Foundation

/// Geographic coordinates in WGS84. Imported GPX points are never simplified or rerouted.
public struct TrackCoordinate: Codable, Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double
    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
    public var isValid: Bool {
        latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude)
            && (-180...180).contains(longitude)
    }
}

public struct TrackMatch: Equatable, Sendable {
    public let segmentIndex: Int
    public let fraction: Double
    public let distanceFromTrackMeters: Double
    public let distanceAlongTrackMeters: Double
    public let remainingMeters: Double
    public let isOffTrack: Bool
}

/// Projects fixes onto the exact imported polyline, without any network or MapKit dependency.
/// The continuity window avoids jumping to a distant index at a nearby hairpin or crossing.
/// A track with breaks should be represented as separate ExactTrack instances until
/// explicit segment-aware progress semantics are introduced.
public struct ExactTrack: Sendable {
    public let points: [TrackCoordinate]
    public let totalMeters: Double
    private let cumulative: [Double]

    public init(points: [TrackCoordinate]) throws {
        guard points.count >= 2, points.allSatisfy(\.isValid) else {
            throw TrackError.invalidGeometry
        }
        self.points = points
        var distances = [0.0]
        distances.reserveCapacity(points.count)
        for i in 1..<points.count {
            distances.append(distances[i-1] + Self.distance(points[i-1], points[i]))
        }
        guard let length = distances.last, length > 0 else {
            throw TrackError.invalidGeometry
        }
        cumulative = distances
        totalMeters = length
    }

    public enum TrackError: Error { case invalidGeometry }

    public func match(_ position: TrackCoordinate,
                      previous: TrackMatch? = nil,
                      continuityWindowMeters: Double = 350,
                      offTrackThresholdMeters: Double = 60) -> TrackMatch? {
        guard position.isValid else { return nil }
        // For a cold fix, scan the whole track. For successive fixes, prefer
        // candidates near the previous traveled distance, but permit reacquisition
        // if the rider is clearly outside that corridor.
        var candidates: [(index: Int, fraction: Double, separation: Double, along: Double)] = []
        candidates.reserveCapacity(points.count - 1)
        for i in 0..<(points.count-1) {
            let projection = Self.project(position, onto: points[i], points[i+1])
            let along = cumulative[i] + projection.fraction * (cumulative[i+1] - cumulative[i])
            candidates.append((i, projection.fraction, projection.distance, along))
        }
        guard let nearest = candidates.min(by: { $0.separation < $1.separation }) else { return nil }
        let chosen: (index: Int, fraction: Double, separation: Double, along: Double)
        if let previous {
            let local = candidates.filter {
                abs($0.along - previous.distanceAlongTrackMeters) <= max(0, continuityWindowMeters)
            }.min(by: { $0.separation < $1.separation })
            // Prefer continuity through GPS jitter, but do not cling to a
            // previous segment if the current fix has clearly moved away.
            if let local, local.separation <= offTrackThresholdMeters,
               local.separation <= nearest.separation + 25 {
                chosen = local
            } else {
                chosen = nearest
            }
        } else {
            chosen = nearest
        }
        return TrackMatch(segmentIndex: chosen.index, fraction: chosen.fraction,
                          distanceFromTrackMeters: chosen.separation,
                          distanceAlongTrackMeters: chosen.along,
                          remainingMeters: max(0, totalMeters - chosen.along),
                          isOffTrack: chosen.separation > offTrackThresholdMeters)
    }

    private static func distance(_ a: TrackCoordinate, _ b: TrackCoordinate) -> Double {
        let r = 6_371_000.0
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let dlat = lat2 - lat1, dlon = (b.longitude - a.longitude) * .pi / 180
        let h = pow(sin(dlat/2), 2) + cos(lat1)*cos(lat2)*pow(sin(dlon/2), 2)
        return 2*r*atan2(sqrt(max(0,h)), sqrt(max(0,1-h)))
    }

    private static func project(_ p: TrackCoordinate, onto a: TrackCoordinate,
                                _ b: TrackCoordinate) -> (fraction: Double, distance: Double) {
        // Equirectangular tangent plane at the point: adequate for the
        // short, ordinary GPX segments; longitude unwrapped at antimeridian.
        let r = 6_371_000.0
        let lat = p.latitude * .pi / 180
        func deltaLon(_ from: Double, _ to: Double) -> Double {
            var d = (to - from) * .pi / 180
            if d > .pi { d -= 2 * .pi }
            if d < -.pi { d += 2 * .pi }
            return d
        }
        let ax = r * deltaLon(p.longitude, a.longitude) * cos(lat)
        let ay = r * (a.latitude - p.latitude) * .pi / 180
        let bx = r * deltaLon(p.longitude, b.longitude) * cos(lat)
        let by = r * (b.latitude - p.latitude) * .pi / 180
        let dx = bx - ax, dy = by - ay
        let lengthSquared = dx*dx + dy*dy
        let t = lengthSquared > 0 ? max(0, min(1, -(ax*dx + ay*dy)/lengthSquared)) : 0
        return (t, hypot(ax + t*dx, ay + t*dy))
    }
}
