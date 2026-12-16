import Foundation

/// A deliberate choice between the legacy MapKit route and recorded geometry.
/// The default remains legacy navigation until the TFT pipeline is validated.
public enum SavedTrackNavigationMode: String, Codable, Sendable {
    case mapKitDirections
    case followRecordedTrack
}

/// Immutable navigation state returned after each GPS fix. No MapKit requests,
/// network calls, or automatic reroutes are performed.
public struct RecordedTrackGuidance: Sendable {
    public enum Status: Equatable, Sendable {
        case onTrack
        case offTrack
        case noPosition
    }

    public let status: Status
    public let sourceSegmentIndex: Int?
    public let distanceFromTrackMeters: Double?
    public let distanceAlongJourneyMeters: Double?
    public let remainingMeters: Double?
}

/// Stateful GPS matching session. Explicitly reset when the user selects a
/// different recorded route or chooses to restart from the beginning.
public struct RecordedTrackSession: Sendable {
    public let journey: GPXTrackJourney
    public let offTrackThresholdMeters: Double
    private var previous: GPXTrackJourney.SegmentMatch?

    public init(journey: GPXTrackJourney, offTrackThresholdMeters: Double = 60) {
        self.journey = journey
        self.offTrackThresholdMeters = offTrackThresholdMeters
    }

    public mutating func update(position: TrackCoordinate?) -> RecordedTrackGuidance {
        guard let position, position.isValid,
              let match = journey.match(position, previous: previous,
                                        offTrackThresholdMeters: offTrackThresholdMeters) else {
            return RecordedTrackGuidance(status: .noPosition,
                                         sourceSegmentIndex: nil,
                                         distanceFromTrackMeters: nil,
                                         distanceAlongJourneyMeters: nil,
                                         remainingMeters: nil)
        }
        // Do not advance the continuity cursor on an off-track fix:
        // a nearby parallel road must not silently replace the GPX path.
        if !match.match.isOffTrack { previous = match }
        return RecordedTrackGuidance(
            status: match.match.isOffTrack ? .offTrack : .onTrack,
            sourceSegmentIndex: match.trackSegmentIndex,
            distanceFromTrackMeters: match.match.distanceFromTrackMeters,
            distanceAlongJourneyMeters: match.distanceAlongJourneyMeters,
            remainingMeters: match.remainingJourneyMeters
        )
    }

    public mutating func reset() { previous = nil }
}
