//
// OfflineMapArchitecture.swift
// Provider-neutral, offline-first planning contract.
// Map presentation, road routing and search are separate capabilities;
// an image-tile cache alone does NOT make a route navigable offline.
//
import CoreLocation
import Foundation

enum OfflineMapCapability: String, CaseIterable, Sendable {
    case cartography, roadRouting, destinationSearch, addressSearch
}

enum OfflineMapPackageFormat: String, Sendable {
    case pmtilesVector, mbtilesVector, mbtilesRaster, xyzRasterFolder, routingGraph
}

struct OfflineMapProviderDescriptor: Identifiable, Sendable {
    let id: String
    let displayName: String
    let formats: Set<OfflineMapPackageFormat>
    let capabilities: Set<OfflineMapCapability>
    let requiresSubscription: Bool
    let requiresAccount: Bool
    let permitsOfflineRetention: Bool
}

/// An installed package must declare exactly what works without a network.
/// Provider-specific download credentials are not part of this contract.
struct OfflineMapPackageDescriptor: Identifiable, Sendable {
    let id: UUID
    let providerID: String
    let format: OfflineMapPackageFormat
    let capabilities: Set<OfflineMapCapability>
    let bounds: OfflineMapBounds
    let installedAt: Date
}

struct OfflineMapBounds: Sendable {
    let south: Double
    let west: Double
    let north: Double
    let east: Double

    func contains(_ coordinate: CLLocationCoordinate2D) -> Bool {
        guard CLLocationCoordinate2DIsValid(coordinate) else { return false }
        let latitude = coordinate.latitude
        let longitude = coordinate.longitude
        let longitudeInside = west <= east
            ? (west...east).contains(longitude)
            : longitude >= west || longitude <= east
        return latitude >= south && latitude <= north && longitudeInside
    }
}

enum OfflinePreparationRegion: Sendable {
    /// A known GPX trace, buffered for deviations. Route geometry is kept
    /// outside this provider-neutral specification.
    case routeCorridor(bufferMeters: Double)
    /// A day's intended journey with room for unplanned destinations.
    case travelDay(distanceMeters: Double, bufferMeters: Double)
    /// No known route: center and a circular geographic coverage area.
    case radius(center: CLLocationCoordinate2D, meters: Double)
    /// Manually selected rectangle (including dateline crossings).
    case bounds(OfflineMapBounds)
}

struct OfflinePreparationProfile: Sendable {
    let region: OfflinePreparationRegion
    let capabilities: Set<OfflineMapCapability>
    /// An estimate, not a guarantee of available routing.
    static let suggestedTravelDayDistanceMeters = 500_000.0
    static let suggestedTravelDayBufferMeters = 75_000.0

    static var standardTravelDay: Self {
        .init(region: .travelDay(distanceMeters: suggestedTravelDayDistanceMeters,
                                 bufferMeters: suggestedTravelDayBufferMeters),
              capabilities: [.cartography, .roadRouting, .destinationSearch])
    }
}

/// Independent provider adapters can offer local packages, licensed remote
/// downloads or both. The UI must not imply missing capabilities are present.
protocol OfflineMapProvider: Sendable {
    var descriptor: OfflineMapProviderDescriptor { get }
    func installedPackages() async throws -> [OfflineMapPackageDescriptor]
}

/// A package is ready only for capabilities actually installed and covering
/// the position. A route planner must check full route/graph coverage too.
enum OfflineMapReadiness {
    static func availableCapabilities(
        at coordinate: CLLocationCoordinate2D,
        packages: [OfflineMapPackageDescriptor]
    ) -> Set<OfflineMapCapability> {
        packages.reduce(into: Set<OfflineMapCapability>()) { result, package in
            if package.bounds.contains(coordinate) {
                result.formUnion(package.capabilities)
            }
        }
    }
}


/// Per-rider preferences. Defaults are suggestions, not restrictions.
/// A preparation adapter must estimate actual size and ask for confirmation
/// before fetching; it may reject an unserviceable provider-specific plan.
struct OfflinePreparationPreferences: Codable, Sendable {
    var travelDistanceKilometers: Double = 500
    var corridorBufferKilometers: Double = 75
    var preferredZoomLevels: [Int] = [13, 15, 16]

    var isValid: Bool {
        travelDistanceKilometers.isFinite && travelDistanceKilometers > 0 &&
        corridorBufferKilometers.isFinite && corridorBufferKilometers > 0 &&
        !preferredZoomLevels.isEmpty &&
        preferredZoomLevels.allSatisfy { (0...22).contains($0) }
    }

    var travelDayRegion: OfflinePreparationRegion {
        .travelDay(distanceMeters: travelDistanceKilometers * 1_000,
                   bufferMeters: corridorBufferKilometers * 1_000)
    }
}
