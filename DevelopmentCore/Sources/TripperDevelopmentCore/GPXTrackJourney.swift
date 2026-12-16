import Foundation

/// Segment-aware recorded GPX journey. Never invents a connecting road
/// between separate <trkseg> elements, including across recording gaps.
public struct GPXTrackJourney: Sendable {
    public struct SegmentMatch: Sendable {
        public let trackSegmentIndex: Int
        public let match: TrackMatch
        public let distanceAlongJourneyMeters: Double
        public let remainingJourneyMeters: Double
    }

    public let source: ImportedGPXTrack
    public let navigableSegments: [ExactTrack]
    public let totalMeters: Double
    private let sourceIndices: [Int]
    private let offsets: [Double]

    public init(source: ImportedGPXTrack) throws {
        self.source = source
        var tracks: [ExactTrack] = []
        var indices: [Int] = []
        var starts: [Double] = []
        var accumulated = 0.0
        for (index, segment) in source.segments.enumerated() {
            // A one-point segment is retained in source but cannot be
            // projected onto a line. Do not join it to the next segment.
            guard segment.count >= 2 else { continue }
            let track = try ExactTrack(points: segment)
            starts.append(accumulated)
            indices.append(index)
            tracks.append(track)
            accumulated += track.totalMeters
        }
        guard !tracks.isEmpty else { throw JourneyError.noNavigableSegments }
        self.navigableSegments = tracks
        self.sourceIndices = indices
        self.offsets = starts
        self.totalMeters = accumulated
    }

    public enum JourneyError: Error { case noNavigableSegments }

    /// Match the fix to the nearest source segment, favoring continuity.
    /// This does not automatically advance across discontinuities or
    /// infer missing road geometry. Reacquisition is allowed if GPS
    /// clearly disagrees with the previous segment.
    public func match(_ fix: TrackCoordinate,
                      previous: SegmentMatch? = nil,
                      offTrackThresholdMeters: Double = 60) -> SegmentMatch? {
        guard fix.isValid else { return nil }
        var candidates: [(Int, TrackMatch)] = []
        for (index, segment) in navigableSegments.enumerated() {
            let prior = previous?.trackSegmentIndex == sourceIndices[index]
                ? previous?.match : nil
            if let match = segment.match(fix, previous: prior,
                                         offTrackThresholdMeters: offTrackThresholdMeters) {
                candidates.append((index, match))
            }
        }
        guard let nearest = candidates.min(by: {
            $0.1.distanceFromTrackMeters < $1.1.distanceFromTrackMeters
        }) else { return nil }
        var selected = nearest
        if let previous, let local = candidates.first(where: {
            sourceIndices[$0.0] == previous.trackSegmentIndex
        }), local.1.distanceFromTrackMeters <= offTrackThresholdMeters,
           local.1.distanceFromTrackMeters <= nearest.1.distanceFromTrackMeters + 25 {
            selected = local
        }
        let distance = offsets[selected.0] + selected.1.distanceAlongTrackMeters
        return SegmentMatch(trackSegmentIndex: sourceIndices[selected.0],
                            match: selected.1,
                            distanceAlongJourneyMeters: distance,
                            remainingJourneyMeters: max(0, totalMeters - distance))
    }
}
