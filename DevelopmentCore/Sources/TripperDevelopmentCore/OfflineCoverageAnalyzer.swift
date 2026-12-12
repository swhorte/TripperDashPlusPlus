import Foundation

/// Describes what locally installed map archives can cover along a GPX journey.
/// Coverage is based on declared region bounds; it does NOT prove that a PMTiles
/// archive contains tiles at a particular zoom level or has been rendered.
public struct OfflineCoverageReport: Sendable {
    public struct Gap: Sendable {
        public let segmentIndex: Int
        public let firstPointIndex: Int
        public let lastPointIndex: Int
    }

    public let totalPoints: Int
    public let coveredPoints: Int
    public let gaps: [Gap]
    public var hasCompletePointCoverage: Bool {
        coveredPoints == totalPoints
    }
}

public enum OfflineCoverageAnalyzer {
    /// Scan every recorded point without simplifying the geometry.
    /// A continuous gap is reported per GPX segment, not across segment breaks.
    public static func analyze(_ journey: ImportedGPXTrack,
                               regions: [OfflineRegion]) -> OfflineCoverageReport {
        var total = 0
        var covered = 0
        var gaps: [OfflineCoverageReport.Gap] = []

        for (segmentIndex, points) in journey.segments.enumerated() {
            var gapStart: Int?
            for (pointIndex, point) in points.enumerated() {
                total += 1
                let hasRegion = regions.contains { $0.contains(point) }
                if hasRegion {
                    covered += 1
                    if let start = gapStart {
                        gaps.append(.init(segmentIndex: segmentIndex,
                                          firstPointIndex: start,
                                          lastPointIndex: pointIndex - 1))
                        gapStart = nil
                    }
                } else if gapStart == nil {
                    gapStart = pointIndex
                }
            }
            if let start = gapStart {
                gaps.append(.init(segmentIndex: segmentIndex,
                                  firstPointIndex: start,
                                  lastPointIndex: points.count - 1))
            }
        }
        return OfflineCoverageReport(totalPoints: total,
                                     coveredPoints: covered,
                                     gaps: gaps)
    }
}
